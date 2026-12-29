import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/features/portfolio/models/asset_item.dart';
import 'package:moneyfy/features/portfolio/services/diagnosis_input.dart';
import 'package:moneyfy/features/portfolio/services/portfolio_allocation.dart';
import 'package:moneyfy/features/portfolio/services/portfolio_diagnosis_service.dart';
import 'package:moneyfy/features/portfolio/services/snapshot_visibility.dart';
import 'portfolio_drawdown.dart';
import 'visible_portfolio_performance.dart';

typedef ConcentrationBaseline = ({String date, double topThree});

class PortfolioDiagnosis {
  const PortfolioDiagnosis(
    this.plan,
    this.metrics,
    this.period,
    this.previous,
    this.explanation,
  );

  final PortfolioAllocation plan;
  final PortfolioPerformanceMetrics metrics;
  final ({String from, String to})? period;
  final ConcentrationBaseline? previous;
  final PortfolioDiagnosisCacheEntry? explanation;

  double get topThree =>
      plan.positions.take(3).fold(0.0, (sum, h) => sum + h.weight(plan.total));
}

Future<PortfolioDiagnosis> loadPortfolioDiagnosis(AppDatabase db) async {
  final (assets, targets) = await db.transaction(
    () async => (
      await db.fetchAssets(includeClosed: true),
      await db.fetchAssetAllocationTargets(),
    ),
  );
  final plan = PortfolioAllocation(assets, targets);
  final snapshots = await loadInvestmentPeriodSnapshots(db, assets: assets);
  final period = snapshots.length < 2
      ? null
      : (from: snapshots.first.snapshotDate, to: snapshots.last.snapshotDate);
  final boundaryFlows = period != null && hasHiddenPortfolioAssets(assets)
      ? await db.fetchVisibilityBoundaryFlows(
          from: DateTime.parse(period.from),
          to: DateTime.parse(period.to),
        )
      : const <String, double>{};
  final metrics = await visiblePortfolioMetrics(db, snapshots, boundaryFlows);
  final input = buildDiagnosisInput(plan);
  final today = DateTime.now().toIso8601String().substring(0, 10);
  final last = snapshots
      .where((s) => s.snapshotDate.compareTo(today) < 0)
      .lastOrNull;
  final previous = input == null || last == null
      ? null
      : await _previousConcentration(db, assets, last);
  final explanation = input == null
      ? null
      : await PortfolioDiagnosisService.instance.fetchCachedDiagnosis(
          portfolioInput: input,
        );
  return PortfolioDiagnosis(plan, metrics, period, previous, explanation);
}

// Older rows lack an exchange. Only compare if every snapshot position can
// be resolved to an instrument and the detail reconciles with the total.
Future<ConcentrationBaseline?> _previousConcentration(
  AppDatabase db,
  List<AssetItem> assets,
  DailyPortfolioSnapshot snapshot,
) async {
  final total = snapshot.totalValuationAmount;
  if (total <= 0) return null;
  final dates = [snapshot.snapshotDate];
  final (items, holdings, cash) = await (
    db.fetchPortfolioSnapshotItemsByDates(dates),
    db.fetchPortfolioSnapshotHoldingItemsByDates(dates),
    db.fetchPortfolioSnapshotCashAccountsByDates(dates),
  ).wait;
  final displayed = SnapshotVisibility(assets).buildItems(
    snapshot: snapshot,
    items: items,
    holdings: holdings,
    cashAccounts: cash,
  );
  final all = assets.expand((a) => a.holdings).where((h) => !h.isCashLike);
  final byClient = {
    for (final h in all)
      if (h.clientId != null) h.clientId!: h,
  };
  final byId = {
    for (final h in all)
      if (h.id != null) h.id!: h,
  };
  final amounts = <Object, double>{};
  var displayedTotal = 0.0;
  for (final group in displayed) {
    if (!group.hasVisibleTotal) return null;
    displayedTotal += group.totalValuationAmount;
    var detail = 0.0;
    for (final row in group.holdings) {
      final h = row.holdingClientId?.isNotEmpty == true
          ? byClient[row.holdingClientId]
          : byId[row.holdingId];
      if (h == null ||
          h.symbol.toUpperCase() != row.holdingSymbol.toUpperCase() ||
          h.currencyCode != row.currencyCode) {
        return null;
      }
      final key = h.instrumentKey ?? h;
      amounts[key] = (amounts[key] ?? 0) + row.totalValuationAmount;
      detail += row.totalValuationAmount;
    }
    for (final account in group.cashAccounts) {
      detail +=
          account.balance *
          (account.currencyCode == 'USD' ? snapshot.exchangeRate : 1);
    }
    if ((detail - group.totalValuationAmount).abs() > 0.01) return null;
  }
  if ((displayedTotal - total).abs() > 0.01) return null;
  final values = amounts.values.toList()..sort((a, b) => b.compareTo(a));
  return (
    date: snapshot.snapshotDate,
    topThree: values.take(3).fold(0.0, (sum, v) => sum + v) / total * 100,
  );
}
