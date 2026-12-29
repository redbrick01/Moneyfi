import 'package:flutter/material.dart';

import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/features/portfolio/widgets/portfolio_comparison_panel.dart';
import 'package:moneyfy/features/portfolio/models/asset_item.dart';
import 'package:moneyfy/features/portfolio/services/position_comparison.dart';
import 'package:moneyfy/utils/display_currency.dart';
import 'package:moneyfy/utils/number_formatters.dart';

class PositionComparisonPanel extends StatefulWidget {
  const PositionComparisonPanel({super.key, required this.item});

  final HoldingItem item;

  @override
  State<PositionComparisonPanel> createState() =>
      _PositionComparisonPanelState();
}

class _PositionComparisonPanelState extends State<PositionComparisonPanel> {
  late Future<PositionComparison> _future = _load();

  Future<PositionComparison> _load() =>
      loadPositionComparison(AppDatabase.instance, widget.item);

  @override
  void didUpdateWidget(PositionComparisonPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item != widget.item) _future = _load();
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final cash = item.isCashLike;
    return FutureBuilder<PositionComparison>(
      key: ObjectKey(_future),
      future: _future,
      builder: (context, snapshot) {
        final result = snapshot.data;
        final month = result?.month;
        final day = result?.day;
        ComparisonValue metric(PeriodResult? period) => (
          amount: period?.amount,
          percent: period?.percent,
          currency: period?.currency ?? item.currencyCode,
        );
        return PortfolioComparisonPanel(
          label: cash ? '현금 계좌 상세' : '종목 상세',
          infoTitle: cash ? '잔액 증감 기준' : '종목 손익 기준',
          info: [
            if (cash) ...[
              '잔액 증감에는 입출금과 이자, 외화의 환율 변동이 포함돼요.',
              '수익률은 기준일 잔액에 대한 이자와 환율 변동분의 비율이에요. 입출금은 제외하고, 이자는 현재 환율로 계산해요.',
            ] else ...[
              '기간별 손익은 거래 통화로 매수·매도를 반영해요. 배당, 비용, 환차손익은 제외해요.',
              '수익률은 기간 손익을 기준일 평가액과 추가 매수액의 합으로 나눠요. 종목 이동만 있으면 계속 보유한 수량을 기준으로 해요.',
            ],
            for (final period in [
              if (month != null && month.date != day?.date) month,
              ?day,
            ]) ...[
              if (period.reason case final reason?) '${period.date} · $reason',
              if (period.interest case final interest?)
                '${period == day ? "일간" : "월간"} 이자 ${MoneyfyDisplayCurrencySettings.formatAmountFromSource(interest, sourceCurrency: item.currencyCode)}',
              if (period.continuingUnits case final units?)
                '${period.date} · 계속 보유한 수량 ${formatPlainQuantity(units)}만 반영',
            ],
          ],
          updatedAt: DateTime.tryParse(item.marketUpdatedAt ?? ''),
          valuation: cash
              ? null
              : (
                  currency: 'KRW',
                  amount: item.hasCurrentPrice ? item.profitAmount : null,
                  percent: item.hasCurrentPrice && item.purchaseAmount > 0
                      ? item.profitRate
                      : null,
                ),
          monthlyDate: month?.date,
          monthly: metric(month),
          dailyDate: day?.date,
          daily: metric(day),
          status: snapshot.hasError
              ? '비교 기록 조회 실패'
              : snapshot.connectionState == ConnectionState.waiting
              ? '기록 확인 중'
              : month == null && day == null
              ? '비교할 기록 없음'
              : null,
        );
      },
    );
  }
}
