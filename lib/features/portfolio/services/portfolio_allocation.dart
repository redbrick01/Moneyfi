import 'dart:math' as math;

import '../models/asset_item.dart';

/// A single instrument can be spread across several displayed groups.
class PortfolioPosition {
  PortfolioPosition(this.holdings);
  final List<HoldingItem> holdings;
  HoldingItem get first => holdings.first;
  String get name => first.name.isEmpty ? first.symbol : first.name;
  double get value => holdings.fold(0.0, (sum, h) => sum + h.valuationAmount);
  double get cost => holdings.fold(0.0, (sum, h) => sum + h.purchaseAmount);
  double weight(double total) => total > 0 ? value / total * 100 : 0;
}

List<PortfolioPosition> combinePositions(Iterable<HoldingItem> holdings) {
  final groups = <Object, List<HoldingItem>>{};
  for (final h in holdings) {
    if (h.isCashLike ||
        h.quantity <= 0 ||
        !h.hasCurrentPrice ||
        h.needsExchangeRate) {
      continue;
    }
    (groups[h.instrumentKey ?? h] ??= []).add(h);
  }
  return groups.values.map(PortfolioPosition.new).toList()..sort((a, b) {
    final byValue = b.value.compareTo(a.value);
    return byValue != 0 ? byValue : a.name.compareTo(b.name);
  });
}

class AllocationGroup {
  const AllocationGroup(this.asset, this.amount, this.ratio, this.target);
  final AssetItem asset;
  final double amount;
  final double ratio;
  final double target;
  double get gap => ratio - target;
}

class PortfolioAllocation {
  PortfolioAllocation(List<AssetItem> assets, this.targets)
    : visible = assets
          .where((a) => !a.isHidden && !a.isClosed && a.id != null)
          .toList();

  final List<AssetItem> visible;
  final Map<int, double> targets;
  late final missingPrices = visible
      .expand((a) => a.visibleHoldings)
      .where((h) => !h.isCashLike && !h.hasCurrentPrice)
      .length;
  bool get missingFx => visible.any((a) => a.needsExchangeRate);
  bool get ready => !missingFx && missingPrices == 0;
  late final total = visible.fold(
    0.0,
    (sum, a) => sum + math.max(0.0, a.totalValuationAmount),
  );
  late final groups =
      visible.map((a) {
        final amount = math.max(0.0, a.totalValuationAmount);
        return AllocationGroup(
          a,
          amount,
          total > 0 ? amount / total * 100 : 0,
          targets[a.id] ?? 0,
        );
      }).toList()..sort((a, b) {
        final byAmount = b.amount.compareTo(a.amount);
        return byAmount != 0
            ? byAmount
            : a.asset.displayName.compareTo(b.asset.displayName);
      });
  late final positions = combinePositions(
    visible.expand((a) => a.visibleHoldings),
  );
  bool get validTargets =>
      groups.every((g) => g.target >= 0 && g.target <= 100) &&
      (groups.fold(0.0, (sum, g) => sum + g.target) - 100).abs() < 0.001;
  late final adjustments = !ready || total <= 0 || !validTargets
      ? <AllocationGroup>[]
      : ([...groups]..sort((a, b) => b.gap.abs().compareTo(a.gap.abs())));
  double changeFor(AllocationGroup group) =>
      total * group.target / 100 - group.amount;
}
