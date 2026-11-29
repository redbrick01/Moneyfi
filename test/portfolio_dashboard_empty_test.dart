import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneyfy/components/buttons/app_buttons.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/design_system/app_theme.dart';
import 'package:moneyfy/features/portfolio/screens/portfolio_dashboard_page.dart';

void main() {
  testWidgets('empty dashboard keeps the summary and one add-assets button', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync('moneyfy_dashboard_');
    const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      pathProvider,
      (_) async => directory.path,
    );
    addTearDown(() async {
      await AppDatabase.instance.close();
      messenger.setMockMethodCallHandler(pathProvider, null);
      directory.deleteSync(recursive: true);
    });

    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: const PortfolioDashboardPage(),
        ),
      );
      final emptyAssets = find.text('자산이 아직 없어요');
      for (
        var attempt = 0;
        attempt < 60 &&
            (emptyAssets.evaluate().isEmpty ||
                find.text('총 자산').evaluate().isEmpty);
        attempt++
      ) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
        await tester.pump();
      }

      expect(find.text('총 자산'), findsOneWidget);
      expect(find.text('₩0'), findsWidgets);
      expect(emptyAssets, findsOneWidget);
      expect(find.widgetWithText(AppPrimaryButton, '자산 추가'), findsOneWidget);
      expect(find.text('자산을 추가해 시작해요'), findsNothing);
    });
  });
}
