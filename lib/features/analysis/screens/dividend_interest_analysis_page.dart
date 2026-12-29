import 'package:flutter/material.dart';
import 'package:moneyfy/components/icons/app_icon_button.dart';

import 'package:moneyfy/components/chips/moneyfy_pill.dart';
import 'package:moneyfy/components/section_card.dart';
import 'package:moneyfy/components/transaction_history_list.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/design_system/context_extensions.dart';
import 'package:moneyfy/utils/display_currency.dart';
import 'package:moneyfy/widgets/moneyfy_ui.dart';

class DividendInterestAnalysisPage extends StatefulWidget {
  const DividendInterestAnalysisPage({super.key});

  @override
  State<DividendInterestAnalysisPage> createState() => _IncomePageState();
}

class _IncomePageState extends State<DividendInterestAnalysisPage> {
  late final _reports = AppDatabase.instance
      .watchVisibleIncomeTransactions()
      .asyncMap(_loadIncomeAnalysisReport);

  @override
  Widget build(BuildContext context) {
    return MoneyfyPage(
      title: '배당/이자 분석',
      children: [
        StreamBuilder<_IncomeSummary>(
          stream: _reports,
          builder: (context, snapshot) {
            final summary = snapshot.data;
            if (summary == null) {
              return _IncomeSectionCard(
                title: '배당/이자 총합',
                child: snapshot.hasError
                    ? const Text('배당과 이자 내역을 불러오지 못했어요.')
                    : const LinearProgressIndicator(),
              );
            }
            final report = summary.report;
            if (report == null) {
              return _IncomeSectionCard(
                title: '배당/이자 총합',
                subtitle: '숨긴 자산·종목·계좌 제외',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ...summary.sourceTotals.map(
                      (amount) =>
                          Text(amount, style: context.typography.pageTitle),
                    ),
                    const Text('환율 미확인 · 원화 환산과 기간별 분석을 보류했어요.'),
                    SizedBox(height: context.spacing.sectionGap),
                    const Text('최근 배당/이자 내역'),
                    for (final row in summary.rows.take(30))
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(row.holdingName),
                        subtitle: Text(
                          "${row.date} · ${row.action == 'dividend' ? '배당' : '이자'}",
                        ),
                        trailing: Text(
                          MoneyfyDisplayCurrencySettings.formatAmountFromSource(
                            row.amount.abs(),
                            sourceCurrency: row.currencyCode,
                          ),
                        ),
                      ),
                  ],
                ),
              );
            }
            if (report.transactions.isEmpty) {
              return const _IncomeSectionCard(
                title: '배당/이자 총합',
                child: _EmptyIncomeText(),
              );
            }
            return Column(
              children: [
                _IncomeSummaryCard(report: report, summary: summary),
                SizedBox(height: context.spacing.sectionGap),
                _MonthlyIncomeTrendCard(months: report.months),
                SizedBox(height: context.spacing.sectionGap),
                _YearlyIncomeTotalCard(years: report.years),
                SizedBox(height: context.spacing.sectionGap),
                _IncomeSourceCard(sources: report.sources),
                SizedBox(height: context.spacing.sectionGap),
                _IncomeTransactionCard(items: report.transactions),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _IncomeSummaryCard extends StatelessWidget {
  const _IncomeSummaryCard({required this.report, required this.summary});

  final _IncomeSummary summary;

  final _IncomeAnalysisReport report;

  @override
  Widget build(BuildContext context) {
    return _IncomeSectionCard(
      title: '배당/이자 총합',
      help: const AppInfoButton(
        title: '배당·이자 집계 기준',
        message: '숨긴 자산·종목·계좌는 제외해요. 월평균은 첫 수령월부터 마지막 수령월까지 수입이 없는 달도 0원으로 포함해요.',
      ),
      subtitle: report.monthCount == 0
          ? '수령일 미확인 · 월평균 계산 보류'
          : '${report.firstMonth} ~ ${report.lastMonth} · ${report.monthCount}개월',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (summary.usd > 0) ...[
            Text(
              summary.sourceTotals.join(' · '),
              style: context.typography.cardTitle,
            ),
            Text(
              '전체 기간에 최신 저장 환율 적용 · 1달러 = ${_formatCurrency(summary.rate!)}',
            ),
          ],
          Text(
            _formatCurrency(report.totalIncome),
            style: context.typography.pageTitle.copyWith(
              color: context.colors.neutralText,
            ),
          ),
          SizedBox(height: context.spacing.xs),
          Row(
            children: [
              Expanded(
                child: _MiniMetric(
                  label: '배당',
                  value: _formatCurrency(report.dividendIncome),
                ),
              ),
              SizedBox(width: context.spacing.sm),
              Expanded(
                child: _MiniMetric(
                  label: '이자',
                  value: _formatCurrency(report.interestIncome),
                ),
              ),
            ],
          ),
          SizedBox(height: context.spacing.sm),
          Row(
            children: [
              Expanded(
                child: _MiniMetric(
                  label: '월평균',
                  value: report.monthCount == 0
                      ? '-'
                      : _formatCurrency(report.averageMonthlyIncome),
                ),
              ),
              SizedBox(width: context.spacing.sm),
              Expanded(
                child: _MiniMetric(
                  label: '기록 수',
                  value: '${report.transactions.length}건',
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MonthlyIncomeTrendCard extends StatelessWidget {
  const _MonthlyIncomeTrendCard({required this.months});

  final List<_IncomePeriodTotal> months;

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final byMonth = {
      for (final item in months)
        if (_validMonth.hasMatch(item.key)) item.key: item,
    };
    final recentMonths = <_IncomePeriodTotal>[];
    for (var offset = 0; offset < 12 && byMonth.isNotEmpty; offset++) {
      final date = DateTime(now.year, now.month - offset);
      final key = date.toIso8601String().substring(0, 7).replaceAll('-', '');
      // Months before the first recorded income have no known coverage.
      if (key.compareTo(byMonth.keys.last) < 0) break;
      recentMonths.add(
        byMonth[key] ??
            _IncomePeriodTotal(
              key: key,
              label: _formatMonthLabel(key),
              dividend: 0,
              interest: 0,
            ),
      );
    }
    final maxTotal = recentMonths.fold<double>(
      0,
      (max, row) => row.total > max ? row.total : max,
    );
    return _IncomeSectionCard(
      title: '월별 배당/이자',
      subtitle: '최근 12개월',
      child: recentMonths.isEmpty
          ? const _EmptyIncomeText()
          : Column(
              children: [
                for (var index = 0; index < recentMonths.length; index++) ...[
                  _IncomeBarRow(
                    label: recentMonths[index].label,
                    total: recentMonths[index].total,
                    dividend: recentMonths[index].dividend,
                    interest: recentMonths[index].interest,
                    maxTotal: maxTotal,
                  ),
                  if (index != recentMonths.length - 1)
                    SizedBox(height: context.spacing.xs),
                ],
              ],
            ),
    );
  }
}

class _YearlyIncomeTotalCard extends StatelessWidget {
  const _YearlyIncomeTotalCard({required this.years});

  final List<_IncomePeriodTotal> years;

  @override
  Widget build(BuildContext context) {
    return _IncomeSectionCard(
      title: '연 총합',
      child: years.isEmpty
          ? const _EmptyIncomeText()
          : Column(
              children: [
                for (var index = 0; index < years.length; index++) ...[
                  _IncomePeriodRow(item: years[index]),
                  if (index != years.length - 1) const Divider(height: 24),
                ],
              ],
            ),
    );
  }
}

class _IncomeSourceCard extends StatelessWidget {
  const _IncomeSourceCard({required this.sources});

  final List<_IncomeSourceTotal> sources;

  @override
  Widget build(BuildContext context) {
    return _IncomeSectionCard(
      title: '종목별 배당/이자',
      child: sources.isEmpty
          ? const _EmptyIncomeText()
          : Column(
              children: [
                for (var index = 0; index < sources.length; index++) ...[
                  _IncomeSourceRow(item: sources[index]),
                  if (index != sources.length - 1) const Divider(height: 24),
                ],
              ],
            ),
    );
  }
}

class _IncomeTransactionCard extends StatelessWidget {
  const _IncomeTransactionCard({required this.items});

  final List<_IncomeTransaction> items;

  @override
  Widget build(BuildContext context) {
    final visibleItems = items.take(30).toList(growable: false);
    return _IncomeSectionCard(
      title: '최근 배당/이자 내역',
      child: visibleItems.isEmpty
          ? const _EmptyIncomeText()
          : TransactionHistoryList(
              itemCount: visibleItems.length,
              separator: const Divider(height: 24),
              itemBuilder: (context, index) =>
                  _IncomeTransactionRow(item: visibleItems[index]),
            ),
    );
  }
}

class _IncomeSectionCard extends StatelessWidget {
  const _IncomeSectionCard({
    required this.title,
    required this.child,
    this.subtitle,
    this.help,
  });

  final Widget? help;
  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: title,
      headerTrailing: help,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (subtitle != null) ...[
            Text(
              subtitle!,
              style: context.typography.meta.copyWith(
                color: context.colors.neutralTextMuted,
              ),
            ),
            SizedBox(height: context.spacing.xs),
          ],
          child,
        ],
      ),
    );
  }
}

class _MiniMetric extends StatelessWidget {
  const _MiniMetric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: context.spacing.sm,
        vertical: context.spacing.sm,
      ),
      decoration: BoxDecoration(
        color: context.colors.neutralSurfaceRaised,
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
          ),
          SizedBox(height: context.spacing.xs),
          Text(
            value,
            style: context.typography.cardTitle.copyWith(
              color: context.colors.neutralText,
            ),
          ),
        ],
      ),
    );
  }
}

class _IncomeBarRow extends StatelessWidget {
  const _IncomeBarRow({
    required this.label,
    required this.total,
    required this.dividend,
    required this.interest,
    required this.maxTotal,
  });

  final String label;
  final double total;
  final double dividend;
  final double interest;
  final double maxTotal;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final ratio = maxTotal <= 0 ? 0.0 : (total / maxTotal).clamp(0.0, 1.0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(label, style: theme.textTheme.titleMedium)),
            Text(
              _formatCurrency(total),
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: AppFontWeights.semibold,
              ),
            ),
          ],
        ),
        SizedBox(height: context.spacing.xs),
        ClipRRect(
          borderRadius: BorderRadius.circular(context.radius.rPill),
          child: LinearProgressIndicator(
            minHeight: 8,
            value: ratio,
            color: context.colors.primary,
            backgroundColor: context.colors.neutralSurfaceRaised,
          ),
        ),
        SizedBox(height: context.spacing.xs),
        Text(
          '배당 ${_formatCurrency(dividend)} · 이자 ${_formatCurrency(interest)}',
          style: theme.textTheme.bodySmall?.copyWith(
            color: context.colors.neutralTextMuted,
          ),
        ),
      ],
    );
  }
}

class _IncomePeriodRow extends StatelessWidget {
  const _IncomePeriodRow({required this.item});

  final _IncomePeriodTotal item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(item.label, style: theme.textTheme.titleMedium),
              SizedBox(height: context.spacing.xs),
              Text(
                '배당 ${_formatCurrency(item.dividend)} · 이자 ${_formatCurrency(item.interest)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: context.colors.neutralTextMuted,
                ),
              ),
            ],
          ),
        ),
        Text(
          _formatCurrency(item.total),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: AppFontWeights.semibold,
          ),
        ),
      ],
    );
  }
}

class _IncomeSourceRow extends StatelessWidget {
  const _IncomeSourceRow({required this.item});

  final _IncomeSourceTotal item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(item.name, style: theme.textTheme.titleMedium),
              SizedBox(height: context.spacing.xs),
              Text(
                [
                  item.assetName,
                  if (item.symbol.trim().isNotEmpty) item.symbol,
                  '${item.count}건',
                ].join(' · '),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: context.colors.neutralTextMuted,
                ),
              ),
            ],
          ),
        ),
        Text(
          _formatCurrency(item.total),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: AppFontWeights.semibold,
          ),
        ),
      ],
    );
  }
}

class _IncomeTransactionRow extends StatelessWidget {
  const _IncomeTransactionRow({required this.item});

  final _IncomeTransaction item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MoneyfyBadge.transactionType(item.type),
        SizedBox(width: context.spacing.sm),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(item.name, style: theme.textTheme.titleMedium),
              SizedBox(height: context.spacing.xs),
              Text(
                '${item.date} · ${item.assetName}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: context.colors.neutralTextMuted,
                ),
              ),
            ],
          ),
        ),
        SizedBox(width: context.spacing.sm),
        Text(
          _formatCurrency(item.amountKrw),
          style: theme.textTheme.titleMedium?.copyWith(
            fontWeight: AppFontWeights.semibold,
          ),
        ),
      ],
    );
  }
}

class _EmptyIncomeText extends StatelessWidget {
  const _EmptyIncomeText();

  @override
  Widget build(BuildContext context) {
    return Text(
      '배당·이자 내역 없음',
      style: context.typography.body.copyWith(
        color: context.colors.neutralTextMuted,
      ),
    );
  }
}

class _IncomeSummary {
  const _IncomeSummary(this.rows, this.usd, this.krw, this.rate, this.report);

  final List<LedgerIncomeTransactionRecord> rows;
  final double usd;
  final double krw;
  final double? rate;
  final _IncomeAnalysisReport? report;

  List<String> get sourceTotals => [
    if (krw > 0) _formatCurrency(krw),
    if (usd > 0)
      MoneyfyDisplayCurrencySettings.formatAmountFromSource(
        usd,
        sourceCurrency: 'USD',
      ),
  ];
}

Future<_IncomeSummary> _loadIncomeAnalysisReport(
  List<LedgerIncomeTransactionRecord> ledgerRows,
) async {
  var krw = 0.0;
  var usd = 0.0;
  for (final row in ledgerRows) {
    if (row.currencyCode.toUpperCase() == 'USD') {
      usd += row.amount.abs();
    } else {
      krw += row.amount.abs();
    }
  }
  final usdKrwRate = usd > 0
      ? await AppDatabase.instance.fetchValuationRate()
      : null;
  if (usd > 0 && usdKrwRate == null) {
    return _IncomeSummary(ledgerRows, usd, krw, null, null);
  }
  final transactions = ledgerRows
      .map((row) {
        final type = switch (row.action) {
          'dividend' => '배당',
          'interest' => '이자',
          _ => row.action,
        };
        final amountKrw = amountInKrw(
          row.amount.abs(),
          row.currencyCode,
          usdKrwRate,
        );
        if (amountKrw <= 0) return null;
        return _IncomeTransaction(
          date: row.date,
          monthKey: _monthKey(row.date),
          yearKey: _yearKey(row.date),
          type: type,
          assetName: row.assetName,
          name: row.holdingName,
          symbol: row.symbol,
          amountKrw: amountKrw,
        );
      })
      .whereType<_IncomeTransaction>()
      .toList(growable: false);

  final monthTotals = _buildPeriodTotals(
    transactions,
    keyOf: (item) => item.monthKey,
    labelOf: _formatMonthLabel,
  );
  final yearTotals = _buildPeriodTotals(
    transactions,
    keyOf: (item) => item.yearKey,
    labelOf: (key) => '$key년',
  );
  final sourceTotals = _buildSourceTotals(transactions);

  return _IncomeSummary(
    ledgerRows,
    usd,
    krw,
    usdKrwRate,
    _IncomeAnalysisReport(
      transactions: transactions,
      months: monthTotals,
      years: yearTotals,
      sources: sourceTotals,
    ),
  );
}

List<_IncomePeriodTotal> _buildPeriodTotals(
  List<_IncomeTransaction> transactions, {
  required String Function(_IncomeTransaction item) keyOf,
  required String Function(String key) labelOf,
}) {
  final totals = <String, _MutableIncomeTotal>{};
  for (final item in transactions) {
    final key = keyOf(item);
    final total = totals.putIfAbsent(key, _MutableIncomeTotal.new);
    total.add(item);
  }
  return totals.entries
      .map(
        (entry) => _IncomePeriodTotal(
          key: entry.key,
          label: labelOf(entry.key),
          dividend: entry.value.dividend,
          interest: entry.value.interest,
        ),
      )
      .toList(growable: false)
    ..sort((a, b) => b.key.compareTo(a.key));
}

List<_IncomeSourceTotal> _buildSourceTotals(
  List<_IncomeTransaction> transactions,
) {
  final totals = <String, _MutableSourceTotal>{};
  for (final item in transactions) {
    final key = '${item.assetName}|${item.name}|${item.symbol}';
    final total = totals.putIfAbsent(
      key,
      () => _MutableSourceTotal(
        assetName: item.assetName,
        name: item.name,
        symbol: item.symbol,
      ),
    );
    total.add(item);
  }
  return totals.values
      .map(
        (item) => _IncomeSourceTotal(
          assetName: item.assetName,
          name: item.name,
          symbol: item.symbol,
          total: item.total,
          count: item.count,
        ),
      )
      .toList(growable: false)
    ..sort((a, b) => b.total.compareTo(a.total));
}

final _validMonth = RegExp(r'^\d{4}(0[1-9]|1[0-2])$');

class _IncomeAnalysisReport {
  const _IncomeAnalysisReport({
    required this.transactions,
    required this.months,
    required this.years,
    required this.sources,
  });

  final List<_IncomeTransaction> transactions;
  final List<_IncomePeriodTotal> months;
  final List<_IncomePeriodTotal> years;
  final List<_IncomeSourceTotal> sources;

  double get totalIncome =>
      transactions.fold<double>(0, (sum, item) => sum + item.amountKrw);

  double get dividendIncome => transactions
      .where((item) => item.type == '배당')
      .fold<double>(0, (sum, item) => sum + item.amountKrw);

  double get interestIncome => transactions
      .where((item) => item.type == '이자')
      .fold<double>(0, (sum, item) => sum + item.amountKrw);

  int get monthCount {
    if (months.isEmpty || months.any((row) => !_validMonth.hasMatch(row.key))) {
      return 0;
    }
    int ordinal(String key) =>
        int.parse(key.substring(0, 4)) * 12 + int.parse(key.substring(4, 6));
    return ordinal(months.first.key) - ordinal(months.last.key) + 1;
  }

  double get averageMonthlyIncome =>
      monthCount == 0 ? 0 : totalIncome / monthCount;

  String? get firstMonth => months.isEmpty ? null : months.last.label;

  String? get lastMonth => months.isEmpty ? null : months.first.label;
}

class _IncomePeriodTotal {
  const _IncomePeriodTotal({
    required this.key,
    required this.label,
    required this.dividend,
    required this.interest,
  });

  final String key;
  final String label;
  final double dividend;
  final double interest;

  double get total => dividend + interest;
}

class _IncomeSourceTotal {
  const _IncomeSourceTotal({
    required this.assetName,
    required this.name,
    required this.symbol,
    required this.total,
    required this.count,
  });

  final String assetName;
  final String name;
  final String symbol;
  final double total;
  final int count;
}

class _IncomeTransaction {
  const _IncomeTransaction({
    required this.date,
    required this.monthKey,
    required this.yearKey,
    required this.type,
    required this.assetName,
    required this.name,
    required this.symbol,
    required this.amountKrw,
  });

  final String date;
  final String monthKey;
  final String yearKey;
  final String type;
  final String assetName;
  final String name;
  final String symbol;
  final double amountKrw;
}

class _MutableIncomeTotal {
  double dividend = 0;
  double interest = 0;

  void add(_IncomeTransaction item) {
    if (item.type == '배당') {
      dividend += item.amountKrw;
    } else if (item.type == '이자') {
      interest += item.amountKrw;
    }
  }
}

class _MutableSourceTotal {
  _MutableSourceTotal({
    required this.assetName,
    required this.name,
    required this.symbol,
  });

  final String assetName;
  final String name;
  final String symbol;
  double total = 0;
  int count = 0;

  void add(_IncomeTransaction item) {
    total += item.amountKrw;
    count++;
  }
}

String _dateSortKey(String value) {
  final digits = RegExp(
    r'\d+',
  ).allMatches(value).map((match) => match.group(0)!).toList();
  if (digits.length >= 3) {
    return '${digits[0].padLeft(4, '0')}${digits[1].padLeft(2, '0')}${digits[2].padLeft(2, '0')}';
  }
  return value;
}

String _monthKey(String value) {
  final sortKey = _dateSortKey(value);
  return sortKey.length >= 6 ? sortKey.substring(0, 6) : value;
}

String _yearKey(String value) {
  final sortKey = _dateSortKey(value);
  return sortKey.length >= 4 ? sortKey.substring(0, 4) : value;
}

String _formatMonthLabel(String key) {
  if (key.length < 6) return key;
  final year = key.substring(0, 4);
  final month = int.tryParse(key.substring(4, 6)) ?? 0;
  return '$year년 $month월';
}

String _formatCurrency(double amount) {
  return MoneyfyDisplayCurrencySettings.formatAmountFromKrw(amount);
}
