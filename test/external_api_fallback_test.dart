import 'package:drift/native.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneyfy/features/analysis/services/company_news_summary_service.dart';
import 'package:moneyfy/features/analysis/services/market_news_summary_service.dart';
import 'package:moneyfy/features/portfolio/services/portfolio_diagnosis_service.dart';
import 'package:moneyfy/widgets/market_news_summary_card.dart';

void main() {
  group('external API fallback payloads', () {
    test(
      'market news fallback renders report body without overall assessment',
      () {
        final response =
            MarketNewsSummaryService.buildFallbackSummaryForTesting();

        final summary = MarketNewsSummary.fromJson(
          response.summary,
          model: response.model,
          newsCount: response.newsCount,
          updatedAt: response.updatedAt,
        );

        expect(response.found, isTrue);
        expect(response.model, 'fallback-local');
        expect(summary.marketSummary.trim(), isEmpty);
        expect(summary.issues, isNotEmpty);
        expect(summary.issues.first.summary.trim(), isNotEmpty);
        expect(response.summary, isNot(contains('overall_assessment')));
      },
    );

    test(
      'market news cache expires so normal fetch can reach remote again',
      () {
        final now = DateTime.parse('2026-05-24T12:00:00');
        final staleSummary = MarketNewsSummaryResponse(
          category: 'general',
          found: true,
          summary: const {'market_summary': 'old'},
          cachedAt: DateTime.parse('2026-05-21T12:00:00').toIso8601String(),
        );
        final freshSummary = MarketNewsSummaryResponse(
          category: 'general',
          found: true,
          summary: const {'market_summary': 'fresh'},
          cachedAt: DateTime.parse('2026-05-24T08:00:00').toIso8601String(),
        );

        expect(
          MarketNewsSummaryService.isFreshCachedSummaryForTesting(
            staleSummary,
            now,
          ),
          isFalse,
        );
        expect(
          MarketNewsSummaryService.isFreshCachedSummaryForTesting(
            freshSummary,
            now,
          ),
          isTrue,
        );
      },
    );

    test('company news fallback creates visible stock and coin items', () {
      final items = CompanyNewsSummaryService.buildFallbackSummariesForTesting({
        'AAPL': '주식',
        'BTC': '코인',
        'USD': '현금',
      });

      expect(items.map((item) => item.symbol), containsAll(['AAPL', 'BTC']));
      expect(items.any((item) => item.symbol == 'USD'), isFalse);
      for (final item in items) {
        expect(item.found, isTrue);
        expect(item.hasKnownAssetType, isTrue);
        expect(item.model, 'fallback-local');
        expect('${item.summary?['company_summary'] ?? ''}'.trim(), isNotEmpty);
        expect(item.summary?['issues'], isA<List>());
      }
    });

    test('company news cache expires per saved cache timestamp', () {
      final now = DateTime.parse('2026-05-24T12:00:00');
      final staleItems = [
        CompanyNewsSummaryItem(
          symbol: 'AAPL',
          found: true,
          assetType: '주식',
          summary: const {'company_summary': 'old'},
          cachedAt: DateTime.parse('2026-05-21T12:00:00').toIso8601String(),
        ),
      ];
      final freshItems = [
        CompanyNewsSummaryItem(
          symbol: 'AAPL',
          found: true,
          assetType: '주식',
          summary: const {'company_summary': 'fresh'},
          cachedAt: DateTime.parse('2026-05-24T08:00:00').toIso8601String(),
        ),
      ];

      expect(
        CompanyNewsSummaryService.areFreshCachedSummariesForTesting(
          staleItems,
          now,
        ),
        isFalse,
      );
      expect(
        CompanyNewsSummaryService.areFreshCachedSummariesForTesting(
          freshItems,
          now,
        ),
        isTrue,
      );
    });

    test(
      'only a new AI response counts as generated and failures preserve the saved time',
      () async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        addTearDown(db.close);
        final at = DateTime.now().toUtc().subtract(const Duration(hours: 2));
        Map<String, dynamic>? response;
        var calls = 0;
        final service = PortfolioDiagnosisService.forTesting(db, (_) async {
          calls++;
          return response;
        });
        Future<DiagnosisOutcome> request() => service.fetchDiagnosis(
          portfolioInput: const {},
          forceRefresh: true,
        );
        expect((await request()).entry, isNull);
        Map<String, dynamic> payload(
          DateTime time, {
          bool cached = false,
          bool fallback = false,
        }) => {
          'ok': true,
          'meta': {
            'cache_hit': cached,
            'used_fallback': fallback,
            'portfolio_matched': true,
          },
          'generated_at': time.toIso8601String(),
          'diagnosis': {
            'summary': '저장된 설명',
            'analysis_source': fallback
                ? 'fallback_rule_based'
                : 'openai_model',
          },
        };
        response = payload(at, cached: true);
        expect((await request()).source, DiagnosisSource.serverCache);
        expect(
          (await service.fetchCachedDiagnosis(
            portfolioInput: const {},
          ))!.cachedAt,
          at,
        );
        expect(
          (await service.fetchDiagnosis(portfolioInput: const {})).source,
          DiagnosisSource.localCache,
        );
        expect(calls, 2);
        expect(
          await service.fetchCachedDiagnosis(
            portfolioInput: const {'holding_count': 2},
          ),
          isNull,
        );
        response = payload(at, cached: true);
        (response['meta'] as Map).remove('portfolio_matched');
        expect((await request()).source, DiagnosisSource.failed);
        response = payload(at.subtract(const Duration(days: 3)));
        expect((await request()).source, DiagnosisSource.failed);
        for (final bad in [
          null,
          <String, dynamic>{'ok': false},
          payload(DateTime.now(), fallback: true),
        ]) {
          response = bad;
          final failed = await request();
          expect(failed.source, DiagnosisSource.failed);
          expect(failed.entry!.cachedAt, at);
          expect(
            (await service.fetchCachedDiagnosis(
              portfolioInput: const {},
            ))!.cachedAt,
            at,
          );
        }
        response = payload(at.add(const Duration(hours: 1)));
        expect((await request()).source, DiagnosisSource.generated);
        response = payload(at, cached: true);
        expect((await request()).source, DiagnosisSource.localCache);
        expect(
          (await service.fetchCachedDiagnosis(
            portfolioInput: const {},
          ))!.cachedAt,
          at.add(const Duration(hours: 1)),
        );
      },
    );
  });
}
