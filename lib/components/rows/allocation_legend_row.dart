import 'package:flutter/material.dart';

import 'package:moneyfy/design_system/spec.dart';
import 'package:moneyfy/design_system/context_extensions.dart';
import '../chips/moneyfy_pill.dart';
import '../icons/app_icon.dart';

/// The fill and the target tick share the same 0–100% scale. The enclosing
/// row supplies the equivalent numbers for assistive technologies.
class AllocationTrack extends StatelessWidget {
  const AllocationTrack({
    super.key,
    required this.ratio,
    required this.color,
    this.target,
  });

  final double ratio;
  final Color color;
  final double? target;

  @override
  Widget build(BuildContext context) {
    const thickness = 4.0;
    return ExcludeSemantics(
      child: SizedBox(
        height: target == null ? thickness : 12,
        width: double.infinity,
        child: Stack(
          alignment: Alignment.centerLeft,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(context.radius.rPill),
              child: Container(
                height: thickness,
                color: context.colors.neutralOutline,
                alignment: Alignment.centerLeft,
                child: FractionallySizedBox(
                  heightFactor: 1,
                  widthFactor: (ratio / 100).clamp(0.0, 1.0),
                  child: ColoredBox(color: color),
                ),
              ),
            ),
            if (target case final value?)
              Align(
                alignment: Alignment((value / 50 - 1).clamp(-1.0, 1.0), 0),
                child: Container(
                  width: thickness / 2,
                  color: context.colors.neutralText,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class AllocationLegendRow extends StatelessWidget {
  const AllocationLegendRow({
    super.key,
    required this.color,
    required this.icon,
    required this.title,
    required this.ratio,
    required this.amountText,
    this.isSelected = false,
    this.onTap,
  });

  final Color color;
  final IconData icon;
  final String title;
  final double ratio;
  final String amountText;
  final bool isSelected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final background = isSelected
        ? colorScheme.surfaceContainerHigh
        : colorScheme.surfaceContainerLow;
    final borderColor = isSelected
        ? context.colors.primary.withValues(alpha: 0.24)
        : colorScheme.outlineVariant.withValues(alpha: 0.20);
    final row = AnimatedContainer(
      duration: Duration(milliseconds: VisualSpec.chart.animFastMs),
      curve: VisualSpec.chart.animCurve,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(context.radius.rMd),
        border: Border.all(color: borderColor),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(context.radius.rMd),
        overlayColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.pressed)) {
            return colorScheme.onSurface.withValues(alpha: 0.08);
          }
          if (states.contains(WidgetState.hovered)) {
            return colorScheme.onSurface.withValues(alpha: 0.05);
          }
          return null;
        }),
        child: Container(
          constraints: BoxConstraints(
            minHeight: VisualSpec.chart.legendRowHeight,
          ),
          padding: EdgeInsets.symmetric(
            horizontal: context.spacing.sm,
            vertical: context.spacing.xs,
          ),
          child: Row(
            children: [
              Container(
                width: VisualSpec.chart.legendDot,
                height: VisualSpec.chart.legendDot,
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(
                    VisualSpec.chart.legendDotRadius,
                  ),
                ),
              ),
              SizedBox(width: VisualSpec.chart.legendGap),
              Container(
                width: context.spacing.lg,
                height: context.spacing.lg,
                decoration: BoxDecoration(
                  color: isSelected
                      ? context.surfaces.surfaceOverlay
                      : context.surfaces.surfaceRaised,
                  borderRadius: BorderRadius.circular(context.radius.rSm),
                ),
                child: AppIcon.raw(
                  icon,
                  size: 14,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              SizedBox(width: context.spacing.sm),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.typography.meta.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
              SizedBox(width: context.spacing.sm),
              Expanded(
                flex: 3,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: context.spacing.xs,
                  runSpacing: context.spacing.xs,
                  children: [
                    Text(
                      amountText,
                      textAlign: TextAlign.end,
                      style: context.typography.meta.copyWith(
                        fontWeight: AppFontWeights.semibold,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    MoneyfyBadge(
                      label: '${ratio.toStringAsFixed(1)}%',
                      size: MoneyfyPillSize.sm,
                      variant: MoneyfyPillVariant.outline,
                      backgroundColor: colorScheme.surface,
                      borderColor: colorScheme.outlineVariant,
                      textColor: colorScheme.onSurface,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return Semantics(button: true, selected: isSelected, child: row);
  }
}
