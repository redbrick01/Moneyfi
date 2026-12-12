import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/navigation/moneyfy_navigation.dart';
import 'package:moneyfy/navigation/moneyfy_routes.dart';
import 'package:moneyfy/widgets/app_refresh_indicator.dart';
import 'package:moneyfy/design_system/app_theme.dart';
import 'package:moneyfy/features/auth/services/auth_service.dart';
import 'package:moneyfy/features/portfolio/screens/asset_detail_page.dart';
import 'package:moneyfy/features/portfolio/screens/holding_detail_page.dart';
import 'package:moneyfy/features/portfolio/services/market_instrument_search.dart';
import 'package:moneyfy/features/portfolio/services/market_data_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  testWidgets('reopened stock details paint saved data and then fresh data', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    const url = 'https://moneyfy.test';
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final directory = Directory.systemTemp.createTempSync('stock-quote-');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => directory.path);
    messenger.setMockMessageHandler('flutter/assets', (message) async {
      const codec = StringCodec();
      return codec.decodeMessage(message) == 'assets/config.json'
          ? codec.encodeMessage(
              '{"SUPABASE_URL":"$url","SUPABASE_ANON_KEY":"test-key"}',
            )
          : null;
    });
    const owner = 'restart-test';
    String identity(String symbol) =>
        'moneyfy://market/$owner/stock_details?symbol=$symbol';
    await tester.runAsync(() async {
      final file = File('${directory.path}/moneyfy.sqlite');
      final previous = AppDatabase.forTesting(NativeDatabase(file));
      final savedAt = DateTime.now().subtract(const Duration(days: 3));
      const saved = {
        'ok': true,
        'output': {'stck_prpr': '12345'},
      };
      for (var i = 0; i < 5; i++) {
        await previous.saveStockQuote(identity('10000$i'), saved, savedAt);
      }
      final assetId = await previous.createAsset(
        assetType: '주식',
        title: '계좌',
        alias: '',
        hidden: false,
        currencyCode: 'KRW',
        value: '',
        change: '',
        icon: Icons.wallet,
        quantityLabel: '',
        quantityValue: '',
        averageLabel: '',
        averageValue: '',
        note: '',
      );
      final id = await previous.createHolding(
        assetId: assetId,
        name: '보유 주식',
        symbol: '123456',
        currencyCode: 'KRW',
        exchangeCode: '',
        quantity: 1,
        averagePrice: 10000,
        currentPrice: 11000,
        note: '',
      );
      final selected = (await previous.fetchHoldingById(id))!;
      await previous.saveStockQuote(identity(selected.symbol), saved, savedAt);
      await previous.close();
      final requests = <String>[];
      Completer<void>? manualQuote;
      var storedReads = 0;
      final supabase = await Supabase.initialize(
        url: url,
        anonKey: 'test-key',
        authOptions: const FlutterAuthClientOptions(
          autoRefreshToken: false,
          detectSessionInUri: false,
          localStorage: EmptyLocalStorage(),
        ),
        httpClient: MockClient((request) async {
          if (request.url.path.endsWith('get_latest_equity_research_report')) {
            return http.Response(
              '{}',
              200,
              request: request,
              headers: {'content-type': 'application/json'},
            );
          }
          if (request.url.path.endsWith('get-user-company-news-summaries')) {
            return http.Response(
              '{"ok":true,"items":[]}',
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          final body = jsonDecode(request.body) as Map;
          if (body['mode'] == 'read') {
            storedReads++;
            return http.Response('{"ok":true,"prices":[]}', 200,
                headers: {'content-type': 'application/json'});
          }
          if (body['mode'] == 'stock_details') {
            requests.add(body['symbol'] as String);
            if (manualQuote != null && body['symbol'] == selected.symbol) {
              await manualQuote.future;
              return http.Response('{"ok":true,"output":{"stck_prpr":"34567"}}', 200,
                  headers: {'content-type': 'application/json'});
            }
            await Future<void>.delayed(
              Duration(
                milliseconds: body['symbol'] == selected.symbol ? 5000 : 250,
              ),
            );
            return http.Response(
              '{"ok":true,"output":{"stck_prpr":"23456"}}',
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            '{"ok":true,"output2":[]}',
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(() async {
        await AppDatabase.instance.close();
        await supabase.dispose();
        messenger.setMockMethodCallHandler(channel, null);
        messenger.setMockMessageHandler('flutter/assets', null);
        directory.deleteSync(recursive: true);
      });
      await AuthService.initialize();
      await supabase.client.auth.recoverSession(
        '{"access_token":"e30.e30.test","token_type":"bearer","user":{"id":"$owner"}}',
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => context.openHoldingDetail(
                  HoldingDetailRouteArgs(
                    holdingId: id,
                    holdingClientId: selected.clientId,
                    initialHolding: selected,
                  ),
                ),
                child: Text(selected.name),
              ),
            ),
          ),
        ),
      );
      final tapTime = Stopwatch()..start();
      await tester.tap(find.text(selected.name));
      await tester.pump();
      Future<int> waitForPrice(String price) async {
        while (find.text(price).evaluate().isEmpty &&
            tapTime.elapsedMilliseconds < 12000) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
          await tester.pump(const Duration(milliseconds: 10));
        }
        expect(find.text(price), findsWidgets);
        return tapTime.elapsedMilliseconds;
      }

      final cachedMs = await waitForPrice('₩12,345');
      final freshMs = await waitForPrice('₩23,456');
      expect(cachedMs, lessThan(5000));
      expect(requests.where((symbol) => symbol == selected.symbol).length, 1);
      debugPrint(
        'Holding tap (5s upstream): saved=${cachedMs}ms fresh=${freshMs}ms',
      );
      manualQuote = Completer<void>();
      var refreshDone = false;
      final refresh = tester.widget<AppRefreshIndicator>(find.byType(AppRefreshIndicator)).onRefresh();
      refresh.then((_) => refreshDone = true);
      var canSync = false;
      final waiting = MarketDataService.instance
          .waitForForegroundStockQuote()
          .then((_) => canSync = true);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      await tester.pump();
      expect(storedReads, 1);
      expect(refreshDone, isFalse);
      expect(canSync, isFalse);
      manualQuote.complete();
      await waiting;
      expect(canSync, isTrue);
      for (var i = 0; !refreshDone && i < 200; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
        await tester.pump();
      }
      expect(refreshDone, isTrue);
      expect(find.text('₩34,567'), findsWidgets);
      manualQuote = null;
      await tester.pumpWidget(const SizedBox.shrink());
      final hits = <int>[], misses = <int>[], refreshed = <int>[];
      for (var i = 0; i < 5; i++) {
        for (final hit
            in i.isEven != const bool.fromEnvironment('MISS_FIRST')
                ? [true, false]
                : [false, true]) {
          final symbol = '${hit ? 1 : 2}0000$i';
          final instrument = MarketSearchResult.fromCatalog([
            'KOSPI',
            symbol,
            '테스트',
            '',
            '주식',
          ]);
          await tester.pumpWidget(const SizedBox.shrink());
          final watch = Stopwatch()..start();
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.light,
              home: HoldingDetailPage.market(result: instrument),
            ),
          );
          Future<int> untilPrice(String text) async {
            while (find.text(text).evaluate().isEmpty &&
                watch.elapsedMilliseconds < 4000) {
              await Future<void>.delayed(const Duration(milliseconds: 2));
              await tester.pump();
            }
            expect(find.text(text), findsWidgets);
            return watch.elapsedMicroseconds;
          }

          if (hit) hits.add(await untilPrice('₩12,345'));
          final fresh = await untilPrice('₩23,456');
          (hit ? refreshed : misses).add(fresh);
          final stored = await AppDatabase.instance.readStockQuote(
            identity(symbol),
          );
          expect(stored?['output']['stck_prpr'], '23456');
          expect(requests.where((s) => s == symbol).length, 1);
        }
      }
      debugPrint(
        'Stock detail widget timings (microseconds): misses=$misses hits=$hits refreshed=$refreshed',
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await MarketDataService.instance.clearLocalCache();
      await AppDatabase.instance.saveStockQuote(identity(selected.symbol), saved, savedAt);
      manualQuote = Completer<void>();
      for (var i = 0; i < 20; i++) {
        await AppDatabase.instance.createHolding(
          assetId: assetId,
          name: '스크롤 종목 $i',
          symbol: '3000${i.toString().padLeft(2, '0')}',
          currencyCode: 'KRW',
          exchangeCode: '',
          quantity: 1,
          averagePrice: 10000,
          currentPrice: 11000,
          note: '',
        );
      }
      final initialRequests = requests.length;
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(MaterialApp(
        theme: AppTheme.light,
        home: AssetDetailPage(assetId: assetId),
      ));
      Future<void> waitForText(String text) async {
        for (var i = 0; find.text(text).evaluate().isEmpty && i < 300; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
        }
        expect(find.text(text), findsWidgets);
      }
      await waitForText('시세');
      await tester.ensureVisible(find.text('시세'));
      Future<void> waitForRequest(String symbol) async {
        for (var i = 0; !requests.skip(initialRequests).contains(symbol) && i < 300; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
        }
        expect(requests.skip(initialRequests), contains(symbol));
      }
      await waitForRequest(selected.symbol);
      await waitForRequest('300000');
      expect(requests.skip(initialRequests), isNot(contains('300019')));
      await tester.tap(find.text('시세'));
      await tester.pump();
      expect(find.text('₩12,345'), findsWidgets);
      expect(find.textContaining('조회 '), findsNothing);
      manualQuote.complete();
      await waitForText('₩34,567');
      expect(find.text('₩12,345'), findsNothing);
      expect(requests.skip(initialRequests).where((s) => s == selected.symbol), hasLength(1));
      expect(requests.skip(initialRequests), isNot(contains('300019')));
      await tester.ensureVisible(find.text('스크롤 종목 19'));
      await waitForRequest('300019');
      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
