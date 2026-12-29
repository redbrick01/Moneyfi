import 'dart:math' as math;

import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/features/portfolio/models/asset_item.dart';
import 'package:moneyfy/utils/display_currency.dart';
import 'package:moneyfy/utils/monthly_pivot.dart';

class PeriodResult {
  const PeriodResult(
    this.date,
    this.amount,
    this.currency, {
    this.percent,
    this.interest,
    this.continuingUnits,
    this.reason,
  });

  final String date;
  final double? amount;
  final String currency;
  final double? percent;
  final double? interest;
  final double? continuingUnits;
  final String? reason;
}

class PositionComparison {
  const PositionComparison({this.month, this.day});
  final PeriodResult? month;
  final PeriodResult? day;
}

String _key(DateTime date) => date.toIso8601String().substring(0, 10);

bool _matches(HoldingItem current, String? clientId, int? id, String currency) {
  if (currency.toUpperCase() != current.currencyCode.toUpperCase()) {
    return false;
  }
  if (clientId != null && clientId.isNotEmpty) {
    return clientId == current.clientId;
  }
  return id != null && id.abs() == current.id?.abs();
}

// The snapshot is a closing balance. Include only subsequent ledger dates.
Iterable<TransactionItem> _after(HoldingItem item, String start, String end) =>
    item.transactions.where((tx) {
      final day = TransactionItem.parseDay(tx.date);
      if (!tx.includeInCalculations || day == null) return false;
      final date = _key(day);
      return date.compareTo(start) > 0 && date.compareTo(end) <= 0;
    });

PeriodResult? _holdingResult(
  HoldingItem item,
  DailyPortfolioSnapshot snapshot,
  DailyPortfolioSnapshotHoldingItem row,
  String today,
) {
  final start = snapshot.snapshotDate;
  final currency = item.currencyCode;
  if (row.quantity <= 0 ||
      row.totalValuationAmount <= 0 ||
      !item.hasCurrentPrice) {
    return null;
  }
  if (currency == 'USD' && !isUsableUsdKrwRate(snapshot.exchangeRate)) {
    return PeriodResult(start, null, currency, reason: '당시 환율 미확인');
  }
  // Both trade proceeds and the quote are in the trading currency.
  final opening =
      row.totalValuationAmount /
      (currency == 'USD' ? snapshot.exchangeRate : 1);
  var expected = row.quantity;
  var buys = 0.0;
  var sales = 0.0;
  var incoming = 0.0;
  var outgoing = 0.0;
  for (final tx in _after(item, start, today)) {
    final action = tx.ledgerAction ?? '';
    final units = tx.quantityValue ?? 0;
    if (action == 'buy' || action == 'sell') {
      final amount = tx.displayTotalAmount.abs();
      if (units <= 0 || amount <= 0) {
        return PeriodResult(start, null, currency, reason: '매매 기록 확인 필요');
      }
      if (action == 'buy') {
        expected += units;
        buys += amount;
      } else {
        expected -= units;
        sales += amount;
      }
    } else if (action.startsWith('holding_') && action.endsWith('_out')) {
      outgoing += units;
      expected -= units;
    } else if (action.startsWith('holding_') && action.endsWith('_in')) {
      incoming += units;
      expected += units;
    } else if (units != 0) {
      return PeriodResult(start, null, currency, reason: '수량 조정 기록 확인 필요');
    }
  }
  if ((item.quantity - expected).abs() >
      math.max(1e-10, expected.abs() * 1e-10)) {
    return PeriodResult(start, null, currency, reason: '스냅샷과 거래 수량 불일치');
  }
  final moved = incoming != 0 || outgoing != 0;
  final traded = buys != 0 || sales != 0;
  if (moved) {
    // No execution price exists for moves. Only unchanged shares can be valued.
    if (traded || (incoming > 0 && outgoing > 0)) {
      return PeriodResult(start, null, currency, reason: '이동 시점의 가격 정보 부족');
    }
    final kept = math.min(row.quantity, item.quantity);
    if (kept <= 0) return null;
    final price = opening / row.quantity;
    return PeriodResult(
      start,
      kept * (item.currentPrice - price),
      currency,
      percent: (item.currentPrice - price) / price * 100,
      continuingUnits: kept,
    );
  }
  final change = item.sourceAmount - opening + sales - buys;
  final gain = change.abs() < 1e-8 ? 0.0 : change;
  return PeriodResult(
    start,
    gain,
    currency,
    percent: gain / (opening + buys) * 100,
  );
}

// Sum amounts before dividing so each account is weighted by its opening
// balance. Only opening principal and interest participate in the return.
PeriodResult? cashComparison({
  required List<HoldingItem> accounts,
  required DailyPortfolioSnapshot snapshot,
  required List<SnapshotCashAccountRecord> rows,
  required DateTime now,
}) {
  final start = snapshot.snapshotDate;
  final today = _key(now);
  var opening = 0.0;
  var current = 0.0;
  var gain = 0.0;
  double? singleInterest;
  if (accounts.isEmpty) return null;
  for (final account in accounts) {
    final row = rows.where((r) =>
        r.snapshotId == snapshot.id &&
        _matches(account, r.cashAccountClientId, r.cashAccountId, r.currencyCode),
    ).singleOrNull;
    if (row == null) return null;
    final interest = _after(account, start, today)
        .where((tx) => tx.ledgerAction == 'interest')
        .fold<double>(0, (sum, tx) => sum + (tx.cashFlowAmount ?? 0));
    if (accounts.length == 1) singleInterest = interest;
    final currency = account.currencyCode;
    if (currency == 'USD' &&
        ((row.balance != 0 && !isUsableUsdKrwRate(snapshot.exchangeRate)) ||
            ((row.balance != 0 || interest != 0 || account.quantity != 0) &&
                !isUsableUsdKrwRate(account.exchangeRate)))) {
      return PeriodResult(
        start,
        null,
        'KRW',
        reason: '환율 미확인',
        interest: singleInterest,
      );
    }
    final principal = amountInKrw(row.balance, currency, snapshot.exchangeRate);
    opening += principal;
    current += account.valuationAmount;
    gain += amountInKrw(row.balance, currency, account.exchangeRate) -
        principal +
        amountInKrw(interest, currency, account.exchangeRate);
  }
  return PeriodResult(
    start,
    current - opening,
    'KRW',
    interest: singleInterest,
    percent: opening > 0 ? gain / opening * 100 : null,
  );
}

Future<PositionComparison> loadPositionComparison(
  AppDatabase db,
  HoldingItem item, {
  DateTime? now,
  MonthlyPivot? pivot,
}) async {
  if (item.id == null || item.needsExchangeRate) {
    return const PositionComparison();
  }
  final date = now ?? DateTime.now();
  final today = _key(date);
  final month = _key(
    (pivot ?? MonthlyPivot.current).periodStart(date, includeToday: false),
  );
  final (monthly, daily) = await (
    db.fetchPortfolioSnapshotByDate(month),
    db.fetchPreviousPortfolioSnapshot(today),
  ).wait;
  // Weekend gaps use the last available date and always disclose it.
  final cutoff = _key(DateTime(date.year, date.month, date.day - 7));
  final recent = daily != null && daily.snapshotDate.compareTo(cutoff) >= 0
      ? daily
      : null;
  final dates = {
    if (monthly != null) month,
    if (recent != null) recent.snapshotDate,
  };
  if (dates.isEmpty) return const PositionComparison();

  final results = <int, PeriodResult?>{};
  if (item.isCashLike) {
    final rows = await db.fetchPortfolioSnapshotCashAccountsByDates(
      dates.toList(),
    );
    for (final snapshot in {monthly, recent}.nonNulls) {
      results[snapshot.id] = cashComparison(
        accounts: [item],
        snapshot: snapshot,
        rows: rows,
        now: date,
      );
    }
  } else {
    final rows = await db.fetchPortfolioSnapshotHoldingItemsByDates(
      dates.toList(),
    );
    for (final snapshot in {monthly, recent}.nonNulls) {
      final row = rows
          .where(
            (r) =>
                r.snapshotId == snapshot.id &&
                _matches(item, r.holdingClientId, r.holdingId, r.currencyCode),
          )
          .singleOrNull;
      if (row != null) {
        results[snapshot.id] = _holdingResult(item, snapshot, row, today);
      }
    }
  }
  return PositionComparison(
    month: results[monthly?.id],
    day: results[recent?.id],
  );
}
