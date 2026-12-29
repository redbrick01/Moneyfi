import 'package:moneyfy/widgets/app_refresh_indicator.dart';
import 'package:moneyfy/utils/monthly_pivot.dart';
import '../widgets/portfolio_comparison_panel.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:moneyfy/components/headers/detail_header_card.dart';
import 'package:moneyfy/components/icons/app_icon.dart';
import 'package:moneyfy/components/icons/app_icon_button.dart';
import 'package:moneyfy/components/panels/app_inner_panel.dart';
import 'package:moneyfy/components/chips/delta_chip.dart';
import 'package:moneyfy/components/rows/transaction_history_row.dart';
import 'package:moneyfy/components/separators/app_divider.dart';
import 'package:moneyfy/features/portfolio/widgets/portfolio_transaction_history_card.dart';
import 'package:moneyfy/design_system/spec.dart';
import 'package:moneyfy/design_system/context_extensions.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/features/portfolio/services/market_data_service.dart';
import 'package:moneyfy/features/portfolio/services/snapshot_visibility.dart';
import 'package:moneyfy/utils/display_currency.dart';
import 'package:moneyfy/widgets/moneyfy_ui.dart';

class SnapshotDetailPage extends StatefulWidget {
  SnapshotDetailPage({super.key, required DailyPortfolioSnapshot snapshot})
    : snapshotDate = snapshot.snapshotDate;

  const SnapshotDetailPage.forDate(this.snapshotDate, {super.key});

  final String snapshotDate;

  @override
  State<SnapshotDetailPage> createState() => _SnapshotDetailPageState();
}

class _SnapshotDetailPageState extends State<SnapshotDetailPage> {
  late String _currentDate;
  bool _hasSnapshot = false;
  List<SnapshotDisplayItem>? _currentItems;
  bool _loadFailed = false;
  List<SnapshotTransactionRecord> _currentTransactions = const [];
  String _note = '';
  DailyPortfolioSnapshot? _previousSnapshot;
  bool _missingRate = false;
  double? _previousDayTotalValue;
  Map<String, SnapshotDisplayItem> _previousItemByAssetKey = const {};
  final Set<String> _expandedAssetKeys = <String>{};
  bool _isNavigatingSnapshot = false;
  int _transitionDirection = 1;
  double _horizontalDragDx = 0;
  double _horizontalDragDy = 0;

  @override
  void initState() {
    super.initState();
    _currentDate = widget.snapshotDate;
    _loadPageData();
  }

  Future<void> _loadPageData() async {
    final date = _currentDate;
    try {
      final pageData = await _loadSnapshotAuxiliaryData(date);
      if (!mounted || _currentDate != date) return;
      setState(() {
        _applyPageData(pageData);
        _loadFailed = false;
      });
    } catch (_) {
      if (!mounted || _currentDate != date) return;
      setState(() => _loadFailed = true);
    }
  }

  void _applyPageData(_SnapshotAuxiliaryData pageData) {
    _hasSnapshot = pageData.hasSnapshot;
    _missingRate = pageData.missingRate;
    _currentItems = pageData.currentItems;
    _currentTransactions = pageData.currentTransactions;
    _note = pageData.note;
    _previousSnapshot = pageData.previousSnapshot;
    _previousDayTotalValue = pageData.previousDayTotalValue;
    _previousItemByAssetKey = pageData.previousItemByAssetKey;
  }

  Future<_SnapshotAuxiliaryData> _loadSnapshotAuxiliaryData(
    String snapshotDate,
  ) async {
    final db = AppDatabase.instance;
    final (currentSnapshot, transactions, cashTransactions) = await (
      db.fetchPortfolioSnapshotByDate(snapshotDate),
      db.fetchTransactionsForDate(snapshotDate),
      db.fetchCashTransactionsForDate(snapshotDate),
    ).wait;
    // Transactions can precede the first capture or fall on a missed day.
    if (currentSnapshot == null) {
      return _SnapshotAuxiliaryData(
        hasSnapshot: false,
        currentTransactions: [...transactions, ...cashTransactions],
      );
    }

    final visibility = SnapshotVisibility(
      await db.fetchAssets(includeClosed: true),
    );
    final comparisonDate = _comparisonSnapshotDate(snapshotDate);
    final previousDayDate = _previousDaySnapshotDate(snapshotDate);
    final previousSnapshot = await db.fetchPortfolioSnapshotByDate(
      comparisonDate,
    );
    final previousDaySnapshot = comparisonDate == previousDayDate
        ? previousSnapshot
        : await db.fetchPortfolioSnapshotByDate(previousDayDate);
    final dates = {
      snapshotDate,
      if (previousSnapshot != null) previousSnapshot.snapshotDate,
      if (previousDaySnapshot != null) previousDaySnapshot.snapshotDate,
    }.toList();

    final (items, holdings, cash, note) = await (
      db.fetchPortfolioSnapshotItemsByDates(dates),
      db.fetchPortfolioSnapshotHoldingItemsByDates(dates),
      db.fetchPortfolioSnapshotCashAccountsByDates(dates),
      db.fetchSnapshotNote(snapshotDate),
    ).wait;

    // An old capture can contain a placeholder rate. Never reprice it at today's rate.
    bool missingRate(DailyPortfolioSnapshot? data) =>
        data != null &&
        !isUsableUsdKrwRate(data.exchangeRate) &&
        (holdings.any(
              (h) =>
                  h.snapshotId == data.id &&
                  h.currencyCode.toUpperCase() == 'USD' &&
                  h.quantity != 0,
            ) ||
            cash.any(
              (c) =>
                  c.snapshotId == data.id &&
                  c.currencyCode.toUpperCase() == 'USD' &&
                  c.balance != 0,
            ));

    List<SnapshotDisplayItem> itemsFor(DailyPortfolioSnapshot? dateSnapshot) {
      if (dateSnapshot == null || missingRate(dateSnapshot)) return const [];
      final id = dateSnapshot.id;
      return visibility.buildItems(
        snapshot: dateSnapshot,
        items: items.where((item) => item.snapshotId == id).toList(),
        holdings: holdings.where((item) => item.snapshotId == id).toList(),
        cashAccounts: cash.where((item) => item.snapshotId == id).toList(),
      );
    }

    final currentItems = itemsFor(currentSnapshot);
    final previousItems = {
      for (final item in itemsFor(previousSnapshot)) item.assetKey: item,
    };
    final previousDayItems = previousDaySnapshot == previousSnapshot
        ? previousItems
        : {
            for (final item in itemsFor(previousDaySnapshot))
              item.assetKey: item,
          };
    final previousDayTotalValue =
        previousDaySnapshot == null || missingRate(previousDaySnapshot)
        ? null
        : previousDayItems.values.fold<double>(
            0,
            (sum, item) => sum + item.totalValuationAmount,
          );
    return _SnapshotAuxiliaryData(
      hasSnapshot: true,
      missingRate: missingRate(currentSnapshot),
      currentItems: currentItems,
      currentTransactions: [...transactions, ...cashTransactions],
      note: note,
      previousSnapshot: missingRate(previousSnapshot) ? null : previousSnapshot,
      previousDayTotalValue: previousDayTotalValue,
      previousItemByAssetKey: previousItems,
    );
  }

  Future<void> _refreshPage() async {
    await MarketDataService.instance.refreshAllMarketData();
    await _loadPageData();
  }

  Future<void> _navigateToAdjacentSnapshot({required bool goPrevious}) async {
    if (_isNavigatingSnapshot) return;

    _isNavigatingSnapshot = true;
    try {
      final targetSnapshot = goPrevious
          ? await AppDatabase.instance.fetchPreviousPortfolioSnapshot(
              _currentDate,
            )
          : await AppDatabase.instance.fetchNextPortfolioSnapshot(_currentDate);
      if (!mounted || targetSnapshot == null) return;

      final pageData = await _loadSnapshotAuxiliaryData(
        targetSnapshot.snapshotDate,
      );
      if (!mounted) return;

      setState(() {
        _transitionDirection = goPrevious ? -1 : 1;
        _currentDate = targetSnapshot.snapshotDate;
        _applyPageData(pageData);
        _loadFailed = false;
        _expandedAssetKeys.clear();
      });
    } finally {
      _isNavigatingSnapshot = false;
    }
  }

  Future<void> _editNote() async {
    final controller = TextEditingController(text: _note);
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(_note.trim().isEmpty ? '메모 작성' : '메모 수정'),
          content: TextField(
            controller: controller,
            maxLines: 5,
            minLines: 3,
            decoration: const InputDecoration(hintText: '스냅샷 메모를 입력하세요'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('취소'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('저장'),
            ),
          ],
        );
      },
    );

    if (saved != true) return;

    final note = controller.text.trim();
    await AppDatabase.instance.saveSnapshotNote(
      snapshotDate: _currentDate,
      note: note,
    );
    if (!mounted) return;
    setState(() {
      _note = note;
    });
  }

  @override
  Widget build(BuildContext context) {
    final date = _currentDate;
    final title = _formatSnapshotDate(date);
    final visibleItems = _currentItems;
    if (_loadFailed || visibleItems == null) {
      return Scaffold(
        appBar: AppBar(title: Text(title)),
        body: Center(
          child: _loadFailed
              ? TextButton(
                  onPressed: () {
                    setState(() => _loadFailed = false);
                    _loadPageData();
                  },
                  child: const Text('기록을 불러오지 못했어요. 다시 시도'),
                )
              : const CircularProgressIndicator(),
        ),
      );
    }
    final previousVisibleItemByAssetKey = _previousItemByAssetKey;
    final filteredTotalValue = visibleItems.fold<double>(
      0,
      (sum, item) => sum + item.totalValuationAmount,
    );
    final filteredTotalPurchase = visibleItems.fold<double>(
      0,
      (sum, item) => sum + item.totalPurchaseAmount,
    );
    final filteredPreviousTotalValue = previousVisibleItemByAssetKey.values
        .fold<double>(0, (sum, item) => sum + item.totalValuationAmount);
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      appBar: AppBar(title: Text(_hasSnapshot ? '$title 스냅샷' : '$title 거래 내역')),
      body: SafeArea(
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragStart: (_) {
            _horizontalDragDx = 0;
            _horizontalDragDy = 0;
          },
          onHorizontalDragUpdate: (details) {
            _horizontalDragDx += details.delta.dx;
            _horizontalDragDy += details.delta.dy.abs();
          },
          onHorizontalDragEnd: (details) {
            if (_isNavigatingSnapshot) return;

            final velocity = details.primaryVelocity ?? 0;
            final absDx = _horizontalDragDx.abs();
            final absDy = _horizontalDragDy.abs();
            final isHorizontalIntent = absDx > absDy * 1.2;
            final byDistance = absDx >= 48 && isHorizontalIntent;
            final byVelocity = velocity.abs() >= 120;

            if (!byDistance && !byVelocity) return;

            final goPrevious = byDistance
                ? _horizontalDragDx > 0
                : velocity > 0;
            if (goPrevious) {
              _navigateToAdjacentSnapshot(goPrevious: true);
            } else {
              _navigateToAdjacentSnapshot(goPrevious: false);
            }
          },
          child: AppRefreshIndicator(
            onRefresh: _refreshPage,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(
                context.contentHorizontalPadding,
                context.spacing.md,
                context.contentHorizontalPadding,
                context.spacing.sectionGap,
              ),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 260),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeOutCubic,
                transitionBuilder: (child, animation) {
                  final isIncoming = child.key == ValueKey(date);
                  final move = _transitionDirection * 0.12;
                  final offsetAnimation = isIncoming
                      // Incoming page enters from the opposite side.
                      ? Tween<Offset>(
                          begin: Offset(move, 0),
                          end: Offset.zero,
                        ).animate(
                          CurvedAnimation(
                            parent: animation,
                            curve: Curves.easeOutCubic,
                          ),
                        )
                      // Outgoing page exits toward the swipe direction.
                      : Tween<Offset>(
                          begin: Offset.zero,
                          end: Offset(-move, 0),
                        ).animate(
                          CurvedAnimation(
                            parent: animation,
                            curve: Curves.easeInCubic,
                          ),
                        );
                  return ClipRect(
                    child: SlideTransition(
                      position: offsetAnimation,
                      child: FadeTransition(
                        opacity: CurvedAnimation(
                          parent: animation,
                          curve: isIncoming
                              ? Curves.easeOutCubic
                              : Curves.easeInCubic,
                        ),
                        child: child,
                      ),
                    ),
                  );
                },
                child: Column(
                  key: ValueKey(date),
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_hasSnapshot && _missingRate)
                      const Text('환율 미확인 · 저장 당시 환율이 없어 원화 평가액과 증감을 표시할 수 없어요.')
                    else if (_hasSnapshot) ...[
                      _SummaryCard(
                        snapshotDate: date,
                        monthlyDate: _previousSnapshot?.snapshotDate,
                        currentTotalValue: filteredTotalValue,
                        currentTotalPurchase: filteredTotalPurchase,
                        previousTotalValue: _previousSnapshot == null
                            ? null
                            : filteredPreviousTotalValue,
                        previousDayTotalValue: _previousDayTotalValue,
                      ),
                      SizedBox(height: context.spacing.sectionGap),
                      MoneyfySectionCard(
                        title: '자산군별 구성',
                        headerBottomSpacing: 8,
                        child: visibleItems.isEmpty
                            ? Text(
                                '표시할 스냅샷 항목이 없습니다.',
                                style: Theme.of(context).textTheme.bodyMedium
                                    ?.copyWith(
                                      color: context.colors.neutralTextMuted,
                                    ),
                              )
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  for (final item in visibleItems) ...[
                                    _ExpandableSnapshotItemRow(
                                      item: item,
                                      previousItem:
                                          previousVisibleItemByAssetKey[item
                                              .assetKey],
                                      totalValue: filteredTotalValue,
                                      isExpanded: _expandedAssetKeys.contains(
                                        item.assetKey,
                                      ),
                                      onTap: () {
                                        final key = item.assetKey;
                                        setState(() {
                                          if (_expandedAssetKeys.contains(
                                            key,
                                          )) {
                                            _expandedAssetKeys.remove(key);
                                          } else {
                                            _expandedAssetKeys.add(key);
                                          }
                                        });
                                      },
                                    ),
                                    if (item != visibleItems.last) ...[
                                      const SizedBox(height: 8),
                                      AppDivider(),
                                      const SizedBox(height: 8),
                                    ],
                                  ],
                                ],
                              ),
                      ),
                      const SizedBox(height: 24),
                    ],
                    _SnapshotTransactionsCard(
                      transactions: _currentTransactions,
                    ),
                    if (_hasSnapshot) ...[
                      const SizedBox(height: 24),
                      _SnapshotNoteCard(note: _note, onEdit: _editNote),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SnapshotAuxiliaryData {
  const _SnapshotAuxiliaryData({
    required this.hasSnapshot,
    this.missingRate = false,
    this.currentItems = const [],
    required this.currentTransactions,
    this.note = '',
    this.previousSnapshot,
    this.previousDayTotalValue,
    this.previousItemByAssetKey = const {},
  });

  final bool hasSnapshot;
  final bool missingRate;
  final List<SnapshotDisplayItem> currentItems;
  final List<SnapshotTransactionRecord> currentTransactions;
  final String note;
  final DailyPortfolioSnapshot? previousSnapshot;
  final double? previousDayTotalValue;
  final Map<String, SnapshotDisplayItem> previousItemByAssetKey;
}

class _SnapshotEmbeddedCashAccountRow extends StatelessWidget {
  const _SnapshotEmbeddedCashAccountRow({required this.account});

  final SnapshotCashAccountRecord account;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AppInnerPanel(
      tone: AppInnerPanelTone.raised,
      padding: EdgeInsets.symmetric(
        horizontal: context.spacing.sm,
        vertical: context.spacing.xs,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  account.cashAccountName,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              Text(
                _formatSnapshotMoney(account.balance, account.currencyCode),
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: AppFontWeights.semibold,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            account.currencyCode,
            style: theme.textTheme.bodySmall?.copyWith(
              color: context.colors.neutralTextMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _SnapshotSectionLabel extends StatelessWidget {
  const _SnapshotSectionLabel({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Align(
      alignment: Alignment.centerLeft,
      child: Text(
        title,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: context.colors.neutralTextMuted,
          fontWeight: AppFontWeights.semibold,
        ),
      ),
    );
  }
}

class _SnapshotTransactionsCard extends StatelessWidget {
  const _SnapshotTransactionsCard({required this.transactions});

  final List<SnapshotTransactionRecord> transactions;

  @override
  Widget build(BuildContext context) {
    final showPrices = transactions.any((row) => !row.isCash);
    return PortfolioTransactionHistoryCard<SnapshotTransactionRecord>(
      transactions: transactions,
      showPriceDetailColumn: showPrices,
      rowBuilder: (context, transaction, showColumns) {
        String formatAmount(double amount) =>
            _formatSnapshotMoney(amount, transaction.currencyCode);
        final isMove = transaction.isHoldingMove;
        final quantity = transaction.quantity;
        final position = transaction.positionName.trim();
        final description = [
          position.isEmpty ? transaction.name : position,
          if (transaction.ledgerAction == 'settlement') '결제',
          if (isMove) transaction.assetTitle ?? '',
          if (isMove && quantity != '0')
            "수량 ${quantity.startsWith('-') ? '' : '+'}$quantity",
          if (!transaction.includeInCalculations) '기록전용',
        ].where((label) => label.isNotEmpty).join(' · ');
        return TransactionHistoryRow(
          date: transaction.date,
          typeLabel: transaction.type,
          description: description,
          amountText: isMove
              ? '—'
              : formatAmount(transaction.displayTotalAmount),
          amountColor: transactionHistoryAmountColor(context, transaction),
          priceDetail: transaction.isCash || isMove
              ? null
              : transactionHistoryPriceDetail(
                  transaction,
                  assetType: transaction.assetType,
                  formatAmount: formatAmount,
                ),
          showColumns: showColumns,
          showPriceDetailColumn: showPrices,
          isTrade: isTransactionHistoryTrade(transaction),
        );
      },
    );
  }
}

class _SnapshotNoteCard extends StatelessWidget {
  const _SnapshotNoteCard({required this.note, required this.onEdit});

  final String note;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasNote = note.trim().isNotEmpty;

    return MoneyfySectionCard(
      title: '메모',
      trailing: AppIconButton(
        tooltip: hasNote ? '메모 수정' : '메모 추가',
        onPressed: onEdit,
        icon: hasNote ? AppIconName.edit : AppIconName.add,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
      headerBottomSpacing: 8,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            hasNote ? note : '메모를 추가해 보세요',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: hasNote
                  ? context.colors.neutralText
                  : context.colors.neutralTextMuted,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({
    required this.snapshotDate,
    required this.monthlyDate,
    required this.currentTotalValue,
    required this.currentTotalPurchase,
    required this.previousTotalValue,
    required this.previousDayTotalValue,
  });

  final String snapshotDate;
  final String? monthlyDate;
  final double currentTotalValue;
  final double currentTotalPurchase;
  final double? previousTotalValue;
  final double? previousDayTotalValue;

  @override
  Widget build(BuildContext context) {
    final evaluationProfitAmount = currentTotalValue - currentTotalPurchase;
    final evaluationProfitRate = currentTotalPurchase == 0
        ? null
        : _calculateChangeRate(
            currentValue: currentTotalValue,
            previousValue: currentTotalPurchase,
          );
    final previousMonthChangeAmount = previousTotalValue == null
        ? null
        : currentTotalValue - previousTotalValue!;
    final previousMonthChangeRate = previousTotalValue == null
        ? null
        : _calculateChangeRate(
            currentValue: currentTotalValue,
            previousValue: previousTotalValue!,
          );
    final previousDayChangeAmount = previousDayTotalValue == null
        ? null
        : currentTotalValue - previousDayTotalValue!;
    final previousDayChangeRate = previousDayTotalValue == null
        ? null
        : _calculateChangeRate(
            currentValue: currentTotalValue,
            previousValue: previousDayTotalValue!,
          );
    return DetailHeaderCard(
      title: '총 자산',
      chips: const [],
      primaryText: _formatCurrency(currentTotalValue),
      secondaryRows: [
        PortfolioComparisonPanel(
          label: '스냅샷 상세',
          infoTitle: '자산 증감 기준',
          info: const ['총자산 증감에는 입출금이 포함돼요.'],
          updatedAt: null,
          valuation: (
            currency: 'KRW',
            amount: evaluationProfitAmount,
            percent: evaluationProfitRate,
          ),
          monthlyDate: monthlyDate,
          monthly: (
            currency: 'KRW',
            amount: previousMonthChangeAmount,
            percent: previousMonthChangeRate,
          ),
          dailyDate: previousDayTotalValue == null
              ? null
              : _previousDaySnapshotDate(snapshotDate),
          daily: (
            currency: 'KRW',
            amount: previousDayChangeAmount,
            percent: previousDayChangeRate,
          ),
        ),
      ],
    );
  }
}

class _SnapshotItemRow extends StatelessWidget {
  const _SnapshotItemRow({
    required this.item,
    required this.previousItem,
    required this.totalValue,
  });

  final SnapshotDisplayItem item;
  final SnapshotDisplayItem? previousItem;
  final double totalValue;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final weight = totalValue == 0
        ? 0.0
        : (item.totalValuationAmount / totalValue) * 100;
    final previousChangeAmount = previousItem == null
        ? null
        : item.totalValuationAmount - previousItem!.totalValuationAmount;
    final previousChangeRate = previousItem == null
        ? null
        : _calculateChangeRate(
            currentValue: item.totalValuationAmount,
            previousValue: previousItem!.totalValuationAmount,
          );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  item.assetTitle,
                  style: theme.textTheme.titleMedium,
                ),
              ),
              SizedBox(width: context.spacing.xs),
              Text(
                '${weight.toStringAsFixed(1)}%',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: context.colors.neutralTextMuted,
                  fontWeight: AppFontWeights.semibold,
                ),
              ),
            ],
          ),
        ),
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              _formatCurrency(item.totalValuationAmount),
              style: theme.textTheme.titleMedium?.copyWith(
                color: context.colors.neutralText,
                fontWeight: AppFontWeights.semibold,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  previousChangeAmount == null
                      ? '-'
                      : _formatSignedCurrency(previousChangeAmount),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: previousChangeAmount == null
                        ? context.colors.neutralTextMuted
                        : _changeColor(context, previousChangeAmount),
                    fontWeight: AppFontWeights.semibold,
                  ),
                ),
                if (previousChangeRate != null) ...[
                  SizedBox(width: context.spacing.xs),
                  DeltaChip(
                    value: previousChangeAmount ?? previousChangeRate,
                    percent: previousChangeRate,
                    mode: DeltaChipMode.percent,
                    vivid: true,
                  ),
                ],
              ],
            ),
          ],
        ),
      ],
    );
  }
}

class _ExpandableSnapshotItemRow extends StatelessWidget {
  const _ExpandableSnapshotItemRow({
    required this.item,
    required this.previousItem,
    required this.totalValue,
    required this.isExpanded,
    required this.onTap,
  });

  final SnapshotDisplayItem item;
  final SnapshotDisplayItem? previousItem;
  final double totalValue;
  final bool isExpanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final holdings = item.holdings;
    final cashAccounts = item.cashAccounts;
    final renderCashAccountsAsPrimaryList = item.assetTitle == '현금';

    return InkWell(
      borderRadius: BorderRadius.circular(VisualSpec.surface.radiusCard),
      onTap: holdings.isEmpty && cashAccounts.isEmpty ? null : onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: context.spacing.xs),
        child: Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: _SnapshotItemRow(
                    item: item,
                    previousItem: previousItem,
                    totalValue: totalValue,
                  ),
                ),
              ],
            ),
            AnimatedSize(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              alignment: Alignment.topCenter,
              child: isExpanded
                  ? Padding(
                      padding: EdgeInsets.only(top: context.spacing.sm),
                      child: Column(
                        children: [
                          if (holdings.isNotEmpty) ...[
                            for (final holding in holdings) ...[
                              _SnapshotHoldingRow(holding: holding),
                              if (holding != holdings.last)
                                const SizedBox(height: 8),
                            ],
                          ],
                          if (cashAccounts.isNotEmpty) ...[
                            if (!renderCashAccountsAsPrimaryList) ...[
                              if (holdings.isNotEmpty)
                                const SizedBox(height: 8),
                              const _SnapshotSectionLabel(title: '현금 계좌'),
                              const SizedBox(height: 8),
                            ],
                            for (final account in cashAccounts) ...[
                              _SnapshotEmbeddedCashAccountRow(account: account),
                              if (account != cashAccounts.last)
                                const SizedBox(height: 8),
                            ],
                          ],
                        ],
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
          ],
        ),
      ),
    );
  }
}

class _SnapshotHoldingRow extends StatelessWidget {
  const _SnapshotHoldingRow({required this.holding});

  final DailyPortfolioSnapshotHoldingItem holding;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AppInnerPanel(
      tone: AppInnerPanelTone.raised,
      padding: EdgeInsets.symmetric(
        horizontal: context.spacing.sm,
        vertical: context.spacing.xs,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  holding.holdingName,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    fontWeight: AppFontWeights.semibold,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: context.spacing.xs,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (holding.holdingSymbol.isNotEmpty)
                      Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: context.spacing.xs,
                          vertical: context.spacing.xs,
                        ),
                        decoration: BoxDecoration(
                          color: context.surfaces.surfaceRaised,
                          borderRadius: BorderRadius.circular(
                            context.radius.rPill,
                          ),
                          border: Border.all(
                            color: context.colors.neutralOutline,
                          ),
                        ),
                        child: Text(
                          holding.holdingSymbol,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: context.colors.neutralTextMuted,
                            fontWeight: AppFontWeights.semibold,
                          ),
                        ),
                      ),
                    Text(
                      '${holding.quantity}',
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: context.colors.neutralTextMuted,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                _formatCurrency(holding.totalValuationAmount),
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: context.colors.neutralText,
                  fontWeight: AppFontWeights.semibold,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _formatSignedCurrency(holding.profitAmount),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: _changeColor(context, holding.profitAmount),
                      fontWeight: AppFontWeights.semibold,
                    ),
                  ),
                  SizedBox(width: context.spacing.xs),
                  DeltaChip(
                    value: holding.profitAmount,
                    percent: holding.profitRate,
                    mode: DeltaChipMode.percent,
                    vivid: true,
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }
}

Color _changeColor(BuildContext context, double value) {
  if (value > 0) return context.colors.gainOn;
  if (value < 0) return context.colors.lossOn;
  return context.colors.neutralTextMuted;
}

double? _calculateChangeRate({
  required double currentValue,
  required double previousValue,
}) {
  if (previousValue == 0) return null;
  return ((currentValue - previousValue) / previousValue) * 100;
}

String _formatCurrency(double amount) {
  return MoneyfyDisplayCurrencySettings.formatAmountFromKrw(amount);
}

String _formatSignedCurrency(double amount) {
  final prefix = amount > 0 ? '+' : '';
  return '$prefix${_formatCurrency(amount)}';
}

String _formatSnapshotMoney(double amount, String currencyCode) {
  return MoneyfyDisplayCurrencySettings.formatAmountFromSource(
    amount,
    sourceCurrency: currencyCode,
    exchangeRate: 1,
  );
}

String _formatSnapshotDate(String value) {
  final date = DateTime.parse(value);
  return '${date.year}.${date.month}.${date.day}';
}

String _comparisonSnapshotDate(String value) {
  final date = DateTime.parse(value);
  final comparisonDate = MonthlyPivot.current.periodStart(
    date,
    includeToday: false,
  );
  final month = comparisonDate.month.toString().padLeft(2, '0');
  final day = comparisonDate.day.toString().padLeft(2, '0');
  return '${comparisonDate.year}-$month-$day';
}

String _previousDaySnapshotDate(String value) {
  final date = DateTime.parse(value);
  final dateOnly = DateTime(date.year, date.month, date.day);
  final previousDay = dateOnly.subtract(const Duration(days: 1));
  final month = previousDay.month.toString().padLeft(2, '0');
  final day = previousDay.day.toString().padLeft(2, '0');
  return '${previousDay.year}-$month-$day';
}
