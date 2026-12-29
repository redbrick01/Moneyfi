import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneyfy/components/rows/transaction_history_row.dart';
import 'package:moneyfy/components/transaction_history_list.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/design_system/app_theme.dart';
import 'package:moneyfy/features/account/widgets/snapshot_calendar_section.dart';

void main() {
  testWidgets('calendar opens transactions with and without a saved snapshot', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('moneyfy_calendar_');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => directory.path);
    final db = AppDatabase.instance;
    addTearDown(() async {
      await db.close();
      messenger.setMockMethodCallHandler(channel, null);
      directory.deleteSync(recursive: true);
    });

    await tester.runAsync(() async {
      final asset = await db.createAsset(
        assetType: '주식',
        title: '생활비',
        alias: '',
        hidden: false,
        currencyCode: 'KRW',
        value: '0',
        change: '',
        icon: Icons.wallet,
        quantityLabel: '',
        quantityValue: '',
        averageLabel: '',
        averageValue: '',
        note: '',
      );
      final account = await db.createCashAccount(
        assetId: asset,
        currencyCode: 'KRW',
        name: '입출금 계좌',
        note: '',
        balance: 0,
      );
      for (final day in [11, 12]) {
        await db.createTransaction(
          assetId: asset,
          holdingId: account,
          date: '2026.05.$day',
          type: '입금',
          name: '입금',
          amount: '$day',
          quantity: '',
        );
      }
      final holding = await db.createHolding(
        assetId: asset,
        currencyCode: 'KRW',
        exchangeCode: '',
        name: '테스트 주식',
        symbol: 'TEST',
        quantity: 0,
        averagePrice: 0,
        currentPrice: 3,
        note: '',
      );
      await db.createTransaction(
        assetId: asset,
        holdingId: holding,
        date: '2026.05.11',
        type: '매수',
        name: '매수',
        amount: '3',
        quantity: '2',
      );
      addTearDown(() => tester.binding.setSurfaceSize(null));
      Future<void> openDay(int day, double width) async {
        await tester.binding.setSurfaceSize(Size(width, 1100));
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: SingleChildScrollView(
                child: SnapshotCalendarSection(
                  snapshots: await db.fetchAllPortfolioSnapshots(),
                  transactionDates: await db.fetchTransactionDates(),
                  onRetry: () async {},
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('스냅샷 캘린더'), findsOneWidget);
        final squares = tester
            .widgetList<Container>(find.byType(Container))
            .where((c) {
              final decoration = c.decoration;
              return c.constraints ==
                      const BoxConstraints.tightFor(width: 6, height: 6) &&
                  decoration is BoxDecoration &&
                  decoration.shape == BoxShape.rectangle;
            });
        expect(squares, isEmpty);
        await tester.tap(find.text('$day'));
        await tester.pump();
        for (
          var i = 0;
          i < 80 && find.byType(TransactionHistoryRow).evaluate().isEmpty;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(find.byType(TransactionHistoryList), findsOneWidget);
        expect(find.text('추가'), findsNothing);
        final rows = tester.widgetList<TransactionHistoryRow>(
          find.byType(TransactionHistoryRow),
        );
        final deposit = rows.singleWhere((row) => row.typeLabel == '입금');
        expect(deposit.description, '입출금 계좌');
        expect(deposit.amountText, '₩$day');
        expect(rows.every((row) => row.onEdit == null), isTrue);
        expect(rows.every((row) => row.showColumns == (width > 640)), isTrue);
        expect(tester.takeException(), isNull);
      }

      await openDay(12, 360);
      expect(find.byType(TransactionHistoryRow), findsOneWidget);
      expect(find.byType(TransactionHistoryHeader), findsNothing);
      expect(find.text('자산군별 구성'), findsNothing);
      expect(find.byTooltip('메모 추가'), findsNothing);
      expect(await db.fetchAllPortfolioSnapshots(), isEmpty);
      await tester.pumpWidget(const SizedBox());
      await db.importRemotePortfolioSnapshots([
        {
          'snapshot_date': '2026-05-11',
          'items': [
            {
              'asset_id': asset,
              'asset_title': '생활비',
              'total_purchase_amount': 11,
              'total_valuation_amount': 11,
            },
          ],
        },
      ]);
      await openDay(11, 960);
      expect(find.byType(TransactionHistoryHeader), findsOneWidget);
      expect(find.text('수량 × 단가'), findsOneWidget);
      final rows = tester.widgetList<TransactionHistoryRow>(
        find.byType(TransactionHistoryRow),
      );
      expect(rows, hasLength(3));
      final trade = rows.singleWhere((row) => row.isTrade);
      expect(trade.description, '테스트 주식');
      expect(trade.amountText, '₩6');
      expect(trade.priceDetail, '2주 × ₩3');
      final settlement = rows.singleWhere(
        (row) => row.description.contains('결제'),
      );
      expect(settlement.amountText, '-₩6');
      expect(settlement.priceDetail, isNull);
      expect(find.text('자산군별 구성'), findsOneWidget);
      expect(find.byTooltip('메모 추가'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
