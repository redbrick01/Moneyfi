import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneyfy/components/chips/delta_chip.dart';
import 'package:moneyfy/components/icons/app_icon_button.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/design_system/app_theme.dart';
import 'package:moneyfy/features/account/screens/statistics_page.dart';
import 'package:moneyfy/features/analysis/screens/annual_asset_analysis_page.dart';
import 'package:moneyfy/features/analysis/screens/dividend_interest_analysis_page.dart';
import 'package:moneyfy/features/portfolio/screens/asset_detail_page.dart';
import 'package:moneyfy/features/portfolio/screens/cash_account_detail_page.dart';
import 'package:moneyfy/features/portfolio/screens/holding_detail_page.dart';
import 'package:moneyfy/features/portfolio/services/position_comparison.dart';
import 'package:moneyfy/features/portfolio/widgets/portfolio_comparison_panel.dart';
import 'package:moneyfy/features/portfolio/widgets/position_comparison_panel.dart';
import 'package:moneyfy/utils/monthly_pivot.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final db = AppDatabase.instance;
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final directory = Directory.systemTemp.createTempSync('moneyfy_period_');
  setUpAll(() {
    messenger.setMockMethodCallHandler(channel, (_) async => directory.path);
  });
  tearDownAll(() async {
    await db.close();
    messenger.setMockMethodCallHandler(channel, null);
    directory.deleteSync(recursive: true);
  });

  Future<int> createGroup(String name, {String type = '주식'}) => db.createAsset(
    assetType: type,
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

  String key(DateTime d) => d.toIso8601String().substring(0, 10);
  final today = DateTime.now();
  final start = key(
    MonthlyPivot.current.periodStart(today, includeToday: false),
  );
  final yesterday = key(DateTime(today.year, today.month, today.day - 1));

  testWidgets('cash comparisons stay visible without a toggle', (
    tester,
  ) async {
    const value = (amount: 100.0, percent: 1.0, currency: 'KRW');
    Future<void> show(String? daily) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: PortfolioComparisonPanel(
              label: '현금 계좌 상세',
              infoTitle: '잔액 증감 기준',
              info: const [],
              updatedAt: null,
              valuation: null,
              monthlyDate: '2020-01-01',
              monthly: value,
              dailyDate: daily,
              daily: value,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final toggle = find.byType(AppExpandIconButton);
    await show(yesterday);
    expect(toggle, findsNothing);
    expect(find.text('지난달 대비'), findsOneWidget);
    expect(find.text('어제 대비'), findsOneWidget);
    await tester.tap(find.text('지난달 대비'));
    await tester.pumpAndSettle();
    await tester.fling(find.text('어제 대비'), const Offset(0, -60), 500);
    await tester.pumpAndSettle();
    expect(find.text('어제 대비'), findsOneWidget);
    await show(null);
    expect(toggle, findsNothing);
    await show('2020-01-01');
    expect(toggle, findsNothing);
  });

  testWidgets(
    'shows the actual date and a monthly return pill',
    (tester) async {
      final older = key(DateTime(today.year, today.month, today.day - 2));
      final short = older.startsWith('${today.year}-')
          ? older.substring(5)
          : older;
      const value = (amount: 100.0, percent: 1.0, currency: 'KRW');
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: PortfolioComparisonPanel(
              label: '상세',
              infoTitle: '비교 기준',
              info: const [],
              updatedAt: null,
              valuation: value,
              monthlyDate: key(DateTime(today.year, today.month - 1, 1)),
              monthly: value,
              dailyDate: older,
              daily: value,
            ),
          ),
        ),
      );
      await tester.tap(find.text('평가 손익'));
      await tester.pumpAndSettle();
      expect(find.text('지난달 대비'), findsOneWidget);
      expect(
        find.descendant(
          of: find.widgetWithText(Wrap, '지난달 대비').first,
          matching: find.byType(DeltaChip),
        ),
        findsOneWidget,
      );
      expect(find.text('어제 대비'), findsNothing);
      expect(find.text("${short.replaceAll('-', '.')} 대비"), findsOneWidget);
      expect(find.byType(AppInfoButton), findsNothing);
      expect(find.text('-'), findsNothing);
      await tester.longPress(find.text('지난달 대비'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining("일간 기준일 ${older.replaceAll('-', '.')}"),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'two interest payments in twelve months average over the whole interval',
    (tester) async {
      await tester.runAsync(() async {
        final id = await createGroup('이자 기록');
        final cash = await db.createCashAccount(
          assetId: id,
          currencyCode: 'KRW',
          name: '저축',
          note: '',
          balance: 0,
        );
        for (final date in ['2024.01.01', '2024.12.01']) {
          await db.createTransaction(
            assetId: id,
            holdingId: cash,
            date: date,
            type: '이자',
            name: '이자',
            amount: '60000',
            quantity: '',
          );
        }
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: const DividendInterestAnalysisPage(),
          ),
        );
        await waitFor(tester, '월평균');
        expect(find.text('₩10,000'), findsOneWidget);
        expect(find.text('₩120,000'), findsWidgets);
        expect(find.text('2024년 1월'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      });
    },
  );

  testWidgets('partial year identifies observed dates and missing months', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 1700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.runAsync(() async {
      final id = await createGroup('연도');
      final dates = ['2024-05-01', '2024-08-01'];
      for (final day in dates) {
        final amount = day == dates.first ? 100 : 120;
        final item = {
          'asset_id': id,
          'asset_title': '연도',
          'total_valuation_amount': amount,
        };
        await db.importRemotePortfolioSnapshots([
          {
            'snapshot_date': day,
            ...item,
            'items': [item],
          },
        ]);
      }
      final snapshots = await db.fetchAllPortfolioSnapshots(
        from: dates.first,
        to: dates.last,
      );
      final items = await db.fetchPortfolioSnapshotItemsByDates(dates);
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: AnnualAssetAnalysisPage(snapshots: snapshots, items: items),
        ),
      );
      await tester.pump();
      expect(find.text('연초 총자산'), findsNothing);
      expect(find.textContaining('2024-05-01'), findsWidgets);
      expect(find.textContaining('2024-08-01'), findsWidgets);
      expect(find.textContaining('관측 2개월'), findsWidgets);
      expect(find.text('₩110'), findsWidgets);
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets('cash account uses its own balance and separates interest', (
    tester,
  ) async {
    late final int id;
    late final int cash;
    await tester.runAsync(() async {
      id = await createGroup('예수금', type: '현금');
      cash = await db.createCashAccount(
        assetId: id,
        currencyCode: 'KRW',
        name: '원화',
        note: '',
        balance: 100000,
      );
      for (final (type, amount) in [('입금', '30000'), ('이자', '850')]) {
        await db.createTransaction(
          assetId: id,
          holdingId: cash,
          date: key(today),
          type: type,
          name: type,
          amount: amount,
          quantity: '',
        );
      }
      final item = {
        'asset_id': id,
        'asset_title': '예수금',
        'total_valuation_amount': 100000,
      };
      await db.importRemotePortfolioSnapshots([
        for (final date in {start, yesterday})
          {
            'snapshot_date': date,
            ...item,
            'items': [item],
            'cash_accounts': [
              {
                'asset_id': id,
                'asset_title': '예수금',
                'cash_account_id': -cash,
                'cash_account_name': '원화',
                'currency_code': 'KRW',
                'balance': 100000,
              },
            ],
          },
      ]);
      void checkCashRows() {
        final count = start == yesterday ? 1 : 2;
        expect(find.byType(AppExpandIconButton), findsNothing);
        expect(find.byType(AppInfoButton), findsNothing);
        expect(find.text('평가 손익'), findsNothing);
        expect(find.text('어제 대비'), findsOneWidget);
        if (start != yesterday) {
          expect(find.text('지난달 대비'), findsOneWidget);
        }
        expect(find.widgetWithText(DeltaChip, '+0.85%'), findsNWidgets(count));
        expect(find.text('+30.85%'), findsNothing);
      }

      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.light, home: AssetDetailPage(assetId: id)),
      );
      await waitFor(tester, '+₩30,850');
      checkCashRows();
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: CashAccountDetailPage(holdingId: cash),
        ),
      );
      await waitFor(tester, '원화');
      await waitFor(tester, '+₩30,850');
      checkCashRows();
      final comparison = await loadPositionComparison(
        db,
        (await db.fetchHoldingById(cash))!,
      );
      expect(comparison.month?.percent, closeTo(0.85, 1e-8));
      await tester.pumpAndSettle();
    });
    await tester.longPress(find.text('+₩30,850').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('이자 ₩850'), findsOneWidget);
    expect(find.textContaining(start.replaceAll('-', '.')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await db.createTransaction(
        assetId: id,
        holdingId: cash,
        date: key(today),
        type: '출금',
        name: '출금',
        amount: '50000',
        quantity: '',
      );
      final afterWithdrawal = await loadPositionComparison(
        db,
        (await db.fetchHoldingById(cash))!,
      );
      expect(afterWithdrawal.month?.amount, -19150);
      expect(afterWithdrawal.month?.percent, closeTo(0.85, 1e-8));
    });
  });

  testWidgets(
    'a flat price after buying five more shares has zero trading gain',
    (tester) async {
      await tester.runAsync(() async {
        final id = await createGroup('증권');
        final h = await db.createHolding(
          assetId: id,
          currencyCode: 'KRW',
          exchangeCode: '',
          name: '고정가',
          symbol: '',
          quantity: 10,
          averagePrice: 8000,
          currentPrice: 10000,
          note: '',
        );
        await db.createCashAccount(
          assetId: id,
          currencyCode: 'KRW',
          name: '결제',
          note: '',
          balance: 1000000,
        );
        await db.createTransaction(
          assetId: id,
          holdingId: h,
          date: key(today),
          type: '매수',
          name: '매수',
          amount: '10000',
          quantity: '5',
        );
        final item = {
          'asset_id': id,
          'asset_title': '증권',
          'total_valuation_amount': 100000,
        };
        await db.importRemotePortfolioSnapshots([
          {
            'snapshot_date': yesterday,
            ...item,
            'items': [item],
            'holding_items': [
              {
                ...item,
                'holding_id': h,
                'holding_name': '고정가',
                'currency_code': 'KRW',
                'quantity': 10,
              },
            ],
          },
        ]);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: HoldingDetailPage(holdingId: h),
          ),
        );
        await waitFor(tester, '평가 손익');
        await tester.tap(find.text('평가 손익'));
        await tester.pump(const Duration(milliseconds: 400));
        await waitFor(tester, '어제 대비');
        final result = await loadPositionComparison(
          db,
          (await db.fetchHoldingById(h))!,
        );
        expect(result.day?.amount, 0, reason: result.day?.reason);
        expect(result.day?.percent, 0);
        await waitFor(tester, '₩0');
        expect(
          find.descendant(
            of: find.widgetWithText(Wrap, '어제 대비').first,
            matching: find.byType(DeltaChip),
          ),
          findsOneWidget,
        );
        expect(find.text('+₩50,000'), findsNothing);
      });
      await tester.longPress(find.text('어제 대비'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining("일간 기준일 ${yesterday.replaceAll('-', '.')}"),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );

  Future<(int, int)> openingPosition({
    required String date,
    String currency = 'KRW',
    double fx = 1,
  }) async {
    final id = await createGroup('비교 $date');
    final h = await db.createHolding(
      assetId: id,
      currencyCode: currency,
      exchangeCode: currency == 'USD' ? 'NAS' : '',
      name: '동일',
      symbol: 'TEST',
      quantity: 10,
      averagePrice: 80 * fx,
      currentPrice: 100,
      note: '',
    );
    await db.createCashAccount(
      assetId: id,
      currencyCode: currency,
      name: '결제',
      note: '',
      balance: 100000,
    );
    final item = {
      'asset_id': id,
      'asset_title': '비교 $date',
      'total_valuation_amount': 1000 * fx,
    };
    await db.importRemotePortfolioSnapshots([
      {
        'snapshot_date': date,
        'exchange_rate': fx,
        ...item,
        'items': [item],
        'holding_items': [
          {
            ...item,
            'holding_id': h,
            'holding_name': '동일',
            'currency_code': currency,
            'quantity': 10,
          },
        ],
      },
    ]);
    return (id, h);
  }

  test('monthly return includes new purchases in invested capital', () async {
    final (id, h) = await openingPosition(date: '2023-02-01');
    await db.createTransaction(
      assetId: id,
      holdingId: h,
      date: '2023-02-10',
      type: '매수',
      name: '매수',
      amount: '80',
      quantity: '5',
    );
    final result = await loadPositionComparison(
      db,
      (await db.fetchHoldingById(h))!,
      now: DateTime(2023, 2, 20),
      pivot: const MonthlyPivot(1),
    );
    expect(result.month?.amount, 100);
    expect(result.month?.percent, closeTo(100 / 1400 * 100, 1e-8));
  });

  test(
    'sale proceeds offset removed units and retain only the difference in price',
    () async {
      final (id, h) = await openingPosition(date: '2023-03-01');
      Future<PeriodResult?> read() async => (await loadPositionComparison(
        db,
        (await db.fetchHoldingById(h))!,
        now: DateTime(2023, 3, 2),
      )).day;
      await db.createTransaction(
        assetId: id,
        holdingId: h,
        date: '2023-03-02',
        type: '매도',
        name: '매도',
        amount: '100',
        quantity: '3',
      );
      expect((await read())?.amount, 0);
      await db.createTransaction(
        assetId: id,
        holdingId: h,
        date: '2023-03-02',
        type: '매도',
        name: '매도',
        amount: '115',
        quantity: '2',
      );
      expect((await read())?.amount, 30);
      expect((await read())?.percent, 3);
      final other = await createGroup('같은 종목 다른 계좌');
      final otherId = await db.createHolding(
        assetId: other,
        currencyCode: 'KRW',
        exchangeCode: '',
        name: '동일',
        symbol: 'TEST',
        quantity: 10,
        averagePrice: 80,
        currentPrice: 100,
        note: '',
      );
      expect(
        (await loadPositionComparison(
          db,
          (await db.fetchHoldingById(otherId))!,
          now: DateTime(2023, 3, 2),
        )).day,
        isNull,
      );
    },
  );

  test(
    'weekend uses the actual close and separates USD price from FX',
    () async {
      await db.saveExchangeRate(currencyPair: 'USD/KRW', rate: 1500);
      final (id, h) = await openingPosition(
        date: '2023-06-02',
        currency: 'USD',
        fx: 1400,
      );
      await db.createTransaction(
        assetId: id,
        holdingId: h,
        date: '2023-06-05',
        type: '매수',
        name: '매수',
        amount: '90',
        quantity: '2',
        tradeFxRate: 1500,
      );
      final item = (await db.fetchHoldingById(h))!;
      final result = await loadPositionComparison(
        db,
        item,
        now: DateTime(2023, 6, 5),
      );
      expect(result.day?.date, '2023-06-02');
      expect(result.day?.currency, 'USD');
      expect(result.day?.amount, 20);
      expect(result.day?.percent, closeTo(20 / 1180 * 100, 1e-8));
      expect(result.month, isNull);
      final noData = await loadPositionComparison(
        db,
        item,
        now: DateTime(2023, 6, 12),
      );
      expect(noData.day, isNull);
    },
  );

  test(
    'partial transfer without price movement does not create trading losses',
    () async {
      final (id, h) = await openingPosition(date: yesterday);
      final other = await createGroup('이동 대상');
      await db.moveHolding(
        holdingId: h,
        sourceAssetId: id,
        destinationAssetId: other,
        quantity: 4,
      );
      final result = await loadPositionComparison(
        db,
        (await db.fetchHoldingById(h))!,
      );
      expect(result.day?.amount, 0, reason: result.day?.reason);
      expect(result.day?.continuingUnits, 6);
      expect(result.day?.percent, 0);
    },
  );

  test('cash group weights FX and interest by total opening KRW', () async {
    final id = await createGroup('외화 예금', type: '현금');
    await db.saveExchangeRate(currencyPair: 'USD/KRW', rate: 1500);
    final accounts = <Map<String, Object>>[];
    for (final (currency, balance) in [('KRW', 60000.0), ('USD', 100.0)]) {
      final account = await db.createCashAccount(
        assetId: id,
        currencyCode: currency,
        name: currency,
        note: '',
        balance: balance,
      );
      accounts.add({
        'asset_id': id,
        'asset_title': '외화 예금',
        'cash_account_id': -account,
        'cash_account_name': currency,
        'currency_code': currency,
        'balance': balance,
      });
      if (currency == 'KRW') {
        for (final (type, amount) in [('출금', '30000'), ('이자', '1000')]) {
          await db.createTransaction(
            assetId: id,
            holdingId: account,
            date: '2023-01-02',
            type: type,
            name: type,
            amount: amount,
            quantity: '',
          );
        }
      }
    }
    const date = '2023-01-01';
    await db.importRemotePortfolioSnapshots([
      {
        'snapshot_date': date,
        'exchange_rate': 1400,
        'total_valuation_amount': 200000,
        'items': [
          {
            'asset_id': id,
            'asset_title': '외화 예금',
            'total_valuation_amount': 200000,
          },
        ],
        'cash_accounts': accounts,
      },
    ]);
    final group = (await db.fetchAssetById(id))!;
    final result = cashComparison(
      accounts: group.visibleHoldings,
      snapshot: (await db.fetchPortfolioSnapshotByDate(date))!,
      rows: await db.fetchPortfolioSnapshotCashAccountsByDates([date]),
      now: DateTime(2023, 1, 2),
    );
    expect(result?.amount, -19000);
    expect(result?.percent, closeTo(5.5, 1e-8));
  });

  test('cash identity, captured FX and zero balances are respected', () async {
    final id = await createGroup('달러');
    final c = await db.createCashAccount(
      assetId: id,
      currencyCode: 'USD',
      name: '보통예금',
      note: '',
      balance: 100,
    );
    await db.saveExchangeRate(currencyPair: 'USD/KRW', rate: 1500);
    final account = (await db.fetchHoldingById(c))!;
    final item = {
      'asset_id': id,
      'asset_title': '달러',
      'total_valuation_amount': 140000,
    };
    for (final (date, amount, rate, client) in [
      ('2023-04-01', 100, 1400, account.clientId),
      ('2023-04-02', 0, 1, account.clientId),
      ('2023-04-03', 100, 1, account.clientId),
      ('2023-04-04', 100, 1400, 'different'),
    ]) {
      await db.importRemotePortfolioSnapshots([
        {
          'snapshot_date': date,
          'exchange_rate': rate,
          ...item,
          'items': [item],
          'cash_accounts': [
            {
              ...item,
              'cash_account_id': -c,
              'cash_account_client_id': client,
              'cash_account_name': '같은 이름',
              'currency_code': 'USD',
              'balance': amount,
            },
          ],
        },
      ]);
    }
    Future<PeriodResult?> day(int d) async => (await loadPositionComparison(
      db,
      account,
      now: DateTime(2023, 4, d),
    )).day;
    expect((await day(2))?.amount, 10000);
    expect((await day(2))?.percent, closeTo(100 / 14, 1e-8));
    expect((await day(3))?.amount, 150000);
    expect((await day(3))?.percent, isNull);
    expect((await day(4))?.amount, isNull);
    expect(await day(5), isNull);
  });

  testWidgets('statistics opens the whole year even after 240 daily captures', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(430, 1700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.runAsync(() async {
      final id = await createGroup('이전 연도');
      final item = {
        'asset_id': id,
        'asset_title': '이전 연도',
        'total_valuation_amount': 1234,
      };
      await db.importRemotePortfolioSnapshots([
        for (var n = 0; n < 510; n++)
          {
            'snapshot_date': key(DateTime(2019, 1, 1 + n)),
            ...item,
            'items': [item],
          },
      ]);
      await tester.pumpWidget(
        MaterialApp(theme: AppTheme.light, home: const StatisticsPage()),
      );
      await waitFor(tester, '연도별 자산 분석');
      await tester.ensureVisible(find.text('연도별 자산 분석'));
      await tester.tap(find.text('연도별 자산 분석'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final page = tester.widget<AnnualAssetAnalysisPage>(
        find.byType(AnnualAssetAnalysisPage),
      );
      expect(page.snapshots.first.snapshotDate, '2019-01-01');
      expect(page.items.where((row) => row.assetId == id), hasLength(510));
      await tester.pumpWidget(const SizedBox());
    });
  });

  testWidgets(
    'annual summary skips missing months, handles zero opening and unequal asset coverage',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(430, 1700));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.runAsync(() async {
        final id = await createGroup('통장');
        final b = await createGroup('뒤늦은 계좌');
        const dates = ['2022-02-12', '2022-04-01', '2022-04-29'];
        for (final (i, date) in dates.indexed) {
          final item = {
            'asset_id': id,
            'asset_title': '통장',
            'total_valuation_amount': i * 2000,
          };
          await db.importRemotePortfolioSnapshots([
            {
              'snapshot_date': date,
              ...item,
              'items': [
                item,
                if (i > 0)
                  {
                    'asset_id': b,
                    'asset_title': '뒤늦은 계좌',
                    'total_valuation_amount': 1500,
                  },
              ],
            },
          ]);
        }
        final snapshots = await db.fetchAllPortfolioSnapshots(
          from: dates.first,
          to: dates.last,
        );
        final items = await db.fetchPortfolioSnapshotItemsByDates(dates);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: AnnualAssetAnalysisPage(snapshots: snapshots, items: items),
          ),
        );
        await tester.pump();
        expect(find.textContaining('최종 기록  2022-04-29'), findsOneWidget);
        expect(find.text('+₩5,500'), findsOneWidget);
        expect(find.text('₩1,000'), findsOneWidget);
        expect(find.textContaining('뒤늦은 계좌 · 1개월'), findsOneWidget);
        expect(find.text('₩1,500'), findsWidgets);
        expect(find.textContaining('관측 2개월'), findsWidgets);
        expect(find.text('-'), findsWidgets);
        await tester.pumpWidget(const SizedBox());
      });
    },
  );

  testWidgets('recent income uses twelve calendar months with explicit gaps', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 3000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.runAsync(() async {
      final id = await createGroup('수입');
      final cash = await db.createCashAccount(
        assetId: id,
        currencyCode: 'KRW',
        name: '예금',
        note: '',
        balance: 0,
      );
      for (final offset in [12, 11, 0]) {
        await db.createTransaction(
          assetId: id,
          holdingId: cash,
          date: key(DateTime(today.year, today.month - offset, 1)),
          type: '이자',
          name: '이자',
          amount: '1000',
          quantity: '',
        );
      }
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: const DividendInterestAnalysisPage(),
        ),
      );
      await waitFor(tester, '월별 배당/이자');
      expect(find.textContaining('첫 수령월부터'), findsNothing);
      await tester.tap(find.byTooltip('배당·이자 집계 기준'));
      await tester.pumpAndSettle();
      expect(find.textContaining('첫 수령월부터'), findsOneWidget);
      await tester.tap(find.text('확인'));
      await tester.pumpAndSettle();
      for (var offset = 0; offset <= 12; offset++) {
        final date = DateTime(today.year, today.month - offset, 1);
        expect(
          find.text('${date.year}년 ${date.month}월'),
          offset == 12 ? findsNothing : findsOneWidget,
        );
      }
      expect(find.text('배당 ₩0 · 이자 ₩0'), findsNWidgets(10));
      await tester.pumpWidget(const SizedBox());
    });
  });

  for (final width in [360.0, 390.0, 430.0]) {
    testWidgets('comparison fits $width pixels at 130 percent text', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(width, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.runAsync(() async {
        final (id, h) = await openingPosition(date: yesterday);
        final position = await db.fetchHoldingById(h);
        expect(position!.assetId, id);
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Scaffold(
              body: MediaQuery(
                data: const MediaQueryData(textScaler: TextScaler.linear(1.3)),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: PositionComparisonPanel(item: position),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('평가 손익'));
        await tester.pump();
        await waitFor(tester, '₩0');
        expect(find.text('어제 대비'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      });
    });
  }
}
