import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneyfy/components/forms/form_design.dart';
import 'package:moneyfy/components/section_card.dart';
import 'package:moneyfy/design_system/app_theme.dart';
import 'package:moneyfy/ui_scaffold/app_page_scaffold.dart';
import 'package:moneyfy/widgets/moneyfy_ui.dart';

void main() {
  Future<void> render(WidgetTester tester, double width, Widget page) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = Size(width, 844);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(theme: AppTheme.light, home: page));
    await tester.pumpAndSettle();
  }

  testWidgets('both page headers align with regular and dense card text', (
    tester,
  ) async {
    const first = SectionCard(title: 'Summary', child: Text('Value'));
    const second = SectionCard(
      title: 'History',
      dense: true,
      child: Text('Entry'),
    );
    for (final width in [360.0, 390.0, 430.0, 1024.0]) {
      for (final page in <Widget>[
        const AppPageScaffold(title: 'Page', body: first),
        const MoneyfyPage(title: 'Page', children: [second]),
      ]) {
        await render(tester, width, page);
        final card = tester.getRect(find.byType(SectionCard));
        final title = tester.getRect(find.text('Page'));
        final heading = tester.getRect(
          find.text(page is MoneyfyPage ? 'History' : 'Summary'),
        );
        final body = tester.getRect(
          find.text(page is MoneyfyPage ? 'Entry' : 'Value'),
        );
        expect(card.left, width <= 430 ? 16 : 24);
        expect(card.top - title.bottom, 24);
        expect(heading.left - card.left, 16);
        expect(title.left, heading.left);
        expect(body.left, heading.left);
        expect(body.top - heading.bottom, 8);
      }
    }
  });

  testWidgets(
    'plain and card form sections share a text edge and have one gap',
    (tester) async {
      final input = TextEditingController();
      addTearDown(input.dispose);
      for (final width in [360.0, 390.0, 430.0, 1024.0]) {
        await render(
          tester,
          width,
          MoneyfyFormScaffold(
            title: 'Form',
            actionLabel: 'Save',
            isSaving: false,
            onSave: () {},
            children: [
              const MoneyfyFormSection(
                title: 'Group',
                inCard: true,
                child: Text('Choice'),
              ),
              MoneyfyFormSection(
                title: 'Details',
                child: MoneyfyFormField(label: 'Label', controller: input),
              ),
            ],
          ),
        );
        final card = tester.getRect(find.byType(SectionCard));
        final heading = tester.getRect(find.text('Details'));
        final label = tester.getRect(find.text('Label').first);
        final field = tester.getRect(find.byType(TextField));
        expect(heading.top - card.bottom, 24);
        expect(label.top - heading.bottom, 8);
        expect(field.top - label.bottom, 8);
        for (final finder in [
          find.text('Form'),
          find.text('Group'),
          find.text('Choice'),
          find.text('Details'),
          find.text('Label').first,
        ]) {
          expect(tester.getTopLeft(finder).dx, field.left);
        }
      }
    },
  );

  testWidgets('a bottom safe area is counted once under the floating bar', (
    tester,
  ) async {
    for (final safeBottom in [0.0, 34.0]) {
      tester.view.padding = FakeViewPadding(bottom: safeBottom);
      addTearDown(tester.view.resetPadding);
      await render(
        tester,
        390,
        const AppPageScaffold(
          title: 'Page',
          scrollable: false,
          body: Expanded(child: SizedBox.expand(key: ValueKey('body'))),
        ),
      );
      final body = find.byKey(const ValueKey('body'));
      expect(
        844 - tester.getBottomLeft(body).dy,
        (safeBottom == 0 ? 16 : safeBottom) + 72 + 8,
      );
    }
  });
}
