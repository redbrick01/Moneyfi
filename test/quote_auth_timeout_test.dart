import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:moneyfy/features/auth/services/auth_service.dart';
import 'package:moneyfy/features/portfolio/models/asset_item.dart';
import 'package:moneyfy/features/portfolio/services/market_data_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  testWidgets('a slow quote read keeps the saved price and the login', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    const url = 'https://moneyfy.test';
    const codec = StringCodec();
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMessageHandler('flutter/assets', (message) async {
      return codec.decodeMessage(message) == 'assets/config.json'
          ? codec.encodeMessage(
              '{"SUPABASE_URL":"$url","SUPABASE_ANON_KEY":"test-key"}',
            )
          : null;
    });
    final lateResponse = Completer<http.Response>();
    var calls = 0;
    await tester.runAsync(() async {
      final supabase = await Supabase.initialize(
        url: url,
        anonKey: 'test-key',
        authOptions: const FlutterAuthClientOptions(
          autoRefreshToken: false,
          detectSessionInUri: false,
          localStorage: EmptyLocalStorage(),
        ),
        httpClient: MockClient((request) async {
          if (request.url.path != '/functions/v1/update-holding-prices') {
            throw StateError('Unexpected request');
          }
          if (++calls == 2) return lateResponse.future;
          return http.Response(
            '{"ok":false,"error":"auth_unavailable"}',
            503,
            headers: {'content-type': 'application/json'},
          );
        }),
      );
      addTearDown(() async {
        messenger.setMockMessageHandler('flutter/assets', null);
        await supabase.dispose();
      });
      await AuthService.initialize();
      await supabase.client.auth.recoverSession(
        '{"access_token":"e30.e30.test","token_type":"bearer",'
        '"user":{"id":"owner"}}',
      );
    });
    final market = MarketDataService.instance;
    final holding = HoldingItem(
      id: 1,
      clientId: 'holding',
      name: '테스트',
      symbol: 'TEST',
      quantity: 1,
      averagePrice: 90,
      currentPrice: 100,
      note: '',
      transactions: const [],
      marketUpdatedAt: DateTime.now().toUtc().toIso8601String(),
    );
    await tester.runAsync(() async {
      await expectLater(
        market.refreshHoldingPrice(holding),
        throwsA(
          isA<FunctionException>().having((e) => e.status, 'status', 503),
        ),
      );
    });
    expect(calls, 1);
    expect(market.quoteState(holding), HoldingQuoteState.missed);
    final check = expectLater(
      market.refreshHoldingPrice(holding),
      throwsA(isA<TimeoutException>()),
    );
    for (var i = 0; i < 50 && calls < 2; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(calls, 2);
    await tester.pump(const Duration(seconds: 20));
    await check;
    lateResponse.complete(
      http.Response(
        '{"ok":true,"prices":[{"client_id":"holding","current_price":999}]}',
        200,
        headers: {'content-type': 'application/json'},
      ),
    );
    await tester.pump();
    expect(calls, 2);
    expect(AuthService.currentUser?.id, 'owner');
    expect(market.quoteState(holding), HoldingQuoteState.missed);
  });
}
