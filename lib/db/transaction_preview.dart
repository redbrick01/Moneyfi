import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/features/portfolio/models/asset_item.dart';

typedef BalanceChange = ({
  int id,
  String? clientId,
  String name,
  String currency,
  double before,
  double after,
});

typedef _Balance = ({
  String? clientId,
  String name,
  String currency,
  double amount,
});

class TransactionPreview {
  TransactionPreview._(this.changes, this.apply);

  final List<BalanceChange> changes;
  final Future<void> Function() apply;
}

// Throwing out of the outer Drift transaction also rolls back nested ledger
// writes, generated accounts and dirty flags. No transaction spans the dialog.
class _PreviewReady implements Exception {
  const _PreviewReady(this.changes);
  final List<BalanceChange> changes;
}

extension TransactionReview on AppDatabase {
  Future<List<TransactionLine>> _activeLines(TransactionItem original) async {
    final id = original.ledgerEventId;
    if (id == null || original.isHoldingMove) {
      throw StateError('원거래를 확인할 수 없어요. 거래 내역을 새로고침해 주세요.');
    }
    final event = await (select(
      transactionEvents,
    )..where((e) => e.id.equals(id) & e.deletedAt.isNull())).getSingleOrNull();
    if (event == null ||
        event.clientId != original.clientId ||
        (original.lastModifiedAt != null &&
            event.lastModifiedAt != original.lastModifiedAt)) {
      throw StateError('거래가 변경됐어요. 최신 내역에서 다시 시도해 주세요.');
    }
    final lines = await (select(
      transactionLines,
    )..where((l) => l.eventId.equals(id) & l.deletedAt.isNull())).get();
    if (!lines.any(
      (l) => l.id == original.ledgerLineId && l.action == original.ledgerAction,
    )) {
      throw StateError('원거래 연결을 확인할 수 없어요.');
    }
    return lines;
  }

  Future<({HoldingItem holding, TransactionItem item})> settlementSource(
    TransactionItem settlement,
  ) async {
    if (settlement.ledgerAction != 'settlement') {
      throw StateError('정산 거래가 아니에요.');
    }
    final lines = await _activeLines(settlement);
    final source = lines
        .where(
          (l) =>
              l.holdingId != null &&
              const {'buy', 'sell', 'dividend', 'interest'}.contains(l.action),
        )
        .singleOrNull;
    final holding = source == null
        ? null
        : await fetchHoldingById(source.holdingId!);
    final item = holding?.transactions
        .where(
          (t) =>
              t.ledgerEventId == settlement.ledgerEventId &&
              t.clientId == settlement.clientId &&
              t.ledgerLineId == source?.id &&
              t.canOpenInvestmentFormFromLedger,
        )
        .singleOrNull;
    if (holding == null || item == null || holding.isHidden) {
      throw StateError('원거래를 찾을 수 없어요. 자산과 종목의 사용 상태를 확인해 주세요.');
    }
    final group = await fetchAssetById(holding.assetId!);
    if (group == null ||
        group.isHidden ||
        group.isClosed ||
        group.pendingClosed == true) {
      throw StateError('원거래의 자산을 표시한 뒤 다시 시도해 주세요.');
    }
    return (holding: holding, item: item);
  }

  // Signed IDs follow HoldingItem (cash accounts use negative IDs).
  Future<Map<int, _Balance>> _balances() async {
    final rows = await customSelect('''
      SELECT h.id, h.client_id, h.name, h.currency_code, h.quantity AS amount,
             COALESCE(NULLIF(a.alias,''),a.title) AS group_name
      FROM holdings h JOIN assets a ON a.id=h.asset_id WHERE h.deleted_at IS NULL
      UNION ALL
      SELECT -c.id,c.client_id,c.name,c.currency_code,c.balance,
             COALESCE(NULLIF(a.alias,''),a.title)
      FROM cash_accounts c JOIN assets a ON a.id=c.asset_id WHERE c.deleted_at IS NULL
      ORDER BY 1
    ''').get();
    return {
      for (final row in rows)
        row.read<int>('id'): (
          clientId: row.read<String?>('client_id'),
          name:
              '${row.read<String>('group_name')} · ${row.read<String>('name')}',
          currency: row.read<String>('currency_code'),
          amount: row.read<double>('amount'),
        ),
    };
  }

  Future<TransactionPreview> previewTransaction(
    TransactionItem original, {
    TransactionItem? replacement,
  }) async {
    Future<void> run(List<BalanceChange>? expected) => transaction(() async {
      final lines = await _activeLines(original);
      final ids = <int>{
        for (final line in lines) ...[
          if (line.holdingId != null) line.holdingId!,
          if (line.cashAccountId != null) -line.cashAccountId!,
        ],
      };
      final before = await _balances();
      if (replacement == null) {
        await deleteLedgerTransactionItem(original);
      } else {
        if (replacement.ledgerEventId != original.ledgerEventId ||
            replacement.clientId != original.clientId ||
            await replaceLedgerTransactionItem(replacement) == null) {
          throw StateError('원거래를 변경할 수 없어요.');
        }
      }
      final after = await _balances();
      final changes = <BalanceChange>[];
      for (final entry in after.entries) {
        final id = entry.key;
        final old = before[id];
        final value = entry.value;
        if (!ids.contains(id) && old?.amount == value.amount) continue;
        changes.add((
          id: id,
          clientId: old?.clientId,
          name: value.name,
          currency: value.currency,
          before: old?.amount ?? 0.0,
          after: value.amount,
        ));
      }
      if (expected == null) throw _PreviewReady(List.unmodifiable(changes));
      if (!listEquals(expected, changes)) {
        throw StateError('잔액이나 수량이 바뀌었어요. 변경 내용을 다시 확인해 주세요.');
      }
    });
    try {
      await run(null);
    } on _PreviewReady catch (result) {
      return TransactionPreview._(result.changes, () => run(result.changes));
    }
    throw StateError('거래 변경 내용을 계산할 수 없어요.');
  }
}
