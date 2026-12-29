import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moneyfy/components/rows/transaction_history_row.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/design_system/app_theme.dart';
import 'package:moneyfy/features/account/widgets/snapshot_calendar_section.dart';
import 'package:moneyfy/features/auth/screens/login_page.dart';
import 'package:moneyfy/features/auth/screens/signup_page.dart';
import 'package:moneyfy/features/auth/screens/startup_gate.dart';
import 'package:moneyfy/features/transactions/screens/forms/transaction_form_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    final loader = FontLoader('SUIT');
    for (final weight in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      loader.addFont(rootBundle.load('assets/fonts/suit/SUIT-$weight.ttf'));
    }
    await loader.load();
  });

  Future<void> render(
    WidgetTester tester,
    Widget child, {
    double scale = 2,
    double width = 360,
    bool dark = false,
  }) async {
    await tester.binding.setSurfaceSize(Size(width, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: dark ? AppTheme.dark : AppTheme.light,
        themeAnimationDuration: Duration.zero,
        builder: (context, body) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: body!,
        ),
        home: child,
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  }

  testWidgets(
    'November calendar keeps all 30 days and both record markers accessible',
    (tester) async {
      const date = '2026-11-10';
      final calendar = Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: SnapshotCalendarSection(
            snapshots: const [
              DailyPortfolioSnapshot(
                id: 1,
                snapshotDate: date,
                totalPurchaseAmount: 0,
                totalValuationAmount: 0,
                profitAmount: 0,
                profitRate: 0,
                exchangeRate: 1,
                createdAt: '',
              ),
            ],
            transactionDates: const {date},
            onRetry: () async {},
          ),
        ),
      );
      for (final width in [320.0, 360.0, 390.0, 430.0]) {
        for (final scale in [1.3, 2.0]) {
          await render(
            tester,
            calendar,
            width: width,
            scale: scale,
            dark: scale == 2,
          );
          expect(
            find.bySemanticsLabel(RegExp('2026년 11월 10일.*스냅샷 있음, 거래 있음')),
            findsOneWidget,
          );
          expect(find.text('30'), findsOneWidget);
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        }
      }
      await tester.tap(find.byTooltip('다음 달'));
      await tester.pumpAndSettle();
      expect(find.text('2026년 12월'), findsOneWidget);
    },
  );

  testWidgets('long amounts use a dedicated line at the requested scale', (
    tester,
  ) async {
    const amount = '+₩1,234,567,890';
    const description = '장기 투자 계좌';
    for (final width in [320.0, 360.0, 390.0, 430.0]) {
      for (final scale in [1.3, 2.0]) {
        await render(
          tester,
          Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 28),
              child: TransactionHistoryRow(
                date: '2026-11-10',
                weeklySubtitle: '예수금',
                typeLabel: '입금',
                description: description,
                amountText: amount,
                amountColor: AppTheme.light.colorScheme.primary,
                priceDetail: null,
                showColumns: false,
                onEdit: () {},
              ),
            ),
          ),
          width: width,
          scale: scale,
        );
        final value = find.text(amount);
        expect(
          tester.getTopLeft(value).dy,
          greaterThanOrEqualTo(tester.getBottomLeft(find.text(description)).dy),
        );
        final text = tester.renderObject<RenderParagraph>(value);
        expect(text.didExceedMaxLines, isFalse);
        expect(text.getTransformTo(null).getMaxScaleOnAxis(), closeTo(1, .01));
        expect(text.textScaler.scale(16), closeTo(16 * scale, .01));
      }
    }
  });

  testWidgets('a long transfer route gets the full row before the amount', (
    tester,
  ) async {
    const route = '현금 원화 → ISA 예수금';
    const total = '₩200,000';
    await render(
      tester,
      Scaffold(
        body: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 31),
          child: TransactionHistoryRow(
            date: '2026-11-10',
            weeklySubtitle: '',
            typeLabel: '이체',
            description: route,
            amountText: total,
            amountColor: AppTheme.dark.colorScheme.onSurface,
            priceDetail: null,
            showColumns: false,
          ),
        ),
      ),
      scale: 1.3,
      dark: true,
    );
    final title = tester.getRect(find.text(route));
    final amount = tester.getRect(find.text(total));
    expect(title.bottom, lessThanOrEqualTo(amount.top));
    expect(title.right, amount.right);
    expect(tester.getTopRight(find.text('이체')).dx, lessThan(title.left));
  });

  testWidgets('password reveal retains input and is reversible', (
    tester,
  ) async {
    for (final page in [const LoginPage(), const SignupPage()]) {
      await render(tester, page);
      final field = find.byWidgetPredicate(
        (w) => w is TextField && w.decoration?.labelText == '비밀번호',
      );
      await tester.enterText(field, 'example');
      for (final action in ['표시', '숨기기']) {
        final button = find.byTooltip('비밀번호 $action');
        await tester.ensureVisible(button);
        await tester.tap(button);
        await tester.pumpAndSettle();
        final widget = tester.widget<TextField>(field);
        expect(widget.obscureText, action == '숨기기');
        expect(widget.controller!.text, 'example');
        expect(widget.autofillHints, isNotEmpty);
      }
      await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
    }
  });

  testWidgets('startup and failed asset load provide recovery actions', (
    tester,
  ) async {
    var attempts = 0;
    await render(tester, StartupErrorPage(onRetry: () => attempts++));
    expect(find.text('데이터 확인 실패'), findsOneWidget);
    await tester.tap(find.text('다시 시도'));
    expect(attempts, 1);
    await render(
      tester,
      TransactionFormPage(
        assetId: 1,
        holdingId: null,
        defaultType: '매수',
        assetsFutureForTesting: Future.delayed(
          Duration.zero,
          () => throw StateError('internal'),
        ),
      ),
      scale: 1,
    );
    expect(find.text('자산 조회 실패'), findsOneWidget);
    expect(find.text('다시 불러오기'), findsOneWidget);
    expect(find.textContaining('internal'), findsNothing);
    expect(find.textContaining('자산군 추가'), findsNothing);
  });
}
