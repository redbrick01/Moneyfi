import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/features/portfolio/models/asset_item.dart';
import 'package:moneyfy/features/portfolio/services/snapshot_visibility.dart';
import 'package:moneyfy/features/analysis/services/portfolio_drawdown.dart';

Future<List<DailyPortfolioSnapshot>> loadInvestmentPeriodSnapshots(
  AppDatabase db, {
  DateTime? from,
  String? to,
  List<AssetItem>? assets,
}) async {
  final snapshots = await db.fetchAllPortfolioSnapshots(
    from: from == null
        ? null
        : DateTime(
            from.year,
            from.month,
            from.day - 1,
          ).toIso8601String().substring(0, 10),
    to: to,
  );
  final currentAssets = assets ?? await db.fetchAssets(includeClosed: true);
  if (!hasHiddenPortfolioAssets(currentAssets)) return snapshots;
  final visibility = SnapshotVisibility(currentAssets);
  final result = <DailyPortfolioSnapshot>[];
  // Keep date and ID lists within SQLite's bound-parameter limit.
  for (var offset = 0; offset < snapshots.length; offset += 400) {
    final batch = snapshots.skip(offset).take(400);
    final dates = batch.map((s) => s.snapshotDate).toList();
    final (items, holdings, cash) = await (
      db.fetchPortfolioSnapshotItemsByDates(dates),
      db.fetchPortfolioSnapshotHoldingItemsByDates(dates),
      db.fetchPortfolioSnapshotCashAccountsByDates(dates),
    ).wait;
    final groups = _bySnapshot(items, (row) => row.snapshotId);
    final positions = _bySnapshot(holdings, (row) => row.snapshotId);
    final accounts = _bySnapshot(cash, (row) => row.snapshotId);
    for (final snapshot in batch) {
      final rows = groups[snapshot.id];
      if (rows == null) continue;
      final displayed = visibility.buildItems(
        snapshot: snapshot,
        items: rows,
        holdings: positions[snapshot.id] ?? const [],
        cashAccounts: accounts[snapshot.id] ?? const [],
      );
      if (displayed.any((item) => !item.hasVisibleTotal)) continue;
      final purchase = displayed.fold<double>(
        0,
        (v, item) => v + item.totalPurchaseAmount,
      );
      final value = displayed.fold<double>(
        0,
        (v, item) => v + item.totalValuationAmount,
      );
      result.add(
        snapshot.copyWith(
          totalPurchaseAmount: purchase,
          totalValuationAmount: value,
          profitAmount: value - purchase,
          profitRate: purchase == 0 ? 0 : (value - purchase) / purchase * 100,
        ),
      );
    }
  }
  return result;
}

bool hasHiddenPortfolioAssets(List<AssetItem> assets) => assets.any(
  (asset) =>
      !asset.isClosed &&
      (asset.isHidden || asset.holdings.any((holding) => holding.isHidden)),
);

Map<int, List<T>> _bySnapshot<T>(List<T> rows, int Function(T) id) {
  final grouped = <int, List<T>>{};
  for (final row in rows) {
    (grouped[id(row)] ??= []).add(row);
  }
  return grouped;
}

Future<PortfolioPerformanceMetrics> visiblePortfolioMetrics(
  AppDatabase db,
  List<DailyPortfolioSnapshot> snapshots,
  Map<String, double> boundaryFlows,
) async {
  final flows = snapshots.length < 2
      ? <String, double>{}
      : await db.fetchExternalCashFlowKrwByDate(
          from: snapshots.first.snapshotDate,
          to: snapshots.last.snapshotDate,
          visibleOnly: true,
        );
  for (final entry in boundaryFlows.entries) {
    flows[entry.key] = (flows[entry.key] ?? 0) + entry.value;
  }
  return calculatePortfolioPerformanceMetrics(snapshots, flows);
}
