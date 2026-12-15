import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:moneyfy/components/charts/value_history_card.dart';
import 'package:moneyfy/design_system/context_extensions.dart';
import 'package:moneyfy/features/portfolio/models/asset_item.dart';
import 'package:moneyfy/features/portfolio/models/holding_price_history.dart';
import 'package:moneyfy/features/portfolio/services/market_data_service.dart';

class HoldingPriceHistoryCard extends StatelessWidget {
  const HoldingPriceHistoryCard({
    super.key,
    required this.holding,
    required this.marketData,
    this.refreshVersion = 0,
    this.showAveragePrice = true,
    this.quoteReceivedAt,
  });

  final HoldingItem holding;
  final MarketDataService marketData;
  final int refreshVersion;
  final bool showAveragePrice;
  final DateTime? quoteReceivedAt;

  @override
  Widget build(BuildContext context) {
    final updatedAt = DateTime.tryParse(
      holding.marketUpdatedAt ?? '',
    )?.toLocal();
    final receivedAt = quoteReceivedAt?.toLocal();
    final adjusted = (holding.assetType ?? holding.assetTitle) != '코인';
    final label = adjusted ? '수정종가' : '종가';
    return ValueHistoryCard(
      title: '시세',
      interactiveRange: true,
      headerTrailing: Expanded(
        flex: 3,
        child: Text(
          receivedAt != null
              ? '조회 ${DateFormat('MM/dd HH:mm:ss').format(receivedAt)}'
              : updatedAt == null
              ? '시세 갱신 기록 없음'
              : '시세 갱신 ${DateFormat('MM/dd HH:mm').format(updatedAt)}',
          style: context.typography.meta,
          textAlign: TextAlign.right,
        ),
      ),
      valueLabel: label,
      chartLabel: '거래일별 $label 차트',
      through: marketData.latestDailyCloseDate(holding),
      sourceKey: (
        marketData,
        refreshVersion,
        holding.symbol,
        holding.exchangeCode,
        holding.currencyCode,
        holding.assetType ?? holding.assetTitle,
      ),
      loadPoints: (from, through, isCancelled, onSnapshot) async {
        List<HistoryPoint> points(List<HoldingDailyClose> closes) => [
          for (final close in closes)
            HistoryPoint(date: close.date, value: close.price),
        ];
        final closes = await marketData.loadChartHistory(
          holding,
          from: from,
          recentFrom: HistoryPeriod.quarter.startAt(through),
          through: through,
          refresh: refreshVersion > 0,
          adjusted: adjusted,
          isCancelled: isCancelled,
          publish: (start, rows) => onSnapshot(start, points(rows)),
        );
        return points(closes);
      },
      currencyCode: holding.currencyCode,
      transactions: holding.transactions,
      averagePrice: showAveragePrice
          ? holding.averagePriceInTradingCurrency
          : null,
    );
  }
}
