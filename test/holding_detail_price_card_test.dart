import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneyfy/design_system/app_theme.dart';
import 'package:moneyfy/features/portfolio/models/market_snapshot.dart';
import 'package:moneyfy/features/portfolio/screens/holding_detail_page.dart';
import 'package:moneyfy/features/portfolio/services/market_instrument_search.dart';
import 'package:moneyfy/features/portfolio/widgets/holding_price_history_card.dart';

void main() {
  testWidgets('price card stays visible while the detail quote is pending', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMessageHandler('flutter/assets', (message) async {
      const codec = StringCodec();
      return codec.decodeMessage(message) == 'assets/config.json'
          ? codec.encodeMessage('{}')
          : null;
    });
    addTearDown(() => messenger.setMockMessageHandler('flutter/assets', null));
    final result = MarketSearchResult.fromCatalog([
      'KOSPI',
      '005930',
      '삼성전자',
      '',
      '주식',
    ]);
    final fallback = HoldingMarketSnapshot.fallback(result.asMarketQuote());
    final pending = Completer<HoldingMarketSnapshot>();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: HoldingDetailPage.market(
          result: result,
          initialReads: (
            watch: Stopwatch()..start(),
            stored: Future.value(fallback),
            latest: pending.future,
          ),
        ),
      ),
    );

    final card = find.byType(HoldingPriceHistoryCard);
    expect(card, findsOneWidget);
    final original = tester.element(card);
    final range = find.text('3개월');
    expect(range, findsOneWidget);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.element(card), same(original));

    pending.complete(fallback);
    await tester.pump();
    await tester.pump();
    expect(tester.element(card), same(original));
    expect(range, findsOneWidget);
  });
}
