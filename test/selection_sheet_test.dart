import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneyfy/components/forms/form_design.dart';
import 'package:moneyfy/components/panels/app_sheet_surface.dart';
import 'package:moneyfy/design_system/app_theme.dart';

void main() {
  testWidgets('scrolling options leaves the area above the sheet unchanged', (
    tester,
  ) async {
    final screen = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: screen,
        child: MaterialApp(
          theme: AppTheme.light,
          home: Scaffold(
            body: Center(
              child: MoneyfySelectionField<int>(
                label: '계좌·종목',
                trigger: const Text('선택'),
                options: [
                  for (var i = 0; i < 50; i++)
                    MoneyfySelectionOption(value: i, title: '종목 $i'),
                ],
                value: 0,
                onChanged: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('선택'));
    await tester.pumpAndSettle();
    final top = tester.getTopLeft(find.byType(AppSheetSurface)).dy.floor();

    Future<Uint8List> backdrop() async {
      final boundary =
          screen.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = boundary.toImageSync();
      final data = await tester.runAsync(() => image.toByteData());
      final bytes = data!.buffer.asUint8List(0, image.width * top * 4);
      image.dispose();
      return bytes;
    }

    final before = await backdrop();
    await tester.drag(find.byType(ListView), const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(find.text('종목 0').hitTestable(), findsNothing);
    final after = await backdrop();
    var changed = 0;
    for (var i = 0; i < before.length; i++) {
      if (before[i] != after[i]) changed++;
    }
    expect(changed, 0);
  });
}
