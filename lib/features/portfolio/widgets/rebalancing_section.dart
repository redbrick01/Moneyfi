import 'package:flutter/material.dart';
import 'package:moneyfy/components/buttons/app_buttons.dart';
import 'package:moneyfy/components/feedback/app_snackbar.dart';
import 'package:moneyfy/components/icons/app_icon_button.dart';
import 'package:moneyfy/components/section_card.dart';
import 'package:moneyfy/components/rows/allocation_legend_row.dart';
import 'package:moneyfy/components/separators/app_divider.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/design_system/context_extensions.dart';
import 'package:moneyfy/features/shell/screens/target_allocation_sheet.dart';
import 'package:moneyfy/utils/display_currency.dart';
import '../services/portfolio_allocation.dart';

class RebalancingSection extends StatefulWidget {
  const RebalancingSection({
    super.key,
    required this.allocation,
    required this.onSaved,
    this.preview = false,
  });
  final PortfolioAllocation allocation;
  final VoidCallback onSaved;
  final bool preview;
  @override
  State<RebalancingSection> createState() => _RebalancingSectionState();
}

class _RebalancingSectionState extends State<RebalancingSection> {
  bool expanded = false;
  Future<void> edit() async {
    final plan = widget.allocation;
    final saved = await showTargetAllocationSheet(
      context: context,
      entries: [
        for (final g in plan.groups)
          TargetAllocationEntry(
            assetId: g.asset.id!,
            label: g.asset.displayName,
            currentRatio: g.ratio,
          ),
      ],
      targets: plan.targets,
      onSave: AppDatabase.instance.saveAssetAllocationTargets,
    );
    if (saved == true && mounted) {
      AppSnackBar.showSuccess(
        context,
        '목표 비중이 저장됐어요.',
        hasFloatingNavInset: !widget.preview,
      );
      widget.onSaved();
    }
  }

  @override
  Widget build(BuildContext context) {
    final plan = widget.allocation;
    final entries = plan.adjustments;
    final preview = widget.preview;
    final shown = preview && !expanded ? entries.take(3) : entries;
    return SectionCard(
      title: preview ? '목표 비중 점검' : '리밸런싱',
      headerTrailing: entries.isEmpty
          ? null
          : const AppInfoButton(
              title: '조정 금액 기준',
              message: '총자산을 유지할 때의 조정 금액을 표시해요.',
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!plan.ready)
            Text(
              plan.missingFx
                  ? '환율 미확인'
                  : '현재가 미수신 ${plan.missingPrices}건 · 시세를 확인할 때까지 비중과 조정 금액을 표시하지 않아요.',
            )
          else ...[
            if (!plan.validTargets && plan.targets.isNotEmpty)
              Text(
                '표시 중인 그룹의 목표 합계가 100%가 되도록 다시 설정해 주세요.',
                style: context.typography.meta,
              )
            else if (plan.validTargets && plan.total <= 0)
              Text('잔액이 생기면 조정 금액을 계산해요.', style: context.typography.meta)
            else if (entries.isNotEmpty)
              Wrap(
                spacing: context.spacing.sm,
                runSpacing: context.spacing.xs,
                children: [
                  _legendItem(context, '현재 비중', target: false),
                  _legendItem(context, '목표 비중', target: true),
                ],
              ),
            for (final g in shown) ...[
              SizedBox(height: context.spacing.xs),
              Text(g.asset.displayName, style: context.typography.cardTitle),
              SizedBox(height: context.spacing.xs),
              AllocationTrack(
                ratio: g.ratio,
                target: g.target,
                color: context.colors.primary,
              ),
              SizedBox(height: context.spacing.xs),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: context.spacing.sm,
                children: [
                  Text(
                    _ratios(g, plan.changeFor(g)),
                    style: context.typography.meta,
                  ),
                  Text(
                    _change(plan.changeFor(g)),
                    style: context.typography.cardTitle,
                  ),
                ],
              ),
              SizedBox(height: context.spacing.sm),
              if (g != shown.last) const AppDivider(),
            ],
            if (preview && entries.length > 3)
              AppGhostButton(
                label: expanded ? '접기' : '전체 ${entries.length}개 그룹 보기',
                onPressed: () => setState(() => expanded = !expanded),
              ),
            if (plan.targets.isNotEmpty) SizedBox(height: context.spacing.xs),
            AppPrimaryButton(label: '목표 비중 설정', onPressed: edit),
          ],
        ],
      ),
    );
  }

  Widget _legendItem(
    BuildContext context,
    String label, {
    required bool target,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: target ? 2 : 20,
          height: target ? 12 : 4,
          color: target ? context.colors.neutralText : context.colors.primary,
        ),
        SizedBox(width: context.spacing.xs),
        Text(label, style: context.typography.caption),
      ],
    );
  }

  String _ratios(AllocationGroup g, double change) {
    var digits = 1;
    while (change.round() != 0 &&
        digits < 12 &&
        g.ratio.toStringAsFixed(digits) == g.target.toStringAsFixed(digits)) {
      digits++;
    }
    return '${g.ratio.toStringAsFixed(digits)}% → ${g.target.toStringAsFixed(digits)}%';
  }

  String _change(double delta) {
    if (delta.round() == 0) return '조정 없음';
    return '${MoneyfyDisplayCurrencySettings.formatAmountFromKrw(delta.abs())} ${delta > 0 ? '늘리기' : '줄이기'}';
  }
}
