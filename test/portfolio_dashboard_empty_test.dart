import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneyfy/components/buttons/app_buttons.dart';
import 'package:moneyfy/components/icons/app_icon_button.dart';
import 'package:moneyfy/components/panels/app_inner_panel.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/design_system/app_theme.dart';
import 'package:moneyfy/design_system/spec.dart';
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
      expect(find.text('정렬'), findsNothing);
      expect(
        find.descendant(
          of: find.byTooltip('정렬'),
          matching: find.byIcon(VisualSpec.icon.sort),
        ),
        findsOneWidget,
      );
    });

    expect(find.text('비교할 자산 기록이 아직 없어요.'), findsNothing);
    expect(find.byTooltip('자산 증감 기준'), findsNothing);
    expect(find.text('포트폴리오 진단'), findsNothing);
    expect(find.textContaining('첫 자산군을 만들고'), findsNothing);
    expect(find.byType(AppExpandIconButton), findsNothing);
    expect(find.text('전일 대비 증감'), findsNothing);
    expect(find.text('전월 대비 증감'), findsNothing);

    final sortButton = find.byTooltip('정렬');
    final addButton = find.byTooltip('자산 추가');
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final width in [360.0, 390.0, 430.0]) {
      await tester.binding.setSurfaceSize(Size(width, 800));
      await tester.pumpAndSettle();
      final panel = find.widgetWithText(AppInnerPanel, '평가 손익');
      final total = find.text('₩0').first;
      final badge = find.text('USD/KRW -');
      expect(
        tester.getCenter(badge).dy,
        closeTo(tester.getCenter(find.text('총 자산')).dy, 1),
      );
      expect(
        tester.getCenter(badge).dx,
        greaterThan(tester.getCenter(panel).dx),
      );
      expect(
        tester.getTopRight(total).dx,
        closeTo(tester.getTopRight(panel).dx, 1),
      );
      expect(
        tester.getTopRight(total).dy,
        greaterThan(tester.getBottomRight(badge).dy),
      );
      expect(
        tester.getBottomRight(total).dy,
        lessThan(tester.getTopRight(panel).dy),
      );
      await tester.ensureVisible(sortButton);
      for (final (button, glyph) in [
        (sortButton, VisualSpec.icon.sort),
        (addButton, VisualSpec.icon.add),
      ]) {
        final icon = find.descendant(of: button, matching: find.byIcon(glyph));
        expect(tester.widget<Icon>(icon).size, VisualSpec.icon.sizeSmall);
        expect(
          tester.getSize(button).shortestSide,
          greaterThanOrEqualTo(VisualSpec.icon.minTapTarget),
        );
      }
      expect(tester.getCenter(sortButton).dy, tester.getCenter(addButton).dy);
      expect(tester.takeException(), isNull);
    }
  });
}
