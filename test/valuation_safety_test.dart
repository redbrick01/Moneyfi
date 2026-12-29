import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneyfy/components/chips/delta_chip.dart';
import 'package:moneyfy/components/icons/app_icon.dart';
import 'package:moneyfy/components/panels/app_inner_panel.dart';
import 'package:moneyfy/components/separators/app_divider.dart';
import 'package:moneyfy/design_system/spec.dart';
import 'package:moneyfy/utils/monthly_pivot.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/utils/display_currency.dart';
import 'package:moneyfy/utils/risk_adjusted_performance_calculator.dart';
import 'package:moneyfy/design_system/app_theme.dart';
import 'package:moneyfy/features/analysis/screens/dividend_interest_analysis_page.dart';
import 'package:moneyfy/features/portfolio/screens/portfolio_dashboard_page.dart';
import 'package:moneyfy/features/portfolio/screens/snapshot_detail_page.dart';
import 'package:moneyfy/features/portfolio/screens/cash_account_detail_page.dart';
import 'package:moneyfy/features/portfolio/screens/asset_detail_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final db = AppDatabase.instance;
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final directory = Directory.systemTemp.createTempSync('moneyfy_valuation_');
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
      await tester.pump();
    }
    expect(find.text(text), findsWidgets);
  }

  testWidgets(
    'mixed portfolio never reports USD as won, then recovers after refresh',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 1200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.runAsync(() async {
        final id = await createGroup('해외');
        await db.createHolding(
          assetId: id,
          currencyCode: 'USD',
          exchangeCode: 'NAS',
          name: '가상주식',
          symbol: 'MOCK',
          quantity: 10,
          averagePrice: 14000,
          currentPrice: 10,
          note: '',
        );
        await db.createCashAccount(
          assetId: id,
          currencyCode: 'KRW',
          name: '예수금',
          note: '',
          balance: 10000,
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: const PortfolioDashboardPage(),
          ),
        );
        await waitFor(tester, '해외');
        await waitFor(tester, '환율 미확인 · 달러 자산 1건');
        expect(find.textContaining('환율 미확인'), findsWidgets);
        expect(find.textContaining(r'$100'), findsWidgets);
        expect(find.text('₩10,100'), findsNothing);
        expect(find.text('-₩139,900'), findsNothing);
        await db.saveExchangeRate(currencyPair: 'USD/KRW', rate: 1400);
        // The rate write itself must refresh the home screen.
        await waitFor(tester, '₩150,000');
        expect(find.textContaining('환율 미확인'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      });
    },
  );

  String comparisonLabel(String date) {
    final label = date.startsWith('${DateTime.now().year}-')
        ? date.substring(5)
        : date;
    return "${label.replaceAll('-', '.')} 대비";
  }

  testWidgets('home uses the fallback date and omits a zero-base return', (
    tester,
  ) async {
    final date = DateTime.now()
        .subtract(const Duration(days: 2))
        .toIso8601String()
        .split('T')
        .first;
    await tester.runAsync(() async {
      final id = await createGroup('비교 기준');
      final item = {
        'asset_id': id,
        'asset_title': '비교 기준',
        'total_purchase_amount': 0,
        'total_valuation_amount': 0,
        'holding_count': 1,
      };
      await db.importRemotePortfolioSnapshots([
        {
          'snapshot_date': date,
          ...item,
          'items': [item],
        },
      ]);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: const PortfolioDashboardPage(),
        ),
      );
      await waitFor(tester, '평가 손익');
    });
    final label = comparisonLabel(date);
    expect(find.text(label), findsNothing);
    await tester.tap(
      find.widgetWithIcon(IconButton, AppIcon.resolve(AppIconName.expandMore)),
    );
    await tester.pumpAndSettle();
    expect(find.text('어제 대비'), findsNothing);
    final comparison = find.widgetWithText(Wrap, label).first;
    expect(comparison, findsOneWidget);
    expect(
      find.descendant(of: comparison, matching: find.byType(DeltaChip)),
      findsNothing,
    );
    expect(find.text('자산 증감에는 입출금이 포함돼요.'), findsNothing);
    expect(find.byTooltip('자산 증감 기준'), findsNothing);
    await tester.longPress(find.text('평가 손익'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining("일간 기준일 ${date.replaceAll('-', '.')}"),
      findsOneWidget,
    );
    expect(find.textContaining('자산 증감에는 입출금이 포함돼요.'), findsOneWidget);
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('home keeps daily and monthly changes inside the panel', (
    tester,
  ) async {
    final today = DateTime.now();
    final pivot = MonthlyPivot.current.periodStart(today, includeToday: false);
    final daily = today.subtract(const Duration(days: 1));
    String day(DateTime value) => value.toIso8601String().split('T').first;
    const label = '지난달 대비';
    final showMonthly = day(pivot) != day(daily);
    await tester.runAsync(() async {
      final id = await createGroup('월 기준 자산');
      final item = {
        'asset_id': id,
        'asset_title': '월 기준 자산',
        'total_purchase_amount': 100,
        'total_valuation_amount': 100,
        'holding_count': 1,
      };
      await db.importRemotePortfolioSnapshots([
        for (final date in {day(pivot), day(daily)})
          {
            'snapshot_date': date,
            ...item,
            'items': [item],
          },
      ]);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: const PortfolioDashboardPage(),
        ),
      );
      await waitFor(tester, '평가 손익');
    });
    const dailyLabel = '어제 대비';
    expect(find.text(dailyLabel), findsNothing);
    final semantics = tester.ensureSemantics();
    await tester.pump();
    final panel = find.widgetWithText(AppInnerPanel, '평가 손익');
    final divider = find.descendant(
      of: panel,
      matching: find.byType(AppDivider),
    );
    final downIcon = AppIcon.resolve(AppIconName.expandMore);
    final expand = find.descendant(
      of: panel,
      matching: find.widgetWithIcon(IconButton, downIcon),
    );
    final collapse = find.descendant(
      of: panel,
      matching: find.widgetWithIcon(
        IconButton,
        AppIcon.resolve(AppIconName.expandLess),
      ),
    );
    expect(find.text(label), findsNothing);
    expect(tester.getCenter(expand).dx, closeTo(tester.getCenter(panel).dx, 1));
    expect(
      tester.getSize(expand).height,
      greaterThanOrEqualTo(VisualSpec.icon.minTapTarget),
    );
    expect(
      tester.getBottomLeft(panel).dy - tester.getBottomLeft(expand).dy,
      8,
    );
    final chevron = find.descendant(
      of: expand,
      matching: find.byIcon(downIcon),
    );
    expect(
      tester.getTopLeft(chevron).dy - tester.getBottomLeft(divider).dy,
      inInclusiveRange(0, 8),
    );
    expect(tester.widget<IconButton>(expand).tooltip, isNull);
    expect(find.bySemanticsLabel('총 자산 상세 펼치기'), findsOneWidget);

    await tester.tap(expand);
    await tester.pumpAndSettle();
    for (final date in [if (showMonthly) label, dailyLabel]) {
      expect(
        find.descendant(of: panel, matching: find.text(date)),
        findsOneWidget,
      );
    }
    if (showMonthly) {
      expect(
        tester.getCenter(find.text(label)).dy,
        lessThan(tester.getCenter(find.text(dailyLabel)).dy),
      );
    }
    expect(
      tester.getCenter(collapse).dx,
      closeTo(tester.getCenter(panel).dx, 1),
    );
    expect(tester.widget<IconButton>(collapse).tooltip, isNull);
    expect(find.bySemanticsLabel('총 자산 상세 접기'), findsOneWidget);
    semantics.dispose();

    expect(find.byTooltip('자산 증감 기준'), findsNothing);
    await tester.longPress(find.text('평가 손익'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining("일간 기준일 ${day(daily).replaceAll('-', '.')}"),
      findsOneWidget,
    );
    expect(
      find.textContaining("월간 기준일 ${day(pivot).replaceAll('-', '.')}"),
      showMonthly ? findsOneWidget : findsNothing,
    );
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    await tester.tap(collapse);
    await tester.pumpAndSettle();
    expect(find.text(label), findsNothing);
    expect(find.text(dailyLabel), findsNothing);
    expect(expand, findsOneWidget);

    await tester.fling(panel, const Offset(0, 60), 500);
    await tester.pumpAndSettle();
    expect(collapse, findsOneWidget);

    await tester.fling(panel, const Offset(0, -60), 500);
    await tester.pumpAndSettle();
    expect(expand, findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('USD dividends keep source amounts until a usable rate exists', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final id = await createGroup('배당');
      final h = await db.createHolding(
        assetId: id,
        currencyCode: 'USD',
        exchangeCode: 'NAS',
        name: '배당주',
        symbol: 'DIV',
        quantity: 10,
        averagePrice: 14000,
        currentPrice: 10,
        note: '',
      );
      await db.delete(db.exchangeRates).go();
      for (final date in ['2026.01.08', '2026.12.08']) {
        await db.createTransaction(
          assetId: id,
          holdingId: h,
          date: date,
          type: '배당',
          name: '배당',
          amount: '100',
          quantity: '',
        );
      }
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: const DividendInterestAnalysisPage(),
        ),
      );
      await waitFor(tester, '배당/이자 총합');
      await waitFor(tester, r'$200');
      expect(find.text('₩200'), findsNothing);
      expect(find.textContaining('환율 미확인'), findsWidgets);
      await db.saveExchangeRate(currencyPair: 'USD/KRW', rate: 1400);
      await waitFor(tester, '₩280,000');
      expect(find.text(r'$200'), findsWidgets);
      final cash = await db.createCashAccount(
        assetId: id,
        currencyCode: 'KRW',
        name: '원화통장',
        note: '',
        balance: 0,
      );
      await db.createTransaction(
        assetId: id,
        holdingId: cash,
        date: '2026.12.09',
        type: '이자',
        name: '이자',
        amount: '5000',
        quantity: '',
      );
      await waitFor(tester, '₩285,000');
      await db.delete(db.exchangeRates).go();
      await waitFor(tester, r'$200');
      await waitFor(tester, '₩5,000');
      expect(find.text('₩285,000'), findsNothing);
      await db.updateHoldingHidden(h, true);
      await waitFor(tester, '₩5,000');
      await waitFor(tester, '월평균');
      expect(find.textContaining('배당주'), findsNothing);
      expect(find.textContaining(r'$200'), findsNothing);
      expect(find.textContaining('환율 미확인'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('a zero opening balance has no percentage change', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final id = await createGroup('신규 계좌');
      for (final date in ['2026-08-14', '2026-08-15']) {
        final value = date == '2026-08-14' ? 0 : 50000;
        final item = {
          'asset_id': id,
          'asset_title': '신규 계좌',
          'total_purchase_amount': value,
          'total_valuation_amount': value,
          'holding_count': 1,
        };
        await db.importRemotePortfolioSnapshots([
          {
            'snapshot_date': date,
            ...item,
            'items': [item],
          },
        ]);
      }
      final snapshot = await db.fetchPortfolioSnapshotByDate('2026-08-15');
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: SnapshotDetailPage(snapshot: snapshot!),
        ),
      );
      await waitFor(tester, '평가 손익');
      await tester.tap(find.text('평가 손익'));
      await tester.pumpAndSettle();
      final label = comparisonLabel('2026-08-14');
      await waitFor(tester, label);
      final row = find
          .ancestor(of: find.text(label), matching: find.byType(Wrap))
          .first;
      expect(
        find.descendant(of: row, matching: find.text('+₩50,000')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: row, matching: find.byType(DeltaChip)),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('a deposit changes snapshot balance, not investment profit', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final id = await createGroup('현금성 자산');
      final cash = await db.createCashAccount(
        assetId: id,
        currencyCode: 'KRW',
        name: '입출금',
        note: '',
        balance: 1000000,
      );
      await db.createTransaction(
        assetId: id,
        holdingId: cash,
        date: '2026.12.17',
        type: '입금',
        name: '입금',
        amount: '100000',
        quantity: '',
      );
      for (final date in ['2026-12-01', '2026-12-16', '2026-12-17']) {
        final value = date == '2026-12-17' ? 1100000 : 1000000;
        final item = {
          'asset_id': id,
          'asset_title': '현금성 자산',
          'total_purchase_amount': value,
          'total_valuation_amount': value,
          'holding_count': 1,
        };
        await db.importRemotePortfolioSnapshots([
          {
            'snapshot_date': date,
            ...item,
            'items': [item],
            'cash_accounts': [
              {
                'asset_id': id,
                'asset_title': '현금성 자산',
                'cash_account_id': -cash,
                'cash_account_name': '입출금',
                'currency_code': 'KRW',
                'balance': value,
              },
            ],
          },
        ]);
      }
      final snapshot = await db.fetchPortfolioSnapshotByDate('2026-12-17');
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: SnapshotDetailPage(snapshot: snapshot!),
        ),
      );
      await waitFor(tester, '평가 손익');
      await tester.tap(find.text('평가 손익'));
      await tester.pumpAndSettle();
      await waitFor(tester, '+₩100,000');
      expect(find.text(comparisonLabel('2026-12-16')), findsOneWidget);
      expect(find.text('지난달 대비'), findsOneWidget);
      expect(find.text('+₩100,000'), findsAtLeastNWidgets(2));
      expect(find.textContaining('대비 수익'), findsNothing);
      expect(find.text('₩0'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets(
    'USD cash and asset details show source balance without a KRW profit',
    (tester) async {
      await tester.runAsync(() async {
        await db.delete(db.exchangeRates).go();
        final id = await createGroup('달러 통장');
        final cash = await db.createCashAccount(
          assetId: id,
          currencyCode: 'USD',
          name: '달러 잔고',
          note: '',
          balance: 150,
        );
        for (final page in <Widget>[
          AssetDetailPage(assetId: id),
          CashAccountDetailPage(holdingId: cash),
        ]) {
          await tester.pumpWidget(
            MaterialApp(theme: AppTheme.light, home: page),
          );
          await waitFor(tester, '환율 미확인');
          expect(find.textContaining(r'$150'), findsWidgets);
          expect(find.text('₩150'), findsNothing);
          await tester.pumpWidget(const SizedBox());
        }
      });
    },
  );

  testWidgets(
    'legacy USD capture with identity rate never displays false won totals',
    (tester) async {
      await tester.runAsync(() async {
        final id = await createGroup('달러 현금');
        const date = '2026-09-15';
        final item = {
          'asset_id': id,
          'asset_title': '달러 현금',
          'total_purchase_amount': 280,
          'total_valuation_amount': 280,
          'holding_count': 1,
        };
        await db.importRemotePortfolioSnapshots([
          {
            'snapshot_date': date,
            'exchange_rate': 1,
            ...item,
            'items': [item],
            'cash_accounts': [
              {
                'asset_id': id,
                'asset_title': '달러 현금',
                'cash_account_id': 99,
                'cash_account_name': '외화',
                'currency_code': 'USD',
                'balance': 280,
              },
            ],
          },
        ]);
        final snapshot = await db.fetchPortfolioSnapshotByDate(date);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: SnapshotDetailPage(snapshot: snapshot!),
          ),
        );
        await waitFor(tester, '환율 미확인 · 저장 당시 환율이 없어 원화 평가액과 증감을 표시할 수 없어요.');
        expect(find.text('₩280'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      });
    },
  );

  test(
    'unavailable USD conversion never changes KRW or the historical cost',
    () async {
      final id = await createGroup('환율 검증');
      final h = await db.createHolding(
        assetId: id,
        currencyCode: 'USD',
        exchangeCode: 'NAS',
        name: 'USD',
        symbol: 'USD',
        quantity: 10,
        averagePrice: 14000,
        currentPrice: 10,
        note: '',
      );
      final cash = await db.createCashAccount(
        assetId: id,
        currencyCode: 'USD',
        name: '달러 잔액',
        note: '',
        balance: 12.5,
      );
      await db.createCashAccount(
        assetId: id,
        currencyCode: 'KRW',
        name: '원화 잔액',
        note: '',
        balance: 900,
      );
      await db.createCashAccount(
        assetId: id,
        currencyCode: 'USD',
        name: '빈 달러 계좌',
        note: '',
        balance: 0,
      );
      for (final rate in <double?>[
        null,
        0,
        1,
        -2,
        double.nan,
        double.infinity,
      ]) {
        expect(
          () => amountInKrw(100, 'USD', rate),
          throwsA(isA<MissingExchangeRate>()),
        );
        expect(amountInKrw(100, 'KRW', rate), 100);
        expect(amountInKrw(0, 'USD', rate), 0);
      }
      for (final (rate, days) in [
        (0.0, 0),
        (1.0, 0),
        (1400.0, -1),
        (1400.0, 8),
      ]) {
        await db.delete(db.exchangeRates).go();
        await db.saveExchangeRate(
          currencyPair: 'USD/KRW',
          rate: rate,
          recordedAt: DateTime.now()
              .subtract(Duration(days: days))
              .toIso8601String(),
        );
        expect(await db.fetchLatestExchangeRate(), isNull);
        final asset = (await db.fetchAssetById(id))!;
        expect(asset.needsExchangeRate, isTrue);
        expect(asset.change, '-');
        expect(
          asset.visibleHoldings.where((h) => h.needsExchangeRate),
          hasLength(2),
        );
        expect(
          asset.visibleHoldings.firstWhere((v) => v.id == cash).value,
          r'$12.50',
        );
        expect((await db.fetchHoldingById(h))!.purchaseAmount, 140000);
        expect(
          () => asset.totalProfitAmount,
          throwsA(isA<MissingExchangeRate>()),
        );
      }
      await db.updateHoldingHidden(h, true);
      await db.updateHoldingHidden(cash, true);
      final krw = (await db.fetchAssetById(id))!;
      expect(krw.needsExchangeRate, isFalse);
      expect(krw.totalValuationAmount, 900);
      await db.updateHoldingHidden(h, false);
      await db.updateHoldingHidden(cash, false);
      await db.saveExchangeRate(currencyPair: 'USD/KRW', rate: 1500);
      final restored = (await db.fetchAssetById(id))!;
      expect(restored.totalValuationAmount, 169650);
      expect(restored.totalProfitAmount, 10000);
    },
  );

  test(
    'external deposits and withdrawals, internal transfer and flat buy yield zero return',
    () async {
      final id = await createGroup('수익률 검증');
      final a = await db.createCashAccount(
        assetId: id,
        currencyCode: 'KRW',
        name: '결제',
        note: '',
        balance: 1000000,
      );
      final b = await db.createCashAccount(
        assetId: id,
        currencyCode: 'KRW',
        name: '저축',
        note: '',
        balance: 0,
      );
      final h = await db.createHolding(
        assetId: id,
        currencyCode: 'KRW',
        exchangeCode: '',
        name: '고정',
        symbol: 'FIX',
        quantity: 0,
        averagePrice: 0,
        currentPrice: 10000,
        note: '',
      );
      var last = 1000000.0;
      for (final (day, type, amount, expected) in [
        (1, '입금', '100000', 100000),
        (2, '출금', '50000', -50000),
        (3, '이체', '20000', 0),
        (4, '매수', '10000', 0),
      ]) {
        final date = '2026-10-0$day';
        if (type == '이체') {
          await db.createCashTransfer(
            assetId: id,
            sourceHoldingId: a,
            targetHoldingId: b,
            date: date,
            name: type,
            amount: amount,
          );
        } else {
          await db.createTransaction(
            assetId: id,
            holdingId: type == '매수' ? h : a,
            date: date,
            type: type,
            name: type,
            amount: amount,
            quantity: type == '매수' ? '2' : '',
          );
        }
        final flow =
            (await db.fetchExternalCashFlowKrwByDate(
              from: date,
              to: date,
            ))[date] ??
            0;
        final asset = (await db.fetchAssetById(id))!;
        expect(flow, expected, reason: type);
        expect(asset.totalProfitAmount, 0, reason: type);
        expect(
          calculateCashFlowAdjustedDailyReturn(
            beginningValue: last,
            endingValue: asset.totalValuationAmount,
            externalCashFlow: flow,
          ),
          0,
          reason: type,
        );
        last = asset.totalValuationAmount;
      }
    },
  );
}
