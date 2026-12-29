import 'package:flutter/material.dart';
import 'package:moneyfy/components/chips/delta_chip.dart';
import 'package:moneyfy/components/chips/moneyfy_pill.dart';
import 'package:moneyfy/components/icons/app_icon_button.dart';
import 'package:moneyfy/components/panels/app_inner_panel.dart';
import 'package:moneyfy/components/separators/app_divider.dart';
import 'package:moneyfy/design_system/context_extensions.dart';
import 'package:moneyfy/utils/display_currency.dart';

typedef ComparisonValue = ({double? amount, double? percent, String currency});

class PortfolioComparisonPanel extends StatefulWidget {
  const PortfolioComparisonPanel({
    super.key,
    required this.label,
    required this.infoTitle,
    required this.info,
    required this.updatedAt,
    required this.valuation,
    required this.monthlyDate,
    required this.monthly,
    required this.dailyDate,
    required this.daily,
    this.refreshing = false,
    this.status,
  });

  final String label;
  final String infoTitle;
  final List<String> info;
  final DateTime? updatedAt;
  final ComparisonValue? valuation;
  final String? monthlyDate;
  final ComparisonValue monthly;
  final String? dailyDate;
  final ComparisonValue daily;
  final bool refreshing;
  final String? status;

  @override
  State<PortfolioComparisonPanel> createState() =>
      _PortfolioComparisonPanelState();
}

class _PortfolioComparisonPanelState extends State<PortfolioComparisonPanel> {
  bool _isSummaryDetailExpanded = false;

  @override
  Widget build(BuildContext context) {
    final monthly = widget.monthlyDate;
    final daily = widget.dailyDate;
    final now = DateTime.now();
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    final showMonthly = monthly != null && monthly != daily;
    final isYesterday = daily == yesterday.toIso8601String().substring(0, 10);
    final updatedAt = widget.updatedAt;
    final timestamp = widget.refreshing
        ? '업데이트 중'
        : updatedAt == null
        ? null
        : '${_quoteTimestamp(updatedAt)} 기준';
    final rows = <Widget>[
      if (widget.valuation case final valuation?)
        _SummaryValueRow(label: '평가 손익', value: valuation),
      if (showMonthly)
        _SummaryValueRow(
          label: '지난달 대비',
          value: widget.monthly,
        ),
      if (daily != null)
        _SummaryValueRow(
          label: isYesterday ? '어제 대비' : '${_shortDate(daily)} 대비',
          value: widget.daily,
        ),
      if (widget.status case final status?)
        Text(status, style: context.typography.meta),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    // Only panels with a valuation summary collapse their comparison rows.
    final canExpand = widget.valuation != null && rows.length > 1;
    final expanded = !canExpand || _isSummaryDetailExpanded;
    void toggle() => setState(() => _isSummaryDetailExpanded = !expanded);

    void showInfo() => AppInfoButton.show(
      context,
      title: widget.infoTitle,
      message: [
        if (showMonthly) '월간 기준일 ${monthly.replaceAll('-', '.')}',
        if (daily != null) '일간 기준일 ${daily.replaceAll('-', '.')}',
        ...widget.info,
      ].join('\n'),
    );

    final footer = canExpand || timestamp != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: canExpand ? toggle : null,
      onLongPress: monthly != null || daily != null ? showInfo : null,
      onVerticalDragEnd: canExpand
          ? (details) {
              final velocity = details.primaryVelocity ?? 0;
              if (velocity.abs() > 120) {
                setState(() => _isSummaryDetailExpanded = velocity > 0);
              }
            }
          : null,
      child: AppInnerPanel(
        padding: footer
            ? EdgeInsets.all(
                context.cardPadding(),
              ).copyWith(bottom: context.spacing.xs)
            : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedSize(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : context.motion.fast,
              alignment: Alignment.topCenter,
              curve: Curves.easeOutCubic,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  rows.first,
                  if (expanded)
                    for (final row in rows.skip(1)) ...[
                      SizedBox(height: context.spacing.xs),
                      row,
                    ],
                ],
              ),
            ),
            if (footer) ...[
              SizedBox(height: context.spacing.sm),
              const AppDivider(inset: 0),
              Row(
                children: [
                  if (canExpand) ...[
                    const Spacer(),
                    AppExpandIconButton(
                      label: widget.label,
                      expanded: expanded,
                      onPressed: toggle,
                    ),
                  ],
                  if (timestamp != null)
                    Expanded(
                      child: Text(
                        timestamp,
                        textAlign: TextAlign.end,
                        style: context.typography.caption.copyWith(
                          fontSize: context.fontSizes.s12,
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  else
                    const Spacer(),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

String _shortDate(String date) {
  final label = date.startsWith('${DateTime.now().year}-')
      ? date.substring(5)
      : date;
  return label.replaceAll('-', '.');
}

String _quoteTimestamp(DateTime time) {
  final local = time.toLocal();
  final clock = local.toIso8601String().substring(11, 16);
  if (DateUtils.isSameDay(local, DateTime.now())) return clock;
  return '${_shortDate(local.toIso8601String().substring(0, 10))} $clock';
}

class _SummaryValueRow extends StatelessWidget {
  const _SummaryValueRow({required this.label, required this.value});

  final String label;
  final ComparisonValue value;

  @override
  Widget build(BuildContext context) {
    final amount = value.amount;
    final percent = value.percent;
    final text = amount == null
        ? '-'
        : value.currency == 'KRW'
        ? MoneyfyDisplayCurrencySettings.formatSignedAmountFromKrw(amount)
        : '${amount > 0 ? '+' : ''}${MoneyfyDisplayCurrencySettings.formatAmountFromSource(amount, sourceCurrency: value.currency)}';
    final color = amount == null
        ? context.colors.neutralTextMuted
        : text.startsWith('+')
        ? context.colors.gainOn
        : text.startsWith('-')
        ? context.colors.lossOn
        : context.colors.neutralTextMuted;
    final style = context.typography.caption.copyWith(
      fontSize: context.fontSizes.s16,
      fontWeight: AppFontWeights.semibold,
    );
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: context.spacing.xs,
      runSpacing: context.spacing.xs,
      children: [
        Text(
          label,
          style: style.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
        Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: context.spacing.xs,
          runSpacing: context.spacing.xs,
          children: [
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(text, style: style.copyWith(color: color)),
            ),
            if (amount != null && percent != null)
              DeltaChip(
                value: percent,
                percent: percent,
                fractionDigits: 2,
                vivid: true,
              )
            else
              const MoneyfyBadge(
                label: '–',
                size: MoneyfyPillSize.md,
                variant: MoneyfyPillVariant.outline,
              ),
          ],
        ),
      ],
    );
  }
}
