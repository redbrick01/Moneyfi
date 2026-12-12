import 'package:flutter/material.dart';
import 'package:moneyfy/components/charts/value_history_card.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/design_system/chart_palette.dart';

class TotalAssetHistoryCard extends StatelessWidget {
  const TotalAssetHistoryCard({
    super.key,
    required this.snapshots,
    this.initialPeriod = HistoryPeriod.quarter,
    this.interactiveRange = false,
    required this.loadItems,
  });

  final HistoryPeriod initialPeriod;
  final bool interactiveRange;

  /// Snapshots ordered from oldest to newest.
  final List<DailyPortfolioSnapshot> snapshots;
  final Future<List<DailyPortfolioSnapshotItem>> Function(List<String>)
  loadItems;

  @override
  Widget build(BuildContext context) {
    final latest = snapshots.lastOrNull;
    final now = DateTime.now();
    return ValueHistoryCard(
      title: '총자산 변화',
      interactiveRange: interactiveRange,
      initialPeriod: initialPeriod,
      valueLabel: '총자산',
      chartLabel: '날짜별 총자산 차트',
      periodAverageLabel: '기간 평균 자산',
      through: latest == null
          ? DateTime.utc(now.year, now.month, now.day)
          : _snapshotDate(latest.snapshotDate),
      sourceKey: (snapshots, loadItems),
      loadPoints: _loadPoints,
    );
  }

  DateTime _snapshotDate(String key) => DateTime.parse('${key}T00:00:00Z');

  Future<List<HistoryPoint>> _loadPoints(
    DateTime from,
    DateTime through,
    bool Function() isCancelled,
    void Function(DateTime, List<HistoryPoint>) publish,
  ) async {
    if (!interactiveRange) return _readRange(from, through, isCancelled);

    // Show the initial window first. Keep older SQLite IN queries bounded
    // even for accounts with a snapshot every day for ten years.
    if (snapshots.isEmpty) return const [];
    final earliest = _snapshotDate(snapshots.first.snapshotDate);
    final limit = earliest.isAfter(from) ? earliest : from;
    var start = initialPeriod.startAt(through);
    var points = await _readRange(start, through, isCancelled);
    while (!isCancelled() && start.isAfter(limit)) {
      publish(start, points);
      final end = start.subtract(const Duration(days: 1));
      final next = start.subtract(const Duration(days: 500));
      start = next.isBefore(limit) ? limit : next;
      final older = await _readRange(start, end, isCancelled);
      if (older.isNotEmpty) points = [...older, ...points];
    }
    return points;
  }

  Future<List<HistoryPoint>> _readRange(
    DateTime from,
    DateTime through,
    bool Function() isCancelled,
  ) async {
    final firstDate = from.toIso8601String().split('T').first;
    final lastDate = through.toIso8601String().split('T').first;
    final datesById = {
      for (final snapshot in snapshots)
        if (snapshot.snapshotDate.compareTo(firstDate) >= 0 &&
            snapshot.snapshotDate.compareTo(lastDate) <= 0)
          snapshot.id: snapshot.snapshotDate,
    };
    if (datesById.isEmpty) return const [];
    final items = await loadItems(datesById.values.toList());
    if (isCancelled()) return const [];

    final breakdowns = <int, Map<Object, HistoryBreakdown>>{};
    for (final item in items) {
      final amount = item.totalValuationAmount;
      if (!amount.isFinite) continue;
      final breakdown = breakdowns.putIfAbsent(item.snapshotId, () => {});
      final label = item.assetTitle;
      breakdown[item.assetId] = (
        label: label,
        color: MoneyfyChartPalette.colorForAsset(label, assetId: item.assetId),
        value: amount + (breakdown[item.assetId]?.value ?? 0),
      );
    }
    final points = <HistoryPoint>[];
    for (final entry in datesById.entries) {
      final breakdown = breakdowns[entry.key];
      if (breakdown == null) continue;
      final total = breakdown.values.fold(0.0, (sum, item) => sum + item.value);
      if (!total.isFinite) continue;
      points.add(
        HistoryPoint(
          date: _snapshotDate(entry.value),
          value: total,
          breakdown: breakdown,
        ),
      );
    }
    return points;
  }
}
