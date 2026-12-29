import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:moneyfy/components/icons/app_icon_button.dart';

import 'package:moneyfy/components/chips/moneyfy_pill.dart';
import 'package:moneyfy/components/buttons/app_buttons.dart';
import 'package:moneyfy/components/panels/app_inner_panel.dart';
import 'package:moneyfy/components/section_card.dart';
import 'package:moneyfy/design_system/context_extensions.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/features/analysis/services/benchmark_price_service.dart';
import 'package:moneyfy/features/analysis/services/portfolio_drawdown.dart';

import 'package:moneyfy/features/portfolio/services/portfolio_allocation.dart';
import 'package:moneyfy/features/portfolio/widgets/rebalancing_section.dart';
import 'package:moneyfy/navigation/moneyfy_navigation.dart';
import 'package:moneyfy/navigation/moneyfy_routes.dart';
import '../services/portfolio_diagnosis.dart';
import 'package:moneyfy/utils/display_currency.dart';
import 'package:moneyfy/widgets/moneyfy_ui.dart';

class PortfolioAnalysisMvpPage extends StatefulWidget {
  const PortfolioAnalysisMvpPage({super.key});
  @override
  State<PortfolioAnalysisMvpPage> createState() => _DiagnosisState();
}

class _DiagnosisState extends State<PortfolioAnalysisMvpPage> {
  late Future<PortfolioDiagnosis> future = loadPortfolioDiagnosis(
    AppDatabase.instance,
  );

  Future<void> reload() async {
    if (!mounted) return;
    setState(() {
      future = loadPortfolioDiagnosis(AppDatabase.instance);
    });
    // FutureBuilder renders the error and offers a retry.
    await future.then<void>((_) {}, onError: (Object _) {});
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PortfolioDiagnosis>(
      future: future,
      builder: (context, snapshot) {
        final data = snapshot.data;
        final plan = data?.plan;
        return Scaffold(
          body: MoneyfyPage(
            title: '포트폴리오 진단',
            onRefresh: reload,
            children: [
              if (snapshot.connectionState == ConnectionState.waiting)
                const _LoadingCard()
              else if (snapshot.error is MissingExchangeRate ||
                  plan?.missingFx == true) ...[
                const _MessageCard(
                  icon: Icons.currency_exchange,
                  title: '환율 미확인',
                  body: '환율을 확인한 뒤 다시 시도해 주세요.',
                ),
                AppGhostButton(label: '다시 시도', onPressed: reload),
              ] else if (snapshot.hasError || data == null || plan == null) ...[
                const _MessageCard(
                  icon: Icons.error_outline_rounded,
                  title: '분석 데이터를 불러오지 못했어요',
                  body: '잠시 후 다시 시도해 주세요.',
                ),
                AppGhostButton(label: '다시 시도', onPressed: reload),
              ] else ...[
                if (plan.missingPrices > 0) ...[
                  _MessageCard(
                    icon: Icons.show_chart_rounded,
                    title: '현재가 미수신 ${plan.missingPrices}건',
                    body: '비중·조정 금액 계산 보류',
                  ),
                  AppGhostButton(label: '다시 확인', onPressed: reload),
                ] else if (plan.total <= 0)
                  const _MessageCard(
                    icon: Icons.add_chart_rounded,
                    title: '분석할 자산이 없어요',
                    body: '비중 탭에서 자산 추가',
                  )
                else ...[
                  _Overview(data),
                  SizedBox(height: context.spacing.sectionGap),
                  if (plan.positions.isNotEmpty) ...[
                    _Positions(data, onReturn: reload),
                    SizedBox(height: context.spacing.sectionGap),
                  ],
                  RebalancingSection(
                    allocation: plan,
                    preview: true,
                    onSaved: reload,
                  ),
                ],
                if (data.period != null || plan.total > 0) ...[
                  SizedBox(height: context.spacing.sectionGap),
                  _Risk(data),
                ],
                SizedBox(height: context.spacing.sectionGap),
                AppGhostButton(
                  label: '투자성과 분석 보기',
                  expand: true,
                  onPressed: () async {
                    await context.openInvestmentPerformance();
                    await reload();
                  },
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _Overview extends StatelessWidget {
  const _Overview(this.data);
  final PortfolioDiagnosis data;
  @override
  Widget build(BuildContext context) {
    final plan = data.plan;
    final group = plan.groups.first;
    final largest = plan.positions.firstOrNull;
    final gap = plan.adjustments.firstOrNull;
    final explanation = data.explanation;
    final cost = plan.visible.fold(
      0.0,
      (sum, g) => sum + g.totalPurchaseAmount,
    );
    final gapAlert = gap != null &&
        gap.gap.abs() >= 5 &&
        plan.changeFor(gap).round() != 0;
    final concentrated = largest != null && largest.weight(plan.total) >= 35;
    return SectionCard(
      title: '진단 요약',
      headerTrailing: gapAlert || concentrated
          ? const AppInfoButton(
              title: '비중 점검 기준',
              message: '목표와 5%p 이상 차이 나는 자산군 중 차이가 가장 큰 항목과 총자산의 35% 이상인 최대 보유 종목을 표시해요.',
            )
          : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('총자산', style: context.typography.meta),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              _formatAmount(plan.total),
              style: context.typography.pageTitle,
            ),
          ),
          if (cost > 0)
            Text(
              '평가손익률 ${_formatSignedPercent((plan.total - cost) / cost * 100)}',
              style: context.typography.body,
            ),
          SizedBox(height: context.spacing.xs),
          Text(
            '최대 그룹 · ${group.asset.displayName} ${group.ratio.toStringAsFixed(1)}%',
          ),
          if (largest != null && !concentrated)
            Text('최대 종목 · ${largest.name} ${largest.weight(plan.total).toStringAsFixed(1)}%'),
          if (gapAlert || concentrated) ...[
            SizedBox(height: context.spacing.sm),
            AppInnerPanel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (gapAlert)
                    Text(
                      '${gap.asset.displayName} · 목표 대비 ${_formatSignedPercent(gap.gap)}p',
                    ),
                  if (gapAlert && concentrated) SizedBox(height: context.spacing.xs),
                  if (concentrated)
                    Text('종목 집중 · ${largest.name} ${largest.weight(plan.total).toStringAsFixed(1)}%'),
                ],
              ),
            ),
          ],
          if (explanation != null)
            _Details(
              title: 'AI 해설 보기',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'AI 저장본 · ${explanation.cachedAt.toLocal().toString().substring(0, 16)}',
                    style: context.typography.meta,
                  ),
                  Text(explanation.diagnosis.summary),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _Details extends StatelessWidget {
  const _Details({required this.title, required this.child, this.weight});
  final double? weight;
  final String title;
  final Widget child;
  @override
  Widget build(BuildContext context) => ExpansionTile(
    tilePadding: EdgeInsets.zero,
    childrenPadding: EdgeInsets.only(bottom: context.spacing.sm),
    expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
    shape: const Border(),
    collapsedShape: const Border(),
    title: weight == null
        ? Text(title, style: context.typography.body)
        : Row(
            children: [
              Expanded(child: Text(title, style: context.typography.body)),
              SizedBox(width: context.spacing.sm),
              Text(
                '${weight!.toStringAsFixed(1)}%',
                style: context.typography.cardTitle,
              ),
            ],
          ),
    subtitle: weight == null
        ? null
        : Padding(
            padding: EdgeInsets.only(top: context.spacing.xs),
            child: LinearProgressIndicator(
              value: (weight! / 100).clamp(0.0, 1.0),
              color: context.colors.primary,
              backgroundColor: context.colors.neutralSurfaceRaised,
              borderRadius: BorderRadius.circular(context.radius.rSm),
            ),
          ),
    children: [child],
  );
}

class _Positions extends StatefulWidget {
  const _Positions(this.data, {required this.onReturn});
  final PortfolioDiagnosis data;
  final VoidCallback onReturn;
  @override
  State<_Positions> createState() => _PositionsState();
}

class _PositionsState extends State<_Positions> {
  bool showAll = false;
  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final plan = data.plan;
    final positions = plan.positions;
    final previous = data.previous;
    final names = {for (final g in plan.visible) g.id: g.displayName};
    return SectionCard(
      title: '종목 집중도',
      headerTrailing: const AppInfoButton(
        title: '집중도 계산 기준',
        message: '종목 비중은 총자산 기준이며 같은 종목은 합산해요. 그룹 내 비중은 현금을 제외해요. '
            'HHI는 종목별 비중(%)의 제곱합으로, 한 종목이면 10,000이에요. ETF 내부 구성은 반영하지 않아요.',
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '상위 ${math.min(3, positions.length)}종목 합산 ${data.topThree.toStringAsFixed(1)}%',
            style: context.typography.cardTitle,
          ),
          if (previous != null)
            Text(
              '${previous.date} 대비 ${_formatSignedPercent(data.topThree - previous.topThree)}p',
              style: context.typography.meta,
            ),
          for (final item in positions.take(showAll ? positions.length : 5))
            _Details(
              title: item.name,
              weight: item.weight(plan.total),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final h in item.holdings)
                    TextButton(
                      onPressed: h.id == null
                          ? null
                          : () async {
                              await context.openHoldingDetail(
                                HoldingDetailRouteArgs(
                                  initialHolding: h,
                                  holdingId: h.id!,
                                  holdingClientId: h.clientId,
                                ),
                              );
                              widget.onReturn();
                            },
                      child: Text(
                        '${names[h.assetId] ?? h.assetTitle ?? "보유 내역"} · ${_formatAmount(h.valuationAmount)}',
                      ),
                    ),
                ],
              ),
            ),
          if (positions.length > 5)
            AppGhostButton(
              label: showAll ? '상위 5종목만 보기' : '전체 ${positions.length}종목 보기',
              onPressed: () => setState(() => showAll = !showAll),
            ),
          _Details(
            title: '그룹별 비중과 종목 집중도',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final g in plan.groups)
                  if (g.amount > 0) _GroupRow(g),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _GroupRow extends StatelessWidget {
  const _GroupRow(this.group);
  final AllocationGroup group;
  @override
  Widget build(BuildContext context) {
    final items = combinePositions(group.asset.visibleHoldings);
    final total = items.fold(0.0, (sum, h) => sum + h.value);
    final hhi = items.fold(
      0.0,
      (sum, h) => sum + h.weight(total) * h.weight(total),
    );
    return Padding(
      padding: EdgeInsets.only(top: context.spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${group.asset.displayName} · 총자산의 ${group.ratio.toStringAsFixed(1)}%',
            style: context.typography.cardTitle,
          ),
          if (items.isNotEmpty) ...[
            Text(
              '1위 ${items.first.name} ${items.first.weight(total).toStringAsFixed(1)}%',
            ),
            Text(
              '보유 ${items.length}종목 · HHI ${hhi.round()}',
              style: context.typography.meta,
            ),
          ] else
            const Text('보유 투자 종목 없음'),
        ],
      ),
    );
  }
}

class _Risk extends StatelessWidget {
  const _Risk(this.data);
  final PortfolioDiagnosis data;
  @override
  Widget build(BuildContext context) {
    final m = data.metrics;
    final dd = m.drawdown;
    final dates = dd?.dates;
    final period = data.period;
    return SectionCard(
      title: '하락 위험',
      headerTrailing: dd == null
          ? null
          : const AppInfoButton(
              title: '낙폭 계산 기준',
              message: '현재 표시 범위의 스냅샷에서 외부 입출금과 숨긴 자산 간 이동을 보정해요.',
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (dd == null || period == null)
            const Text('스냅샷 2개 이상 필요')
          else ...[
            Text(
              '${period.from} ~ ${period.to}',
              style: context.typography.meta,
            ),
            SizedBox(height: context.spacing.xs),
            _MddGauge(
              percent: dd.percent,
              level: _MddLevel.fromPercent(context, dd.percent),
            ),
            if (m.latestDrawdownPercent != null)
              Text(
                '최근 낙폭 ${m.latestDrawdownPercent!.toStringAsFixed(1)}%',
                style: context.typography.body,
              ),
            if (dates != null) ...[
              SizedBox(height: context.spacing.sm),
              _MddDetailGrid(dates: dates, amount: dd.amount),
            ],
            if (m.cagr != null || m.annualizedVolatility != null)
              _Details(title: '고급 지표 보기', child: _AdvancedRisk(data)),
          ],
        ],
      ),
    );
  }
}

class _AdvancedRisk extends StatefulWidget {
  const _AdvancedRisk(this.data);
  final PortfolioDiagnosis data;
  @override
  State<_AdvancedRisk> createState() => _AdvancedRiskState();
}

class _AdvancedRiskState extends State<_AdvancedRisk> {
  Future<BenchmarkRiskFreeRate?> loadRate() async {
    final p = widget.data.period!;
    final service = BenchmarkPriceService.instance;
    try {
      await service
          .ensureRiskFreeRates(from: p.from, to: p.to)
          .timeout(const Duration(seconds: 5), onTimeout: () => 0);
    } catch (_) {
      // A cached rate may still be available offline.
    }
    return service.fetchLatestRiskFreeRate(to: p.to);
  }

  late final rate = loadRate();
  @override
  Widget build(BuildContext context) {
    final m = widget.data.metrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (m.cagr != null)
          Text('연복리 수익률(CAGR) ${_formatSignedPercent(m.cagr! * 100)}'),
        if (m.annualizedVolatility != null)
          Text(
            '연환산 변동성 ${(m.annualizedVolatility! * 100).toStringAsFixed(1)}% · 일별 수익률 ${m.dailyReturnCount}개',
          ),
        if (m.dailyReturnCount >= minimumSharpeObservations)
          FutureBuilder<BenchmarkRiskFreeRate?>(
            future: rate,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Text('샤프 지수 계산 중…');
              }
              final sharpe = m.sharpeRatio(snapshot.data?.annualRate ?? 0);
              if (sharpe == null) {
                return const Text('변동성이 없어 샤프 지수를 계산할 수 없어요.');
              }
              return Text(
                '샤프 지수 ${sharpe.toStringAsFixed(2)} · ${snapshot.data == null ? "무위험수익률 0% 임시 적용" : "미국 13주 국채 금리 기준"}',
              );
            },
          ),
      ],
    );
  }
}

class _LoadingCard extends StatelessWidget {
  const _LoadingCard();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 160,
            height: 18,
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(context.radius.rSm),
            ),
          ),
          SizedBox(height: context.spacing.xs),
          Container(
            height: 92,
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(context.radius.rMd),
            ),
          ),
        ],
      ),
    );
  }
}

class _MessageCard extends StatelessWidget {
  const _MessageCard({
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      child: _InlineNotice(icon: icon, title: title, body: body),
    );
  }
}

class _InlineNotice extends StatelessWidget {
  const _InlineNotice({
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 42,
          height: 42,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: context.colors.primaryContainer,
            borderRadius: BorderRadius.circular(context.radius.rMd),
          ),
          child: Icon(icon, color: context.colors.primary),
        ),
        SizedBox(width: context.spacing.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: context.typography.cardTitle),
              SizedBox(height: context.spacing.xs),
              Text(
                body,
                style: context.typography.body.copyWith(
                  color: context.colors.neutralTextMuted,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MddGauge extends StatelessWidget {
  const _MddGauge({required this.percent, required this.level});

  static const _axisMax = 50;

  final double percent;
  final _MddLevel level;

  @override
  Widget build(BuildContext context) {
    final drawdown = percent.abs();
    final markerPosition = (drawdown / _axisMax).clamp(0.0, 1.0);
    final colors = context.colors;
    final segments = [
      _GaugeSegment(0, _MddLevel.lowLimit, '낮음', colors.positiveOn, 0.66),
      _GaugeSegment(
        _MddLevel.lowLimit,
        _MddLevel.cautionLimit,
        '주의',
        colors.warningOn,
        0.60,
      ),
      _GaugeSegment(
        _MddLevel.cautionLimit,
        _MddLevel.highLimit,
        '높음',
        colors.negativeOn,
        0.52,
      ),
      _GaugeSegment(_MddLevel.highLimit, _axisMax, '심각', colors.negativeOn, 1),
    ];

    return AppInnerPanel(
      tone: AppInnerPanelTone.raised,
      padding: EdgeInsets.all(context.spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '기간 내 최대 낙폭',
                      style: context.typography.meta.copyWith(
                        color: context.colors.neutralTextMuted,
                      ),
                    ),
                    SizedBox(height: context.spacing.xs),
                    Text(
                      '${percent.toStringAsFixed(1)}%',
                      style: context.typography.pageTitle.copyWith(
                        color: level.color,
                      ),
                    ),
                  ],
                ),
              ),
              MoneyfyBadge(
                label: level.label,
                size: MoneyfyPillSize.sm,
                variant: MoneyfyPillVariant.tonal,
                backgroundColor: level.background,
                borderColor: level.color.withValues(alpha: 0.28),
                textColor: level.color,
              ),
            ],
          ),
          SizedBox(height: context.spacing.xs),
          LayoutBuilder(
            builder: (context, constraints) {
              const markerSize = 16.0;
              const markerRadius = markerSize / 2;
              final trackWidth = math.max(
                0.0,
                constraints.maxWidth - markerSize,
              );
              double gaugeX(int value) =>
                  markerRadius + trackWidth * value / _axisMax;
              final thresholds = segments
                  .skip(1)
                  .map((segment) => segment.start);
              final captionStyle = context.typography.caption.copyWith(
                color: colors.neutralTextMuted,
              );
              final captionHeight =
                  MediaQuery.textScalerOf(
                    context,
                  ).scale(captionStyle.fontSize ?? 12) *
                  (captionStyle.height ?? 1.4);
              final showTicks = trackWidth >= captionHeight * 13;

              return SizedBox(
                height: showTicks ? 46 + captionHeight : 44,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    Positioned(
                      left: markerRadius,
                      width: trackWidth,
                      top: 17,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(
                          context.radius.rPill,
                        ),
                        child: SizedBox(
                          height: 10,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final segment in segments)
                                Expanded(
                                  flex: segment.end - segment.start,
                                  child: ColoredBox(
                                    color: segment.color.withValues(
                                      alpha: segment.opacity,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    for (final threshold in thresholds)
                      Positioned(
                        left: gaugeX(threshold) - 1,
                        top: 13,
                        height: 22,
                        width: 2,
                        child: ColoredBox(color: colors.neutralTextMuted),
                      ),
                    Positioned(
                      left: trackWidth * markerPosition,
                      top: 6,
                      child: Column(
                        children: [
                          Container(
                            width: markerSize,
                            height: markerSize,
                            decoration: BoxDecoration(
                              color: level.color,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: context.colors.neutralSurfaceBase,
                                width: 3,
                              ),
                            ),
                          ),
                          Container(width: 2, height: 22, color: level.color),
                        ],
                      ),
                    ),
                    if (showTicks) ...[
                      for (final threshold in thresholds)
                        _GaugeThresholdLabel(
                          left: gaugeX(threshold),
                          top: 46,
                          width: constraints.maxWidth,
                          labelWidth: captionHeight * 3,
                          label: '$threshold%',
                        ),
                      Positioned(
                        right: 0,
                        top: 46,
                        child: Text('$_axisMax%+', style: captionStyle),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
          SizedBox(height: context.spacing.xs),
          Wrap(
            spacing: context.spacing.sm,
            runSpacing: context.spacing.xs,
            children: [
              for (final segment in segments)
                Text(
                  '${segment.label} ${segment.rangeLabel}',
                  style: context.typography.meta.copyWith(
                    color: colors.neutralText,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MddDetailGrid extends StatelessWidget {
  const _MddDetailGrid({required this.dates, required this.amount});

  final ({String peak, String trough}) dates;
  final double amount;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          width: double.infinity,
          padding: EdgeInsets.all(context.spacing.md),
          decoration: BoxDecoration(
            color: context.colors.neutralSurfaceRaised,
            borderRadius: BorderRadius.circular(context.radius.rMd),
            border: Border.all(color: context.colors.neutralOutline),
          ),
          child: Row(
            children: [
              Expanded(
                child: _DateMetricText(label: '고점', value: dates.peak),
              ),
              Container(
                width: 1,
                height: 44,
                margin: EdgeInsets.symmetric(horizontal: context.spacing.sm),
                color: context.colors.neutralOutline,
              ),
              Expanded(
                child: _DateMetricText(label: '저점', value: dates.trough),
              ),
            ],
          ),
        ),
        SizedBox(height: context.spacing.xs),
        _CompactMetricBlock(
          label: '고점 평가액 기준 환산 손실',
          value: _formatSignedAmount(amount),
          color: context.colors.lossOn,
        ),
      ],
    );
  }
}

class _GaugeSegment {
  const _GaugeSegment(
    this.start,
    this.end,
    this.label,
    this.color,
    this.opacity,
  );

  final int start;
  final int end;
  final String label;
  final Color color;
  final double opacity;

  String get rangeLabel => switch (start) {
    0 => '$end% 이하',
    _MddLevel.highLimit => '$start% 초과',
    _ => '$start% 초과–$end% 이하',
  };
}

class _DateMetricText extends StatelessWidget {
  const _DateMetricText({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: context.typography.meta.copyWith(
            color: context.colors.neutralTextMuted,
          ),
        ),
        SizedBox(height: context.spacing.xs),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: context.typography.body.copyWith(
              color: context.colors.neutralText,
              fontWeight: AppFontWeights.bold,
            ),
          ),
        ),
      ],
    );
  }
}

class _GaugeThresholdLabel extends StatelessWidget {
  const _GaugeThresholdLabel({
    required this.left,
    required this.top,
    required this.width,
    required this.label,
    this.labelWidth = 52,
  });

  final double left;
  final double top;
  final double width;
  final String label;
  final double labelWidth;

  @override
  Widget build(BuildContext context) {
    final resolvedLeft = (left - (labelWidth / 2))
        .clamp(0.0, math.max(0.0, width - labelWidth))
        .toDouble();

    return Positioned(
      left: resolvedLeft,
      top: top,
      width: labelWidth,
      child: Text(
        label,
        textAlign: TextAlign.center,
        style: context.typography.caption.copyWith(
          color: context.colors.neutralTextMuted,
        ),
      ),
    );
  }
}

class _MddLevel {
  const _MddLevel({
    required this.label,
    required this.color,
    required this.background,
  });

  final String label;
  final Color color;
  final Color background;

  static const lowLimit = 5;
  static const cautionLimit = 15;
  static const highLimit = 30;

  static _MddLevel fromPercent(BuildContext context, double percent) {
    final drawdown = percent.abs();
    if (drawdown <= lowLimit) {
      return _MddLevel(
        label: '낮은 낙폭',
        color: context.colors.positiveOn,
        background: context.colors.neutralSurfaceBase,
      );
    }
    if (drawdown <= cautionLimit) {
      return _MddLevel(
        label: '주의 구간',
        color: context.colors.warningOn,
        background: context.colors.neutralSurfaceBase,
      );
    }
    if (drawdown <= highLimit) {
      return _MddLevel(
        label: '높은 낙폭',
        color: context.colors.negativeOn,
        background: context.colors.neutralSurfaceBase,
      );
    }
    return _MddLevel(
      label: '심각한 낙폭',
      color: context.colors.negativeOn,
      background: context.colors.neutralSurfaceBase,
    );
  }
}

class _CompactMetricBlock extends StatelessWidget {
  const _CompactMetricBlock({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: context.spacing.sm,
        vertical: context.spacing.xs,
      ),
      decoration: BoxDecoration(
        color: context.colors.neutralSurfaceBase,
        borderRadius: BorderRadius.circular(context.radius.rMd),
        border: Border.all(color: context.colors.neutralOutline),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: context.typography.meta.copyWith(
              color: context.colors.neutralTextMuted,
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          SizedBox(height: context.spacing.xs),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: context.typography.cardTitle.copyWith(color: color),
            ),
          ),
        ],
      ),
    );
  }
}

String _formatAmount(double amount) {
  return MoneyfyDisplayCurrencySettings.formatAmountFromKrw(amount);
}

String _formatSignedAmount(double amount) {
  return MoneyfyDisplayCurrencySettings.formatSignedAmountFromKrw(amount);
}

String _formatSignedPercent(double value) {
  final sign = value > 0 ? '+' : '';
  return '$sign${value.toStringAsFixed(1)}%';
}
