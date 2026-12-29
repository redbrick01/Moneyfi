import 'package:flutter/material.dart';
import 'package:moneyfy/components/buttons/app_buttons.dart';
import 'package:moneyfy/components/section_card.dart';
import 'package:moneyfy/design_system/context_extensions.dart';
import 'package:moneyfy/features/analysis/services/gpt_db_summary_builder.dart';
import 'package:moneyfy/features/auth/services/auth_service.dart';
import 'package:moneyfy/ui_scaffold/app_page_scaffold.dart';

class SummaryExportPage extends StatefulWidget {
  const SummaryExportPage({
    super.key,
    required this.userId,
    required this.payload,
  });

  final String userId;
  final Map<String, Object?> payload;

  @override
  State<SummaryExportPage> createState() => _SummaryExportPageState();
}

class _SummaryExportPageState extends State<SummaryExportPage> {
  bool _maskAmounts = true;
  bool _includeNames = false;
  bool _includeTransactions = false;

  @override
  Widget build(BuildContext context) => StreamBuilder(
    stream: AuthService.authStateChanges,
    builder: (context, _) {
      if (AuthService.currentUser?.id != widget.userId) {
        return Scaffold(
          appBar: AppBar(title: const Text('내보내기')),
          body: const Center(child: Text('계정이 변경되어 미리보기를 닫아 주세요.')),
        );
      }
      final report = buildGptDbSummaryReportText(
        widget.payload,
        maskAmounts: _maskAmounts,
        includeNames: _includeNames,
        includeTransactions: _includeTransactions,
      );
      return AppPageScaffold.form(
        title: '내보내기',
        primaryActionLabel: '미리보기 내용 복사',
        onPrimaryActionPressed: () => Navigator.pop(context, report),
        body: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: context.cardPadding()),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('GPT용 포트폴리오 요약', style: context.typography.sectionTitle),
                  SizedBox(height: context.spacing.sm),
                  Text(
                    '선택한 내용만 클립보드에 복사해요. 외부로 자동 전송하지 않아요. 다른 앱에 붙여넣기 전에 민감한 정보가 있는지 확인해 주세요.',
                    style: context.typography.meta,
                  ),
                ],
              ),
            ),
            SizedBox(height: context.spacing.sectionGap),
            SectionCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  SwitchListTile(
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: context.cardPadding(),
                    ),
                    title: const Text('금액 가리기'),
                    subtitle: const Text('수량도 가리고 비중과 수익률은 유지해요.'),
                    value: _maskAmounts,
                    onChanged: (value) => setState(() => _maskAmounts = value),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: context.cardPadding(),
                    ),
                    title: const Text('자산명·종목명·티커 포함'),
                    value: _includeNames,
                    onChanged: (value) => setState(() => _includeNames = value),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: context.cardPadding(),
                    ),
                    title: const Text('최근 7일 거래 포함'),
                    value: _includeTransactions,
                    onChanged: (value) =>
                        setState(() => _includeTransactions = value),
                  ),
                ],
              ),
            ),
            SizedBox(height: context.spacing.sectionGap),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: context.cardPadding()),
              child: Row(
                children: [
                  Expanded(
                    child: Text('미리보기', style: context.typography.sectionTitle),
                  ),
                  AppGhostButton(
                    label: '취소',
                    expand: false,
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),
            SizedBox(height: context.spacing.sm),
            SectionCard(
              child: Text(
                report,
                key: const ValueKey('export-preview'),
                style: context.typography.caption,
              ),
            ),
          ],
        ),
      );
    },
  );
}
