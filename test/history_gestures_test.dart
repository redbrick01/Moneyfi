import 'package:flutter/gestures.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:moneyfy/components/charts/history_gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneyfy/components/charts/value_history_card.dart';
import 'package:moneyfy/design_system/app_theme.dart';

void main() {
  testWidgets('only the first chart with data shows zoom instructions', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    Future<void> open(int id, bool hasPoints) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: HistoryGestures(
              key: ValueKey(id),
              label: '3개월',
              hasPoints: hasPoints,
              onZoom: (_) {},
              onPan: (_) {},
              onReset: () {},
              child: const SizedBox(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    final hint = find.text('좌우로 밀어 확대·축소');
    await open(1, false);
    expect(hint, findsNothing);
    await open(1, true);
    expect(hint, findsOneWidget);
    await open(2, true);
    expect(hint, findsNothing);
    expect(find.byIcon(Icons.swap_horiz_rounded), findsOneWidget);
  });

  testWidgets('pinch, pan, range swipe, reset and vertical page scroll', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final requests = <DateTime>[];
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: SingleChildScrollView(
            controller: scroll,
            child: Column(
              children: [
                ValueHistoryCard(
                  title: '시세',
                  valueLabel: '종가',
                  chartLabel: '가격 차트',
                  through: DateTime.utc(2026, 6, 30),
                  sourceKey: 'test',
                  interactiveRange: true,
                  loadPoints: (from, through, _, _) async {
                    requests.add(from);
                    return [
                      for (var i = 0; i <= through.difference(from).inDays; i++)
                        HistoryPoint(
                          date: from.add(Duration(days: i)),
                          value: i + 1.0,
                        ),
                    ];
                  },
                ),
                const SizedBox(height: 1000),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('좌우로 밀어 확대·축소'), findsOneWidget);
    final plot = find.bySemanticsLabel('가격 차트');
    for (final month in ['2026.04', '2026.05', '2026.06']) {
      expect(find.text(month), findsOneWidget);
      expect(
        tester.getTopLeft(find.text(month)).dy,
        greaterThan(tester.getBottomLeft(plot).dy),
      );
    }
    expect(find.text('2026.03'), findsNothing);
    final may = find.byKey(const ValueKey('time-grid-2026.05'));
    Color gridColor(Finder line) =>
        (tester.widget<Positioned>(line).child as ColoredBox).color;
    final monthColor = gridColor(may);
    double mayX() => tester.getCenter(may).dx;
    final rect = tester.getRect(plot);
    // May 1 is 32 sessions after March 30 in this daily fixture.
    expect(mayX(), closeTo(rect.left + rect.width * 32 / 92, 0.5));
    final initialX = mayX();
    await tester.drag(plot, Offset(rect.width * 10 / 93, 0));
    await tester.pumpAndSettle();
    expect(mayX(), closeTo(initialX + rect.width * 10 / 92, 0.5));
    expect(tester.getCenter(find.text('2026.05')).dx, closeTo(mayX(), 0.5));
    await tester.tapAt(Offset(mayX(), rect.center.dy));
    await tester.pump();
    expect(find.text('2026-05-01 종가'), findsOneWidget);
    await tester.drag(plot, Offset(-rect.width * 15 / 92, 0));
    await tester.pumpAndSettle();
    expect(mayX(), closeTo(initialX, 0.5));
    final center = tester.getCenter(plot);
    final zoom = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await zoom.panZoomStart(center);
    await zoom.panZoomUpdate(center, scale: 1.2);
    await zoom.panZoomEnd();
    await tester.pumpAndSettle();
    expect(mayX(), closeTo(rect.left + rect.width * 17 / 77, 0.5));
    await zoom.panZoomStart(center);
    await zoom.panZoomUpdate(center, scale: 1 / 1.2);
    await zoom.panZoomEnd();
    await tester.pumpAndSettle();
    expect(mayX(), closeTo(initialX, 0.5));
    final left = await tester.startGesture(
      center - const Offset(40, 0),
      pointer: 1,
    );
    final right = await tester.startGesture(
      center + const Offset(40, 0),
      pointer: 2,
    );
    await left.moveBy(const Offset(-40, 0));
    await right.moveBy(const Offset(40, 0));
    await left.up();
    await right.up();
    await tester.pumpAndSettle();
    expect(find.text('47일'), findsOneWidget);
    final dayTicks = find.byWidgetPredicate(
      (w) => w is Text && RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(w.data ?? ''),
    );
    expect(dayTicks.evaluate().length, greaterThan(1));
    final beforePan = tester
        .widgetList<Text>(dayTicks)
        .map((t) => t.data)
        .toList();
    final boundary = find.byKey(const ValueKey('time-grid-2026-06-01'));
    expect(gridColor(boundary), monthColor);
    final day = beforePan.firstWhere((label) => !label!.endsWith('-01'));
    expect(
      gridColor(find.byKey(ValueKey('time-grid-$day'))).a,
      lessThan(monthColor.a),
    );
    await tester.drag(plot, const Offset(190, 0));
    await tester.pumpAndSettle();
    expect(
      tester.widgetList<Text>(dayTicks).map((t) => t.data),
      isNot(equals(beforePan)),
    );
    expect(find.textContaining('최근 종가'), findsNothing);
    expect(requests, hasLength(1));
    expect(find.text('좌우로 밀어 확대·축소'), findsNothing);
    final strip = find.byIcon(Icons.swap_horiz_rounded);
    final mouse = await tester.startGesture(
      tester.getCenter(find.text('47일')),
      kind: PointerDeviceKind.mouse,
    );
    await mouse.moveBy(const Offset(140, 0));
    await mouse.up();
    await tester.pumpAndSettle();
    expect(find.text('47일'), findsNothing);
    await tester.tap(strip);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(strip);
    await tester.pumpAndSettle();
    expect(find.text('3개월'), findsOneWidget);
    expect(find.text('2026.06'), findsOneWidget);
    expect(find.text('2026-06-30'), findsNothing);
    expect(requests, hasLength(1));
    await tester.drag(plot, const Offset(0, -120));
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(0));
    scroll.jumpTo(0);
    await tester.pumpAndSettle();
    final pad = await tester.createGesture(kind: PointerDeviceKind.trackpad);
    await pad.panZoomStart(center);
    await pad.panZoomUpdate(center, scale: 0.001);
    await pad.panZoomEnd();
    await tester.pumpAndSettle();
    expect(find.text('2020.01'), findsOneWidget);
    expect(find.text('2022.01'), findsOneWidget);
    final months = find.byWidgetPredicate(
      (w) => w is Text && RegExp(r'^\d{4}\.\d{2}$').hasMatch(w.data ?? ''),
    );
    final wide = months.evaluate().length;
    expect(wide, greaterThan(3));
    // The test font is square, so each seven-character month needs 93px.
    await tester.binding.setSurfaceSize(const Size(414, 740));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpAndSettle();
    final narrow = months.evaluate().length;
    expect(narrow, lessThan(wide));
    expect(narrow, greaterThanOrEqualTo(2));
    for (var i = 1; i < narrow; i++) {
      expect(
        tester.getTopRight(months.at(i - 1)).dx,
        lessThan(tester.getTopLeft(months.at(i)).dx),
      );
    }
    await tester.binding.setSurfaceSize(const Size(320, 740));
    await tester.pumpAndSettle();
    expect(find.text('2020.01'), findsOneWidget);
    expect(find.text('2025.01'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('month grid follows first trading session after a holiday', (
    tester,
  ) async {
    final end = DateTime.utc(2026, 3, 24);
    final first = HistoryPeriod.quarter.startAt(end);
    final sessions = [
      for (var d = first; !d.isAfter(end); d = d.add(const Duration(days: 1)))
        if (d.weekday <= DateTime.friday && d != DateTime.utc(2026, 1, 1)) d,
    ];
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light,
        home: Scaffold(
          body: ValueHistoryCard(
            title: '시세',
            valueLabel: '종가',
            chartLabel: '가격 차트',
            interactiveRange: true,
            sourceKey: 'holidays',
            through: end,
            loadPoints: (_, _, _, _) async => [
              for (final date in sessions) HistoryPoint(date: date, value: 100),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final plot = tester.getRect(find.bySemanticsLabel('가격 차트'));
    for (final date in [DateTime.utc(2026, 1, 2), DateTime.utc(2026, 2, 2)]) {
      final label = date
          .toIso8601String()
          .substring(0, 7)
          .replaceFirst('-', '.');
      final line = find.byKey(ValueKey('time-grid-$label'));
      final x = tester.getCenter(line).dx;
      expect(
        x,
        closeTo(
          plot.left +
              plot.width * sessions.indexOf(date) / (sessions.length - 1),
          0.5,
        ),
      );
      await tester.tapAt(Offset(x, plot.center.dy));
      await tester.pump();
      expect(
        find.text('${date.toIso8601String().substring(0, 10)} 종가'),
        findsOneWidget,
      );
    }
  });
}
