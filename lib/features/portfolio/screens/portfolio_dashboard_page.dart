import '../services/diagnosis_input.dart';
import '../services/portfolio_allocation.dart';
import 'package:moneyfy/utils/monthly_pivot.dart';
import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_slidable/flutter_slidable.dart';

import 'package:moneyfy/components/buttons/app_buttons.dart';
import '../widgets/portfolio_comparison_panel.dart';
import 'package:moneyfy/components/chips/moneyfy_pill.dart';
import 'package:moneyfy/components/cards/investment_review_home_card.dart';
import 'package:moneyfy/components/feedback/app_snackbar.dart';
import 'package:moneyfy/components/formatters/number_format.dart' as app_number;
import 'package:moneyfy/components/icons/app_icon.dart';
import 'package:moneyfy/components/icons/app_icon_button.dart';
import 'package:moneyfy/components/panels/app_floating_menu_surface.dart';
import 'package:moneyfy/components/panels/app_inner_panel.dart';
import 'package:moneyfy/components/rows/asset_row.dart';
import 'package:moneyfy/components/section_card.dart';
import 'package:moneyfy/components/separators/app_divider.dart';
import 'package:moneyfy/components/states/retry_row.dart';
import 'package:moneyfy/components/states/skeletons.dart';
import 'package:moneyfy/design_system/spec.dart';
import 'package:moneyfy/design_system/context_extensions.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/features/portfolio/models/asset_item.dart';
import 'package:moneyfy/navigation/moneyfy_navigation.dart';
import 'package:moneyfy/navigation/moneyfy_routes.dart';
import 'package:moneyfy/features/analysis/services/investment_review/daily_investment_review_models.dart';
import 'package:moneyfy/features/analysis/services/investment_review/daily_investment_review_repository.dart';
import 'package:moneyfy/features/analysis/services/investment_review/investment_review_models.dart';
import 'package:moneyfy/features/analysis/services/investment_review/investment_review_snapshot_builder.dart';
import 'package:moneyfy/features/portfolio/services/market_data_service.dart';
import 'package:moneyfy/features/portfolio/services/portfolio_diagnosis_service.dart';
import 'package:moneyfy/ui_scaffold/app_page_scaffold.dart';
import 'package:moneyfy/utils/display_currency.dart';
import 'package:moneyfy/widgets/moneyfy_ui.dart';
import 'forms/asset_form_page.dart';
import 'package:moneyfy/features/analysis/screens/investment_review_page.dart';

enum _AssetSortOption {
  custom('기본순', '사용자 지정 순서'),
  profitRateDesc('수익률 높은순', '수익률 기준'),
  profitRateAsc('수익률 낮은순', '수익률 기준'),
  profitDesc('수익 높은순', '손익 금액 기준'),
  profitAsc('수익 낮은순', '손익 금액 기준');

  const _AssetSortOption(this.label, this.description);

  final String label;
  final String description;
}

_DashboardSharedData? _dashboardSharedDataCache;
Future<_DashboardSharedData>? _dashboardSharedDataInFlight;

void _invalidateDashboardSharedDataCache() {
  _dashboardSharedDataCache = null;
  _dashboardSharedDataInFlight = null;
}

Future<_DashboardSharedData> _loadDashboardSharedData() async {
  final cached = _dashboardSharedDataCache;
  if (cached != null) return cached;

  final inFlight = _dashboardSharedDataInFlight;
  if (inFlight != null) return inFlight;

  final future = _fetchDashboardSharedData();
  _dashboardSharedDataInFlight = future;
  try {
    final resolved = await future;
    if (identical(_dashboardSharedDataInFlight, future)) {
      _dashboardSharedDataCache = resolved;
    }
    return resolved;
  } finally {
    if (identical(_dashboardSharedDataInFlight, future)) {
      _dashboardSharedDataInFlight = null;
    }
  }
}

Future<_DashboardSharedData> _fetchDashboardSharedData() async {
  final assets = await AppDatabase.instance.fetchAssets();
  final input = buildDiagnosisInput(PortfolioAllocation(assets, const {}));
  final diagnosis = input == null
      ? null
      : await PortfolioDiagnosisService.instance.fetchCachedDiagnosis(
          portfolioInput: input,
        );
  return _DashboardSharedData(assets: assets, diagnosis: diagnosis);
}

class _DashboardSharedData {
  const _DashboardSharedData({required this.assets, required this.diagnosis});

  final List<AssetItem> assets;
  final PortfolioDiagnosisCacheEntry? diagnosis;
}

class _TodayInvestmentReviewHomeData {
  const _TodayInvestmentReviewHomeData({
    required this.report,
    required this.reviewStatus,
  });

  final InvestmentReviewReport report;
  final DailyInvestmentReviewComposerStatus reviewStatus;
}

typedef TodayInvestmentReviewReportBuilder =
    Future<InvestmentReviewReport> Function();
typedef TodayInvestmentReviewLoader =
    Future<DailyInvestmentReviewEntry?> Function(DateTime date);
typedef InvestmentReviewPageBuilder = WidgetBuilder;

class PortfolioDashboardPage extends StatefulWidget {
  const PortfolioDashboardPage({
    super.key,
    this.scrollController,
    this.onOpenPortfolioDiagnosis,
    this.dataRefreshTick = 0,
    this.showInvestmentReview = showInvestmentReviewEntryPoints,
    this.todayReviewBuilderForTesting,
    this.todayReviewLoaderForTesting,
    this.investmentReviewPageBuilderForTesting,
  });

  final ScrollController? scrollController;
  final VoidCallback? onOpenPortfolioDiagnosis;
  final int dataRefreshTick;
  final bool showInvestmentReview;
  final TodayInvestmentReviewReportBuilder? todayReviewBuilderForTesting;
  final TodayInvestmentReviewLoader? todayReviewLoaderForTesting;
  final InvestmentReviewPageBuilder? investmentReviewPageBuilderForTesting;

  @override
  State<PortfolioDashboardPage> createState() => _PortfolioDashboardPageState();
}

class _PortfolioDashboardPageState extends State<PortfolioDashboardPage> {
  _AssetSortOption _assetSortOption = _AssetSortOption.custom;
  Future<_TodayInvestmentReviewHomeData>? _todayReviewFuture;
  int _refreshTick = 0;
  bool _isEditMode = false;
  bool _isRefreshing = false;
  bool _hasVisibleAssets = true;

  late final StreamSubscription<void> _rateSubscription;

  @override
  void initState() {
    super.initState();
    _invalidateDashboardSharedDataCache();
    _rateSubscription = AppDatabase.instance.exchangeRateChanges.listen(
      (_) => _markChanged(),
    );
  }

  @override
  void dispose() {
    _rateSubscription.cancel();
    super.dispose();
  }

  void _markChanged() {
    if (!mounted) return;
    _invalidateDashboardSharedDataCache();
    setState(() {
      _todayReviewFuture = null;
      _refreshTick++;
    });
  }

  Future<_TodayInvestmentReviewHomeData> _loadTodayReview() async {
    final testingBuilder = widget.todayReviewBuilderForTesting;
    if (testingBuilder != null) {
      final report = await testingBuilder();
      return _TodayInvestmentReviewHomeData(
        report: report,
        reviewStatus: await _loadTodayReviewStatus(report.period.from),
      );
    }

    final report = await InvestmentReviewSnapshotBuilder(
      database: AppDatabase.instance,
    ).build(InvestmentReviewPeriodType.today);
    return _TodayInvestmentReviewHomeData(
      report: report,
      reviewStatus: await _loadTodayReviewStatus(report.period.from),
    );
  }

  Future<DailyInvestmentReviewComposerStatus> _loadTodayReviewStatus(
    DateTime date,
  ) async {
    try {
      return _statusFromSavedReview(await _loadSavedTodayReview(date));
    } catch (_) {
      return DailyInvestmentReviewComposerStatus.draft;
    }
  }

  Future<DailyInvestmentReviewEntry?> _loadSavedTodayReview(DateTime date) {
    final testingLoader = widget.todayReviewLoaderForTesting;
    if (testingLoader != null) {
      return testingLoader(date);
    }
    if (widget.todayReviewBuilderForTesting != null) {
      return Future.value(null);
    }
    return DailyInvestmentReviewRepository(
      database: AppDatabase.instance,
    ).loadByDate(date);
  }

  DailyInvestmentReviewComposerStatus _statusFromSavedReview(
    DailyInvestmentReviewEntry? savedReview,
  ) {
    if (savedReview == null) {
      return DailyInvestmentReviewComposerStatus.draft;
    }
    return switch (savedReview.status) {
      DailyInvestmentReviewStatus.inProgress =>
        DailyInvestmentReviewComposerStatus.inProgress,
      DailyInvestmentReviewStatus.completed =>
        DailyInvestmentReviewComposerStatus.completed,
    };
  }

  void _openInvestmentReview() {
    unawaited(_openInvestmentReviewAndRefresh());
  }

  Future<void> _openInvestmentReviewAndRefresh() async {
    final pageBuilder =
        widget.investmentReviewPageBuilderForTesting ??
        (_) => const InvestmentReviewPage();
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: pageBuilder));
    if (!mounted) return;
    setState(() {
      _todayReviewFuture = null;
    });
  }

  @override
  void didUpdateWidget(covariant PortfolioDashboardPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dataRefreshTick != widget.dataRefreshTick) {
      _markChanged();
    }
  }

  Future<void> _refreshPage() async {
    setState(() {
      _isRefreshing = true;
    });
    try {
      final result = await MarketDataService.instance.refreshAllMarketData();
      if (!mounted) return;
      _markChanged();
      AppSnackBar.showInfo(context, result.message, hasFloatingNavInset: true);
    } catch (_) {
      if (mounted) {
        AppSnackBar.showError(
          context,
          '시세 새로고침에 실패했어요. 잠시 후 다시 시도해 주세요.',
          hasFloatingNavInset: true,
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isRefreshing = false;
        });
      }
    }
  }

  Future<void> _openAssetForm([AssetItem? item]) async {
    final bool? changed;
    if (item == null) {
      changed = await context.openAssetCreate();
    } else {
      changed = await Navigator.of(context).push<bool>(
        MaterialPageRoute(builder: (_) => AssetFormPage(item: item)),
      );
    }

    if (changed == true) {
      _markChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppPageScaffold(
      title: '홈',
      titleWidget: const _MoneyfyHomeWordmark(),
      enablePullToRefresh: true,
      onRefresh: _refreshPage,
      hasFloatingNavInset: true,
      scrollController: widget.scrollController,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _SummaryCard(refreshTick: _refreshTick, isRefreshing: _isRefreshing),
          SizedBox(height: context.spacing.sectionGap),
          _AssetSectionBasePlate(
            sortOption: _assetSortOption,
            onSortChanged: (value) => setState(() => _assetSortOption = value),
            onAddPressed: () => _openAssetForm(),
            child: _AssetListCard(
              refreshTick: _refreshTick,
              sortOption: _assetSortOption,
              onChanged: _markChanged,
              onCreateAsset: _openAssetForm,
              isEditMode: _isEditMode,
              onItemsResolved: (count) {
                if (_hasVisibleAssets == (count > 0)) return;
                setState(() {
                  _hasVisibleAssets = count > 0;
                  if (!_hasVisibleAssets) {
                    _isEditMode = false;
                  }
                });
              },
            ),
          ),
          SizedBox(height: context.spacing.sectionGap),
          if (widget.showInvestmentReview)
            FutureBuilder<_TodayInvestmentReviewHomeData>(
              future: _todayReviewFuture ??= _loadTodayReview(),
              builder: (context, snapshot) {
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const SizedBox.shrink();
                }
                final data = snapshot.data;
                if (data == null) {
                  return const SizedBox.shrink();
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    InvestmentReviewHomeCard(
                      report: data.report,
                      reviewStatus: data.reviewStatus,
                      onOpen: _openInvestmentReview,
                    ),
                    SizedBox(height: context.spacing.sectionGap),
                  ],
                );
              },
            ),
          if (_hasVisibleAssets)
            _InsightCard(
              refreshTick: _refreshTick,
              onOpenPortfolioDiagnosis: widget.onOpenPortfolioDiagnosis,
            ),
        ],
      ),
    );
  }
}

class _AssetSectionBasePlate extends StatelessWidget {
  const _AssetSectionBasePlate({
    required this.child,
    required this.sortOption,
    required this.onSortChanged,
    required this.onAddPressed,
  });

  final Widget child;
  final _AssetSortOption sortOption;
  final ValueChanged<_AssetSortOption> onSortChanged;
  final VoidCallback onAddPressed;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      variant: SectionCardVariant.base,
      title: '자산',
      useSectionTitle: false,
      headerTrailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          PopupMenuButton<_AssetSortOption>(
            tooltip: '정렬',
            initialValue: sortOption,
            onSelected: onSortChanged,
            color: context.surfaces.surfaceBase,
            surfaceTintColor: Theme.of(context).colorScheme.surfaceTint,
            elevation: 0,
            offset: const Offset(0, 10),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(
                VisualSpec.surface.radiusCard,
              ),
              side: BorderSide(
                color: Theme.of(
                  context,
                ).colorScheme.outlineVariant.withValues(alpha: 0.7),
              ),
            ),
            menuPadding: EdgeInsets.symmetric(vertical: context.spacing.xs),
            constraints: const BoxConstraints(minWidth: 190),
            icon: AppIcon(AppIconName.sort, size: VisualSpec.icon.sizeSmall),
            itemBuilder: (context) => [
              PopupMenuItem<_AssetSortOption>(
                enabled: false,
                padding: EdgeInsets.symmetric(
                  horizontal: context.spacing.xs,
                  vertical: context.spacing.xs,
                ),
                child: _AssetSortMenuCard(selected: sortOption),
              ),
            ],
          ),
          SizedBox(width: context.spacing.xs),
          SizedBox(
            height: VisualSpec.icon.sizeDefault,
            child: VerticalDivider(
              width: 1,
              thickness: 1,
              color: Theme.of(
                context,
              ).colorScheme.outlineVariant.withValues(alpha: 0.8),
            ),
          ),
          SizedBox(width: context.spacing.xs),
          AppIconButton(
            tooltip: '자산 추가',
            onPressed: onAddPressed,
            icon: AppIconName.add,
            size: VisualSpec.icon.sizeSmall,
          ),
        ],
      ),
      child: child,
    );
  }
}

class _AssetSortMenuCard extends StatelessWidget {
  const _AssetSortMenuCard({required this.selected});

  final _AssetSortOption selected;

  @override
  Widget build(BuildContext context) {
    return AppFloatingMenuSurface(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (
            var index = 0;
            index < _AssetSortOption.values.length;
            index++
          ) ...[
            _AssetSortMenuRow(
              option: _AssetSortOption.values[index],
              selected: selected,
            ),
            if (index != _AssetSortOption.values.length - 1)
              const AppDivider(inset: 0),
          ],
        ],
      ),
    );
  }
}

class _AssetSortMenuRow extends StatelessWidget {
  const _AssetSortMenuRow({required this.option, required this.selected});

  final _AssetSortOption option;
  final _AssetSortOption selected;

  @override
  Widget build(BuildContext context) {
    final isSelected = option == selected;
    return InkWell(
      onTap: () => Navigator.of(context).pop<_AssetSortOption>(option),
      borderRadius: BorderRadius.circular(context.radius.rMd),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: context.spacing.sm,
          vertical: context.spacing.xs,
        ),
        child: Row(
          children: [
            SizedBox(
              width: 24,
              child: Center(
                child: AppIcon(
                  isSelected ? AppIconName.check : AppIconName.circle,
                  size: isSelected ? 18 : 14,
                  color: isSelected
                      ? Theme.of(context).colorScheme.primary
                      : Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            SizedBox(width: context.spacing.xs),
            Expanded(
              child: Text(
                option.label,
                style: context.typography.body.copyWith(
                  color: Theme.of(context).colorScheme.onSurface,
                  fontWeight: AppFontWeights.semibold,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _AnalysisSectionBasePlate extends StatelessWidget {
  const _AnalysisSectionBasePlate({
    required this.child,
    required this.refreshTick,
  });

  final Widget child;
  final int refreshTick;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: '포트폴리오 진단',
      useSectionTitle: false,
      headerTrailing: FutureBuilder<PortfolioDiagnosisCacheEntry?>(
        key: ValueKey('analysis-cache-$refreshTick'),
        future: _loadDashboardSharedData().then((data) => data.diagnosis),
        builder: (context, snapshot) {
          final cached = snapshot.data;
          if (cached == null) {
            return const SizedBox.shrink();
          }
          return _DashboardDiagnosisBadge(generatedAt: cached.cachedAt);
        },
      ),
      child: child,
    );
  }
}

class _MoneyfyHomeWordmark extends StatelessWidget {
  const _MoneyfyHomeWordmark();

  @override
  Widget build(BuildContext context) {
    final style = context.typography.pageTitle.copyWith(
      fontWeight: AppFontWeights.medium,
      letterSpacing: -0.4,
    );
    final colors = context.colors;

    return Semantics(
      header: true,
      label: 'Moneyfy',
      child: ExcludeSemantics(
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(
                text: 'M',
                style: style.copyWith(color: colors.primary),
              ),
              TextSpan(
                text: 'oney',
                style: style.copyWith(color: colors.neutralText),
              ),
              TextSpan(
                text: 'f',
                style: style.copyWith(color: colors.positiveOn),
              ),
              TextSpan(
                text: 'y',
                style: style.copyWith(color: colors.neutralText),
              ),
            ],
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
}

class _SummaryCard extends StatefulWidget {
  const _SummaryCard({required this.refreshTick, required this.isRefreshing});

  final int refreshTick;
  final bool isRefreshing;

  @override
  State<_SummaryCard> createState() => _SummaryCardState();
}

class _SummaryCardState extends State<_SummaryCard> {
  late Future<_SummaryCardData> _summaryFuture;

  @override
  void initState() {
    super.initState();
    _summaryFuture = _loadSummaryCardData();
  }

  @override
  void didUpdateWidget(covariant _SummaryCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTick != widget.refreshTick) {
      _summaryFuture = _loadSummaryCardData();
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_SummaryCardData>(
      key: ValueKey('summary-${widget.refreshTick}'),
      future: _summaryFuture,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return MoneyfySurfaceCard(
            child: Padding(
              padding: EdgeInsets.symmetric(
                vertical: context.spacing.sectionGap,
              ),
              child: const SkeletonPresetCard(
                preset: SkeletonCardPreset.homeSummary,
              ),
            ),
          );
        }
        if (snapshot.hasError) {
          return MoneyfySurfaceCard(
            child: RetryRow(
              message: '자산 조회 실패',
              onRetry: () =>
                  setState(() => _summaryFuture = _loadSummaryCardData()),
            ),
          );
        }
        final data = snapshot.requireData;
        if (data.pendingUsd != null) {
          return MoneyfySurfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('총 자산', style: context.typography.sectionTitle),
                SizedBox(height: context.spacing.sm),
                Text(data.pendingUsd!, style: context.typography.pageTitle),
                Text('환율 미확인 · 달러 자산 ${data.pendingCount}건'),
              ],
            ),
          );
        }
        final rate = data.usdKrwRate;
        return MoneyfySurfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(
                    '총 자산',
                    style: context.typography.body.copyWith(
                      fontSize: context.fontSizes.s18,
                      fontWeight: AppFontWeights.semibold,
                    ),
                  ),
                  SizedBox(width: context.spacing.xs),
                  Expanded(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: MoneyfyBadge(
                        label: rate == null
                            ? 'USD/KRW -'
                            : 'USD/KRW ${app_number.formatCurrency(rate, fractionDigits: 2)}',
                        size: MoneyfyPillSize.md,
                        backgroundColor: context.surfaces.surfaceBase,
                        textColor: Theme.of(
                          context,
                        ).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
              SizedBox(height: context.spacing.sm),
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 40),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    _formatCurrency(data.totalValue),
                    textAlign: TextAlign.right,
                    style: context.typography.heroNumber.copyWith(
                      fontSize: context.fontSizes.s32,
                      fontWeight: AppFontWeights.semibold,
                      height: 1,
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ),
              ),
              SizedBox(height: context.spacing.xs),
              _buildDetails(context, data),
            ],
          ),
        );
      },
    );
  }

  Widget _buildDetails(BuildContext context, _SummaryCardData data) {
    return PortfolioComparisonPanel(
      label: '총 자산 상세',
      infoTitle: '자산 증감 기준',
      info: [
        if (data.previousDayValue case final balance?)
          '일간 기준일 잔액 ${_formatCurrency(balance)}',
        '자산 증감에는 입출금이 포함돼요.',
      ],
      updatedAt: data.latestUpdatedAt,
      refreshing: widget.isRefreshing,
      valuation: (
        currency: 'KRW',
        amount: data.valuationProfit,
        percent: data.valuationProfitRate,
      ),
      monthlyDate: data.monthlyComparisonDate,
      monthly: (
        currency: 'KRW',
        amount: data.monthlyProfit,
        percent: data.monthlyProfitRate,
      ),
      dailyDate: data.dailyComparisonDate,
      daily: (
        currency: 'KRW',
        amount: data.dailyProfit,
        percent: data.dailyProfitRate,
      ),
    );
  }
}

Future<_SummaryCardData> _loadSummaryCardData() async {
  final sharedData = await _loadDashboardSharedData();
  final items = sharedData.assets
      .where((asset) => !asset.isHidden)
      .toList(growable: false);
  final pending = items
      .expand((asset) => asset.visibleHoldings)
      .where((holding) => holding.needsExchangeRate)
      .toList();
  if (pending.isNotEmpty) {
    return _SummaryCardData.empty(
      pendingCount: pending.length,
      pendingUsd: MoneyfyDisplayCurrencySettings.formatAmountFromSource(
        pending.fold<double>(0, (sum, h) => sum + h.sourceAmount),
        sourceCurrency: 'USD',
      ),
    );
  }
  final visibleAssetIds = items
      .map((asset) => asset.id)
      .whereType<int>()
      .toSet();
  final visibleAssetTitles = items
      .expand((asset) => [asset.title, asset.displayName])
      .map(_normalizeVisibleSnapshotAssetTitle)
      .where((value) => value.isNotEmpty)
      .toSet();
  final usdKrwRate = await AppDatabase.instance.fetchValuationRate();
  final totalValue = items.fold<double>(
    0,
    (sum, asset) => sum + asset.totalValuationAmount,
  );
  final totalPurchase = items.fold<double>(
    0,
    (sum, asset) => sum + asset.totalPurchaseAmount,
  );
  final previousDayComparison = await _resolvePreviousDayComparison(
    DateTime.now(),
    visibleAssetIds: visibleAssetIds,
    visibleAssetTitles: visibleAssetTitles,
  );
  final previousDaySnapshotValue = previousDayComparison.previousValue ?? 0;

  double previousSnapshotValue = totalValue;
  String? resolvedMonthlyComparisonDate;
  final comparisonSnapshotDate = _previousMonthComparisonDate(DateTime.now());
  final comparisonItems = await _fetchVisibleSnapshotSummaryItemsByDates(
    [comparisonSnapshotDate],
    visibleAssetIds: visibleAssetIds,
    visibleAssetTitles: visibleAssetTitles,
  );
  if (comparisonItems.isNotEmpty) {
    resolvedMonthlyComparisonDate = comparisonSnapshotDate;
    previousSnapshotValue = comparisonItems.fold<double>(
      0,
      (sum, item) => sum + item.totalValuationAmount,
    );
  } else {
    final latestSnapshot = await AppDatabase.instance
        .fetchPortfolioSnapshotByDate(_snapshotDate(DateTime.now()));
    final latestSnapshotDate = latestSnapshot?.snapshotDate;
    if (latestSnapshotDate != null) {
      final previousSnapshot = await AppDatabase.instance
          .fetchPreviousPortfolioSnapshot(latestSnapshotDate);
      if (previousSnapshot != null) {
        final previousDisplayItems =
            await _fetchVisibleSnapshotSummaryItemsByDates(
              [previousSnapshot.snapshotDate],
              visibleAssetIds: visibleAssetIds,
              visibleAssetTitles: visibleAssetTitles,
            );
        if (previousDisplayItems.isNotEmpty) {
          resolvedMonthlyComparisonDate = previousSnapshot.snapshotDate;
        }
        previousSnapshotValue = previousDisplayItems.fold<double>(
          0,
          (sum, item) => sum + item.totalValuationAmount,
        );
      } else {
        previousSnapshotValue = previousDaySnapshotValue;
      }
    } else {
      previousSnapshotValue = previousDaySnapshotValue;
    }
  }
  DateTime? latestUpdatedAt;
  for (final asset in items) {
    for (final holding in asset.visibleHoldings) {
      final text = holding.marketUpdatedAt;
      if (text == null || text.isEmpty) continue;
      final parsed = DateTime.tryParse(text);
      if (parsed == null) continue;
      if (latestUpdatedAt == null || parsed.isAfter(latestUpdatedAt)) {
        latestUpdatedAt = parsed;
      }
    }
  }

  return _SummaryCardData(
    totalValue: totalValue,
    valuationProfit: totalValue - totalPurchase,
    valuationProfitRate: totalPurchase == 0
        ? null
        : ((totalValue - totalPurchase) / totalPurchase) * 100,
    monthlyProfit: totalValue - previousSnapshotValue,
    monthlyProfitRate: previousSnapshotValue == 0
        ? null
        : ((totalValue - previousSnapshotValue) / previousSnapshotValue) * 100,
    monthlyComparisonDate: resolvedMonthlyComparisonDate,
    dailyProfit: totalValue - previousDaySnapshotValue,
    dailyProfitRate: previousDaySnapshotValue == 0
        ? null
        : ((totalValue - previousDaySnapshotValue) / previousDaySnapshotValue) *
              100,
    previousDayValue: previousDayComparison.previousValue,
    dailyComparisonDate: previousDayComparison.snapshotDate,
    usdKrwRate: usdKrwRate,
    latestUpdatedAt: latestUpdatedAt,
  );
}

String _previousMonthComparisonDate(DateTime date) {
  final comparisonDate = MonthlyPivot.current.periodStart(
    date,
    includeToday: false,
  );
  final month = comparisonDate.month.toString().padLeft(2, '0');
  final day = comparisonDate.day.toString().padLeft(2, '0');
  return '${comparisonDate.year}-$month-$day';
}

String _snapshotDate(DateTime date) {
  final month = date.month.toString().padLeft(2, '0');
  final day = date.day.toString().padLeft(2, '0');
  return '${date.year}-$month-$day';
}

String _previousDaySnapshotDate(DateTime date) {
  final previousDay = date.subtract(const Duration(days: 1));
  return _snapshotDate(previousDay);
}

Future<_PreviousDayComparison> _resolvePreviousDayComparison(
  DateTime date, {
  required Set<int> visibleAssetIds,
  required Set<String> visibleAssetTitles,
}) async {
  final previousDayDate = _previousDaySnapshotDate(date);
  final previousDayItems = await _fetchVisibleSnapshotSummaryItemsByDates(
    [previousDayDate],
    visibleAssetIds: visibleAssetIds,
    visibleAssetTitles: visibleAssetTitles,
  );
  if (previousDayItems.isNotEmpty) {
    return _PreviousDayComparison(
      previousValue: previousDayItems.fold<double>(
        0,
        (sum, item) => sum + item.totalValuationAmount,
      ),
      snapshotDate: previousDayDate,
    );
  }

  final twoDaysAgoDate = _snapshotDate(date.subtract(const Duration(days: 2)));
  final twoDaysAgoItems = await _fetchVisibleSnapshotSummaryItemsByDates(
    [twoDaysAgoDate],
    visibleAssetIds: visibleAssetIds,
    visibleAssetTitles: visibleAssetTitles,
  );
  if (twoDaysAgoItems.isNotEmpty) {
    return _PreviousDayComparison(
      previousValue: twoDaysAgoItems.fold<double>(
        0,
        (sum, item) => sum + item.totalValuationAmount,
      ),
      snapshotDate: twoDaysAgoDate,
    );
  }

  return const _PreviousDayComparison(previousValue: null, snapshotDate: null);
}

Future<List<DailyPortfolioSnapshotItem>>
_fetchVisibleSnapshotSummaryItemsByDates(
  List<String> snapshotDates, {
  required Set<int> visibleAssetIds,
  required Set<String> visibleAssetTitles,
}) async {
  if (snapshotDates.isEmpty) return const [];
  final rows = await AppDatabase.instance.fetchPortfolioSnapshotItemsByDates(
    snapshotDates,
  );
  return rows
      .where(
        (item) =>
            visibleAssetIds.contains(item.assetId) ||
            visibleAssetTitles.contains(
              _normalizeVisibleSnapshotAssetTitle(item.assetTitle),
            ),
      )
      .toList(growable: false);
}

String _normalizeVisibleSnapshotAssetTitle(String value) {
  return value.trim().toLowerCase();
}

class _PreviousDayComparison {
  const _PreviousDayComparison({
    required this.previousValue,
    required this.snapshotDate,
  });

  final double? previousValue;
  final String? snapshotDate;
}

class _SummaryCardData {
  const _SummaryCardData({
    required this.totalValue,
    required this.valuationProfit,
    required this.valuationProfitRate,
    required this.monthlyProfit,
    required this.monthlyProfitRate,
    required this.monthlyComparisonDate,
    required this.dailyProfit,
    required this.dailyProfitRate,
    required this.previousDayValue,
    required this.dailyComparisonDate,
    required this.usdKrwRate,
    required this.latestUpdatedAt,
  }) : pendingCount = 0,
       pendingUsd = null;

  final int pendingCount;
  final String? pendingUsd;

  const _SummaryCardData.empty({this.pendingCount = 0, this.pendingUsd})
    : totalValue = 0,
      valuationProfit = 0,
      valuationProfitRate = 0,
      monthlyProfit = 0,
      monthlyProfitRate = 0,
      monthlyComparisonDate = null,
      dailyProfit = 0,
      dailyProfitRate = 0,
      previousDayValue = null,
      dailyComparisonDate = null,
      usdKrwRate = null,
      latestUpdatedAt = null;

  final double totalValue;
  final double valuationProfit;
  final double? valuationProfitRate;
  final double monthlyProfit;
  final double? monthlyProfitRate;
  final String? monthlyComparisonDate;
  final double dailyProfit;
  final double? dailyProfitRate;
  final double? previousDayValue;
  final String? dailyComparisonDate;
  final double? usdKrwRate;
  final DateTime? latestUpdatedAt;
}

String _formatTimestamp(DateTime dateTime) {
  final local = dateTime.toLocal();
  final month = local.month.toString().padLeft(2, '0');
  final day = local.day.toString().padLeft(2, '0');
  return '$month/$day ${_clockLabel(local)}';
}

String _clockLabel(DateTime local) {
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  return '$hour:$minute';
}

class _AssetListCard extends StatefulWidget {
  static const double _kAssetRowHeight = 72;
  static const double _kAssetIconBoxSize = 34;
  static const double _kAssetIconSize = 20;
  static const double _kAssetLeadingSlotWidth = 46;
  static const String _kSlidableGroupTag = 'dashboard_asset_slidable_group';

  const _AssetListCard({
    required this.refreshTick,
    required this.sortOption,
    required this.onChanged,
    required this.onCreateAsset,
    required this.isEditMode,
    required this.onItemsResolved,
  });

  final int refreshTick;
  final _AssetSortOption sortOption;
  final VoidCallback onChanged;
  final Future<void> Function([AssetItem? item]) onCreateAsset;
  final bool isEditMode;
  final ValueChanged<int> onItemsResolved;

  @override
  State<_AssetListCard> createState() => _AssetListCardState();
}

class _AssetListCardState extends State<_AssetListCard> {
  List<AssetItem>? _items;
  bool _loading = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _loadItems(showLoading: true);
  }

  @override
  void didUpdateWidget(covariant _AssetListCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshTick != widget.refreshTick) {
      _loadItems(showLoading: false);
    }
  }

  Future<void> _loadItems({required bool showLoading}) async {
    if (showLoading || _items == null) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final fetched = await AppDatabase.instance.fetchAssets();
      final filtered = fetched
          .where(
            (item) => item.holdings.isEmpty || item.visibleHoldings.isNotEmpty,
          )
          .toList(growable: false);
      if (!mounted) return;
      setState(() {
        _items = filtered;
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (_items == null) {
          _error = error;
        }
      });
    }
  }

  AssetItem _copyAssetWithHidden(AssetItem item, bool isHidden) {
    return AssetItem(
      id: item.id,
      clientId: item.clientId,
      assetType: item.assetType,
      title: item.title,
      alias: item.alias,
      isHidden: isHidden,
      currencyCode: item.currencyCode,
      value: item.value,
      change: item.change,
      icon: item.icon,
      quantityLabel: item.quantityLabel,
      quantityValue: item.quantityValue,
      averageLabel: item.averageLabel,
      averageValue: item.averageValue,
      note: item.note,
      holdings: item.holdings,
      transactions: item.transactions,
    );
  }

  Future<void> _reorderAssets(
    List<AssetItem> visibleItems,
    int oldIndex,
    int newIndex,
  ) async {
    if (oldIndex == newIndex) return;

    final previousItems = _items == null
        ? null
        : List<AssetItem>.from(_items!, growable: false);

    final reorderedVisible = List<AssetItem>.from(visibleItems);
    final moved = reorderedVisible.removeAt(oldIndex);
    reorderedVisible.insert(newIndex, moved);

    final hiddenItems = (_items ?? const <AssetItem>[])
        .where((item) => item.isHidden)
        .toList(growable: false);
    final optimisticItems = <AssetItem>[...reorderedVisible, ...hiddenItems];

    setState(() {
      _items = optimisticItems;
    });

    final assetIds = optimisticItems
        .map((item) => item.id)
        .whereType<int>()
        .toList(growable: false);
    if (assetIds.length != optimisticItems.length) {
      await _loadItems(showLoading: false);
      return;
    }

    try {
      final currentAssetIds = <int>[];
      for (final item in optimisticItems) {
        final currentId = await _resolveCurrentAssetId(item);
        if (currentId != null) currentAssetIds.add(currentId);
      }
      if (currentAssetIds.length != optimisticItems.length) {
        await _loadItems(showLoading: false);
        return;
      }
      await AppDatabase.instance.reorderAssets(currentAssetIds);
    } catch (_) {
      if (!mounted) return;
      if (previousItems != null) {
        setState(() {
          _items = previousItems;
        });
      } else {
        await _loadItems(showLoading: false);
      }
    }
  }

  Future<void> _toggleAssetHidden(AssetItem item) async {
    final id = await _resolveCurrentAssetId(item);
    if (id == null) return;
    final previousItems = _items == null
        ? null
        : List<AssetItem>.from(_items!, growable: false);
    setState(() {
      final current = _items ?? const <AssetItem>[];
      _items = current
          .map(
            (asset) => asset.id == id
                ? _copyAssetWithHidden(asset, !asset.isHidden)
                : asset,
          )
          .toList(growable: false);
    });
    try {
      await AppDatabase.instance.updateAssetHidden(id, !item.isHidden);
      widget.onChanged();
    } catch (_) {
      if (!mounted) return;
      if (previousItems != null) {
        setState(() {
          _items = previousItems;
        });
      } else {
        await _loadItems(showLoading: false);
      }
    }
  }

  Future<int?> _resolveCurrentAssetId(AssetItem item) async {
    final id = item.id;
    if (id != null) {
      final byId = await AppDatabase.instance.fetchAssetById(id);
      if (byId?.id != null) return byId!.id;
    }

    final clientId = item.clientId;
    if (clientId != null && clientId.trim().isNotEmpty) {
      final byClientId = await AppDatabase.instance.fetchAssetByClientId(
        clientId,
      );
      if (byClientId?.id != null) return byClientId!.id;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final sortedItems = _sortAssets(List<AssetItem>.from(_items ?? const []));
    final visibleItems = sortedItems
        .where((item) => !item.isHidden)
        .toList(growable: false);
    final hiddenItems = sortedItems
        .where((item) => item.isHidden)
        .toList(growable: false);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.onItemsResolved(visibleItems.length);
    });

    if (_loading && _items == null) {
      return MoneyfySurfaceCard(
        variant: MoneyfySurfaceCardVariant.base,
        padding: EdgeInsets.zero,
        child: Padding(
          padding: EdgeInsets.all(context.cardPadding()),
          child: const SkeletonList(
            rows: 4,
            rowHeight: _AssetListCard._kAssetRowHeight,
            hasLeading: true,
            trailingLines: 2,
          ),
        ),
      );
    }

    if (_error != null && _items == null) {
      return MoneyfySurfaceCard(
        variant: MoneyfySurfaceCardVariant.base,
        padding: EdgeInsets.zero,
        child: Padding(
          padding: EdgeInsets.all(context.spacing.md),
          child: RetryRow(
            message: '자산 목록 조회 실패',
            onRetry: () => _loadItems(showLoading: true),
          ),
        ),
      );
    }

    if (sortedItems.isEmpty) {
      return AppInnerPanel(
        padding: EdgeInsets.zero,
        child: _DashboardEmptyContent(
          title: '자산이 아직 없어요',
          icon: AppIconName.insights,
          actionLabel: '자산 추가',
          onAction: () => widget.onCreateAsset(),
        ),
      );
    }

    final frontCard = visibleItems.isEmpty
        ? _buildAssetCard(context, hiddenItems, reorderable: true)
        : _buildAssetCard(context, visibleItems, reorderable: true);
    if (hiddenItems.isEmpty || visibleItems.isEmpty) {
      return frontCard;
    }

    // Rows can grow with the system text size, including hidden assets.
    return Column(
      children: [
        frontCard,
        SizedBox(height: context.spacing.sm),
        _buildAssetCard(context, hiddenItems),
      ],
    );
  }

  Widget _buildAssetCard(
    BuildContext context,
    List<AssetItem> items, {
    bool reorderable = false,
  }) {
    return AppInnerPanel(
      padding: EdgeInsets.zero,
      child: SlidableAutoCloseBehavior(
        child: reorderable
            ? ReorderableListView.builder(
                shrinkWrap: true,
                buildDefaultDragHandles: false,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: items.length,
                onReorderItem: (oldIndex, newIndex) =>
                    _reorderAssets(items, oldIndex, newIndex),
                itemBuilder: (context, index) {
                  final item = items[index];
                  return _buildListItem(context, items, item, index);
                },
              )
            : ListView.separated(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final item = items[index];
                  return _buildRow(
                    context,
                    item,
                    index,
                    isReorderTarget: false,
                  );
                },
                separatorBuilder: (_, _) => AppDivider(),
              ),
      ),
    );
  }

  Widget _buildListItem(
    BuildContext context,
    List<AssetItem> items,
    AssetItem item,
    int index,
  ) {
    return Column(
      key: ValueKey(item.id ?? '${item.displayName}-$index'),
      children: [
        _buildRow(context, item, index, isReorderTarget: true),
        if (index != items.length - 1) AppDivider(),
      ],
    );
  }

  Widget _buildRow(
    BuildContext context,
    AssetItem item,
    int index, {
    required bool isReorderTarget,
  }) {
    if (widget.isEditMode) {
      return _AssetRow(
        item: item,
        index: index,
        onChanged: widget.onChanged,
        isEditMode: true,
        onToggleHidden: () => _toggleAssetHidden(item),
      );
    }
    if (isReorderTarget) {
      return ReorderableDelayedDragStartListener(
        index: index,
        child: _AssetRow(
          item: item,
          index: index,
          onChanged: widget.onChanged,
          isEditMode: false,
          onToggleHidden: () => _toggleAssetHidden(item),
        ),
      );
    }
    return _AssetRow(
      item: item,
      index: index,
      onChanged: widget.onChanged,
      isEditMode: false,
      onToggleHidden: () => _toggleAssetHidden(item),
    );
  }

  List<AssetItem> _sortAssets(List<AssetItem> items) {
    final pending = items.where((item) => item.needsExchangeRate);
    final sorted = items.where((item) => !item.needsExchangeRate).toList();
    switch (widget.sortOption) {
      case _AssetSortOption.custom:
        return items;
      case _AssetSortOption.profitRateDesc:
        sorted.sort(
          (a, b) => _assetProfitRate(b).compareTo(_assetProfitRate(a)),
        );
        return [...sorted, ...pending];
      case _AssetSortOption.profitRateAsc:
        sorted.sort(
          (a, b) => _assetProfitRate(a).compareTo(_assetProfitRate(b)),
        );
        return [...sorted, ...pending];
      case _AssetSortOption.profitDesc:
        sorted.sort(
          (a, b) => _assetProfitAmount(b).compareTo(_assetProfitAmount(a)),
        );
        return [...sorted, ...pending];
      case _AssetSortOption.profitAsc:
        sorted.sort(
          (a, b) => _assetProfitAmount(a).compareTo(_assetProfitAmount(b)),
        );
        return [...sorted, ...pending];
    }
  }

  double _assetProfitAmount(AssetItem item) {
    return item.totalProfitAmount;
  }

  double _assetProfitRate(AssetItem item) {
    final purchaseAmount = item.totalPurchaseAmount;
    if (purchaseAmount == 0) return 0;
    return (_assetProfitAmount(item) / purchaseAmount) * 100;
  }
}

class _AssetRow extends StatelessWidget {
  const _AssetRow({
    required this.item,
    required this.index,
    required this.onChanged,
    required this.isEditMode,
    required this.onToggleHidden,
  });

  final AssetItem item;
  final int index;
  final VoidCallback onChanged;
  final bool isEditMode;
  final Future<void> Function() onToggleHidden;

  @override
  Widget build(BuildContext context) {
    final showSecondaryValue = item.assetType != '현금';
    final rowChild = AssetRow(
      minHeight: _AssetListCard._kAssetRowHeight,
      leadingSlotWidth: _AssetListCard._kAssetLeadingSlotWidth,
      titleMinWidthFraction: showSecondaryValue ? 0.30 : null,
      leading: Container(
        width: _AssetListCard._kAssetIconBoxSize,
        height: _AssetListCard._kAssetIconBoxSize,
        decoration: BoxDecoration(
          color: context.surfaces.surfaceRaised,
          borderRadius: BorderRadius.circular(context.radius.rMd),
        ),
        child: AppIcon.raw(
          item.icon,
          size: _AssetListCard._kAssetIconSize,
          color: Theme.of(context).colorScheme.onSurface,
        ),
      ),
      title: item.displayName,
      subtitle: null,
      amountText: item.value,
      deltaChip: showSecondaryValue && !item.needsExchangeRate
          ? _AssetProfitLine(
              profitAmount: item.totalProfitAmount,
              profitRate: item.totalProfitRate,
            )
          : null,
      isHidden: item.isHidden,
      showChevron: false,
      onTap: isEditMode
          ? null
          : () async {
              if (item.id == null) return;
              await context.openAssetDetail(
                AssetDetailRouteArgs(
                  assetId: item.id!,
                  assetClientId: item.clientId,
                ),
              );
              onChanged();
            },
      trailingAccessory: isEditMode
          ? AnimatedOpacity(
              duration: context.motion.fast,
              curve: Curves.easeOut,
              opacity: isEditMode ? 1 : 0,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppIconButton(
                    tooltip: item.isHidden ? '숨김 해제' : '숨김',
                    onPressed: onToggleHidden,
                    icon: item.isHidden
                        ? AppIconName.visibilityOn
                        : AppIconName.visibilityOff,
                    size: 22,
                  ),
                  ReorderableDragStartListener(
                    index: index,
                    child: AppIcon(
                      AppIconName.dragHandle,
                      size: context.spacing.lg,
                    ),
                  ),
                ],
              ),
            )
          : null,
    );

    final visibleRow = Opacity(
      opacity: item.isHidden ? 0.6 : 1,
      child: item.isHidden
          ? ClipRRect(
              borderRadius: BorderRadius.circular(context.radius.rMd),
              child: ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 3.6, sigmaY: 3.6),
                child: rowChild,
              ),
            )
          : rowChild,
    );

    if (isEditMode) {
      return visibleRow;
    }

    return Slidable(
      key: ValueKey('asset-slide-${item.id ?? item.displayName}'),
      groupTag: _AssetListCard._kSlidableGroupTag,
      endActionPane: moneyfySingleSlideActionPane(
        onPressed: () => onToggleHidden(),
        icon: item.isHidden
            ? VisualSpec.icon.visibilityOn
            : VisualSpec.icon.visibilityOff,
        iconColor: context.colors.neutralTextMuted,
      ),
      child: visibleRow,
    );
  }
}

class _AssetProfitLine extends StatelessWidget {
  const _AssetProfitLine({
    required this.profitAmount,
    required this.profitRate,
  });

  final double profitAmount;
  final double profitRate;

  @override
  Widget build(BuildContext context) {
    final profitText = _formatSignedCurrency(profitAmount);
    final amountColor = _signedDisplayColor(
      context,
      profitText,
      defaultColor: context.colors.neutralTextMuted,
    );

    final style = context.typography.caption.copyWith(
      color: amountColor,
      fontWeight: AppFontWeights.semibold,
    );
    return Wrap(
      alignment: WrapAlignment.end,
      spacing: context.spacing.xs,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(profitText, style: style),
        ),
        Text(app_number.formatSignedPercent(profitRate), style: style),
      ],
    );
  }
}

class _DashboardEmptyContent extends StatelessWidget {
  const _DashboardEmptyContent({
    required this.title,
    required this.icon,
    this.actionLabel,
    this.onAction,
  });

  final String title;
  final AppIconName icon;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: context.spacing.md,
        vertical: context.spacing.lg,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          AppIcon(
            icon,
            size: VisualSpec.icon.iconSizeLarge,
            color: Theme.of(
              context,
            ).colorScheme.onSurfaceVariant.withValues(alpha: 0.85),
          ),
          SizedBox(height: context.spacing.sm),
          Text(
            title,
            textAlign: TextAlign.center,
            style: context.typography.cardTitle.copyWith(
              fontWeight: AppFontWeights.semibold,
            ),
          ),
          if (actionLabel != null && onAction != null) ...[
            SizedBox(height: context.spacing.sectionGap),
            AppPrimaryButton(
              label: actionLabel!,
              onPressed: onAction,
              expand: true,
            ),
          ],
        ],
      ),
    );
  }
}

class _InsightCard extends StatelessWidget {
  const _InsightCard({
    required this.refreshTick,
    this.onOpenPortfolioDiagnosis,
  });

  final int refreshTick;
  final VoidCallback? onOpenPortfolioDiagnosis;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_InsightCardData>(
      key: ValueKey('insight-$refreshTick'),
      future: _loadInsightCardData(),
      builder: (context, snapshot) {
        final data = snapshot.data ?? const _InsightCardData.empty();
        final items = data.assets
            .where((item) => !item.isHidden)
            .where((item) => item.visibleHoldings.isNotEmpty)
            .toList(growable: false);
        if (items.any((asset) => asset.needsExchangeRate) ||
            (data.diagnosis == null &&
                !items.any((asset) => asset.totalValuationAmount > 0))) {
          return const SizedBox.shrink();
        }
        return _AnalysisSectionBasePlate(
          refreshTick: refreshTick,
          child: _InsightCardContent(
            items: items,
            diagnosis: data.diagnosis,
            onOpenPortfolioDiagnosis: onOpenPortfolioDiagnosis,
          ),
        );
      },
    );
  }
}

class _InsightCardContent extends StatelessWidget {
  const _InsightCardContent({
    required this.items,
    required this.diagnosis,
    this.onOpenPortfolioDiagnosis,
  });

  final List<AssetItem> items;
  final PortfolioDiagnosisResult? diagnosis;
  final VoidCallback? onOpenPortfolioDiagnosis;

  @override
  Widget build(BuildContext context) {
    if (PortfolioAllocation(items, const {}).missingPrices > 0) {
      return const Text('현재가 미수신 · 진단 보류');
    }
    final totals = [
      for (final asset in items)
        if (!asset.isHidden && asset.totalValuationAmount > 0)
          MapEntry(asset.displayName, asset.totalValuationAmount),
    ];
    final totalValue = totals.fold<double>(
      0,
      (sum, entry) => sum + entry.value,
    );
    final dominant = totals.isEmpty
        ? null
        : totals.reduce((a, b) => a.value >= b.value ? a : b);
    final ratio = dominant == null || totalValue == 0
        ? 0.0
        : (dominant.value / totalValue) * 100;

    if (diagnosis != null) {
      final firstSentence = _firstSentence(diagnosis!.summary);

      return AppInnerPanel(
        padding: EdgeInsets.zero,
        child: InkWell(
          borderRadius: BorderRadius.circular(context.radius.rMd),
          onTap: onOpenPortfolioDiagnosis,
          child: Padding(
            padding: EdgeInsets.all(context.spacing.md),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(
                  child: Text(
                    firstSentence,
                    style: context.typography.meta.copyWith(
                      fontSize: context.fontSizes.s16,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return AppInnerPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (dominant != null)
            Text(
              '최대 그룹 · ${dominant.key} ${ratio.toStringAsFixed(1)}%',
              style: context.typography.cardTitle,
            ),
          if (onOpenPortfolioDiagnosis != null)
            AppGhostButton(
              label: '종목 비중과 낙폭 보기',
              onPressed: onOpenPortfolioDiagnosis,
            ),
        ],
      ),
    );
  }
}

class _DashboardDiagnosisBadge extends StatelessWidget {
  const _DashboardDiagnosisBadge({required this.generatedAt});

  final DateTime generatedAt;

  @override
  Widget build(BuildContext context) {
    const tone = MoneyfyPillTone.neutral;
    return SizedBox(
      height: VisualSpec.pill.heightSm,
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerRight,
        child: MoneyfyBadge(
          label: 'AI 저장본 · ${_formatTimestamp(generatedAt.toLocal())}',
          size: MoneyfyPillSize.sm,
          tone: tone,
          variant: MoneyfyPillVariant.tonal,
        ),
      ),
    );
  }
}

Future<_InsightCardData> _loadInsightCardData() async {
  final sharedData = await _loadDashboardSharedData();
  return _InsightCardData(
    assets: sharedData.assets,
    diagnosis: sharedData.diagnosis?.diagnosis,
  );
}

class _InsightCardData {
  const _InsightCardData({required this.assets, this.diagnosis});

  const _InsightCardData.empty() : assets = const [], diagnosis = null;

  final List<AssetItem> assets;
  final PortfolioDiagnosisResult? diagnosis;
}

String _firstSentence(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return trimmed;

  bool isDigit(String ch) {
    if (ch.isEmpty) return false;
    final code = ch.codeUnitAt(0);
    return code >= 48 && code <= 57;
  }

  for (var i = 0; i < trimmed.length; i++) {
    final ch = trimmed[i];
    if (ch == '\n' || ch == '!' || ch == '?') {
      return trimmed.substring(0, i + 1).trim();
    }
    if (ch == '.') {
      final prev = i > 0 ? trimmed[i - 1] : '';
      final next = i + 1 < trimmed.length ? trimmed[i + 1] : '';
      final isDecimalPoint = isDigit(prev) && isDigit(next);
      if (!isDecimalPoint) {
        return trimmed.substring(0, i + 1).trim();
      }
    }
  }

  return trimmed;
}

String _formatCurrency(double amount) {
  return MoneyfyDisplayCurrencySettings.formatAmountFromKrw(amount);
}

String _formatSignedCurrency(double amount) {
  return MoneyfyDisplayCurrencySettings.formatSignedAmountFromKrw(amount);
}

Color _signedDisplayColor(
  BuildContext context,
  String valueText, {
  required Color defaultColor,
}) {
  if (valueText.startsWith('+')) return context.colors.gainOn;
  if (valueText.startsWith('-')) return context.colors.lossOn;
  return defaultColor;
}
