import 'package:moneyfy/utils/monthly_pivot.dart';
import 'package:table_calendar/table_calendar.dart';
import 'package:flutter/material.dart';
import 'package:moneyfy/components/buttons/app_buttons.dart';
import 'package:moneyfy/components/feedback/app_snackbar.dart';
import 'package:moneyfy/components/icons/app_icon.dart';
import 'package:moneyfy/components/icons/app_icon_button.dart';
import 'package:moneyfy/components/section_card.dart';
import 'package:moneyfy/components/states/empty_state.dart';
import 'package:moneyfy/components/states/retry_row.dart';
import 'package:moneyfy/design_system/spec.dart';
import 'package:moneyfy/design_system/context_extensions.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/features/auth/services/auth_service.dart';
import 'package:moneyfy/features/portfolio/screens/snapshot_detail_page.dart';

class SnapshotCalendarSection extends StatefulWidget {
  const SnapshotCalendarSection({
    super.key,
    required this.snapshots,
    required this.transactionDates,
    this.sectionError,
    required this.onRetry,
  });
  final List<DailyPortfolioSnapshot> snapshots;
  final Set<String> transactionDates;
  final Object? sectionError;
  final Future<void> Function() onRetry;
  @override
  State<SnapshotCalendarSection> createState() =>
      _SnapshotCalendarSectionState();
}

class _SnapshotCalendarSectionState extends State<SnapshotCalendarSection> {
  DateTime? _focusedMonth;
  String? _selectedDateKey;

  void onMonthChanged(DateTime date) =>
      setState(() => _focusedMonth = DateTime(date.year, date.month));

  @override
  Widget build(BuildContext context) {
    final snapshots = widget.snapshots;
    final transactionDates = widget.transactionDates;
    final onRetry = widget.onRetry;
    if (widget.sectionError != null) {
      return SectionCard(
        title: '스냅샷 캘린더',
        child: RetryRow(message: '캘린더 조회 실패', onRetry: onRetry),
      );
    }

    final snapshotByDate = <String, DailyPortfolioSnapshot>{};
    for (final snapshot in snapshots) {
      final normalized = _normalizeDateKey(snapshot.snapshotDate);
      if (normalized == null) continue;
      snapshotByDate[normalized] = snapshot;
    }
    final normalizedTransactionDates = transactionDates
        .map(_normalizeDateKey)
        .whereType<String>()
        .toSet();

    if (snapshotByDate.isEmpty && normalizedTransactionDates.isEmpty) {
      final isLoggedIn = AuthService.currentUser != null;
      if (!isLoggedIn) {
        return buildCenteredStatisticsEmptyCard(
          context,
          title: '아직 스냅샷이 없어요',
          description: '스냅샷이 쌓이면 월말 변화와 비교를 볼 수 있어요.',
          actionLabel: CopySpec.refresh,
          onAction: onRetry,
        );
      }
      return EmptyStateCard(
        title: '아직 스냅샷이 없어요',
        description: '스냅샷이 쌓이면 월말 변화와 비교를 볼 수 있어요.',
        actionLabel: CopySpec.refresh,
        onAction: onRetry,
      );
    }

    final latestKey = snapshotByDate.keys
        .followedBy(normalizedTransactionDates)
        .reduce((a, b) => a.compareTo(b) > 0 ? a : b);
    final latest = DateTime.parse(latestKey);
    final focusedMonth = _focusedMonth ?? DateTime(latest.year, latest.month);
    final pivotDate = MonthlyPivot.current.inMonth(
      focusedMonth.year,
      focusedMonth.month,
    );
    final style = context.typography.meta;
    final dayHeight =
        MediaQuery.textScalerOf(context).scale(style.fontSize!) * style.height!;
    return SectionCard(
      title: '스냅샷 캘린더',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('날짜를 눌러 스냅샷과 거래 내역을 확인해요.', style: context.typography.meta),
          SizedBox(height: context.spacing.sm),
          Row(
            children: [
              _MonthControlButton(
                icon: AppIconName.chevronLeft,
                tooltip: '이전 달',
                onPressed: () => onMonthChanged(
                  DateTime(focusedMonth.year, focusedMonth.month - 1),
                ),
              ),
              Expanded(
                child: Center(
                  child: Text(
                    '${focusedMonth.year}년 ${focusedMonth.month}월',
                    style: context.typography.cardTitle,
                  ),
                ),
              ),
              _MonthControlButton(
                icon: AppIconName.chevronRight,
                tooltip: '다음 달',
                onPressed: () => onMonthChanged(
                  DateTime(focusedMonth.year, focusedMonth.month + 1),
                ),
              ),
            ],
          ),
          SizedBox(height: context.spacing.xs),
          Row(
            children: ['일', '월', '화', '수', '목', '금', '토']
                .map(
                  (label) => Expanded(
                    child: Center(
                      child: Text(
                        label,
                        style: context.typography.caption.copyWith(
                          color: context.colors.neutralText,
                          fontWeight: AppFontWeights.medium,
                        ),
                      ),
                    ),
                  ),
                )
                .toList(),
          ),
          SizedBox(height: context.spacing.xs),
          // The default cell excludes child semantics, including record status.
          TableCalendarBase(
            rowHeight: (dayHeight.ceilToDouble() + 24).clamp(
              52.0,
              double.infinity,
            ),
            firstDay: DateTime.utc(1),
            lastDay: DateTime.utc(9999, 12, 31),
            focusedDay: DateTime.utc(focusedMonth.year, focusedMonth.month),
            pageAnimationEnabled: !MediaQuery.disableAnimationsOf(context),
            dowVisible: false,
            availableGestures: AvailableGestures.horizontalSwipe,
            startingDayOfWeek: StartingDayOfWeek.sunday,
            onPageChanged: onMonthChanged,
            dayBuilder: (context, date, focused) {
              if (date.month != focused.month) return const SizedBox.shrink();
              final dateKey = _dateKey(date);
              final snapshot = snapshotByDate[dateKey];
              final hasSnapshot = snapshot != null;
              final hasTransaction = normalizedTransactionDates.contains(
                dateKey,
              );
              final isPivotDay = MonthlyPivot.current.matches(date);
              final isSelected = _selectedDateKey == dateKey;
              final isToday = _dateKey(DateTime.now()) == dateKey;

              return _CalendarDayCell(
                date: date,
                hasSnapshot: hasSnapshot,
                hasTransaction: hasTransaction,
                isPivotDay: isPivotDay,
                isSelected: isSelected,
                isToday: isToday,
                onTap: () {
                  setState(() => _selectedDateKey = dateKey);
                  if (!hasSnapshot && !hasTransaction) {
                    AppSnackBar.showInfo(
                      context,
                      '선택한 날짜에 스냅샷과 거래 내역이 없어요.',
                      hasFloatingNavInset: true,
                    );
                    return;
                  }
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (context) => SnapshotDetailPage.forDate(
                        snapshot?.snapshotDate ?? dateKey,
                      ),
                    ),
                  );
                },
              );
            },
          ),
          SizedBox(height: context.spacing.xs),
          Center(child: _CalendarLegendRow(pivotDate.day)),
        ],
      ),
    );
  }
}

class _MonthControlButton extends StatelessWidget {
  const _MonthControlButton({
    required this.icon,
    required this.onPressed,
    required this.tooltip,
  });

  final AppIconName icon;
  final VoidCallback onPressed;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return AppIconButton(tooltip: tooltip, onPressed: onPressed, icon: icon);
  }
}

class _CalendarLegendRow extends StatelessWidget {
  const _CalendarLegendRow(this.pivotDay);
  final int pivotDay;
  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: context.spacing.sm,
      runSpacing: context.spacing.xs,
      children: [
        Text(
          '스냅샷 있음',
          style: context.typography.caption.copyWith(
            color: colorScheme.primary,
          ),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const _TransactionMarker(),
            SizedBox(width: context.spacing.xs),
            Text('거래 있음', style: context.typography.caption),
          ],
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$pivotDay',
              style: context.typography.caption.copyWith(
                color: colorScheme.error,
                fontWeight: AppFontWeights.semibold,
              ),
            ),
            SizedBox(width: context.spacing.xs),
            Flexible(
              child: Text(
                '월 분기점($pivotDay일)',
                style: context.typography.caption,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _CalendarDayCell extends StatelessWidget {
  const _CalendarDayCell({
    required this.date,
    required this.hasSnapshot,
    required this.hasTransaction,
    required this.isPivotDay,
    required this.isSelected,
    required this.isToday,
    required this.onTap,
  });

  final DateTime date;
  final bool hasSnapshot;
  final bool hasTransaction;
  final bool isPivotDay;
  final bool isSelected;
  final bool isToday;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    final background = isSelected
        ? context.surfaces.surfaceRaised
        : context.surfaces.surfaceBase;
    final dayColor = isPivotDay
        ? colorScheme.error
        : hasSnapshot
        ? colorScheme.primary
        : colorScheme.onSurfaceVariant;
    final borderColor = hasSnapshot
        ? colorScheme.primary.withValues(alpha: 0.28)
        : isPivotDay
        ? colorScheme.error.withValues(alpha: 0.34)
        : colorScheme.outlineVariant.withValues(alpha: 0.85);

    return Semantics(
      button: true,
      selected: isSelected,
      excludeSemantics: true,
      onTap: onTap,
      label: [
        '${date.year}년 ${date.month}월 ${date.day}일',
        if (isToday) '오늘',
        if (isPivotDay) '월 분기점',
        hasSnapshot ? '스냅샷 있음' : '스냅샷 없음',
        if (hasTransaction) '거래 있음',
      ].join(', '),
      child: InkWell(
        borderRadius: BorderRadius.circular(context.radius.rSm),
        onTap: onTap,
        child: AnimatedContainer(
          // Adjacent cells each contribute half the shared gutter.
          margin: EdgeInsets.all(context.spacing.xs / 2),
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : context.motion.fast,
          curve: Curves.easeOut,
          width: double.infinity,
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(context.radius.rSm),
            border: Border.all(color: borderColor),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  '${date.day}',
                  style: context.typography.meta.copyWith(
                    color: dayColor,
                    decoration: isPivotDay ? TextDecoration.underline : null,
                    fontWeight: isPivotDay
                        ? AppFontWeights.bold
                        : AppFontWeights.semibold,
                  ),
                ),
              ),
              SizedBox(height: context.spacing.xs),
              SizedBox(
                height: 6,
                child: hasTransaction ? const _TransactionMarker() : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TransactionMarker extends StatelessWidget {
  const _TransactionMarker();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 6,
      height: 6,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: scheme.onSurfaceVariant,
      ),
    );
  }
}

String _dateKey(DateTime date) {
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '${date.year}-$month-$day';
}

String? _normalizeDateKey(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return null;
  final parsed = DateTime.tryParse(value);
  if (parsed != null) {
    return _dateKey(DateTime(parsed.year, parsed.month, parsed.day));
  }
  if (value.length >= 10) {
    final head = value.substring(0, 10);
    final headParsed = DateTime.tryParse(head);
    if (headParsed != null) {
      return _dateKey(
        DateTime(headParsed.year, headParsed.month, headParsed.day),
      );
    }
  }
  return null;
}

Widget buildCenteredStatisticsEmptyCard(
  BuildContext context, {
  required String title,
  required String description,
  String? actionLabel,
  Future<void> Function()? onAction,
}) {
  return LayoutBuilder(
    builder: (context, constraints) {
      final cardWidth = context.cardWidths.apply(
        constraints.maxWidth,
        level: 1,
      );
      return Align(
        alignment: Alignment.center,
        child: SizedBox(
          width: cardWidth,
          child: SectionCard(
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 188),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    AppIcon(
                      AppIconName.insights,
                      size: VisualSpec.icon.iconSizeLarge,
                      color: Theme.of(
                        context,
                      ).colorScheme.onSurfaceVariant.withValues(alpha: 0.66),
                    ),
                    SizedBox(height: context.spacing.sm),
                    Text(
                      title,
                      textAlign: TextAlign.center,
                      style: context.typography.cardTitle.copyWith(
                        fontWeight: AppFontWeights.semibold,
                      ),
                    ),
                    SizedBox(height: context.spacing.xs),
                    Text(
                      description,
                      textAlign: TextAlign.center,
                      style: context.typography.meta,
                    ),
                    if (actionLabel != null && onAction != null) ...[
                      SizedBox(height: context.spacing.xs),
                      AppPrimaryButton(
                        label: actionLabel,
                        onPressed: () => onAction(),
                        expand: true,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );
}
