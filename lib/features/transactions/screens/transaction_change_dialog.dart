import 'package:flutter/material.dart';

import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/db/transaction_preview.dart';
import 'package:moneyfy/design_system/context_extensions.dart';
import 'package:moneyfy/features/portfolio/models/asset_item.dart';
import 'package:moneyfy/features/transactions/screens/transaction_sync_feedback.dart';
import 'package:moneyfy/utils/display_currency.dart';
import 'package:moneyfy/utils/number_formatters.dart';

Future<bool> reviewTransactionChange(
  BuildContext context,
  TransactionItem original, {
  TransactionItem? replacement,
}) async {
  Future<TransactionPreview>? pending;
  final deleting = replacement == null;
  final confirmed = await showDialog<TransactionPreview>(
    context: context,
    builder: (context) => FutureBuilder<TransactionPreview>(
      future: pending ??= AppDatabase.instance.previewTransaction(
        original,
        replacement: replacement,
      ),
      builder: (context, snapshot) {
        final preview = snapshot.data;
        return AlertDialog(
          scrollable: true,
          title: Text(deleting ? '거래 내역 삭제' : '거래 수정 미리보기'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                deleting
                    ? '${original.date} ${original.type} 내역을 삭제하시겠습니까?'
                    : '${original.date} ${original.type} → ${replacement.date} ${replacement.type}',
              ),
              if (!deleting &&
                  (replacement.amount != original.amount ||
                      replacement.quantity != original.quantity))
                Text('${_details(original)} → ${_details(replacement)}'),
              if (original.ledgerAction == 'settlement')
                const Text('원거래와 연결된 정산 내역이 함께 삭제돼요.'),
              if (replacement != null && !replacement.includeInCalculations)
                const Text('기록 전용으로 저장돼요.'),
              if (snapshot.hasError)
                Text(_reviewError(snapshot.error))
              else if (preview == null)
                const Text('변경 후 잔액과 수량을 계산하고 있어요.'),
              for (final row
                  in preview?.changes ?? const <BalanceChange>[]) ...[
                SizedBox(height: context.spacing.xs),
                Text(row.name, style: context.typography.cardTitle),
                Text(
                  '${row.id < 0 ? "잔액" : "수량"}  ${_value(row, row.before)} → ${_value(row, row.after)}',
                ),
              ],
              if (preview != null && preview.changes.isEmpty)
                const Text('잔액과 보유 수량에 변화가 없어요.'),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('취소'),
            ),
            TextButton(
              onPressed: preview == null
                  ? null
                  : () => Navigator.pop(context, preview),
              child: Text(
                deleting ? '삭제' : '수정 확정',
                style: TextStyle(
                  color: deleting
                      ? context.colors.negativeOn
                      : context.colors.primary,
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
  if (confirmed == null || !context.mounted) return false;
  await confirmed.apply();
  return true;
}

String _details(TransactionItem item) {
  if (item.quantity.isEmpty) return '금액 ${item.amount}';
  if (item.type == '환전') return '금액 ${item.amount} · 환율 ${item.quantity}';
  return '단가 ${item.amount} × ${item.quantity}';
}

String _reviewError(Object? error) =>
    error is StateError ? error.message : '변경 내용을 확인할 수 없어요. 내역을 새로고침해 주세요.';

String _value(BalanceChange change, double amount) => change.id > 0
    ? formatPlainQuantity(amount)
    : MoneyfyDisplayCurrencySettings.formatAmountFromSource(
        amount,
        sourceCurrency: change.currency,
      );

Future<bool> reviewTransactionDeletion(
  BuildContext context,
  TransactionItem item,
) async {
  try {
    return await reviewTransactionChange(context, item);
  } catch (error) {
    if (context.mounted) {
      final message = error is StateError
          ? error.message
          : '거래를 삭제하지 못했어요. 내역을 새로고침해 주세요.';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    }
    return false;
  }
}

Future<void> deleteTransactionFromForm(
  BuildContext context,
  TransactionItem item,
) async {
  if (!await reviewTransactionDeletion(context, item)) return;
  final message = await syncSavedTransaction('transaction_form_delete');
  if (!context.mounted) return;
  if (message != null) showTransactionSyncNotice(context, message);
  Navigator.of(context).pop(true);
}
