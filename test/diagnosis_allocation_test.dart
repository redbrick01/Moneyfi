import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneyfy/components/rows/allocation_legend_row.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/design_system/app_theme.dart';
import 'package:moneyfy/features/analysis/screens/portfolio_analysis_mvp_page.dart';
import 'package:moneyfy/features/portfolio/screens/portfolio_page.dart';
import 'package:moneyfy/features/analysis/services/portfolio_diagnosis.dart';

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

  testWidgets('both screens use complete targets and block incomplete valuations', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(360, 840));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.runAsync(() async {
      Future<void> open(Widget page, String label) async {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(360, 840),
                textScaler: TextScaler.linear(1.3),
              ),
              child: page,
            ),
          ),
        );
        await waitFor(tester, label);
        expect(tester.takeException(), isNull);
      }

      const diagnosis = PortfolioAnalysisMvpPage();
      const portfolio = PortfolioPage();
      await open(diagnosis, '분석할 자산이 없어요');
      final a = await createGroup('일반');
      final b = await createGroup('연금');
      await db.createCashAccount(
        assetId: a,
        currencyCode: 'KRW',
        name: '예수금',
        note: '',
        balance: 1000000,
      );
      await open(portfolio, '목표 비중 설정');
      expect(find.text('그룹별 목표 비중을 설정해 주세요.'), findsNothing);
      expect(find.byTooltip('조정 금액 기준'), findsNothing);
      await db.saveAssetAllocationTargets({a: 80, b: 20});
      for (final page in [portfolio, diagnosis]) {
        await open(page, '목표 비중 설정');
        if (page == portfolio) {
          final targets = tester
              .widgetList<AllocationTrack>(find.byType(AllocationTrack))
              .map((track) => track.target)
              .whereType<double>();
          expect(targets, unorderedEquals([80, 20]));
          await tester.tap(find.text('목표 비교'));
          await tester.pumpAndSettle();
          expect(find.text('리밸런싱').hitTestable(), findsOneWidget);
          expect(find.text('현재 비중'), findsOneWidget);
          expect(find.text('목표 비중'), findsOneWidget);
          const help = '총자산을 유지할 때의 조정 금액을 표시해요.';
          expect(find.text(help), findsNothing);
          await tester.tap(find.byTooltip('조정 금액 기준'));
          await tester.pumpAndSettle();
          expect(find.text(help), findsOneWidget);
          await tester.tap(find.text('확인'));
          await tester.pumpAndSettle();
        }
        expect(find.text('₩200,000 줄이기'), findsOneWidget);
        expect(find.text('₩200,000 늘리기'), findsOneWidget);
        expect(find.text('0.0% → 20.0%'), findsOneWidget);
        expect(find.text('전체 손익을 끌어올린 자산입니다.'), findsNothing);
      }
      final edit = find.text('목표 비중 설정');
      await tester.ensureVisible(edit);
      await tester.pumpAndSettle();
      await tester.tap(edit);
      await tester.pumpAndSettle();
      final fields = find.byType(TextField);
      await tester.enterText(fields.first, '100');
      await tester.enterText(fields.last, '0');
      await tester.pump();
      await tester.tap(find.text('저장'));
      await waitFor(tester, '조정 없음');
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(await db.fetchAssetAllocationTargets(), {a: 100.0, b: 0.0});
      await open(portfolio, '목표 비중 설정');
      expect(find.text('조정 없음'), findsNWidgets(2));
      await open(diagnosis, '진단 요약');
      expect(find.textContaining('높아요'), findsNothing);
      expect(find.text('조정 없음'), findsNWidgets(2));
      expect(find.textContaining('확인할 항목'), findsNothing);
      expect(find.text('고급 지표 보기'), findsNothing);

      for (final (id, name) in [(a, '주식A'), (b, '주식B')]) {
        await db.createHolding(
          assetId: id,
          currencyCode: 'KRW',
          exchangeCode: 'KRX',
          name: name,
          symbol: id == a ? '012345' : '012346',
          quantity: 1,
          averagePrice: 500000,
          currentPrice: 500000,
          note: '',
        );
      }
      await db.saveAssetAllocationTargets({a: 71, b: 29});
      await db.savePortfolioDiagnosisCache(
        payloadKey: 'portfolio_diagnosis:local',
        diagnosis: {
          'analysis_source': 'openai_model',
          'summary': '이전 구성 예수금 100%',
        },
        generatedAt: DateTime.now().subtract(const Duration(days: 10)),
      );
      await open(portfolio, 'AI 해설 생성');
      expect(find.textContaining('서버와 OpenAI로 전송'), findsOneWidget);
      expect(find.textContaining('현재 구성에 맞는 AI 해설'), findsNothing);
      expect(find.textContaining('48시간'), findsNothing);
      final help = find.byTooltip('AI 해설 표시 기준');
      await tester.ensureVisible(help);
      await tester.pumpAndSettle();
      await tester.tap(help);
      await tester.pumpAndSettle();
      expect(find.textContaining('48시간'), findsOneWidget);
      await tester.tap(find.text('확인'));
      await tester.pumpAndSettle();
      await open(diagnosis, '진단 요약');
      expect(find.text('AI 해설 보기'), findsNothing);
      expect(find.textContaining('이전 구성'), findsNothing);
      expect(find.textContaining('확인할 항목'), findsNothing);
      await db.createHolding(
        assetId: b,
        currencyCode: 'KRW',
        exchangeCode: 'KRX',
        name: '시세 누락',
        symbol: '012349',
        quantity: 1,
        averagePrice: 300000,
        currentPrice: 0,
        note: '',
      );
      await open(diagnosis, '현재가 미수신 1건');
      expect(find.text('목표 비중 점검'), findsNothing);
      await open(portfolio, '리밸런싱');
      expect(find.textContaining('현재가 미수신'), findsOneWidget);
      expect(find.textContaining('늘리기'), findsNothing);
      expect(find.textContaining('줄이기'), findsNothing);
      expect(find.text('AI 해설 생성'), findsNothing);
      await db.customStatement(
        "UPDATE holdings SET current_price=300000 WHERE symbol='012349'",
      );
      for (final page in [portfolio, diagnosis]) {
        await open(page, '목표 비중 설정');
        expect(find.text('₩133,000 줄이기'), findsOneWidget);
        expect(find.text('₩133,000 늘리기'), findsOneWidget);
      }
      for (final (day, other) in [('2026-01-01', 200000), ('2026-01-02', 0)]) {
        final total = 1000000 + other;
        await db.customStatement(
          'INSERT INTO daily_portfolio_snapshots (snapshot_date,total_purchase_amount,total_valuation_amount,profit_amount,profit_rate,exchange_rate,created_at) VALUES (?,?,?,0,0,1,?)',
          [day, total, total, day],
        );
        for (final (id, value) in [(a, 1000000), (b, other)]) {
          await db.customStatement(
            "INSERT INTO daily_portfolio_snapshot_items(snapshot_id,asset_id,asset_title,total_purchase_amount,total_valuation_amount,profit_amount,profit_rate,holding_count) VALUES ((SELECT id FROM daily_portfolio_snapshots WHERE snapshot_date=?),?, '주식', ?, ?, 0,0,1)",
            [day, id, value, value],
          );
        }
      }
      expect(
        (await loadPortfolioDiagnosis(db)).metrics.drawdown!.percent,
        closeTo(-16.66667, 0.0001),
      );
      await db.updateAssetHidden(b, true);
      final data = await loadPortfolioDiagnosis(db);
      expect(data.metrics.drawdown!.percent, 0);
      expect(data.metrics.latestDrawdownPercent, 0);
      expect(data.previous, isNull);
      await db.customStatement(
        '''
        INSERT INTO daily_portfolio_snapshot_holding_items
        (snapshot_id,asset_id,asset_title,holding_id,holding_name,holding_symbol,currency_code,
          quantity,total_purchase_amount,total_valuation_amount,profit_amount,profit_rate)
        SELECT s.id,?, '일반',h.id,'주식A',h.symbol,'KRW',2,1000000,1000000,0,0
        FROM daily_portfolio_snapshots s CROSS JOIN holdings h
        WHERE snapshot_date='2026-01-02' AND h.symbol='012345'
      ''',
        [a],
      );
      final compared = await loadPortfolioDiagnosis(db);
      expect(compared.previous?.topThree, 100);
      expect(compared.topThree, closeTo(100 / 3, 0.0001));
      for (final page in [portfolio, diagnosis]) {
        await open(page, '목표 비중 설정');
        expect(find.textContaining('목표 합계가 100%'), findsOneWidget);
        expect(find.textContaining('줄이기'), findsNothing);
        expect(find.textContaining('29.0%p 높아요'), findsNothing);
      }
      for (var i = 1; i <= 5; i++) {
        await db.createHolding(
          assetId: a,
          currencyCode: 'KRW',
          exchangeCode: 'KRX',
          name: '추가 종목 $i',
          symbol: '00000$i',
          quantity: 1,
          averagePrice: 100,
          currentPrice: i * 1000.0,
          note: '',
        );
      }
      await open(diagnosis, '전체 6종목 보기');
      expect(find.text('추가 종목 1'), findsNothing);
      final more = find.text('전체 6종목 보기');
      await tester.ensureVisible(more);
      await tester.pumpAndSettle();
      await tester.tap(more);
      await tester.pumpAndSettle();
      expect(find.text('추가 종목 1'), findsOneWidget);
      final link = find.text('투자성과 분석 보기');
      await tester.ensureVisible(link);
      await tester.pumpAndSettle();
      await tester.tap(link);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await waitFor(tester, '성과 요약');
      Navigator.of(tester.element(find.text('성과 요약'))).pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await waitFor(tester, '진단 요약');
      await db.createHolding(
        assetId: a,
        currencyCode: 'USD',
        exchangeCode: 'NASDAQ',
        name: '환율검증',
        symbol: 'TEST',
        quantity: 1,
        averagePrice: 100,
        currentPrice: 2,
        note: '',
      );
      await open(diagnosis, '환율 미확인');
      expect(find.text('목표 비중 점검'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  });
}
