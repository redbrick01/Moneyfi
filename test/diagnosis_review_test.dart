import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/design_system/app_theme.dart';
import 'package:moneyfy/features/analysis/screens/portfolio_analysis_mvp_page.dart';
import 'package:moneyfy/features/analysis/screens/investment_performance_page.dart';
import 'package:moneyfy/features/portfolio/screens/portfolio_dashboard_page.dart';
import 'package:moneyfy/features/portfolio/services/diagnosis_input.dart';
import 'package:moneyfy/features/portfolio/services/portfolio_allocation.dart';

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
    'cash and splitting a security between groups do not trigger a risk grade',
    (tester) async {
      await tester.runAsync(() async {
        final cash = await createGroup('예비비');
        await db.createCashAccount(
          assetId: cash,
          currencyCode: 'KRW',
          name: '예비비',
          note: '',
          balance: 10000,
        );
        Future<void> check(String expected) async {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.light,
              home: const PortfolioAnalysisMvpPage(),
            ),
          );
          await waitFor(tester, '진단 요약');
          expect(find.text('위험'), findsNothing);
          expect(find.textContaining(expected), findsWidgets);
          if (expected.contains('예비비')) {
            expect(find.text('종목 집중도'), findsNothing);
            expect(find.byTooltip('비중 점검 기준'), findsNothing);
          }
          if (expected.contains('50.0%')) {
            final allocation = PortfolioAllocation(
              await db.fetchAssets(),
              const {},
            );
            final input = buildDiagnosisInput(allocation)!;
            expect(input['holding_count'], 1);
            expect((input['top_holdings'] as List).single['weight'], 50.0);
            expect(input['cash_weight'], 50.0);
            expect(find.text('상위 1종목 합산 50.0%'), findsOneWidget);
            expect(find.textContaining('HHI는 종목별'), findsNothing);
            final info = find.byTooltip('집중도 계산 기준');
            await tester.ensureVisible(info);
            await tester.pumpAndSettle();
            await tester.tap(info);
            await tester.pumpAndSettle();
            expect(find.textContaining('HHI는 종목별'), findsOneWidget);
            await tester.tap(find.text('확인'));
            await tester.pumpAndSettle();
            const position = '테스트주';
            await tester.ensureVisible(find.text(position));
            await tester.pumpAndSettle();
            await tester.tap(find.text(position));
            await tester.pumpAndSettle();
            expect(find.text('일반 · ₩5,000'), findsOneWidget);
            expect(find.text('연금 · ₩5,000'), findsOneWidget);
            final details = find.text('그룹별 비중과 종목 집중도');
            await tester.ensureVisible(details);
            await tester.pumpAndSettle();
            await tester.tap(details);
            await tester.pumpAndSettle();
            expect(find.textContaining('HHI 10000'), findsNWidgets(2));
          }
          await tester.pumpWidget(const SizedBox());
        }

        await check('최대 그룹 · 예비비 100.0%');
        for (final group in ['일반', '연금']) {
          await db.createHolding(
            assetId: await createGroup(group),
            currencyCode: 'KRW',
            exchangeCode: 'KRX',
            name: '테스트주',
            symbol: '012345',
            quantity: 1,
            averagePrice: 4000,
            currentPrice: 5000,
            note: '',
          );
          await check(group == '일반' ? '테스트주 33.3%' : '테스트주 50.0%');
        }
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: const PortfolioDashboardPage(showInvestmentReview: false),
          ),
        );
        await waitFor(tester, '연금');
        expect(find.textContaining('시세 확인 필요'), findsNothing);
        expect(find.textContaining('가격 누락'), findsNothing);
        await tester.pumpWidget(const SizedBox());
      });
    },
  );

  test('reconciliation needs both boundaries and reports distinct gaps', () {
    final coverage = investmentSnapshotCoverage(
      ['2026-02-02', '2026-02-05'],
      baseline: '2026-01-31',
      end: '2026-02-06',
    );
    expect(coverage.aligned, isFalse);
    expect(coverage.gaps, [
      '2026-01-31 ~ 2026-02-01',
      '2026-02-03 ~ 2026-02-04',
      '2026-02-06',
    ]);
    final aligned = investmentSnapshotCoverage(
      ['2026-01-31', '2026-02-02'],
      baseline: '2026-01-31',
      end: '2026-02-02',
    );
    expect(aligned.aligned, isTrue);
    expect(aligned.gaps, ['2026-02-01']);
  });

  testWidgets(
    'performance explains incomplete coverage and opens the selected holding history',
    (tester) async {
      await tester.runAsync(() async {
        final id = await createGroup('기여도 계좌');
        final cash = await db.createCashAccount(
          assetId: id,
          currencyCode: 'KRW',
          name: '매수금',
          note: '',
          balance: 0,
        );
        await db.createTransaction(
          assetId: id,
          holdingId: cash,
          date: DateTime.now().toIso8601String().substring(0, 10),
          type: '입금',
          name: '입금',
          amount: '400',
          quantity: '',
        );
        final h = await db.createHolding(
          assetId: id,
          currencyCode: 'KRW',
          exchangeCode: '',
          name: '기간매수',
          symbol: 'NEW',
          quantity: 0,
          averagePrice: 0,
          currentPrice: 120,
          note: '',
        );
        await db.createTransaction(
          assetId: id,
          holdingId: h,
          date: DateTime.now().toIso8601String().substring(0, 10),
          type: '매수',
          name: '기간매수',
          amount: '100',
          quantity: '1',
        );
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: const InvestmentPerformancePage(),
          ),
        );
        await waitFor(tester, '원거래 보기');
        expect(find.textContaining('외부 순입출금 +₩400'), findsOneWidget);
        final gaps = find.textContaining('스냅샷 누락');
        expect(gaps, findsOneWidget);
        expect(find.textContaining('총자산 증감 대조 보류'), findsNothing);
        await tester.ensureVisible(gaps);
        await tester.tap(gaps);
        await tester.pumpAndSettle();
        expect(find.textContaining('총자산 증감 대조 보류'), findsOneWidget);
        final button = find.text('원거래 보기').first;
        await tester.ensureVisible(button);
        await tester.pumpAndSettle();
        await tester.tap(button);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await waitFor(tester, '전체 거래 보기');
        expect(find.text('기여도 계좌'), findsOneWidget);
        expect(find.text('거래 내역'), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      });
    },
  );

  for (final width in [360.0, 390.0, 430.0]) {
    testWidgets('diagnosis and performance fit $width at 130% text size', (
      tester,
    ) async {
      await tester.binding.setSurfaceSize(Size(width, 840));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.runAsync(() async {
        final asset = await createGroup('긴 이름을 가진 테스트용 투자 계좌');
        await db.createCashAccount(
          assetId: asset,
          currencyCode: 'KRW',
          name: '잔고',
          note: '',
          balance: 10000,
        );
        for (final (page, label) in [
          (const PortfolioAnalysisMvpPage(), '진단 요약'),
          (const InvestmentPerformancePage(), '성과 요약'),
          (
            const PortfolioDashboardPage(showInvestmentReview: false),
            '포트폴리오 진단',
          ),
        ]) {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.light,
              home: MediaQuery(
                data: MediaQueryData(
                  size: Size(width, 840),
                  textScaler: const TextScaler.linear(1.3),
                ),
                child: page,
              ),
            ),
          );
          await waitFor(tester, label);
          for (var i = 0; i < 5; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 30));
            await tester.pump(const Duration(milliseconds: 100));
          }
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
        }
      });
    });
  }
}
