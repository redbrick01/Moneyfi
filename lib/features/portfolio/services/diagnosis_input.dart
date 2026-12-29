import 'portfolio_allocation.dart';

Map<String, dynamic>? buildDiagnosisInput(PortfolioAllocation allocation) {
  if (!allocation.ready ||
      allocation.total <= 0 ||
      allocation.positions.isEmpty) {
    return null;
  }
  final visibleAssets = allocation.visible;
  final totalPurchase = visibleAssets.fold<double>(
    0,
    (sum, asset) => sum + asset.totalPurchaseAmount,
  );
  final totalValuation = visibleAssets.fold<double>(
    0,
    (sum, asset) => sum + asset.totalValuationAmount,
  );
  final totalProfit = totalValuation - totalPurchase;
  final totalProfitRate = totalPurchase == 0
      ? 0
      : (totalProfit / totalPurchase) * 100;

  if (totalValuation <= 0) return null;

  final classes = <String, double>{};
  for (final asset in visibleAssets) {
    if (asset.holdings.isEmpty) {
      final type = _assetClassForPayload(asset.assetType);
      classes[type] = (classes[type] ?? 0) + asset.totalValuationAmount;
    }
    for (final holding in asset.visibleHoldings) {
      final type = holding.isCashLike
          ? 'cash'
          : asset.assetType == '주식' && holding.currencyCode == 'USD'
          ? 'us_stock'
          : _assetClassForPayload(asset.assetType);
      classes[type] = (classes[type] ?? 0) + holding.valuationAmount;
    }
  }
  final assetClassAllocation = [
    for (final entry in classes.entries)
      if (entry.value > 0)
        {
          'asset_class': entry.key,
          'weight': entry.value / totalValuation * 100,
        },
  ]..sort((a, b) => (b['weight'] as double).compareTo(a['weight'] as double));
  final holdingsForPayload = [
    for (final position in allocation.positions)
      {
        'symbol': position.first.symbol.isEmpty
            ? position.name
            : position.first.symbol,
        'name': position.name,
        'asset_type': _holdingTypeForPayload(position.first.assetType ?? '주식'),
        'market': position.first.exchangeCode,
        'market_value': position.value,
        'return_rate': position.cost > 0
            ? (position.value - position.cost) / position.cost * 100
            : 0.0,
        'weight': position.weight(totalValuation),
      },
  ];
  final trimmedTopHoldings = holdingsForPayload.take(8).toList(growable: false);
  final cashRatio = assetClassAllocation
      .where((row) => row['asset_class'] == 'cash')
      .fold<double>(0, (sum, row) => sum + (row['weight'] as double));
  final cryptoRatio = assetClassAllocation
      .where((row) => row['asset_class'] == 'crypto')
      .fold<double>(0, (sum, row) => sum + (row['weight'] as double));
  final holdingCount = holdingsForPayload.length;
  final top3Weight = trimmedTopHoldings
      .take(3)
      .fold<double>(0, (sum, row) => sum + (row['weight'] as double));
  final bestHolding = holdingsForPayload.isEmpty
      ? null
      : holdingsForPayload.reduce((a, b) {
          final aRate = a['return_rate'] as double;
          final bRate = b['return_rate'] as double;
          return aRate >= bRate ? a : b;
        });
  final worstHolding = holdingsForPayload.isEmpty
      ? null
      : holdingsForPayload.reduce((a, b) {
          final aRate = a['return_rate'] as double;
          final bRate = b['return_rate'] as double;
          return aRate <= bRate ? a : b;
        });
  final resolvedTop1Weight = trimmedTopHoldings.isEmpty
      ? 0.0
      : (trimmedTopHoldings.first['weight'] as double);

  return {
    'base_currency': 'KRW',
    'total_asset_value': totalValuation,
    'total_invested_amount': totalPurchase,
    'total_profit_loss': totalProfit,
    'total_return_rate': totalProfitRate,
    'cash_value': totalValuation * (cashRatio / 100),
    'cash_weight': cashRatio,
    'holding_count': holdingCount,
    'asset_class_allocation': assetClassAllocation,
    'top_holdings': trimmedTopHoldings,
    'risk_flags': {
      'high_crypto_weight': cryptoRatio > 20,
      'single_asset_concentration': resolvedTop1Weight >= 35,
      'low_cash_buffer': cashRatio < 10,
      'few_holdings': holdingCount < 5,
    },
    'concentration_metrics': {
      'top_1_weight': resolvedTop1Weight,
      'top_3_weight': top3Weight,
    },
    'performance_summary': {
      'best_holding': bestHolding == null
          ? null
          : {
              'symbol': '${bestHolding['symbol'] ?? bestHolding['name'] ?? ''}',
              'return_rate': bestHolding['return_rate'],
            },
      'worst_holding': worstHolding == null
          ? null
          : {
              'symbol':
                  '${worstHolding['symbol'] ?? worstHolding['name'] ?? ''}',
              'return_rate': worstHolding['return_rate'],
            },
    },
  };
}

String _assetClassForPayload(String assetType) {
  switch (assetType.trim()) {
    case '코인':
      return 'crypto';
    case '현금':
      return 'cash';
    case '주식':
      return 'domestic_stock';
    default:
      return assetType.trim().toLowerCase().replaceAll(' ', '_');
  }
}

String _holdingTypeForPayload(String assetType) {
  switch (assetType.trim()) {
    case '코인':
      return 'crypto';
    case '현금':
      return 'cash';
    case '주식':
      return 'stock';
    default:
      return assetType.trim().toLowerCase().replaceAll(' ', '_');
  }
}
