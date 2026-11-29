import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneyfy/components/cards/investment_review_home_card.dart';
import 'package:moneyfy/components/chips/moneyfy_pill.dart';
import 'package:moneyfy/components/forms/form_design.dart';
import 'package:moneyfy/components/rows/transaction_history_row.dart';
import 'package:moneyfy/design_system/app_theme.dart';
import 'package:moneyfy/design_system/context_extensions.dart';
import 'package:moneyfy/design_system/spec.dart';
import 'package:moneyfy/features/portfolio/models/asset_item.dart';
import 'package:moneyfy/features/portfolio/services/market_instrument_search.dart';
import 'package:moneyfy/navigation/moneyfy_router.dart';
import 'package:moneyfy/features/transactions/screens/forms/cash_transaction_form_page.dart';
import 'package:moneyfy/features/transactions/screens/forms/transaction_form_page.dart';
import 'package:moneyfy/features/transactions/screens/transactions_page.dart';
import 'package:moneyfy/features/analysis/screens/investment_performance_page.dart';
import 'package:moneyfy/features/analysis/screens/investment_review_page.dart';
import 'package:moneyfy/features/portfolio/screens/portfolio_dashboard_page.dart';
import 'package:moneyfy/features/analysis/screens/reddit_post_summaries_page.dart';
import 'package:moneyfy/features/analysis/services/reddit_post_summary_service.dart';
import 'package:moneyfy/features/analysis/services/investment_review/daily_investment_review_models.dart';
import 'package:moneyfy/features/analysis/services/investment_review/investment_review_models.dart';
import 'package:moneyfy/features/analysis/services/investment_review/investment_review_periods.dart';
import 'package:moneyfy/utils/input_validators.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('period unrealized profit subtracts baseline snapshot profit', () {
    expect(
      calculatePeriodUnrealizedProfit(
        currentUnrealizedProfit: 5600000,
        baselineUnrealizedProfit: 2500000,
      ),
      3100000,
    );
    expect(
      calculatePeriodUnrealizedProfit(
        currentUnrealizedProfit: 5600000,
        baselineUnrealizedProfit: 0,
      ),
      5600000,
    );
  });

  test(
    'manual realized profit validator allows losses only when requested',
    () {
      final defaultValidation = MoneyfyInputValidators.decimal(
        '-1200',
        fieldName: '실현손익',
      );
      final realizedProfitValidation = MoneyfyInputValidators.decimal(
        '-1200',
        fieldName: '실현손익',
        allowNegative: true,
      );

      expect(defaultValidation.isValid, isFalse);
      expect(realizedProfitValidation.isValid, isTrue);
      expect(realizedProfitValidation.value, -1200);
    },
  );

  test('performance rate uses buy amount as basis', () {
    expect(calculatePerformanceRate(250000, 1000000), 25);
    expect(calculatePerformanceRate(-50000, 1000000), -5);
    expect(calculatePerformanceRate(250000, 0), isNull);
  });

  testWidgets('reddit summary card presents compact visual hierarchy', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: RedditPostSummariesPage(
          initialItemsForTesting: [
            RedditPostSummaryItem(
              postRedditId: 'abc',
              subreddit: 'ValueInvesting',
              title: 'OpenAI IPO expectations and Microsoft debate',
              url: 'https://reddit.com/r/ValueInvesting/comments/abc',
              score: 0,
              commentCount: 0,
              postedAt: DateTime(2026, 6, 3, 11, 2),
              model: 'test',
              isValuable: true,
              qualityLabel: 'summary',
              confidence: 0.9,
              tickers: const ['MSFT', 'AMZN', 'GOOGL'],
              titleKo: 'OpenAI IPO 기대와 Microsoft 이해상충 논쟁',
              postSummaryKo:
                  'OpenAI IPO가 Microsoft 지분가치에는 호재지만 Azure 우위 약화 논쟁이 붙었다.',
              commentsSummaryKo: '회의론은 글 전개가 과도하게 단순화됐다고 봤다.',
              analysisReasonsKo: '',
              analyzedAt: DateTime(2026, 6, 3, 11, 5),
              importanceModel: 'test',
              importanceLabel: 'high',
              importanceScore: 88,
              categoryLabel: '플랫폼',
              importanceReasonsKo: '계약 구조와 Azure 성장률 둔화 리스크를 함께 봐야 함',
              judgedAt: DateTime(2026, 6, 3, 11, 6),
              insightModel: 'test',
              insightKo: 'OpenAI 가치 상승이 곧바로 Microsoft의 장기 우위로 이어지는지는 별개 문제다.',
              insightGeneratedAt: DateTime(2026, 6, 3, 11, 7),
              syncedAt: DateTime(2026, 6, 3, 11, 8),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('핵심 요약'), findsNothing);
    expect(find.text('게시글'), findsOneWidget);
    expect(find.text('댓글'), findsOneWidget);
    expect(find.text('근거'), findsOneWidget);
    expect(find.text('summary'), findsNothing);
    expect(find.text('ValueInvesting'), findsNothing);
    expect(find.text('점수 0'), findsNothing);
    expect(find.text('댓글 0'), findsNothing);
    expect(find.text('88'), findsOneWidget);
    expect(find.text('high 88'), findsNothing);

    final titleText = tester.widget<Text>(
      find.text('OpenAI IPO 기대와 Microsoft 이해상충 논쟁'),
    );
    expect(titleText.textAlign, TextAlign.start);
    expect(titleText.maxLines, isNull);
    expect(titleText.overflow, isNull);
  });

  testWidgets('transactions page reveals older 20-day periods with load more', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final asset = AssetItem(
      id: 1,
      assetType: '주식',
      title: '주식',
      alias: '',
      value: '0',
      change: '+0.0%',
      icon: Icons.trending_up_rounded,
      quantityLabel: '종목',
      quantityValue: '1개',
      averageLabel: '수익률',
      averageValue: '+0.0%',
      note: '',
      holdings: [
        HoldingItem(
          id: 10,
          assetId: 1,
          assetTitle: '주식',
          assetType: '주식',
          name: '테스트 보유',
          symbol: 'TST',
          quantity: 1,
          averagePrice: 1000,
          currentPrice: 1000,
          note: '',
          transactions: const [
            TransactionItem(
              id: 1,
              assetId: 1,
              holdingId: 10,
              date: '2026-07-31',
              type: '매수',
              name: '현재 기간 첫 거래',
              amount: '1000',
              quantity: '1',
            ),
            TransactionItem(
              id: 2,
              assetId: 1,
              holdingId: 10,
              date: '2026-07-01',
              type: '매수',
              name: '현재 기간 마지막 거래',
              amount: '1000',
              quantity: '1',
            ),
            TransactionItem(
              id: 3,
              assetId: 1,
              holdingId: 10,
              date: '2026-06-30',
              type: '매수',
              name: '이전 기간 첫 거래',
              amount: '1000',
              quantity: '1',
            ),
            TransactionItem(
              id: 4,
              assetId: 1,
              holdingId: 10,
              date: '2026-06-01',
              type: '매수',
              name: '이전 기간 마지막 거래',
              amount: '1000',
              quantity: '1',
            ),
            TransactionItem(
              id: 5,
              assetId: 1,
              holdingId: 10,
              date: '2026-05-31',
              type: '매수',
              name: '더 이전 기간 거래',
              amount: '1000',
              quantity: '1',
            ),
          ],
        ),
      ],
      transactions: const [],
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: TransactionsPage(assetsFutureForTesting: Future.value([asset])),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('표시 2건 · 전체 5건'), findsOneWidget);
    expect(find.text('2026년 7월 1일 ~ 7월 31일'), findsOneWidget);
    expect(find.textContaining('현재 기간 첫 거래'), findsOneWidget);
    expect(find.textContaining('현재 기간 마지막 거래'), findsOneWidget);
    expect(find.textContaining('이전 기간 첫 거래'), findsNothing);
    expect(find.text('이전 기간 더 보기'), findsOneWidget);

    await tester.ensureVisible(find.text('이전 기간 더 보기'));
    await tester.tap(find.text('이전 기간 더 보기'));
    await tester.pumpAndSettle();

    expect(find.text('표시 4건 · 전체 5건'), findsOneWidget);
    expect(find.text('2026년 6월 1일 ~ 6월 30일'), findsOneWidget);
    expect(find.textContaining('이전 기간 첫 거래'), findsOneWidget);
    expect(find.textContaining('이전 기간 마지막 거래'), findsOneWidget);
    expect(find.textContaining('더 이전 기간 거래'), findsNothing);
    expect(find.text('이전 기간 더 보기'), findsOneWidget);
  });

  testWidgets('transactions exclude hidden assets and their settlements', (
    tester,
  ) async {
    HoldingItem holding(
      int assetId,
      int id,
      String name, {
      bool hidden = false,
      int? eventId,
      String? action,
    }) => HoldingItem(
      id: id,
      assetId: assetId,
      isHidden: hidden,
      name: '계좌 $id',
      symbol: '',
      quantity: 1,
      averagePrice: 1000,
      currentPrice: 1000,
      note: '',
      transactions: [
        TransactionItem(
          id: id,
          date: '2026-11-03',
          type: id < 0 ? '입금' : '매수',
          name: name,
          amount: '1000',
          quantity: id < 0 ? '' : '1',
          ledgerEventId: eventId,
          ledgerAction: action,
        ),
      ],
    );

    AssetItem asset(
      int id,
      List<HoldingItem> holdings, {
      bool hidden = false,
    }) => AssetItem(
      id: id,
      assetType: '주식',
      title: '자산군 $id',
      alias: '',
      isHidden: hidden,
      value: '0',
      change: '',
      icon: Icons.wallet,
      quantityLabel: '',
      quantityValue: '',
      averageLabel: '',
      averageValue: '',
      note: '',
      holdings: holdings,
      transactions: const [],
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: TransactionsPage(
          assetsFutureForTesting: Future.value([
            asset(1, [
              holding(1, 10, '표시할 투자 거래'),
              holding(1, -10, '표시할 현금 거래'),
              holding(1, 11, '숨긴 종목 거래', hidden: true, eventId: 3),
              holding(1, -11, '숨긴 현금 거래', hidden: true),
              holding(1, -12, '숨긴 종목 정산', eventId: 3, action: 'settlement'),
            ]),
            asset(2, [holding(2, 20, '숨긴 자산군 거래')], hidden: true),
          ]),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('표시 2건 · 전체 2건'), findsOneWidget);
    expect(find.textContaining('표시할 투자 거래'), findsOneWidget);
    expect(find.textContaining('표시할 현금 거래'), findsOneWidget);
    expect(find.textContaining('숨긴'), findsNothing);
    await tester.enterText(find.byType(TextField), '숨긴');
    await tester.pumpAndSettle();
    expect(find.text('표시 0건 · 조건 일치 0건'), findsOneWidget);
  });

  testWidgets('transactions filter and search cash distributions by source', (
    tester,
  ) async {
    const transactions = [
      TransactionItem(
        date: '2026-11-03',
        type: '입금',
        name: '입금 · 분배금',
        memo: '나스닥100',
        amount: '4118',
        quantity: '',
        ledgerAction: 'deposit',
      ),
      TransactionItem(
        date: '2026-11-03',
        type: '입금',
        name: '정기 입금',
        amount: '1000',
        quantity: '',
        ledgerAction: 'deposit',
      ),
      TransactionItem(
        date: '2026-11-03',
        type: '배당',
        name: '배당',
        amount: '100',
        quantity: '',
        ledgerAction: 'dividend',
      ),
    ];
    final asset = AssetItem(
      id: 1,
      assetType: '주식',
      title: 'ISA',
      alias: '',
      value: '0',
      change: '',
      icon: Icons.wallet,
      quantityLabel: '',
      quantityValue: '',
      averageLabel: '',
      averageValue: '',
      note: '',
      holdings: [
        HoldingItem(
          id: -10,
          assetId: 1,
          assetTitle: 'ISA',
          assetType: '주식',
          name: '예수금',
          symbol: '',
          quantity: 0,
          averagePrice: 0,
          currentPrice: 0,
          note: '',
          transactions: transactions,
        ),
      ],
      transactions: const [],
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: TransactionsPage(assetsFutureForTesting: Future.value([asset])),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('배당·분배금'));
    await tester.pumpAndSettle();
    expect(find.text('표시 2건 · 조건 일치 2건'), findsOneWidget);
    expect(find.text('2026-11-03'), findsNWidgets(2));
    expect(find.text('입금 · 분배금 · 나스닥100 · 예수금 · ISA'), findsOneWidget);
    expect(find.textContaining('정기 입금'), findsNothing);

    await tester.enterText(find.byType(TextField), '나스닥100');
    await tester.pumpAndSettle();
    expect(find.text('표시 1건 · 조건 일치 1건'), findsOneWidget);
    expect(find.text('입금 · 분배금 · 나스닥100 · 예수금 · ISA'), findsOneWidget);
  });

  testWidgets('transactions distinguish trades, transfers and deposits', (
    tester,
  ) async {
    TransactionItem line(
      int event,
      String type,
      String action,
      String name,
      String amount, {
      String flow = TransactionFlowCategory.internal,
      String quantity = '',
    }) => TransactionItem(
      date: '2026-11-10',
      type: type,
      name: name,
      amount: amount,
      quantity: quantity,
      ledgerEventId: event,
      ledgerAction: action,
      flowCategory: flow,
    );

    AssetItem asset(
      int id,
      String title,
      Map<String, List<TransactionItem>> rows,
    ) {
      return AssetItem(
        id: id,
        assetType: '주식',
        title: title,
        alias: '',
        value: '0',
        change: '',
        icon: Icons.wallet,
        quantityLabel: '',
        quantityValue: '',
        averageLabel: '',
        averageValue: '',
        note: '',
        holdings: [
          for (final row in rows.entries)
            HoldingItem(
              id: row.key == '테스트 ETF' ? 10 : -id,
              assetId: id,
              assetTitle: title,
              assetType: '주식',
              name: row.key,
              symbol: '',
              quantity: 0,
              averagePrice: 0,
              currentPrice: 0,
              note: '',
              transactions: row.value,
            ),
        ],
        transactions: const [],
      );
    }

    final assets = Future.value([
      asset(1, 'ISA', {
        '테스트 ETF': [
          line(1, '매수', 'buy', '매수', '49350', quantity: '2'),
          line(4, '매도', 'sell', '매도', '120000'),
        ],
        '예수금': [
          line(1, '매수', 'settlement', '매수', '-98700'),
          line(2, '이체', 'transfer_in', '현금 원화 → ISA 예수금 이체', '200000'),
          line(
            3,
            '입금',
            'deposit',
            '정기 투자금',
            '4118',
            flow: TransactionFlowCategory.externalDeposit,
          ),
          line(
            5,
            '출금',
            'withdrawal',
            '생활비',
            '2000',
            flow: TransactionFlowCategory.externalWithdrawal,
          ),
          line(6, '환전', 'fx_out', '달러 환전', '5000'),
          line(7, '배당', 'dividend', '배당 정산', '1000'),
        ],
      }),
      asset(2, '현금', {
        '원화': [line(2, '이체', 'transfer_out', '현금 원화 → ISA 예수금 이체', '-200000')],
      }),
    ]);

    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    for (final (theme, compact) in [
      (AppTheme.light, false),
      (AppTheme.dark, true),
    ]) {
      tester.view.physicalSize = Size(compact ? 360 : 900, 800);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: TransactionsPage(assetsFutureForTesting: assets),
        ),
      );
      await tester.pumpAndSettle();

      final rows = tester.widgetList<TransactionHistoryRow>(
        find.byType(TransactionHistoryRow),
      );
      expect(rows, hasLength(7));
      expect(find.text('거래 내역'), findsOneWidget);
      expect(
        find.byType(TransactionHistoryHeader),
        compact ? findsNothing : findsOneWidget,
      );
      expect(find.byTooltip('거래 옵션'), findsNWidgets(7));
      expect(tester.takeException(), isNull);
      final buy = rows.singleWhere((row) => row.typeLabel == '매수');
      expect(buy.description, '테스트 ETF · ISA');
      expect(buy.date, '2026-11-10');
      expect(buy.priceDetail, '2주 × ₩49,350');
      expect(buy.amountText, '-₩98,700');
      final transfer = rows.singleWhere((row) => row.typeLabel == '이체');
      expect(transfer.description, '현금 원화 → ISA 예수금');
      expect(transfer.date, '2026-11-10');
      expect(transfer.amountText, '₩200,000');
      expect(transfer.amountColor, theme.colorScheme.onSurface);
      expect(find.textContaining('외 1개'), findsNothing);
      final deposit = rows.singleWhere((row) => row.typeLabel == '입금');
      expect(deposit.amountText, '+₩4,118');
      expect(deposit.amountColor, VisualSpec.brand.seedColor);

      final badges = find.descendant(
        of: find.byType(TransactionHistoryRow),
        matching: find.byType(MoneyfyBadge),
      );
      expect(badges, findsNWidgets(7));
      final palette = tester.element(badges.first).colors;
      final withdrawal = rows.singleWhere((row) => row.typeLabel == '출금');
      expect(deposit.amountColor, palette.positiveOn);
      expect(withdrawal.amountColor, palette.negativeOn);

      for (var index = 0; index < 7; index++) {
        final badge = badges.at(index);
        final label = tester.widget<MoneyfyBadge>(badge).label;
        final container = tester.widget<Container>(
          find.descendant(of: badge, matching: find.byType(Container)).first,
        );
        final renderedText = tester.widget<Text>(
          find.descendant(of: badge, matching: find.text(label)),
        );
        final decoration = container.decoration! as BoxDecoration;
        expect(decoration.color, tester.element(badge).surfaces.surfaceRaised);
        expect(renderedText.style!.color, palette.neutralText);
      }
    }
  });

  testWidgets('reddit summaries sort by latest summary sync time', (
    tester,
  ) async {
    RedditPostSummaryItem item({
      required String id,
      required String title,
      required DateTime postedAt,
      required DateTime syncedAt,
    }) {
      return RedditPostSummaryItem(
        postRedditId: id,
        subreddit: 'ValueInvesting',
        title: title,
        url: 'https://reddit.com/r/ValueInvesting/comments/$id',
        score: 0,
        commentCount: 0,
        postedAt: postedAt,
        model: 'test',
        isValuable: true,
        qualityLabel: 'summary',
        confidence: 0.9,
        tickers: const [],
        titleKo: '',
        postSummaryKo: '요약',
        commentsSummaryKo: '',
        analysisReasonsKo: '',
        analyzedAt: syncedAt.subtract(const Duration(minutes: 3)),
        importanceModel: 'test',
        importanceLabel: 'medium',
        importanceScore: 50,
        categoryLabel: '기타',
        importanceReasonsKo: '',
        judgedAt: syncedAt.subtract(const Duration(minutes: 2)),
        insightModel: 'test',
        insightKo: '',
        insightGeneratedAt: syncedAt.subtract(const Duration(minutes: 1)),
        syncedAt: syncedAt,
      );
    }

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: RedditPostSummariesPage(
          initialItemsForTesting: [
            item(
              id: 'old-post-new-summary',
              title: 'Older post but newly synced summary',
              postedAt: DateTime(2026, 5, 28, 9),
              syncedAt: DateTime(2026, 6, 4, 12),
            ),
            item(
              id: 'new-post-old-summary',
              title: 'Newer post but older synced summary',
              postedAt: DateTime(2026, 6, 3, 9),
              syncedAt: DateTime(2026, 6, 3, 10),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    final latestSummaryTop = tester.getTopLeft(
      find.text('Older post but newly synced summary'),
    );
    final olderSummaryTop = tester.getTopLeft(
      find.text('Newer post but older synced summary'),
    );

    expect(latestSummaryTop.dy, lessThan(olderSummaryTop.dy));
    expect(find.text('06.04 12:00'), findsOneWidget);
  });

  testWidgets('reddit summaries show all posts by default', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: RedditPostSummariesPage(
          initialItemsForTesting: [
            RedditPostSummaryItem(
              postRedditId: 'medium-post',
              subreddit: 'investing',
              title: 'Medium importance post',
              url: 'https://reddit.com/r/investing/comments/medium-post',
              score: 0,
              commentCount: 0,
              postedAt: DateTime(2026, 6, 28, 7),
              model: 'test',
              isValuable: false,
              qualityLabel: 'summary',
              confidence: 0.9,
              tickers: const [],
              titleKo: '중간 중요도 글',
              postSummaryKo: '요약',
              commentsSummaryKo: '',
              analysisReasonsKo: '',
              analyzedAt: DateTime(2026, 6, 28, 7, 1),
              importanceModel: 'test',
              importanceLabel: 'medium',
              importanceScore: 65,
              categoryLabel: '기타',
              importanceReasonsKo: '',
              judgedAt: DateTime(2026, 6, 28, 7, 2),
              insightModel: 'test',
              insightKo: '',
              insightGeneratedAt: DateTime(2026, 6, 28, 7, 3),
              syncedAt: DateTime(2026, 6, 28, 7, 4),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('요약 1 / 1'), findsOneWidget);
    expect(find.text('중간 중요도 글'), findsOneWidget);

    await tester.tap(find.text('핵심'));
    await tester.pumpAndSettle();

    expect(find.text('요약 0 / 1'), findsOneWidget);
    expect(find.text('중간 중요도 글'), findsNothing);
  });

  test('reddit quick filter uses a segmented toggle', () {
    final source = File(
      'lib/features/analysis/screens/reddit_post_summaries_page.dart',
    ).readAsStringSync();

    expect(source, contains('SegmentedButton<_RedditPostFilter>'));
    expect(source, isNot(contains('_FilterStrip<_RedditPostFilter>')));
  });

  test('reddit post summary parses remote reddit_post_cards rows', () {
    final item = RedditPostSummaryItem.fromJson({
      'reddit_id': 't3_remote',
      'subreddit': 'ValueInvesting',
      'title_ko': '새 원격 카드 제목',
      'url': 'https://old.reddit.com/r/ValueInvesting/comments/t3_remote',
      'score': 30,
      'comment_count': 48,
      'scraped_at': '2026-06-10T12:40:43Z',
      'tickers_json': ['META', 'bsx'],
      'post_summary_ko': '게시글 요약',
      'comments_summary_ko': '댓글 요약',
      'insight_ko': '투자 인사이트',
      'importance_label': 'high',
      'importance_score': 85,
      'category_label': '개별종목',
      'importance_reasons_ko': '중요 근거',
      'analysis_model': 'gemma4:latest',
      'importance_model': 'gemma4:latest',
      'insight_model': 'gemma4:latest',
      'source_payload': {
        'analysis_at': '2026-06-10T12:43:23Z',
        'judged_at': '2026-06-10T12:44:07Z',
        'insight_generated_at': '2026-06-10T12:45:20Z',
      },
      'synced_at': '2026-06-10T12:56:27Z',
    });

    expect(item.postRedditId, 't3_remote');
    expect(item.displayTitle, '새 원격 카드 제목');
    expect(item.model, 'gemma4:latest');
    expect(item.isValuable, isTrue);
    expect(item.tickers, ['META', 'BSX']);
    expect(item.analyzedAt, DateTime.parse('2026-06-10T12:43:23Z').toLocal());
    expect(item.judgedAt, DateTime.parse('2026-06-10T12:44:07Z').toLocal());
    expect(
      item.insightGeneratedAt,
      DateTime.parse('2026-06-10T12:45:20Z').toLocal(),
    );
    expect(
      item.summaryDateTime,
      DateTime.parse('2026-06-10T12:56:27Z').toLocal(),
    );
  });

  test('reddit post summary service reads reddit_post_cards table', () {
    final source = File(
      'lib/features/analysis/services/reddit_post_summary_service.dart',
    ).readAsStringSync();

    expect(source, contains(".from('reddit_post_cards')"));
    expect(source, isNot(contains(".from('reddit_post_summaries')")));
  });

  HoldingItem holding({
    required int id,
    required String name,
    required double quantity,
  }) {
    return HoldingItem(
      id: id,
      assetId: 1,
      assetType: '가상화폐',
      currencyCode: 'KRW',
      name: name,
      symbol: name.toUpperCase(),
      quantity: quantity,
      averagePrice: 100,
      currentPrice: 110,
      note: '',
      transactions: const [],
    );
  }

  AssetItem assetWithHoldings(
    List<HoldingItem> holdings, {
    String assetType = '가상화폐',
    int id = 1,
    String title = '가상화폐',
  }) {
    return AssetItem(
      id: id,
      assetType: assetType,
      title: title,
      alias: title,
      currencyCode: 'KRW',
      value: '0',
      change: '0%',
      icon: Icons.currency_bitcoin_rounded,
      quantityLabel: '항목',
      quantityValue: '${holdings.length}개',
      averageLabel: '수익률',
      averageValue: '0%',
      note: '',
      holdings: holdings,
      transactions: const [],
    );
  }

  HoldingItem cashHolding({
    required int id,
    required String name,
    required double balance,
    String currencyCode = 'KRW',
    int assetId = 1,
  }) {
    return HoldingItem(
      id: id,
      assetId: assetId,
      assetType: '가상화폐',
      currencyCode: currencyCode,
      name: name,
      symbol: '',
      quantity: balance,
      averagePrice: 1,
      currentPrice: 1,
      note: '',
      transactions: const [],
    );
  }

  Future<void> pumpTransactionForm(
    WidgetTester tester, {
    required List<HoldingItem> holdings,
    int? holdingId = 1,
    TransactionItem? item,
    bool assetBuyMode = false,
    List<AssetItem> otherAssets = const [],
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: TransactionFormPage(
          assetId: 1,
          holdingId: holdingId,
          item: item,
          assetBuyMode: assetBuyMode,
          buyFxRateLoaderForTesting: () async => null,
          assetsFutureForTesting: Future.value([
            ...otherAssets,
            assetWithHoldings(holdings),
          ]),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> pumpCashTransactionForm(
    WidgetTester tester, {
    required List<HoldingItem> holdings,
    int holdingId = -1,
    TransactionItem? item,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: CashTransactionFormPage(
          assetId: 1,
          holdingId: holdingId,
          item: item,
          assetsFutureForTesting: Future.value([assetWithHoldings(holdings)]),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  TextField quantityTextField(WidgetTester tester) {
    return tester.widget<TextField>(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField &&
            (widget.decoration?.hintText == '매도 수량' ||
                widget.decoration?.hintText == '매수 수량'),
      ),
    );
  }

  Finder quantityTextFieldFinder() {
    return find.byWidgetPredicate(
      (widget) => widget is TextField && widget.decoration?.hintText == '매도 수량',
    );
  }

  TextField amountTextField(WidgetTester tester, String hintText) {
    return tester.widget<TextField>(
      find.byWidgetPredicate(
        (widget) =>
            widget is TextField && widget.decoration?.hintText == hintText,
      ),
    );
  }

  Finder amountTextFieldFinder(String hintText) {
    return find.byWidgetPredicate(
      (widget) =>
          widget is TextField && widget.decoration?.hintText == hintText,
    );
  }

  Future<void> ensureTextFieldVisible(
    WidgetTester tester,
    String hintText,
  ) async {
    await tester.scrollUntilVisible(
      amountTextFieldFinder(hintText),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
  }

  Future<void> pumpUsStockTrade(
    WidgetTester tester,
    Future<double?> Function() loadRate, {
    List<AssetItem> assets = const [],
    InstrumentTradeSide side = InstrumentTradeSide.buy,
    int? holdingId,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: TransactionFormPage.forInstrument(
          instrument: MarketSearchResult.fromCatalog([
            'NASDAQ',
            'AAPL',
            '애플',
            'Apple',
            '주식',
          ]),
          side: side,
          holdingId: holdingId,
          assetsFutureForTesting: Future.value(assets),
          buyFxRateLoaderForTesting: loadRate,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('first USD buy prefills the latest available exchange rate', (
    tester,
  ) async {
    await pumpUsStockTrade(tester, () async => 1450.25);

    final field = amountTextField(tester, '매수 환율');
    expect(field.controller!.text, '1450.25');

    await tester.enterText(amountTextFieldFinder('매수 환율'), '');
    await tester.pumpAndSettle();
    expect(field.controller!.text, isEmpty);
  });

  testWidgets('a late exchange rate does not overwrite manual USD buy input', (
    tester,
  ) async {
    final rate = Completer<double?>();
    await pumpUsStockTrade(tester, () => rate.future);

    await tester.enterText(amountTextFieldFinder('매수 환율'), '1420');
    rate.complete(1450.25);
    await tester.pumpAndSettle();

    expect(amountTextField(tester, '매수 환율').controller!.text, '1420');
  });

  testWidgets('USD buy shows settlement figures and inline validation', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpUsStockTrade(
      tester,
      () async => 1450.25,
      assets: [
        assetWithHoldings([
          cashHolding(id: -1, name: '원화 예수금', balance: 3000),
          cashHolding(
            id: -2,
            name: '달러 예수금',
            balance: 1000,
            currencyCode: 'USD',
          ),
        ], assetType: '주식'),
      ],
    );

    expect(find.text('매수 단가 (USD)'), findsOneWidget);
    expect(find.text('매수 환율 (원/USD)'), findsOneWidget);
    await tester.tap(find.text('매수 기록 저장'));
    await tester.pumpAndSettle();

    final amount = amountTextField(tester, '매수 단가');
    expect(amount.decoration!.errorText, '단가를 입력해 주세요.');
    expect(amount.focusNode!.hasFocus, isTrue);
    expect(
      amountTextField(tester, '매수 수량').decoration!.errorText,
      '수량을 입력해 주세요.',
    );
    expect(find.byType(SnackBar), findsNothing);

    await tester.enterText(amountTextFieldFinder('매수 단가'), '200');
    await tester.enterText(amountTextFieldFinder('매수 수량'), '3');
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('원화 매입금액'));
    await tester.pumpAndSettle();

    expect(find.text('달러 예수금'), findsOneWidget);
    expect(find.text(r'$1,000'), findsOneWidget);
    expect(find.text(r'$600'), findsOneWidget);
    expect(find.text('₩870,150'), findsOneWidget);
    expect(amountTextField(tester, '매수 수량').decoration!.errorText, isNull);

    final fxField = amountTextFieldFinder('매수 환율');
    await tester.enterText(fxField, '0');
    await tester.pumpAndSettle();
    await tester.tap(find.text('매수 기록 저장'));
    await tester.pumpAndSettle();
    expect(amountTextField(tester, '매수 환율').decoration!.errorText, isNotNull);
    expect(find.text('₩870,150'), findsNothing);

    await tester.enterText(fxField, '1400');
    await tester.pumpAndSettle();
    expect(find.text('₩840,000'), findsOneWidget);
    expect(amountTextField(tester, '매수 환율').decoration!.errorText, isNull);
  });

  testWidgets(
    'USD sell previews settlement and validates quantity and profit',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await pumpUsStockTrade(
        tester,
        () async => null,
        side: InstrumentTradeSide.sell,
        holdingId: 1,
        assets: [
          assetWithHoldings([
            const HoldingItem(
              id: 1,
              assetId: 1,
              currencyCode: 'USD',
              name: '애플',
              symbol: 'AAPL',
              quantity: 5,
              averagePrice: 275500,
              averagePriceSource: 190,
              currentPrice: 200,
              note: '',
              transactions: [],
            ),
            cashHolding(
              id: -2,
              name: '달러 예수금',
              balance: 1000,
              currencyCode: 'USD',
            ),
          ], assetType: '주식'),
        ],
      );

      expect(find.text('매도 단가 (USD)'), findsOneWidget);
      expect(find.text('매도 가능 수량 5'), findsOneWidget);
      final save = find.text('매도 기록 저장');
      await tester.enterText(amountTextFieldFinder('매도 단가'), '200');
      await tester.enterText(amountTextFieldFinder('매도 수량'), '6');
      await tester.pumpAndSettle();
      expect(find.text('매도 가능 수량을 초과했습니다 (최대 5).'), findsOneWidget);
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(amountTextField(tester, '매도 수량').focusNode!.hasFocus, isTrue);
      expect(find.byType(SnackBar), findsNothing);

      await tester.enterText(amountTextFieldFinder('매도 수량'), '2.5');
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('예상 실현손익'));
      await tester.pumpAndSettle();
      expect(find.text('달러 예수금'), findsOneWidget);
      expect(find.text(r'$500'), findsOneWidget);
      expect(find.text(r'+$25'), findsOneWidget);

      await tester.tap(find.text('직접 입력'));
      await tester.pumpAndSettle();
      await tester.tap(save);
      await tester.pumpAndSettle();
      final profit = amountTextField(tester, '실현손익 금액');
      expect(profit.decoration!.errorText, '실현손익을 입력해 주세요.');
      expect(profit.focusNode!.hasFocus, isTrue);

      await tester.enterText(amountTextFieldFinder('실현손익 금액'), '-10');
      await tester.pumpAndSettle();
      expect(amountTextField(tester, '실현손익 금액').decoration!.errorText, isNull);
      expect(find.text(r'-$10'), findsOneWidget);
    },
  );

  Map<String, String> incomePreview(WidgetTester tester) {
    return {
      for (final row
          in tester
              .widget<MoneyfyLedgerPreview>(find.byType(MoneyfyLedgerPreview))
              .rows)
        row.label: row.value,
    };
  }

  for (final type in ['배당', '이자']) {
    testWidgets('investment $type defaults to its own cash account', (
      tester,
    ) async {
      await pumpTransactionForm(
        tester,
        otherAssets: [
          assetWithHoldings(
            [
              cashHolding(
                id: -3,
                assetId: 2,
                name: '다른 달러 계좌',
                balance: 1000,
                currencyCode: 'USD',
              ),
            ],
            id: 2,
            title: '다른 자산군',
          ),
        ],
        holdings: [
          const HoldingItem(
            id: 1,
            assetId: 1,
            name: '애플',
            symbol: 'AAPL',
            currencyCode: 'USD',
            quantity: 5,
            averagePrice: 100,
            currentPrice: 200,
            note: '',
            transactions: [],
          ),
          cashHolding(id: -1, name: '원화 예수금', balance: 5000),
          cashHolding(
            id: -2,
            name: '달러 예수금',
            balance: 1000,
            currencyCode: 'USD',
          ),
        ],
      );
      await tester.tap(find.text(type));
      await tester.pumpAndSettle();
      expect(find.text('$type 기록 저장'), findsOneWidget);

      await ensureTextFieldVisible(tester, '$type 금액');
      expect(find.text('$type 금액 (USD)'), findsOneWidget);
      await tester.enterText(amountTextFieldFinder('$type 금액'), '12.50');
      await tester.pumpAndSettle();
      expect(incomePreview(tester), {
        '수입 금액': r'$12.50',
        '입금 계좌': '가상화폐 · 달러 예수금',
        '실제 입금액': r'$12.50',
      });

      final defaultAccount = find.descendant(
        of: find.widgetWithText(MoneyfySelectionField<int>, '수입 입금 계좌'),
        matching: find.text('가상화폐 · 달러 예수금'),
      );
      Future<void> chooseRecordOnly() async {
        await tester.scrollUntilVisible(
          defaultAccount,
          -150,
          scrollable: find.byType(Scrollable).first,
        );
        await Scrollable.ensureVisible(
          tester.element(defaultAccount),
          alignment: 0.5,
        );
        await tester.pumpAndSettle();
        await tester.tap(defaultAccount);
        await tester.pumpAndSettle();
        expect(find.textContaining('원화 예수금'), findsNothing);
        await tester.tap(find.text('수입만 기록'));
        await tester.pumpAndSettle();
      }

      await chooseRecordOnly();
      await tester.tap(find.text('취소'));
      await tester.pumpAndSettle();
      await ensureTextFieldVisible(tester, '$type 금액');
      expect(incomePreview(tester)['실제 입금액'], r'$12.50');

      await chooseRecordOnly();
      await tester.tap(find.text('이미 기록했어요'));
      await tester.pumpAndSettle();
      await ensureTextFieldVisible(tester, '$type 금액');
      expect(incomePreview(tester), {
        '수입 금액': r'$12.50',
        '입금 계좌': '입금 없음',
        '실제 입금액': r'$0',
      });
    });
  }

  testWidgets('editing an unlinked dividend preserves its lack of deposit', (
    tester,
  ) async {
    await pumpTransactionForm(
      tester,
      holdings: [
        holding(id: 1, name: '배당주', quantity: 2),
        cashHolding(id: -1, name: '원화 예수금', balance: 5000),
      ],
      item: const TransactionItem(
        id: 3,
        holdingId: 1,
        date: '2026.11.29',
        type: '배당',
        name: '배당',
        amount: '500',
        quantity: '',
      ),
    );
    await ensureTextFieldVisible(tester, '배당 금액');
    expect(incomePreview(tester), {
      '수입 금액': '₩500',
      '입금 계좌': '입금 없음',
      '실제 입금액': '₩0',
    });
  });

  testWidgets('cash interest previews income and validates its amount inline', (
    tester,
  ) async {
    await pumpCashTransactionForm(
      tester,
      holdings: [
        cashHolding(id: -1, name: '달러 예수금', balance: 1000, currencyCode: 'USD'),
      ],
    );
    await tester.tap(find.text('이자'));
    await tester.pumpAndSettle();
    await ensureTextFieldVisible(tester, '이자 금액');
    expect(find.text('이자 금액 (USD)'), findsOneWidget);
    await tester.tap(find.text('이자 기록 저장'));
    await tester.pumpAndSettle();
    expect(
      amountTextField(tester, '이자 금액').decoration!.errorText,
      '금액을 입력해 주세요.',
    );
    await tester.enterText(amountTextFieldFinder('이자 금액'), '4.50');
    await tester.pumpAndSettle();
    expect(incomePreview(tester), {
      '수입 금액': r'$4.50',
      '입금 계좌': '가상화폐 · 달러 예수금',
      '실제 입금액': r'$4.50',
    });
  });

  InvestmentReviewReport reviewReport(String headline) {
    final period = InvestmentReviewPeriodResolver.resolve(
      InvestmentReviewPeriodType.today,
      now: DateTime(2026, 5, 31),
    );
    return InvestmentReviewReport(
      period: period,
      metrics: const [],
      signals: const [],
      narrative: InvestmentReviewNarrative(
        headline: headline,
        summary: '요약입니다.',
        nextActions: const ['다음 액션입니다.'],
      ),
      aiState: const InvestmentReviewAiState.off(),
      hasEnoughData: true,
      activity: const InvestmentReviewActivitySummary(),
    );
  }

  InvestmentReviewReport todayReviewReport({
    required String headline,
    InvestmentReviewActivitySummary activity =
        const InvestmentReviewActivitySummary(),
  }) {
    final period = InvestmentReviewPeriodResolver.resolve(
      InvestmentReviewPeriodType.today,
      now: DateTime(2026, 6),
    );
    return InvestmentReviewReport(
      period: period,
      metrics: const [
        InvestmentReviewMetric(label: '순 투자성과', value: '+12,000원'),
      ],
      signals: const [
        InvestmentReviewSignal(title: '분산 점검', description: '비중을 확인하세요.'),
      ],
      narrative: InvestmentReviewNarrative(
        headline: headline,
        summary: '오늘 자동 초안 요약입니다.',
        nextActions: const ['내일 확인할 가격을 정하세요.'],
      ),
      aiState: const InvestmentReviewAiState.off(),
      hasEnoughData: true,
      activity: activity,
      generatedAt: DateTime(2026, 6, 1, 18, 30),
    );
  }

  DailyInvestmentReviewEntry dailyReviewEntry({
    required DailyInvestmentReviewStatus status,
    required DailyInvestmentReviewMode mode,
  }) {
    return DailyInvestmentReviewEntry(
      id: 1,
      reviewDate: DateTime(2026, 6),
      status: status,
      mode: mode,
      performanceNote: '성과 메모',
      tradeReviewNote: '매매 복기 메모',
      selectedDecisionTags: const ['계획 매매'],
      selectedNoTradeReasons: const ['목표 가격 대기'],
      selectedEmotions: const ['차분함'],
      principleCheck: DailyInvestmentReviewPrincipleCheck.followedRules,
      riskNote: '리스크 메모',
      insightGood: '잘한 점',
      insightWeak: '아쉬운 점',
      insightRepeatOrAvoid: '반복할 점',
      nextPlan: '다음 계획',
      createdAt: DateTime(2026, 6, 1, 18),
      updatedAt: DateTime(2026, 6, 1, 18, 10),
    );
  }

  Future<void> ensureSellShortcutVisible(
    WidgetTester tester,
    int percent,
  ) async {
    await tester.scrollUntilVisible(
      find.byKey(ValueKey('sell-quantity-shortcut-$percent')),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
  }

  Future<void> ensureShortcutVisible(
    WidgetTester tester,
    String keyPrefix,
    int percent,
  ) async {
    await tester.scrollUntilVisible(
      find.byKey(ValueKey('$keyPrefix-$percent')),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
  }

  testWidgets('Moneyfy app renders shell smoke test', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp.router(
        theme: AppTheme.light,
        routerConfig: buildMoneyfyRouter(useStartupGate: false),
      ),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 120));
    }

    expect(find.byType(MaterialApp), findsOneWidget);
    expect(
      find.byKey(const ValueKey('bottom-tab-홈')).evaluate().isNotEmpty ||
          find.text('Moneyfy').evaluate().isNotEmpty,
      isTrue,
    );
  });

  testWidgets('asset buy mode opens without an existing holding', (
    tester,
  ) async {
    await pumpTransactionForm(
      tester,
      holdings: const [],
      holdingId: null,
      assetBuyMode: true,
    );

    expect(find.text('종목 매수'), findsOneWidget);
    expect(find.text('거래 추가'), findsNothing);
    expect(find.text('매수할 기존 종목을 선택하거나 새 종목을 검색해 주세요.'), findsOneWidget);
    expect(find.text('새 종목 검색'), findsOneWidget);
    expect(find.text('매도'), findsNothing);
    expect(find.text('배당'), findsNothing);
    expect(find.text('이자'), findsNothing);
  });

  testWidgets('sell quantity shortcuts appear only for sell type', (
    tester,
  ) async {
    await pumpTransactionForm(
      tester,
      holdings: [holding(id: 1, name: 'btc', quantity: 0.12345678)],
    );

    expect(
      find.byKey(const ValueKey('sell-quantity-shortcut-100')),
      findsNothing,
    );

    await tester.tap(find.text('매도'));
    await tester.pumpAndSettle();
    await ensureSellShortcutVisible(tester, 100);
    expect(
      find.byKey(const ValueKey('sell-quantity-shortcut-100')),
      findsOneWidget,
    );

    await tester.scrollUntilVisible(
      find.text('매수'),
      -180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('매수'));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('sell-quantity-shortcut-100')),
      findsNothing,
    );
  });

  testWidgets('sell quantity shortcuts fill crypto-scale percentages', (
    tester,
  ) async {
    await pumpTransactionForm(
      tester,
      holdings: [holding(id: 1, name: 'btc', quantity: 0.12345678)],
    );
    await tester.tap(find.text('매도'));
    await tester.pumpAndSettle();
    await ensureSellShortcutVisible(tester, 100);

    await tester.tap(find.byKey(const ValueKey('sell-quantity-shortcut-100')));
    await tester.pumpAndSettle();
    expect(quantityTextField(tester).controller!.text, '0.12345678');

    await ensureSellShortcutVisible(tester, 50);
    await tester.tap(find.byKey(const ValueKey('sell-quantity-shortcut-50')));
    await tester.pumpAndSettle();
    expect(quantityTextField(tester).controller!.text, '0.06172839');
  });

  testWidgets('sell shortcut value can be manually edited', (tester) async {
    await pumpTransactionForm(
      tester,
      holdings: [holding(id: 1, name: 'btc', quantity: 0.12345678)],
    );
    await tester.tap(find.text('매도'));
    await tester.pumpAndSettle();
    await ensureSellShortcutVisible(tester, 100);
    await tester.tap(find.byKey(const ValueKey('sell-quantity-shortcut-100')));
    await tester.pumpAndSettle();

    await tester.enterText(quantityTextFieldFinder(), '0.01');
    await tester.pumpAndSettle();
    expect(quantityTextField(tester).controller!.text, '0.01');
  });

  testWidgets('sell edit restores existing quantity and cost for the preview', (
    tester,
  ) async {
    await pumpTransactionForm(
      tester,
      holdings: [holding(id: 1, name: 'btc', quantity: 0.07345678)],
      item: const TransactionItem(
        id: 10,
        assetId: 1,
        holdingId: 1,
        date: '2026.05.28',
        type: '매도',
        name: '기존 매도',
        amount: '120',
        quantity: '0.05',
        grossAmount: 6,
        realizedProfitAmount: 2,
        ledgerAction: 'sell',
      ),
    );

    await ensureSellShortcutVisible(tester, 100);
    await tester.tap(find.byKey(const ValueKey('sell-quantity-shortcut-100')));
    await tester.pumpAndSettle();
    expect(quantityTextField(tester).controller!.text, '0.12345678');
    await tester.scrollUntilVisible(
      find.text('예상 실현손익'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('+₩3'), findsOneWidget);
  });

  testWidgets('sell shortcut uses newly selected holding quantity', (
    tester,
  ) async {
    await pumpTransactionForm(
      tester,
      holdingId: 2,
      holdings: [
        holding(id: 1, name: 'new coin', quantity: 0.2),
        holding(id: 2, name: 'old coin', quantity: 0.07345678),
      ],
      item: const TransactionItem(
        id: 10,
        assetId: 1,
        holdingId: 2,
        date: '2026.05.28',
        type: '매도',
        name: '기존 매도',
        amount: '100',
        quantity: '0.05',
      ),
    );

    await tester.tap(find.text('old coin').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('new coin').last);
    await tester.pumpAndSettle();
    await ensureSellShortcutVisible(tester, 100);
    await tester.tap(find.byKey(const ValueKey('sell-quantity-shortcut-100')));
    await tester.pumpAndSettle();

    expect(quantityTextField(tester).controller!.text, '0.2');
  });

  testWidgets('cash withdrawal shortcut fills source balance', (tester) async {
    await pumpCashTransactionForm(
      tester,
      holdings: [cashHolding(id: -1, name: 'KRW cash', balance: 1000)],
    );

    await tester.tap(find.text('출금'));
    await tester.pumpAndSettle();
    await ensureShortcutVisible(tester, 'cash-amount-shortcut', 100);
    await tester.tap(find.byKey(const ValueKey('cash-amount-shortcut-100')));
    await tester.pumpAndSettle();

    expect(amountTextField(tester, '출금 금액').controller!.text, '1000');
  });

  testWidgets('cash withdrawal edit shortcut restores calculated withdrawal', (
    tester,
  ) async {
    await pumpCashTransactionForm(
      tester,
      holdings: [cashHolding(id: -1, name: 'KRW cash', balance: 800)],
      item: const TransactionItem(
        id: -10,
        assetId: 1,
        holdingId: -1,
        date: '2026.05.28',
        type: '출금',
        name: '기존 출금',
        amount: '200',
        quantity: '',
      ),
    );

    await ensureShortcutVisible(tester, 'cash-amount-shortcut', 100);
    await tester.tap(find.byKey(const ValueKey('cash-amount-shortcut-100')));
    await tester.pumpAndSettle();

    expect(amountTextField(tester, '출금 금액').controller!.text, '1000');
  });

  testWidgets(
    'record-only cash withdrawal edit shortcut does not restore amount',
    (tester) async {
      await pumpCashTransactionForm(
        tester,
        holdings: [cashHolding(id: -1, name: 'KRW cash', balance: 1000)],
        item: const TransactionItem(
          id: -10,
          assetId: 1,
          holdingId: -1,
          date: '2026.05.28',
          type: '출금',
          name: '기록용 출금',
          amount: '200',
          quantity: '',
          includeInCalculations: false,
        ),
      );

      await ensureShortcutVisible(tester, 'cash-amount-shortcut', 100);
      await tester.tap(find.byKey(const ValueKey('cash-amount-shortcut-100')));
      await tester.pumpAndSettle();

      expect(amountTextField(tester, '출금 금액').controller!.text, '1000');
    },
  );

  testWidgets('cash transfer shortcut uses half of source balance', (
    tester,
  ) async {
    await pumpCashTransactionForm(
      tester,
      holdings: [
        cashHolding(id: -1, name: 'source', balance: 1000),
        cashHolding(id: -2, name: 'target', balance: 0),
      ],
    );

    await tester.tap(find.text('이체'));
    await tester.pumpAndSettle();
    await ensureShortcutVisible(tester, 'cash-amount-shortcut', 50);
    await tester.tap(find.byKey(const ValueKey('cash-amount-shortcut-50')));
    await tester.pumpAndSettle();

    expect(amountTextField(tester, '이체 금액').controller!.text, '500');
  });

  testWidgets('cash exchange shortcut works without exchange rate', (
    tester,
  ) async {
    await pumpCashTransactionForm(
      tester,
      holdings: [cashHolding(id: -1, name: 'USD cash', balance: 1000)],
    );

    await tester.tap(find.text('환전'));
    await tester.pumpAndSettle();
    await ensureShortcutVisible(tester, 'cash-amount-shortcut', 75);
    await tester.tap(find.byKey(const ValueKey('cash-amount-shortcut-75')));
    await tester.pumpAndSettle();

    expect(amountTextField(tester, '환전할 원천 금액').controller!.text, '750');
  });

  testWidgets(
    'buy shortcut fills quantity from settlement cash and unit price',
    (tester) async {
      await pumpTransactionForm(
        tester,
        holdings: [
          holding(id: 1, name: 'btc', quantity: 0),
          cashHolding(id: -1, name: 'KRW cash', balance: 1000),
        ],
      );

      await ensureTextFieldVisible(tester, '매수 단가');
      await tester.enterText(amountTextFieldFinder('매수 단가'), '100');
      await tester.pumpAndSettle();
      await ensureShortcutVisible(tester, 'buy-cash-shortcut', 100);
      await tester.tap(find.byKey(const ValueKey('buy-cash-shortcut-100')));
      await tester.pumpAndSettle();

      await ensureTextFieldVisible(tester, '매수 수량');
      expect(quantityTextField(tester).controller!.text, '10');
    },
  );

  testWidgets('buy edit shortcut restores calculated buy spending', (
    tester,
  ) async {
    await pumpTransactionForm(
      tester,
      holdings: [
        holding(id: 1, name: 'btc', quantity: 5),
        cashHolding(id: -1, name: 'KRW cash', balance: 500),
      ],
      item: const TransactionItem(
        id: 10,
        assetId: 1,
        holdingId: 1,
        date: '2026.05.28',
        type: '매수',
        name: '기존 매수',
        amount: '100',
        quantity: '5',
      ),
    );

    await ensureShortcutVisible(tester, 'buy-cash-shortcut', 100);
    await tester.tap(find.byKey(const ValueKey('buy-cash-shortcut-100')));
    await tester.pumpAndSettle();

    await ensureTextFieldVisible(tester, '매수 수량');
    expect(quantityTextField(tester).controller!.text, '10');
  });

  testWidgets('record-only buy edit shortcut does not restore spending', (
    tester,
  ) async {
    await pumpTransactionForm(
      tester,
      holdings: [
        holding(id: 1, name: 'btc', quantity: 0),
        cashHolding(id: -1, name: 'KRW cash', balance: 1000),
      ],
      item: const TransactionItem(
        id: 10,
        assetId: 1,
        holdingId: 1,
        date: '2026.05.28',
        type: '매수',
        name: '기록용 매수',
        amount: '100',
        quantity: '5',
        includeInCalculations: false,
      ),
    );

    await ensureShortcutVisible(tester, 'buy-cash-shortcut', 100);
    await tester.tap(find.byKey(const ValueKey('buy-cash-shortcut-100')));
    await tester.pumpAndSettle();

    await ensureTextFieldVisible(tester, '매수 수량');
    expect(quantityTextField(tester).controller!.text, '10');
  });

  testWidgets('record-only sell still shows manual realized profit input', (
    tester,
  ) async {
    await pumpTransactionForm(
      tester,
      holdings: [holding(id: 1, name: 'btc', quantity: 5)],
    );

    await tester.tap(find.text('매도'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('포트폴리오 계산에 반영'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('실현손익'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('실현손익'), findsOneWidget);
    expect(find.text('자동 계산'), findsOneWidget);
    await tester.tap(find.text('직접 입력'));
    await tester.pumpAndSettle();

    await ensureTextFieldVisible(tester, '실현손익 금액');
    expect(find.widgetWithText(TextField, '실현손익 금액'), findsOneWidget);
  });

  testWidgets('buy shortcut is disabled before unit price is entered', (
    tester,
  ) async {
    await pumpTransactionForm(
      tester,
      holdings: [
        holding(id: 1, name: 'btc', quantity: 0),
        cashHolding(id: -1, name: 'KRW cash', balance: 1000),
      ],
    );

    await ensureShortcutVisible(tester, 'buy-cash-shortcut', 100);
    final button = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('buy-cash-shortcut-100')),
    );
    expect(button.onPressed, isNull);
  });

  testWidgets(
    'investment review page shows period segments and low-data state',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: InvestmentReviewPage(
            reportBuilderForTesting: (type) async {
              final period = InvestmentReviewPeriodResolver.resolve(
                type,
                now: DateTime(2026, 5, 31),
              );
              return InvestmentReviewReport(
                period: period,
                metrics: const [],
                signals: const [],
                narrative: InvestmentReviewNarrative(
                  headline: '${period.label} 회고를 만들 기록이 더 필요해요.',
                  summary: '거래나 스냅샷 기록이 쌓이면 보여드릴게요.',
                  nextActions: const ['거래와 스냅샷 기록을 먼저 쌓아보세요.'],
                ),
                aiState: const InvestmentReviewAiState.off(),
                hasEnoughData: false,
                activity: const InvestmentReviewActivitySummary(
                  buyCount: 0,
                  sellCount: 0,
                  incomeCount: 0,
                  cashFlowCount: 0,
                ),
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('투자 회고'), findsOneWidget);
      expect(find.text('오늘'), findsWidgets);
      expect(find.text('주간'), findsWidgets);
      expect(find.text('월간'), findsWidgets);
      expect(find.text('오늘 회고를 만들 기록이 더 필요해요.'), findsOneWidget);
    },
  );

  testWidgets(
    'investment review page shows loading instead of stale data while switching periods',
    (tester) async {
      InvestmentReviewReport reportFor(
        InvestmentReviewPeriodType type,
        String headline,
      ) {
        final period = InvestmentReviewPeriodResolver.resolve(
          type,
          now: DateTime(2026, 5, 31),
        );
        return InvestmentReviewReport(
          period: period,
          metrics: const [],
          signals: const [],
          narrative: InvestmentReviewNarrative(
            headline: headline,
            summary: '요약입니다.',
            nextActions: const ['다음 액션입니다.'],
          ),
          aiState: const InvestmentReviewAiState.off(),
          hasEnoughData: true,
          activity: const InvestmentReviewActivitySummary(buyCount: 1),
        );
      }

      final weeklyCompleter = Completer<InvestmentReviewReport>();

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: InvestmentReviewPage(
            reportBuilderForTesting: (type) {
              if (type == InvestmentReviewPeriodType.weekly) {
                return weeklyCompleter.future;
              }
              return Future.value(reportFor(type, '오늘 회고가 준비됐어요.'));
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('오늘 회고가 준비됐어요.'), findsOneWidget);

      await tester.tap(find.text('주간'));
      await tester.pump();

      expect(find.text('오늘 회고가 준비됐어요.'), findsNothing);
      expect(find.text('투자 회고를 불러오는 중이에요.'), findsOneWidget);

      weeklyCompleter.complete(
        reportFor(InvestmentReviewPeriodType.weekly, '주간 회고가 준비됐어요.'),
      );
      await tester.pumpAndSettle();

      expect(find.text('주간 회고가 준비됐어요.'), findsOneWidget);
    },
  );

  testWidgets(
    'weekly and monthly investment reviews remain read-only reports',
    (tester) async {
      InvestmentReviewReport reportFor(InvestmentReviewPeriodType type) {
        final period = InvestmentReviewPeriodResolver.resolve(
          type,
          now: DateTime(2026, 6),
        );
        final periodName = switch (type) {
          InvestmentReviewPeriodType.today => '오늘',
          InvestmentReviewPeriodType.weekly => '주간',
          InvestmentReviewPeriodType.monthly => '월간',
        };
        return InvestmentReviewReport(
          period: period,
          metrics: [
            InvestmentReviewMetric(
              label: '$periodName 순 투자성과',
              value: '+12,000원',
            ),
          ],
          signals: [
            InvestmentReviewSignal(
              title: '$periodName 분산 점검',
              description: '비중을 확인하세요.',
            ),
          ],
          narrative: InvestmentReviewNarrative(
            headline: '$periodName 회고가 준비됐어요.',
            summary: '$periodName 자동 요약입니다.',
            nextActions: const ['다음 액션을 확인하세요.'],
          ),
          aiState: const InvestmentReviewAiState.off(),
          hasEnoughData: true,
          activity: const InvestmentReviewActivitySummary(buyCount: 1),
        );
      }

      void expectReadOnlyReport(String headline) {
        expect(find.text(headline), findsOneWidget);
        expect(find.text('주요 지표'), findsOneWidget);
        expect(find.text('리뷰 신호'), findsOneWidget);

        for (final dailyComposerOnlyLabel in [
          '성과 분석',
          '매매 복기',
          '관망 회고',
          '리스크/멘탈 점검',
          '핵심 인사이트',
          '다음 투자 계획',
          '임시 저장',
          '회고 완료',
          '오늘 성과를 만든 원인을 적어보세요.',
        ]) {
          expect(find.text(dailyComposerOnlyLabel), findsNothing);
        }
      }

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: InvestmentReviewPage(
            reportBuilderForTesting: (type) async => reportFor(type),
            dailyReviewLoaderForTesting: (_) async => null,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('성과 분석'), findsWidgets);

      await tester.tap(find.text('주간'));
      await tester.pumpAndSettle();

      expectReadOnlyReport('주간 회고가 준비됐어요.');

      await tester.tap(find.text('월간'));
      await tester.pumpAndSettle();

      expectReadOnlyReport('월간 회고가 준비됐어요.');
    },
  );

  testWidgets(
    'today investment review no-trade composer shows draft prompts and reasons',
    (tester) async {
      DateTime? loadedDate;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: InvestmentReviewPage(
            reportBuilderForTesting: (_) async =>
                todayReviewReport(headline: '오늘 관망 회고가 준비됐어요.'),
            dailyReviewLoaderForTesting: (date) async {
              loadedDate = date;
              return null;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(loadedDate, DateTime(2026, 6));
      for (final label in [
        '초안 생성됨',
        '작성 중',
        '완료',
        '자동 초안',
        '성과 분석',
        '관망 회고',
        '리스크/멘탈 점검',
        '핵심 인사이트',
        '다음 투자 계획',
        '임시 저장',
        '회고 완료',
        '수정하기',
      ]) {
        expect(find.text(label), findsWidgets);
      }
      for (final reason in [
        '원칙에 맞는 기회가 없었음',
        '목표 가격 대기',
        '현금 비중 유지',
        '추가 분석 필요',
        '변동성이 커서 관망',
        '충동 매매를 참음',
        '특별히 기록할 변화 없음',
      ]) {
        expect(find.text(reason), findsOneWidget);
      }
      expect(find.text('계획 매매'), findsNothing);
    },
  );

  testWidgets(
    'today investment review trading composer shows decision prompts and calls actions',
    (tester) async {
      DailyInvestmentReviewDraft? savedDraft;
      DateTime? completedDate;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: InvestmentReviewPage(
            reportBuilderForTesting: (_) async => todayReviewReport(
              headline: '오늘 매매 회고가 준비됐어요.',
              activity: const InvestmentReviewActivitySummary(buyCount: 1),
            ),
            dailyReviewLoaderForTesting: (_) async => dailyReviewEntry(
              status: DailyInvestmentReviewStatus.inProgress,
              mode: DailyInvestmentReviewMode.tradingDay,
            ),
            dailyReviewSaveForTesting: (draft) async {
              savedDraft = draft;
            },
            dailyReviewCompleteForTesting: (date) async {
              completedDate = date;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (final label in [
        '매매 복기',
        '계획 매매',
        '리밸런싱',
        '손절/익절 원칙',
        'FOMO',
        '소문/추천',
        '충동 매매',
        '차분함',
        '불안함',
        '원칙 준수',
      ]) {
        expect(find.text(label), findsWidgets);
      }
      expect(find.text('관망 회고'), findsNothing);

      await tester.scrollUntilVisible(
        find.text('임시 저장'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('임시 저장'));
      await tester.pumpAndSettle();

      expect(savedDraft, isNotNull);
      expect(savedDraft!.mode, DailyInvestmentReviewMode.tradingDay);

      await tester.scrollUntilVisible(
        find.text('회고 완료'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('회고 완료'));
      await tester.pumpAndSettle();

      expect(completedDate, DateTime(2026, 6));
    },
  );

  testWidgets('today investment review save success SnackBar', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: InvestmentReviewPage(
          reportBuilderForTesting: (_) async =>
              todayReviewReport(headline: '오늘 회고가 준비됐어요.'),
          dailyReviewLoaderForTesting: (_) async => null,
          dailyReviewSaveForTesting: (_) async {},
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('임시 저장'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('임시 저장'));
    await tester.pumpAndSettle();

    expect(find.text('오늘 회고를 저장했어요.'), findsOneWidget);
  });

  testWidgets(
    'today investment review save failure keeps form and shows SnackBar',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: InvestmentReviewPage(
              reportBuilderForTesting: (_) async =>
                  todayReviewReport(headline: '오늘 회고가 준비됐어요.'),
              dailyReviewLoaderForTesting: (_) async => null,
              dailyReviewSaveForTesting: (_) async {
                throw Exception('save failed');
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, '성과 기록 유지');
      await tester.scrollUntilVisible(
        find.text('임시 저장'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('임시 저장'));
      await tester.pumpAndSettle();

      expect(find.text('회고를 저장하지 못했어요. 다시 시도해 주세요.'), findsOneWidget);
      final performanceField = tester.widget<TextField>(
        find.byType(TextField).first,
      );
      expect(performanceField.controller!.text, '성과 기록 유지');
    },
  );

  testWidgets(
    'today investment review discard confirmation preserves edits when continuing',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Builder(
            builder: (context) {
              return Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => InvestmentReviewPage(
                            reportBuilderForTesting: (_) async =>
                                todayReviewReport(headline: '오늘 회고가 준비됐어요.'),
                            dailyReviewLoaderForTesting: (_) async => null,
                          ),
                        ),
                      );
                    },
                    child: const Text('회고 열기'),
                  ),
                ),
              );
            },
          ),
        ),
      );

      await tester.tap(find.text('회고 열기'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, '나가기 전 작성');
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.text('저장하지 않은 회고가 있어요'), findsOneWidget);
      expect(find.text('저장하지 않고 나가면 작성 중인 내용이 사라집니다.'), findsOneWidget);
      expect(find.text('계속 작성'), findsOneWidget);
      expect(find.text('나가기'), findsOneWidget);

      await tester.tap(find.text('계속 작성'));
      await tester.pumpAndSettle();

      expect(find.text('저장하지 않은 회고가 있어요'), findsNothing);
      final performanceField = tester.widget<TextField>(
        find.byType(TextField).first,
      );
      expect(performanceField.controller!.text, '나가기 전 작성');
    },
  );

  testWidgets(
    'today investment review asks before leaving edited composer tab',
    (tester) async {
      InvestmentReviewReport reportFor(InvestmentReviewPeriodType type) {
        return switch (type) {
          InvestmentReviewPeriodType.today => todayReviewReport(
            headline: '오늘 회고가 준비됐어요.',
          ),
          InvestmentReviewPeriodType.weekly => reviewReport('주간 회고가 준비됐어요.'),
          InvestmentReviewPeriodType.monthly => reviewReport('월간 회고가 준비됐어요.'),
        };
      }

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: InvestmentReviewPage(
            reportBuilderForTesting: (type) async => reportFor(type),
            dailyReviewLoaderForTesting: (_) async => null,
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, '탭 이동 전 작성');
      await tester.ensureVisible(find.text('주간'));
      await tester.tap(find.text('주간'));
      await tester.pumpAndSettle();

      expect(find.text('저장하지 않은 회고가 있어요'), findsOneWidget);

      await tester.tap(find.text('계속 작성'));
      await tester.pumpAndSettle();

      expect(find.text('저장하지 않은 회고가 있어요'), findsNothing);
      var performanceField = tester.widget<TextField>(
        find.byType(TextField).first,
      );
      expect(performanceField.controller!.text, '탭 이동 전 작성');
      expect(find.text('오늘 회고가 준비됐어요.'), findsOneWidget);

      await tester.ensureVisible(find.text('주간'));
      await tester.tap(find.text('주간'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('나가기'));
      await tester.pumpAndSettle();

      expect(find.text('주간 회고가 준비됐어요.'), findsOneWidget);
      expect(find.text('성과 분석'), findsNothing);
    },
  );

  testWidgets(
    'today investment review complete saves current draft before completing',
    (tester) async {
      DailyInvestmentReviewDraft? savedDraft;
      DateTime? completedDate;
      final events = <String>[];

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: InvestmentReviewPage(
              reportBuilderForTesting: (_) async =>
                  todayReviewReport(headline: '오늘 회고가 준비됐어요.'),
              dailyReviewLoaderForTesting: (_) async => null,
              dailyReviewSaveForTesting: (draft) async {
                savedDraft = draft;
                events.add('save:${draft.performanceNote}');
              },
              dailyReviewCompleteForTesting: (date) async {
                completedDate = date;
                events.add('complete');
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, '완료 직전 성과 기록');
      await tester.scrollUntilVisible(
        find.text('회고 완료'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('회고 완료'));
      await tester.pumpAndSettle();

      expect(savedDraft, isNotNull);
      expect(savedDraft!.performanceNote, '완료 직전 성과 기록');
      expect(completedDate, DateTime(2026, 6));
      expect(events, ['save:완료 직전 성과 기록', 'complete']);
    },
  );

  testWidgets(
    'today investment review complete failure keeps form and shows SnackBar',
    (tester) async {
      DailyInvestmentReviewDraft? savedDraft;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: InvestmentReviewPage(
              reportBuilderForTesting: (_) async =>
                  todayReviewReport(headline: '오늘 회고가 준비됐어요.'),
              dailyReviewLoaderForTesting: (_) async => null,
              dailyReviewSaveForTesting: (draft) async {
                savedDraft = draft;
              },
              dailyReviewCompleteForTesting: (_) async {
                throw Exception('complete failed');
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, '완료 실패 후 유지');
      await tester.scrollUntilVisible(
        find.text('회고 완료'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('회고 완료'));
      await tester.pumpAndSettle();

      expect(savedDraft, isNotNull);
      expect(savedDraft!.performanceNote, '완료 실패 후 유지');
      expect(find.text('회고를 저장하지 못했어요. 다시 시도해 주세요.'), findsOneWidget);
      final performanceField = tester.widget<TextField>(
        find.byType(TextField).first,
      );
      expect(performanceField.controller!.text, '완료 실패 후 유지');

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();

      expect(find.text('저장하지 않은 회고가 있어요'), findsNothing);
    },
  );

  testWidgets('investment review home card shows draft status and action', (
    tester,
  ) async {
    final period = InvestmentReviewPeriodResolver.resolve(
      InvestmentReviewPeriodType.today,
      now: DateTime(2026, 5, 31),
    );
    var tapped = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: InvestmentReviewHomeCard(
            reviewStatus: DailyInvestmentReviewComposerStatus.draft,
            report: InvestmentReviewReport(
              period: period,
              metrics: const [
                InvestmentReviewMetric(label: '순 투자성과', value: '+10,000원'),
              ],
              signals: const [],
              narrative: const InvestmentReviewNarrative(
                headline: '오늘은 성과 개선이 보여요.',
                summary: '순 투자성과 +10,000원 기준으로 확인했습니다.',
                nextActions: ['비중을 확인해 보세요.'],
              ),
              aiState: const InvestmentReviewAiState.off(),
              hasEnoughData: true,
              activity: const InvestmentReviewActivitySummary(
                buyCount: 0,
                sellCount: 0,
                incomeCount: 0,
                cashFlowCount: 0,
              ),
            ),
            onOpen: () {
              tapped = true;
            },
          ),
        ),
      ),
    );

    expect(find.text('오늘의 투자 회고'), findsOneWidget);
    expect(find.text('오늘 회고 초안이 준비됐어요'), findsOneWidget);
    expect(find.text('비중을 확인해 보세요.'), findsOneWidget);
    expect(find.text('오늘은 성과 개선이 보여요.'), findsNothing);
    expect(find.text('순 투자성과 +10,000원 기준으로 확인했습니다.'), findsNothing);
    expect(find.text('작성하기'), findsNothing);
    await tester.tap(find.text('오늘 회고 초안이 준비됐어요'));
    expect(tapped, isTrue);
  });

  testWidgets(
    'investment review home card shows in-progress status and action',
    (tester) async {
      var tapped = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: InvestmentReviewHomeCard(
              reviewStatus: DailyInvestmentReviewComposerStatus.inProgress,
              report: reviewReport('오늘은 성과 개선이 보여요.'),
              onOpen: () {
                tapped = true;
              },
            ),
          ),
        ),
      );

      expect(find.text('작성 중인 회고가 있어요'), findsOneWidget);
      expect(find.text('이어쓰기'), findsNothing);
      await tester.tap(find.text('작성 중인 회고가 있어요'));
      expect(tapped, isTrue);
    },
  );

  testWidgets('investment review home card shows completed status and action', (
    tester,
  ) async {
    final period = InvestmentReviewPeriodResolver.resolve(
      InvestmentReviewPeriodType.today,
      now: DateTime(2026, 5, 31),
    );
    var tapped = false;

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: InvestmentReviewHomeCard(
            reviewStatus: DailyInvestmentReviewComposerStatus.completed,
            report: InvestmentReviewReport(
              period: period,
              metrics: const [
                InvestmentReviewMetric(label: '순 투자성과', value: '+10,000원'),
              ],
              signals: const [],
              narrative: const InvestmentReviewNarrative(
                headline: '오늘은 성과 개선이 보여요.',
                summary: '순 투자성과 +10,000원 기준으로 확인했습니다.',
                nextActions: ['비중을 확인해 보세요.', '현금 비중을 점검해 보세요.', '분산을 확인하세요.'],
              ),
              aiState: const InvestmentReviewAiState.off(),
              hasEnoughData: true,
              activity: const InvestmentReviewActivitySummary(
                buyCount: 0,
                sellCount: 0,
                incomeCount: 0,
                cashFlowCount: 0,
              ),
            ),
            onOpen: () {
              tapped = true;
            },
          ),
        ),
      ),
    );

    expect(find.text('오늘의 투자 회고'), findsOneWidget);
    expect(find.text('오늘 회고 완료'), findsOneWidget);
    expect(find.text('비중을 확인해 보세요.'), findsOneWidget);
    expect(find.text('현금 비중을 점검해 보세요.'), findsNothing);
    expect(find.text('분산을 확인하세요.'), findsNothing);
    expect(find.text('보기'), findsNothing);
    await tester.tap(find.text('오늘 회고 완료'));
    expect(tapped, isTrue);
  });

  testWidgets('portfolio dashboard hides investment review by default', (
    tester,
  ) async {
    var loads = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: PortfolioDashboardPage(
          todayReviewBuilderForTesting: () async {
            loads++;
            return reviewReport('헤드라인');
          },
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(InvestmentReviewHomeCard), findsNothing);
    expect(loads, 0);
  });

  testWidgets(
    'portfolio dashboard wires in-progress investment review status',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: PortfolioDashboardPage(
            showInvestmentReview: true,
            todayReviewBuilderForTesting: () async => reviewReport('헤드라인'),
            todayReviewLoaderForTesting: (_) async => dailyReviewEntry(
              status: DailyInvestmentReviewStatus.inProgress,
              mode: DailyInvestmentReviewMode.noTradeDay,
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('작성 중인 회고가 있어요'), findsOneWidget);
      expect(find.text('이어쓰기'), findsNothing);
    },
  );

  testWidgets(
    'portfolio dashboard shows draft status when saved review status load fails',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: PortfolioDashboardPage(
            showInvestmentReview: true,
            todayReviewBuilderForTesting: () async => reviewReport('헤드라인'),
            todayReviewLoaderForTesting: (_) async {
              throw StateError('status load failed');
            },
          ),
        ),
      );
      await tester.pump();

      expect(find.text('오늘 회고 초안이 준비됐어요'), findsOneWidget);
      expect(find.text('작성하기'), findsNothing);
    },
  );

  testWidgets(
    'portfolio dashboard refreshes review status after review closes',
    (tester) async {
      var loadCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: PortfolioDashboardPage(
            showInvestmentReview: true,
            todayReviewBuilderForTesting: () async => reviewReport('헤드라인'),
            todayReviewLoaderForTesting: (_) async {
              loadCount++;
              if (loadCount == 1) return null;
              return dailyReviewEntry(
                status: DailyInvestmentReviewStatus.completed,
                mode: DailyInvestmentReviewMode.noTradeDay,
              );
            },
            investmentReviewPageBuilderForTesting: (context) {
              return Scaffold(
                body: Center(
                  child: FilledButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('닫기'),
                  ),
                ),
              );
            },
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('오늘 회고 초안이 준비됐어요'), findsOneWidget);
      expect(find.text('작성하기'), findsNothing);

      await tester.ensureVisible(find.text('오늘 회고 초안이 준비됐어요'));
      await tester.tap(find.text('오늘 회고 초안이 준비됐어요'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('닫기'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('오늘 회고 완료'), findsOneWidget);
      expect(find.text('보기'), findsNothing);
    },
  );

  testWidgets(
    'portfolio dashboard hides stale investment review while refreshing',
    (tester) async {
      final firstReport = Completer<InvestmentReviewReport>();
      final secondReport = Completer<InvestmentReviewReport>();
      DailyInvestmentReviewEntry? savedReview;
      var callCount = 0;

      Future<InvestmentReviewReport> loadTodayReview() {
        callCount++;
        return callCount == 1 ? firstReport.future : secondReport.future;
      }

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: PortfolioDashboardPage(
            showInvestmentReview: true,
            todayReviewBuilderForTesting: loadTodayReview,
            todayReviewLoaderForTesting: (_) async => savedReview,
          ),
        ),
      );

      firstReport.complete(reviewReport('헤드라인 A'));
      await tester.pump();

      expect(find.text('오늘 회고 초안이 준비됐어요'), findsOneWidget);

      savedReview = dailyReviewEntry(
        status: DailyInvestmentReviewStatus.completed,
        mode: DailyInvestmentReviewMode.noTradeDay,
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: PortfolioDashboardPage(
            dataRefreshTick: 1,
            showInvestmentReview: true,
            todayReviewBuilderForTesting: loadTodayReview,
            todayReviewLoaderForTesting: (_) async => savedReview,
          ),
        ),
      );
      await tester.pump();

      expect(find.text('오늘 회고 초안이 준비됐어요'), findsNothing);

      secondReport.complete(reviewReport('헤드라인 B'));
      await tester.pump();

      expect(find.text('오늘 회고 완료'), findsOneWidget);
    },
  );
}
