import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/design_system/app_theme.dart';
import 'package:moneyfy/features/portfolio/screens/forms/asset_form_page.dart';

void main() {
  testWidgets('saving a new asset creates its default cash accounts', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync(
      'moneyfy_asset_form_',
    );
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => directory.path);
    final db = AppDatabase.instance;
    addTearDown(() async {
      await db.close();
      messenger.setMockMethodCallHandler(channel, null);
      directory.deleteSync(recursive: true);
    });

    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        navigatorKey: navigator,
        home: const Scaffold(),
      ),
    );

    const expectedCurrencies = {
      '주식': ['KRW', 'USD'],
      '펀드': ['KRW', 'USD'],
      '코인': ['KRW'],
      '현금': ['KRW', 'USD'],
      '기타': ['KRW', 'USD'],
    };
    for (final entry in expectedCurrencies.entries) {
      await tester.runAsync(() async {
        final result = navigator.currentState!.push<bool>(
          MaterialPageRoute(builder: (_) => const AssetFormPage()),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(InkWell, entry.key));
        await tester.pump();

        await tester.tap(find.text('저장'));
        expect(await result.timeout(const Duration(seconds: 10)), isTrue);

        final asset = (await db.fetchAssets()).singleWhere(
          (asset) => asset.assetType == entry.key,
        );
        expect(
          asset.holdings.map((account) => account.currencyCode),
          entry.value,
        );
        for (final account in asset.holdings) {
          expect(account.isCashLike, isTrue);
          expect(account.quantity, 0);
        }
        await tester.pumpAndSettle();
      });
      expect(tester.takeException(), isNull);
    }
  });
}
