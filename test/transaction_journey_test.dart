import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/db/transaction_preview.dart';
import 'package:moneyfy/features/portfolio/models/asset_item.dart';
import 'package:moneyfy/design_system/app_theme.dart';
import 'package:moneyfy/components/rows/transaction_history_row.dart';
import 'package:moneyfy/features/portfolio/screens/asset_detail_page.dart';
import 'package:moneyfy/features/portfolio/screens/cash_account_detail_page.dart';
import 'package:moneyfy/features/portfolio/screens/portfolio_page.dart';
import 'package:moneyfy/features/transactions/screens/transactions_page.dart';
import 'package:moneyfy/features/transactions/screens/forms/transaction_form_page.dart';
import 'package:moneyfy/features/transactions/screens/forms/cash_transaction_form_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final db = AppDatabase.instance;
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final directory = Directory.systemTemp.createTempSync('moneyfy_journey_');
  setUpAll(() {
    messenger.setMockMethodCallHandler(channel, (_) async => directory.path);
  });
  tearDownAll(() async {
    await db.close();
    messenger.setMockMethodCallHandler(channel, null);
    directory.deleteSync(recursive: true);
  });

  Future<int> createGroup(String name) => db.createAsset(
    assetType: '주식',
    title: name,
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

  Future<void> waitFor(WidgetTester tester, String text) async {
    for (var i = 0; i < 100 && find.text(text).evaluate().isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await tester.pump(const Duration(milliseconds: 80));
    }
    expect(find.text(text), findsWidgets);
  }

  final today = DateTime.now().toIso8601String().substring(0, 10);
  Future<({int cash, int stock})> buy(String group, int units) async {
    final asset = await createGroup(group);
    final cash = await db.createCashAccount(
      assetId: asset,
      currencyCode: 'KRW',
      name: '예수금',
      note: '',
      balance: 10000,
    );
    final stock = await db.createHolding(
      assetId: asset,
      currencyCode: 'KRW',
      exchangeCode: '',
      name: '같은주식',
      symbol: '000123',
      quantity: 0,
      averagePrice: 0,
      currentPrice: 120,
      note: '',
    );
    await db.createTransaction(
      assetId: asset,
      holdingId: stock,
      date: today,
      type: '매수',
      name: '같은주식',
      amount: '100',
      quantity: '$units',
    );
    return (cash: cash, stock: stock);
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final target = find.text(label).last;
    await tester.ensureVisible(target);
    await tester.pump();
    await tester.tap(target);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }

  testWidgets('empty portfolio creates and opens the exact new asset', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.light, home: const PortfolioPage()),
      );
      await waitFor(tester, '등록된 자산 없음');
      expect(find.text('자산 추가'), findsOneWidget);
      await tap(tester, '자산 추가');
      await tester.enterText(find.byType(TextField).first, '첫 투자');
      await tap(tester, '저장');
      await waitFor(tester, '원화 입금 기록하기');
      final created = (await db.fetchAssets()).single;
      expect(
        tester.widget<AssetDetailPage>(find.byType(AssetDetailPage)).assetId,
        created.id,
      );
      expect(created.displayName, '첫 투자');
      await tester.pump(const Duration(milliseconds: 400));
      await tap(tester, '원화 입금 기록하기');
      await waitFor(tester, '입금 추가');
      expect(find.text('삭제'), findsNothing);
      final form = tester.widget<CashTransactionFormPage>(
        find.byType(CashTransactionFormPage),
      );
      expect(form.assetId, created.id);
      expect(
        form.holdingId,
        created.holdings.singleWhere((h) => h.currencyCode == 'KRW').id,
      );
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets(
    'group and settlement account narrow identical stocks without losing query or period',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 840));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.runAsync(() async {
        await buy('일반', 2);
        await buy('연금', 3);
        final assets = await db.fetchAssets();
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: TransactionsPage(
              assetsFutureForTesting: Future.value(assets),
            ),
          ),
        );
        await waitFor(tester, '필터');
        await tester.enterText(find.byType(TextField), '같은주식');
        await tester.pumpAndSettle();
        expect(find.byType(TransactionHistoryRow), findsNWidgets(2));
        await tap(tester, '필터');
        expect(find.textContaining('다음 단계에서'), findsNothing);
        final slider = find.byType(Slider);
        await tester.drag(slider, Offset(-tester.getSize(slider).width, 0));
        await tester.pumpAndSettle();
        expect(tester.widget<Slider>(slider).value, 0);
        await tap(tester, '거래 유형');
        await tap(tester, '매수');
        await tap(tester, '선택 완료');
        await tap(tester, '자산');
        await tap(tester, '연금');
        await tap(tester, '선택 완료');
        await tap(tester, '계좌·종목');
        await tap(tester, '연금 · 예수금 (KRW)');
        await tap(tester, '선택 완료');
        await tap(tester, '결과 보기');
        expect(
          tester
              .widget<TransactionHistoryRow>(find.byType(TransactionHistoryRow))
              .amountText,
          '-₩300',
        );
        expect(find.textContaining('1주'), findsWidgets);
        expect(find.text('같은주식'), findsWidgets);
        await tap(tester, '필터');
        await tap(tester, '자산');
        await tap(tester, '전체 자산');
        await tap(tester, '선택 완료');
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<TransactionHistoryRow>(find.byType(TransactionHistoryRow))
              .amountText,
          '-₩300',
        );
        await tap(tester, '초기화');
        expect(find.byType(TransactionHistoryRow), findsNWidgets(2));
        await tester.pumpWidget(const SizedBox());
      });
    },
  );

  testWidgets(
    'deleting a buy requires confirmation and refreshes the filtered list',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.runAsync(() async {
        final pair = await buy('삭제 검증', 5);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.3),
              ),
              child: child!,
            ),
            home: const TransactionsPage(),
          ),
        );
        await waitFor(tester, '필터');
        await tester.enterText(find.byType(TextField), '삭제 검증');
        await tester.pumpAndSettle();
        final row = find.byType(TransactionHistoryRow);
        expect(row, findsOneWidget);
        expect(find.byTooltip('거래 옵션'), findsNothing);
        await tester.ensureVisible(row);
        final tradeLabel = find.descendant(of: row, matching: find.text('매수'));
        final rowPosition = tester.getCenter(tradeLabel);
        await tester.drag(row, const Offset(-240, 0));
        await tester.pumpAndSettle();
        expect(tester.getCenter(tradeLabel), rowPosition);
        await tester.tap(row);
        await tester.pump();
        await waitFor(tester, '매수 수정');
        await tester.pumpAndSettle();
        final save = tester.getRect(
          find.widgetWithText(FilledButton, '매수 기록 저장'),
        );
        final deleteButton = find.widgetWithText(FilledButton, '삭제');
        final delete = tester.getRect(deleteButton);
        expect(delete.top, greaterThan(save.bottom));
        expect(delete.size, save.size);
        final style = tester.widget<FilledButton>(deleteButton).style!;
        expect(
          style.backgroundColor!.resolve({}),
          AppTheme.light.colorScheme.error,
        );
        await tap(tester, '삭제');
        await waitFor(tester, '수량  5 → 0');
        expect(find.text('잔액  ₩9,500 → ₩10,000'), findsOneWidget);
        await tap(tester, '취소');
        await tester.pumpAndSettle();
        expect(find.text('매수 수정'), findsOneWidget);
        expect((await db.fetchHoldingById(pair.stock))!.quantity, 5);
        expect((await db.fetchHoldingById(pair.cash))!.quantity, 9500);

        await tap(tester, '삭제');
        await waitFor(tester, '수량  5 → 0');
        await tester.pumpAndSettle();
        await tap(tester, '삭제');
        await waitFor(tester, '조건에 맞는 거래가 없어요');
        expect(row, findsNothing);
        expect((await db.fetchHoldingById(pair.stock))!.quantity, 0);
        expect((await db.fetchHoldingById(pair.cash))!.quantity, 10000);
        await tester.pumpWidget(const SizedBox());
      });
    },
  );

  testWidgets(
    'cash settlement opens the original buy with the correct ledger ID',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 840));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.runAsync(() async {
        final pair = await buy('정산', 4);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: CashAccountDetailPage(holdingId: pair.cash),
          ),
        );
        await waitFor(tester, '거래 내역');
        final row = find.textContaining('매매 정산 라인');
        await tester.ensureVisible(row);
        await tester.tap(row);
        await tester.pump();
        await waitFor(tester, '매수 수정');
        await waitFor(tester, '000123');
        final form = tester.widget<TransactionFormPage>(
          find.byType(TransactionFormPage),
        );
        expect(form.holdingId, pair.stock);
        expect(
          form.item!.ledgerEventId,
          (await db.fetchHoldingById(
            pair.stock,
          ))!.transactions.single.ledgerEventId,
        );
        await tester.pump(const Duration(milliseconds: 400));
        final units = find.byWidgetPredicate(
          (w) => w is TextField && w.controller?.text == '4',
        );
        await tester.enterText(units, '6');
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, '매수 기록 저장'),
              )
              .onPressed,
          isNotNull,
        );
        await tap(tester, '매수 기록 저장');
        await waitFor(tester, '수량  4 → 6');
        expect(find.text('잔액  ₩9,600 → ₩9,400'), findsOneWidget);
        await tester.pumpAndSettle();
        await tap(tester, '취소');
        await tester.pumpAndSettle();
        expect((await db.fetchHoldingById(pair.cash))!.quantity, 9600);
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, '매수 기록 저장'),
              )
              .onPressed,
          isNotNull,
        );
        await tap(tester, '매수 기록 저장');
        await waitFor(tester, '수량  4 → 6');
        await tester.pumpAndSettle();
        await tap(tester, '수정 확정');
        await waitFor(tester, '거래 내역');
        expect((await db.fetchHoldingById(pair.cash))!.quantity, 9400);
        expect((await db.fetchHoldingById(pair.stock))!.quantity, 6);
        await tester.pumpWidget(const SizedBox());
      });
    },
  );

  test(
    'preview rolls back, then applies only the reviewed account and quantity',
    () async {
      final pair = await buy('검증', 2);
      final stock = (await db.fetchHoldingById(pair.stock))!;
      final original = stock.transactions.single;
      final next = TransactionItem(
        id: original.id,
        clientId: original.clientId,
        ledgerEventId: original.ledgerEventId,
        ledgerLineId: original.ledgerLineId,
        holdingId: stock.id,
        assetId: stock.assetId,
        name: stock.name,
        date: today,
        type: '매수',
        amount: '100',
        quantity: '5',
      );
      final dirty = await db.buildDirtySyncPayload();
      final preview = await db.previewTransaction(original, replacement: next);
      expect(
        preview.changes.map((row) => (row.before, row.after)),
        unorderedEquals([(2.0, 5.0), (9800.0, 9500.0)]),
      );
      expect(await db.buildDirtySyncPayload(), dirty);
      expect((await db.fetchHoldingById(pair.stock))!.quantity, 2);
      await preview.apply();
      final changed = (await db.fetchHoldingById(pair.stock))!;
      expect(changed.quantity, 5);
      expect((await db.fetchHoldingById(pair.cash))!.quantity, 9500);
      await expectLater(preview.apply(), throwsStateError);
      final deletion = await db.previewTransaction(changed.transactions.single);
      expect(
        deletion.changes.map((row) => row.after),
        unorderedEquals([0.0, 10000.0]),
      );
      expect((await db.fetchHoldingById(pair.cash))!.quantity, 9500);
      await deletion.apply();
      expect((await db.fetchHoldingById(pair.stock))!.quantity, 0);
      expect((await db.fetchHoldingById(pair.cash))!.quantity, 10000);
    },
  );

  test(
    'income settlement resolves by event and refuses hidden sources',
    () async {
      final pair = await buy('수입 계좌', 1);
      final holding = (await db.fetchHoldingById(pair.stock))!;
      await db.createTransaction(
        assetId: holding.assetId!,
        holdingId: pair.stock,
        date: today,
        type: '배당',
        name: '배당',
        amount: '30',
        quantity: '',
        incomeCashAccountId: pair.cash.abs(),
      );
      final cash = (await db.fetchHoldingById(pair.cash))!;
      final row = cash.transactions.singleWhere(
        (t) => t.ledgerKind == 'income' && t.ledgerAction == 'settlement',
      );
      final source = await db.settlementSource(row);
      expect(source.holding.id, pair.stock);
      expect(source.item.type, '배당');
      expect(source.item.ledgerEventId, row.ledgerEventId);
      await db.updateHoldingHidden(pair.stock, true);
      await expectLater(db.settlementSource(row), throwsStateError);
    },
  );

  testWidgets(
    'transfer can be found from its destination once and both balances survive failed delete',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.runAsync(() async {
        final group = await createGroup('이체 검증');
        final from = await db.createCashAccount(
          assetId: group,
          currencyCode: 'KRW',
          name: '보낸계좌',
          note: '',
          balance: 1000,
        );
        final to = await db.createCashAccount(
          assetId: group,
          currencyCode: 'KRW',
          name: '받은계좌',
          note: '',
          balance: 100,
        );
        await db.createCashTransfer(
          assetId: group,
          sourceHoldingId: from,
          targetHoldingId: to,
          date: today,
          name: '계좌 이동',
          amount: '250',
        );
        final assets = await db.fetchAssets();
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(360, 800),
                textScaler: TextScaler.linear(1.3),
              ),
              child: TransactionsPage(
                assetsFutureForTesting: Future.value(assets),
              ),
            ),
          ),
        );
        await waitFor(tester, '필터');
        await tap(tester, '필터');
        await tap(tester, '자산');
        await tap(tester, '이체 검증');
        await tap(tester, '선택 완료');
        await tap(tester, '계좌·종목');
        await tap(tester, '이체 검증 · 받은계좌 (KRW)');
        await tap(tester, '선택 완료');
        await tap(tester, '결과 보기');
        expect(find.byType(TransactionHistoryRow), findsOneWidget);
        expect(
          tester
              .widget<TransactionHistoryRow>(find.byType(TransactionHistoryRow))
              .description,
          contains('보낸계좌'),
        );
        await tester.tap(find.byType(TransactionHistoryRow));
        await tester.pump();
        await waitFor(tester, '이체 수정');
        await tester.pumpAndSettle();
        await tap(tester, '삭제');
        await waitFor(tester, '잔액  ₩750 → ₩1,000');
        expect(find.text('잔액  ₩350 → ₩100'), findsOneWidget);
        await tap(tester, '취소');
        await tester.pumpAndSettle();
        expect(find.text('이체 수정'), findsOneWidget);
        expect((await db.fetchHoldingById(from))!.quantity, 750);
        expect((await db.fetchHoldingById(to))!.quantity, 350);
        await tester.pumpWidget(const SizedBox());
        final transfer = (await db.fetchHoldingById(to))!.transactions
            .firstWhere((item) => item.ledgerAction == 'transfer_in');
        final delete = await db.previewTransaction(transfer);
        expect(
          delete.changes.map((c) => (c.before, c.after)),
          unorderedEquals([(750.0, 1000.0), (350.0, 100.0)]),
        );
        final dirty = await db.buildDirtySyncPayload();
        await db.customStatement(
          '''CREATE TEMP TRIGGER fail_delete BEFORE UPDATE OF balance ON cash_accounts
        WHEN NEW.id=${to.abs()} BEGIN SELECT RAISE(ABORT, 'test rollback'); END''',
        );
        try {
          await expectLater(
            delete.apply(),
            throwsA(predicate((e) => e.toString().contains('test rollback'))),
          );
        } finally {
          await db.customStatement('DROP TRIGGER fail_delete');
        }
        expect(await db.buildDirtySyncPayload(), dirty);
        expect((await db.fetchHoldingById(from))!.quantity, 750);
        expect((await db.fetchHoldingById(to))!.quantity, 350);
        await db.createTransaction(
          assetId: group,
          holdingId: from,
          date: today,
          type: '입금',
          name: '추가 입금',
          amount: '1',
          quantity: '',
        );
        await expectLater(delete.apply(), throwsStateError);
        expect((await db.fetchHoldingById(from))!.quantity, 751);
        expect((await db.fetchHoldingById(to))!.quantity, 350);
      });
    },
  );
}
