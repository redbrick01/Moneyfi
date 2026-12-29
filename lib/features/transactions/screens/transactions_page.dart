import 'package:moneyfy/utils/monthly_pivot.dart';
import 'package:flutter/material.dart';

import 'package:moneyfy/components/chips/moneyfy_pill.dart';
import 'package:moneyfy/components/icons/app_icon.dart';
import 'package:moneyfy/components/separators/app_divider.dart';
import 'package:moneyfy/components/panels/app_sheet_surface.dart';
import 'package:moneyfy/components/rows/transaction_history_row.dart';
import 'package:moneyfy/features/portfolio/widgets/holding_move_return_dialog.dart';
import 'package:moneyfy/components/section_card.dart';
import 'package:moneyfy/components/states/empty_state.dart';
import 'package:moneyfy/components/states/retry_row.dart';
import 'package:moneyfy/components/states/skeletons.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/design_system/context_extensions.dart';
import 'package:moneyfy/design_system/spec.dart';
import 'package:moneyfy/features/portfolio/models/asset_item.dart';
import 'package:moneyfy/navigation/moneyfy_navigation.dart';
import 'package:moneyfy/navigation/moneyfy_routes.dart';
import 'package:moneyfy/features/sync/services/sync_service.dart';
import 'package:moneyfy/ui_scaffold/app_page_scaffold.dart';
import 'package:moneyfy/utils/display_currency.dart';
import 'package:moneyfy/features/transactions/screens/forms/cash_transaction_form_page.dart';
import 'package:moneyfy/features/transactions/screens/forms/transaction_form_page.dart';

class TransactionsPage extends StatefulWidget {
  const TransactionsPage({
    super.key,
    this.scrollController,
    this.dataRefreshTick = 0,
    this.remoteRefresh,
    this.assetsFutureForTesting,
  });

  final ScrollController? scrollController;
  final int dataRefreshTick;
  final Future<bool> Function()? remoteRefresh;
  final Future<List<AssetItem>>? assetsFutureForTesting;

  @override
  State<TransactionsPage> createState() => _TransactionsPageState();
}

class _TransactionsPageState extends State<TransactionsPage> {
  static const int _defaultVisiblePeriodCount = 1;
  static const int _defaultLoadMorePeriodCount = 1;
  late Future<_TransactionsPageData> _pageFuture;
  late final TextEditingController _searchController;
  late int _visiblePeriodLimit;
  _TransactionFilters _filters = _TransactionFilters();

  @override
  void initState() {
    super.initState();
    _visiblePeriodLimit = _defaultVisiblePeriodCount;
    _searchController = TextEditingController()
      ..addListener(_handleSearchChanged);
    _pageFuture = _loadPageData();
  }

  @override
  void dispose() {
    _searchController
      ..removeListener(_handleSearchChanged)
      ..dispose();
    super.dispose();
  }

  void _handleSearchChanged() {
    if (!mounted) return;
    setState(_resetVisiblePeriodLimit);
  }

  @override
  void didUpdateWidget(covariant TransactionsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.dataRefreshTick != widget.dataRefreshTick) {
      setState(() {
        _resetVisiblePeriodLimit();
        _pageFuture = _loadPageData();
      });
    }
  }

  Future<_TransactionsPageData> _loadPageData() async {
    final assets =
        await (widget.assetsFutureForTesting ??
            AppDatabase.instance.fetchAssets(includeClosed: true));
    final accounts = <_TransactionAccountOption>[];
    final rawRows = <_TransactionEntry>[];
    final hiddenInvestmentEventIds = <int>{};
    final lockedAssetIds = {
      for (final asset in assets)
        if (asset.isClosed || asset.pendingClosed == true) asset.id,
    };
    final lockedEventIds = <int>{};

    for (final asset in assets) {
      for (final holding in asset.holdings) {
        final assetId = holding.assetId;
        final holdingId = holding.id;
        if (assetId == null || holdingId == null) continue;

        final account = _TransactionAccountOption(
          assetId: assetId,
          assetClientId: asset.clientId,
          symbol: holding.symbol,
          holdingId: holdingId,
          holdingClientId: holding.clientId,
          title: holding.name,
          subtitle: asset.alias.isEmpty ? asset.title : asset.alias,
          isCash: holding.isCashLike,
          assetType: holding.assetType ?? holding.assetTitle,
          currencyCode: holding.currencyCode,
          exchangeRate: holding.exchangeRate,
        );
        if (!lockedAssetIds.contains(asset.id)) accounts.add(account);
        for (final transaction in holding.transactions) {
          final eventId = transaction.ledgerEventId;
          if (eventId != null &&
              (lockedAssetIds.contains(asset.id) ||
                  (transaction.assetId != null &&
                      lockedAssetIds.contains(transaction.assetId)))) {
            lockedEventIds.add(eventId);
          }
        }

        if (!asset.isClosed && (asset.isHidden || holding.isHidden)) {
          if (!account.isCash) {
            hiddenInvestmentEventIds.addAll(
              holding.transactions
                  .map((transaction) => transaction.ledgerEventId)
                  .whereType<int>(),
            );
          }
          continue;
        }

        for (var index = 0; index < holding.transactions.length; index++) {
          rawRows.add(
            _TransactionEntry(
              transaction: holding.transactions[index],
              account: account,
              currencyCode: holding.currencyCode,
              exchangeRate: holding.exchangeRate,
              originalIndex: index,
              isReadOnly:
                  lockedAssetIds.contains(asset.id) ||
                  (holding.transactions[index].assetId != null &&
                      lockedAssetIds.contains(
                        holding.transactions[index].assetId,
                      )),
            ),
          );
        }
      }
    }

    // Cash settlement lines belong to the originating investment transaction.
    rawRows.removeWhere(
      (entry) =>
          entry.account.isCash &&
          hiddenInvestmentEventIds.contains(entry.transaction.ledgerEventId),
    );
    final rows = _groupEntriesByLedgerEvent(
      rawRows,
      lockedEventIds: lockedEventIds,
    );
    rows.sort(_compareTransactionEntries);
    return _TransactionsPageData(
      entries: List.unmodifiable(rows),
      accounts: List.unmodifiable(accounts),
    );
  }

  Future<void> _refreshPage() async {
    await _refreshRemoteData();
    final nextFuture = _loadPageData();
    setState(() {
      _resetVisiblePeriodLimit();
      _pageFuture = nextFuture;
    });
    try {
      await nextFuture;
    } catch (_) {
      // FutureBuilder renders the error state; pull-to-refresh should settle.
    }
  }

  Future<void> _refreshRemoteData() async {
    try {
      final refresh = widget.remoteRefresh;
      if (refresh != null) {
        await refresh();
        return;
      }
      if (SyncService.instance.canSync) {
        await SyncService.instance.refreshFromServer(
          reason: 'transactions_page_pull_refresh',
        );
      }
    } catch (_) {
      // The local reload below still gives the user the latest available state.
    }
  }

  Future<void> _openCreateFlow(_TransactionsPageData data) async {
    if (data.accounts.isEmpty) return;
    final kind = await showModalBottomSheet<_TransactionCreateKind>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(
        context,
      ).colorScheme.surface.withValues(alpha: 0),
      barrierColor: Theme.of(context).colorScheme.scrim.withValues(
        alpha: VisualSpec.surface.modalBarrierAlpha,
      ),
      builder: (context) =>
          _TransactionKindPickerSheet(accounts: data.accounts),
    );
    if (kind == null || !mounted) return;

    final account = data.accounts.firstWhere(
      (account) => kind == _TransactionCreateKind.cash
          ? account.isCash
          : !account.isCash,
    );
    await _openTransactionForm(account);
  }

  Future<void> _openAssetFormForEmptyState() async {
    final changed = await context.openAssetCreate();
    if (changed == true && mounted) {
      setState(() {
        _resetVisiblePeriodLimit();
        _pageFuture = _loadPageData();
      });
    }
  }

  void _resetVisiblePeriodLimit() {
    _visiblePeriodLimit = _defaultVisiblePeriodCount;
  }

  void _showMoreEntries() {
    setState(() {
      _visiblePeriodLimit += _defaultLoadMorePeriodCount;
    });
  }

  void _resetQuery() {
    if (_searchController.text.isNotEmpty) {
      _searchController.clear();
    }
    setState(() {
      _resetVisiblePeriodLimit();
      _filters = _TransactionFilters();
    });
  }

  Future<void> _openFilterSheet(_FilterOptions options) async {
    final result = await showModalBottomSheet<_TransactionFilters>(
      context: context,
      showDragHandle: false,
      isScrollControlled: true,
      backgroundColor: Theme.of(
        context,
      ).colorScheme.surface.withValues(alpha: 0),
      barrierColor: Theme.of(context).colorScheme.scrim.withValues(
        alpha: VisualSpec.surface.modalBarrierAlpha,
      ),
      builder: (context) =>
          _TransactionFilterSheet(initial: _filters, options: options),
    );
    if (result == null || !mounted) return;

    setState(() {
      _resetVisiblePeriodLimit();
      _filters = result;
    });
  }

  void _selectQuickFilter(_TransactionCategoryFilter filter) {
    setState(() {
      _resetVisiblePeriodLimit();
      _filters.toggleCategory(filter);
    });
  }

  Future<void> _openTransactionForm(
    _TransactionAccountOption account, {
    TransactionItem? item,
  }) async {
    if (item != null && item.isLedgerBacked) {
      final canEdit = account.isCash
          ? item.canOpenCashFormFromLedger
          : item.canOpenInvestmentFormFromLedger;
      if (!canEdit) {
        _showBlockedLedgerMessage(account);
        return;
      }
    }

    final bool? changed;
    if (item == null) {
      changed = account.isCash
          ? await context.openCashTransactionCreate(
              assetId: account.assetId,
              holdingId: account.holdingId,
              holdingClientId: account.holdingClientId,
              defaultName: account.title,
            )
          : await context.openTransactionCreate(
              assetId: account.assetId,
              holdingId: account.holdingId,
              holdingClientId: account.holdingClientId,
              defaultName: account.title,
            );
    } else {
      changed = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => account.isCash
              ? CashTransactionFormPage(
                  assetId: account.assetId,
                  holdingId: account.holdingId,
                  holdingClientId: account.holdingClientId,
                  item: item,
                  defaultName: account.title,
                )
              : TransactionFormPage(
                  assetId: account.assetId,
                  holdingId: account.holdingId,
                  holdingClientId: account.holdingClientId,
                  item: item,
                  defaultName: account.title,
                ),
        ),
      );
    }

    if (changed == true && mounted) {
      setState(() {
        _resetVisiblePeriodLimit();
        _pageFuture = _loadPageData();
      });
    }
  }

  void _showBlockedLedgerMessage(_TransactionAccountOption account) {
    final message = account.isCash
        ? '이 원장 라인은 원본 투자 거래에서 관리됩니다.'
        : '이 원장 라인은 직접 수정할 수 없습니다.';
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_TransactionsPageData>(
      future: _pageFuture,
      builder: (context, snapshot) {
        final data = snapshot.data ?? _TransactionsPageData.empty();
        final matchingEntries = _matchingEntries(data.entries);
        final shownPeriodKeys = matchingEntries
            .map((entry) => entry.statementPeriodKey)
            .toSet()
            .take(_visiblePeriodLimit)
            .toSet();
        final shownEntries = matchingEntries
            .where(
              (entry) => shownPeriodKeys.contains(entry.statementPeriodKey),
            )
            .toList(growable: false);
        final resultLabel = matchingEntries.length == data.entries.length
            ? '전체'
            : '조건 일치';
        return AppPageScaffold(
          title: '거래',
          subtitle: data.entries.isEmpty
              ? null
              : shownEntries.length == matchingEntries.length
              ? '$resultLabel ${shownEntries.length}건'
              : '표시 ${shownEntries.length}건 · '
                    '$resultLabel ${matchingEntries.length}건',
          enablePullToRefresh: true,
          onRefresh: _refreshPage,
          hasFloatingNavInset: true,
          scrollController: widget.scrollController,
          actions: [
            IconButton(
              tooltip: '거래 추가',
              onPressed: data.accounts.isEmpty
                  ? null
                  : () => _openCreateFlow(data),
              icon: Icon(
                VisualSpec.icon.add,
                size: VisualSpec.icon.sizeDefault,
              ),
            ),
          ],
          body: _buildBody(
            snapshot,
            data,
            shownEntries,
            hasMorePeriods: shownEntries.length < matchingEntries.length,
          ),
        );
      },
    );
  }

  List<_TransactionEntry> _matchingEntries(List<_TransactionEntry> entries) {
    final query = _searchController.text.trim().toLowerCase();
    return entries
        .where((entry) {
          if (!_filters.matches(entry)) return false;
          if (query.isEmpty) return true;
          return entry.searchText.contains(query);
        })
        .toList(growable: false);
  }

  Widget _buildBody(
    AsyncSnapshot<_TransactionsPageData> snapshot,
    _TransactionsPageData data,
    List<_TransactionEntry> shownEntries, {
    required bool hasMorePeriods,
  }) {
    if (snapshot.connectionState == ConnectionState.waiting) {
      return const SkeletonList(rows: 8, rowHeight: 72, hasLeading: true);
    }

    if (snapshot.hasError) {
      return RetryRow(message: '거래 내역 조회 실패', onRetry: _refreshPage);
    }

    if (data.entries.isEmpty) {
      final hasAccounts = data.accounts.isNotEmpty;
      return EmptyStateCard(
        title: hasAccounts ? '아직 거래 내역이 없어요' : '거래를 기록할 계좌가 없어요',
        icon: AppIconName.wallet,
        actionLabel: hasAccounts ? '거래 추가' : '자산 추가',
        onAction: hasAccounts
            ? () => _openCreateFlow(data)
            : _openAssetFormForEmptyState,
        variant: EmptyStateVariant.embedded,
      );
    }

    final options = data.options;
    return Column(
      children: [
        _TransactionQueryPanel(
          filters: _filters,
          options: options,
          searchController: _searchController,
          onQuickFilterChanged: _selectQuickFilter,
          onFilterPressed: () => _openFilterSheet(options),
          onReset: _resetQuery,
        ),
        SizedBox(height: context.spacing.sectionGap),
        if (shownEntries.isEmpty)
          EmptyStateCard(
            title: '조건에 맞는 거래가 없어요',
            icon: AppIconName.inbox,
            actionLabel: '조건 초기화',
            onAction: _resetQuery,
            variant: EmptyStateVariant.embedded,
          )
        else
          _buildWeeklyHistory(shownEntries),
        if (hasMorePeriods)
          _TransactionLoadMoreButton(onPressed: _showMoreEntries),
      ],
    );
  }

  Widget _buildWeeklyHistory(List<_TransactionEntry> entries) {
    // Group after pagination so a week across two periods stays in one card.
    final weeks = <DateTime?, List<_TransactionEntry>>{};
    for (final entry in entries) {
      final date = TransactionItem.parseDay(entry.transaction.date);
      final monday = date == null
          ? null
          : DateTime(date.year, date.month, date.day - date.weekday + 1);
      (weeks[monday] ??= []).add(entry);
    }
    final inset = context.cardPadding();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: inset),
          child: Text('거래 내역', style: context.typography.sectionTitle),
        ),
        for (final (index, week) in weeks.entries.indexed) ...[
          SizedBox(
            height: index == 0
                ? context.spacing.sm
                : context.spacing.sectionGap,
          ),
          SectionCard(
            key: ValueKey(week.key),
            padding: EdgeInsets.fromLTRB(
              inset,
              inset,
              inset,
              context.spacing.xs,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                OverflowBar(
                  alignment: MainAxisAlignment.spaceBetween,
                  overflowAlignment: OverflowBarAlignment.start,
                  spacing: context.spacing.sm,
                  children: [
                    Text(
                      _weekLabel(week.key),
                      style: context.typography.cardTitle,
                    ),
                    Text(
                      '${week.value.length}건',
                      style: context.typography.meta,
                    ),
                  ],
                ),
                TransactionHistoryLayout(
                  builder: (context, showColumns) => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: _buildTransactionListChildren(
                      week.value,
                      showColumns: showColumns,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  List<Widget> _buildTransactionListChildren(
    List<_TransactionEntry> entries, {
    required bool showColumns,
  }) {
    const weekdays = ['월', '화', '수', '목', '금', '토', '일'];
    final children = <Widget>[];
    String? previousDay;
    for (final entry in entries) {
      final raw = entry.transaction.date;
      final day = TransactionItem.parseDay(raw);
      final label = day == null
          ? raw
          : '${day.month.toString().padLeft(2, '0')}.${day.day.toString().padLeft(2, '0')}';
      if (label != previousDay) {
        final dateText = Text(
          label,
          semanticsLabel: raw,
          style: context.typography.meta.copyWith(
            fontWeight: AppFontWeights.semibold,
          ),
        );
        children.add(
          Padding(
            padding: EdgeInsets.only(top: context.spacing.sm),
            child: Semantics(
              header: true,
              child: day == null
                  ? dateText
                  : Row(
                      children: [
                        dateText,
                        SizedBox(width: context.spacing.xs),
                        Text(
                          '${weekdays[day.weekday - 1]}요일',
                          style: context.typography.meta,
                        ),
                        SizedBox(width: context.spacing.sm),
                        const Expanded(child: AppDivider(inset: 0)),
                      ],
                    ),
            ),
          ),
        );
        previousDay = label;
      }
      children.add(
        _TransactionEntryRow(
          key: ValueKey(
            'transactions-page-${entry.entryKey}-${entry.account.holdingId}-${entry.originalIndex}',
          ),
          entry: entry,
          showColumns: showColumns,
          onTap: () =>
              _openTransactionForm(entry.account, item: entry.transaction),
          onReverse: !entry.isReadOnly && entry.transaction.canReverseMove
              ? () async {
                  if (await showHoldingMoveReturn(context, entry.transaction) &&
                      mounted) {
                    final nextPage = _loadPageData();
                    setState(() {
                      _pageFuture = nextPage;
                    });
                  }
                }
              : null,
        ),
      );
    }

    return children;
  }
}

class _TransactionLoadMoreButton extends StatelessWidget {
  const _TransactionLoadMoreButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(top: context.spacing.xs),
      child: Align(
        alignment: Alignment.center,
        child: TextButton.icon(
          onPressed: onPressed,
          icon: const Icon(Icons.keyboard_arrow_down_rounded),
          label: const Text('이전 기간 더 보기'),
          style: TextButton.styleFrom(
            foregroundColor: context.colors.neutralTextMuted,
            textStyle: context.typography.meta.copyWith(
              fontWeight: AppFontWeights.semibold,
            ),
          ),
        ),
      ),
    );
  }
}

class _TransactionQueryPanel extends StatelessWidget {
  const _TransactionQueryPanel({
    required this.filters,
    required this.options,
    required this.searchController,
    required this.onQuickFilterChanged,
    required this.onFilterPressed,
    required this.onReset,
  });

  final TextEditingController searchController;
  final _TransactionFilters filters;
  final _FilterOptions options;
  final ValueChanged<_TransactionCategoryFilter> onQuickFilterChanged;
  final VoidCallback onFilterPressed;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final summary = filters.summary(options, searchController.text);
    return SectionCard(
      dense: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: searchController,
                  textInputAction: TextInputAction.search,
                  style: context.typography.body,
                  decoration: InputDecoration(
                    hintText: '거래 검색',
                    prefixIcon: Icon(
                      VisualSpec.icon.search,
                      size: VisualSpec.icon.sizeSmall,
                    ),
                    prefixIconConstraints: BoxConstraints(
                      minWidth: 44.0,
                      minHeight: VisualSpec.icon.minTapTarget,
                    ),
                    suffixIcon: searchController.text.trim().isEmpty
                        ? null
                        : IconButton(
                            tooltip: '검색어 지우기',
                            onPressed: searchController.clear,
                            icon: Icon(
                              VisualSpec.icon.close,
                              size: VisualSpec.icon.sizeSmall,
                            ),
                          ),
                    suffixIconConstraints: BoxConstraints(
                      minWidth: VisualSpec.icon.minTapTarget,
                      minHeight: VisualSpec.icon.minTapTarget,
                    ),
                    constraints: BoxConstraints(
                      minHeight: VisualSpec.icon.minTapTarget,
                    ),
                    contentPadding: EdgeInsets.symmetric(
                      horizontal: context.spacing.sm,
                      vertical: context.spacing.sm,
                    ),
                    isDense: true,
                    filled: true,
                    fillColor: colorScheme.surface,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(context.radius.rPill),
                      borderSide: BorderSide(color: colorScheme.outlineVariant),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(context.radius.rPill),
                      borderSide: BorderSide(color: colorScheme.outlineVariant),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(context.radius.rPill),
                      borderSide: BorderSide(color: colorScheme.primary),
                    ),
                  ),
                ),
              ),
              SizedBox(width: context.spacing.xs),
              _TransactionFilterButton(
                activeCount: filters.activeCount,
                onPressed: onFilterPressed,
              ),
            ],
          ),
          SizedBox(height: context.spacing.sm),
          _QuickFilterStrip(filters: filters, onChanged: onQuickFilterChanged),
          if (summary != null) ...[
            SizedBox(height: context.spacing.sm),
            _ActiveFilterSummary(summary: summary, onReset: onReset),
          ],
        ],
      ),
    );
  }
}

class _TransactionFilterButton extends StatelessWidget {
  const _TransactionFilterButton({
    required this.activeCount,
    required this.onPressed,
  });

  final int activeCount;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isActive = activeCount > 0;
    return Semantics(
      button: true,
      label: '거래 상세 필터',
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          OutlinedButton.icon(
            onPressed: onPressed,
            icon: Icon(VisualSpec.icon.filter, size: VisualSpec.icon.sizeSmall),
            label: const Text('필터'),
            style: OutlinedButton.styleFrom(
              minimumSize: Size(0, VisualSpec.icon.minTapTarget),
              padding: EdgeInsets.symmetric(horizontal: context.spacing.sm),
              foregroundColor: isActive
                  ? colorScheme.primary
                  : colorScheme.onSurfaceVariant,
              side: BorderSide(
                color: isActive
                    ? colorScheme.primary
                    : colorScheme.outlineVariant,
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(context.radius.rPill),
              ),
            ),
          ),
          if (isActive)
            Positioned(
              right: -2,
              top: -4,
              child: Container(
                constraints: BoxConstraints(
                  minWidth: VisualSpec.icon.sizeBadge - 2,
                  minHeight: VisualSpec.icon.sizeBadge - 2,
                ),
                padding: EdgeInsets.symmetric(horizontal: context.spacing.xs),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: colorScheme.primary,
                  borderRadius: BorderRadius.circular(context.radius.rPill),
                  border: Border.all(color: colorScheme.surface, width: 2),
                ),
                child: Text(
                  '$activeCount',
                  style: context.typography.meta.copyWith(
                    color: colorScheme.onPrimary,
                    fontSize: context.fontSizes.s12,
                    fontWeight: AppFontWeights.bold,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ActiveFilterSummary extends StatelessWidget {
  const _ActiveFilterSummary({required this.summary, required this.onReset});

  final String summary;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: Text(
            summary,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: context.typography.meta.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        SizedBox(width: context.spacing.xs),
        TextButton(
          onPressed: onReset,
          style: TextButton.styleFrom(
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.symmetric(horizontal: context.spacing.xs),
            minimumSize: const Size(0, 32),
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: const Text('초기화'),
        ),
      ],
    );
  }
}

class _QuickFilterStrip extends StatelessWidget {
  const _QuickFilterStrip({required this.filters, required this.onChanged});

  final _TransactionFilters filters;
  final ValueChanged<_TransactionCategoryFilter> onChanged;

  static const values = [
    _TransactionCategoryFilter.all,
    _TransactionCategoryFilter.buy,
    _TransactionCategoryFilter.sell,
    _TransactionCategoryFilter.dividend,
    _TransactionCategoryFilter.cashFlow,
  ];

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (final value in values) ...[
            Builder(
              builder: (context) {
                final isSelected = filters.isSelected(value);
                final pillStyle = MoneyfyPillStyle.resolve(
                  context,
                  size: MoneyfyPillSize.lg,
                  tone: isSelected
                      ? MoneyfyPillTone.primary
                      : MoneyfyPillTone.neutral,
                  variant: isSelected
                      ? MoneyfyPillVariant.selected
                      : MoneyfyPillVariant.outline,
                );
                return RawChip(
                  label: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        value == _TransactionCategoryFilter.all
                            ? '전체'
                            : value.label,
                      ),
                      if (isSelected) ...[
                        SizedBox(width: context.spacing.xs),
                        Icon(
                          VisualSpec.icon.check,
                          size: VisualSpec.icon.chipIcon,
                          color: pillStyle.foreground,
                        ),
                      ],
                    ],
                  ),
                  selected: isSelected,
                  onPressed: () => onChanged(value),
                  showCheckmark: false,
                  visualDensity: VisualDensity.standard,
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  backgroundColor: pillStyle.background,
                  selectedColor: pillStyle.background,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(pillStyle.radius),
                  ),
                  padding: pillStyle.padding,
                  labelPadding: EdgeInsets.zero,
                  side: BorderSide(
                    color: pillStyle.border,
                    width: pillStyle.borderWidth,
                  ),
                  labelStyle: pillStyle.textStyle.copyWith(
                    fontWeight: isSelected
                        ? AppFontWeights.semibold
                        : AppFontWeights.medium,
                  ),
                );
              },
            ),
            if (value != values.last) SizedBox(width: context.spacing.xs),
          ],
        ],
      ),
    );
  }
}

// Empty sets mean all. The sheet edits its own copy until results are applied.
class _TransactionFilters {
  _TransactionFilters();

  _TransactionFilters.copy(_TransactionFilters other) {
    period = other.period;
    categories.addAll(other.categories);
    groups.addAll(other.groups);
    accounts.addAll(other.accounts);
  }

  _TransactionPeriodFilter period = _TransactionPeriodFilter.all;
  final categories = <_TransactionCategoryFilter>{};
  final groups = <String>{};
  final accounts = <String>{};

  static const _cashTypes = {
    _TransactionCategoryFilter.deposit,
    _TransactionCategoryFilter.withdrawal,
  };

  bool isSelected(_TransactionCategoryFilter type) => switch (type) {
    _TransactionCategoryFilter.all => categories.isEmpty,
    _TransactionCategoryFilter.cashFlow => categories.containsAll(_cashTypes),
    _ => categories.contains(type),
  };

  void toggleCategory(_TransactionCategoryFilter type) {
    if (type == _TransactionCategoryFilter.all) {
      categories.clear();
    } else if (type == _TransactionCategoryFilter.cashFlow) {
      if (isSelected(type)) {
        categories.removeAll(_cashTypes);
      } else {
        categories.addAll(_cashTypes);
      }
    } else if (!categories.remove(type)) {
      categories.add(type);
    }
  }

  bool matches(_TransactionEntry entry) {
    if (!period.matches(entry)) return false;
    if (categories.isNotEmpty &&
        !categories.any((type) => type.matches(entry))) {
      return false;
    }
    // Both conditions must match the same side of a transfer.
    return (groups.isEmpty && accounts.isEmpty) ||
        entry.participants.any(
          (a) =>
              (groups.isEmpty || groups.contains(a.groupKey)) &&
              (accounts.isEmpty || accounts.contains(a.accountKey)),
        );
  }

  int get activeCount =>
      groups.length +
      accounts.length +
      categories.length +
      (period == _TransactionPeriodFilter.all ? 0 : 1);

  String get categoryLabel => categories.map((type) => type.label).join(', ');

  String groupLabel(_FilterOptions options) =>
      groups.map((key) => options.groups[key] ?? '자산 없음').join(', ');

  String accountLabel(_FilterOptions options) =>
      accounts.map((key) => options.accounts[key] ?? '계좌 없음').join(', ');

  String? summary(_FilterOptions options, String searchText) {
    final parts = [
      if (searchText.trim().isNotEmpty) '검색어: ${searchText.trim()}',
      if (period != _TransactionPeriodFilter.all) period.label,
      if (categories.isNotEmpty) categoryLabel,
      if (groups.isNotEmpty) groupLabel(options),
      if (accounts.isNotEmpty) accountLabel(options),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }
}

class _TransactionFilterSheet extends StatefulWidget {
  const _TransactionFilterSheet({required this.options, required this.initial});

  final _FilterOptions options;
  final _TransactionFilters initial;

  @override
  State<_TransactionFilterSheet> createState() =>
      _TransactionFilterSheetState();
}

class _TransactionFilterSheetState extends State<_TransactionFilterSheet> {
  late _TransactionFilters _draft = _TransactionFilters.copy(widget.initial);
  _FilterSection? _section;

  void _back() => setState(() => _section = null);

  Widget _choices<T>(
    Map<T, String> labels,
    bool Function(T key) isSelected,
    ValueChanged<T> toggle,
  ) {
    final entries = labels.entries.toList();
    return ListView.builder(
      padding: EdgeInsets.zero,
      itemCount: entries.length,
      itemBuilder: (context, index) {
        final entry = entries[index];
        final active = isSelected(entry.key);
        return Material(
          type: MaterialType.transparency,
          child: ListTile(
            selected: active,
            selectedColor: context.colors.primaryOnContainer,
            selectedTileColor: context.colors.primaryContainer,
            title: Text(entry.value),
            trailing: SizedBox.square(
              dimension: VisualSpec.icon.sizeDefault,
              child: active ? Icon(VisualSpec.icon.check) : null,
            ),
            onTap: () => setState(() => toggle(entry.key)),
          ),
        );
      },
    );
  }

  Widget _scopeChoices(
    String allLabel,
    Map<String, String> labels,
    Set<String> selected, {
    VoidCallback? onChanged,
  }) => _choices<String?>(
    {null: allLabel, ...labels},
    (key) => key == null ? selected.isEmpty : selected.contains(key),
    (key) {
      if (key == null) {
        selected.clear();
      } else if (!selected.remove(key)) {
        selected.add(key);
      }
      onChanged?.call();
    },
  );

  bool _accountInScope(String account) =>
      _draft.groups.isEmpty ||
      _draft.groups.contains(widget.options.accountGroups[account]);

  Widget _buildChoices(_FilterSection section) {
    final options = widget.options;
    final choices = switch (section) {
      _FilterSection.category => _choices(
        {
          for (final type in _TransactionCategoryFilter.values)
            type: type.label,
        },
        _draft.isSelected,
        _draft.toggleCategory,
      ),
      _FilterSection.group => _scopeChoices(
        '전체 자산',
        options.groups,
        _draft.groups,
        onChanged: () => _draft.accounts.retainWhere(_accountInScope),
      ),
      _FilterSection.account => _scopeChoices('전체 계좌·종목', {
        for (final entry in options.accounts.entries)
          if (_accountInScope(entry.key)) entry.key: entry.value,
      }, _draft.accounts),
    };
    final spacing = context.spacing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(child: choices),
        const Divider(height: 1),
        Padding(
          padding: EdgeInsets.fromLTRB(
            spacing.md,
            spacing.sm,
            spacing.md,
            spacing.md,
          ),
          child: FilledButton(onPressed: _back, child: const Text('선택 완료')),
        ),
      ],
    );
  }

  void _reset() => setState(() => _draft = _TransactionFilters());

  void _apply() => Navigator.of(context).pop(_draft);

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    final section = _section;
    final count = switch (section) {
      _FilterSection.category => _draft.categories.length,
      _FilterSection.group => _draft.groups.length,
      _FilterSection.account => _draft.accounts.length,
      null => 0,
    };
    return PopScope<_TransactionFilters>(
      canPop: section == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _section != null) _back();
      },
      child: AppSheetSurface(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(height: spacing.sm),
            const AppSheetHandle(),
            Padding(
              padding: EdgeInsets.fromLTRB(
                spacing.md,
                spacing.sm,
                spacing.sm,
                spacing.sm,
              ),
              child: Row(
                children: [
                  if (section != null)
                    IconButton(
                      tooltip: '뒤로 가기',
                      onPressed: _back,
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                  Expanded(
                    child: Wrap(
                      spacing: spacing.xs,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          section?.label ?? '상세 필터',
                          style: context.typography.sectionTitle,
                        ),
                        if (count > 0)
                          Text('$count개 선택', style: context.typography.meta),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: '닫기',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            Flexible(
              child: Stack(
                children: [
                  // Use the overview to size the sheet and preserve its scroll position.
                  Visibility(
                    visible: section == null,
                    maintainSize: true,
                    maintainAnimation: true,
                    maintainState: true,
                    child: _buildOverview(context),
                  ),
                  if (section != null)
                    Positioned.fill(child: _buildChoices(section)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOverview(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    const periods = _TransactionPeriodFilter.values;
    final options = widget.options;
    final spacing = context.spacing;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: SingleChildScrollView(
            padding: EdgeInsets.symmetric(horizontal: spacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('기간', style: context.typography.cardTitle),
                    Text(
                      _draft.period.label,
                      style: context.typography.cardTitle.copyWith(
                        color: colorScheme.primary,
                      ),
                    ),
                  ],
                ),
                Semantics(
                  label: '조회 기간',
                  child: Slider(
                    value: _draft.period.index.toDouble(),
                    max: (periods.length - 1).toDouble(),
                    divisions: periods.length - 1,
                    semanticFormatterCallback: (value) =>
                        periods[value.round()].label,
                    onChanged: (value) =>
                        setState(() => _draft.period = periods[value.round()]),
                  ),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(periods.first.label, style: context.typography.meta),
                    Text('전체', style: context.typography.meta),
                  ],
                ),
                SizedBox(height: spacing.sm),
                const Divider(height: 1),
                _FilterRow(
                  section: _FilterSection.category,
                  value: _draft.categories.isEmpty
                      ? '전체 유형'
                      : _draft.categoryLabel,
                  active: _draft.categories.isNotEmpty,
                  onTap: () =>
                      setState(() => _section = _FilterSection.category),
                ),
                const Divider(height: 1),
                _FilterRow(
                  section: _FilterSection.group,
                  value: _draft.groups.isEmpty
                      ? '전체 자산'
                      : _draft.groupLabel(options),
                  active: _draft.groups.isNotEmpty,
                  onTap: () => setState(() => _section = _FilterSection.group),
                ),
                const Divider(height: 1),
                _FilterRow(
                  section: _FilterSection.account,
                  value: _draft.accounts.isEmpty
                      ? '전체 계좌·종목'
                      : _draft.accountLabel(options),
                  active: _draft.accounts.isNotEmpty,
                  onTap: () =>
                      setState(() => _section = _FilterSection.account),
                ),
                SizedBox(height: spacing.sm),
              ],
            ),
          ),
        ),
        Container(
          padding: EdgeInsets.fromLTRB(
            context.spacing.md,
            context.spacing.sm,
            context.spacing.md,
            context.spacing.md,
          ),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            border: Border(top: BorderSide(color: colorScheme.outlineVariant)),
          ),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _reset,
                  child: const Text('초기화'),
                ),
              ),
              SizedBox(width: context.spacing.sm),
              Expanded(
                flex: 2,
                child: FilledButton(
                  onPressed: _apply,
                  child: const Text('결과 보기'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

enum _FilterSection {
  category('거래 유형'),
  group('자산'),
  account('계좌·종목');

  const _FilterSection(this.label);
  final String label;
}

class _FilterRow extends StatelessWidget {
  const _FilterRow({
    required this.section,
    required this.value,
    required this.active,
    required this.onTap,
  });

  final _FilterSection section;
  final String value;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: EdgeInsets.symmetric(vertical: context.spacing.md),
        child: Row(
          children: [
            Text(section.label, style: context.typography.cardTitle),
            SizedBox(width: context.spacing.sm),
            Expanded(
              child: Text(
                value,
                textAlign: TextAlign.end,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: context.typography.body.copyWith(
                  color: !active ? colors.onSurfaceVariant : colors.primary,
                ),
              ),
            ),
            SizedBox(width: context.spacing.xs),
            Icon(
              VisualSpec.icon.chevronRight,
              color: colors.onSurfaceVariant,
              size: VisualSpec.icon.sizeSmall,
            ),
          ],
        ),
      ),
    );
  }
}

// Use the same visible event legs for filtering and for the option list.
class _FilterOptions {
  final groups = <String, String>{};
  final accounts = <String, String>{};
  final accountGroups = <String, String>{};

  _FilterOptions(List<_TransactionEntry> entries) {
    for (final entry in entries) {
      for (final a in entry.participants) {
        groups[a.groupKey] = a.subtitle;
        accounts[a.accountKey] = [
          a.subtitle,
          if (!a.isCash && a.symbol.isNotEmpty && a.symbol != a.title) a.symbol,
          '${a.title} (${a.currencyCode})',
        ].join(' · ');
        accountGroups[a.accountKey] = a.groupKey;
      }
    }
    _disambiguate(groups);
    _disambiguate(accounts);
  }

  void _disambiguate(Map<String, String> labels) {
    final counts = <String, int>{};
    for (final label in labels.values) {
      counts[label] = (counts[label] ?? 0) + 1;
    }
    final indexes = <String, int>{};
    labels.updateAll((_, label) {
      if (counts[label] == 1) return label;
      final index = indexes[label] = (indexes[label] ?? 0) + 1;
      return '$label · $index';
    });
  }
}

class _TransactionEntryRow extends StatelessWidget {
  const _TransactionEntryRow({
    super.key,
    required this.entry,
    required this.showColumns,
    required this.onTap,
    this.onReverse,
  });

  final _TransactionEntry entry;
  final bool showColumns;
  final VoidCallback onTap;
  final VoidCallback? onReverse;

  @override
  Widget build(BuildContext context) {
    final transaction = entry.transaction;
    final amountValue = _transactionDisplayAmountValue(transaction);
    String formatAmount(double amount) => _formatTransactionAmountInKrw(
      amount,
      sourceCurrency: entry.currencyCode,
      exchangeRate: entry.exchangeRate,
    );
    final type = transaction.type.trim();
    final transferRoute = entry.transferRoute;
    final subtitle = [
      if (transferRoute == null && !transaction.isHoldingMove)
        transaction.assetTitle ?? entry.account.subtitle,
      if (entry.showsMemo) transaction.memo.trim(),
      if (transaction.moveReversed) '취소됨',
      if (entry.isReadOnly) '사용 종료',
      if (!transaction.includeInCalculations) '기록전용',
    ].where((value) => value.trim().isNotEmpty).join(' · ');

    return TransactionHistoryRow(
      date: transaction.date,
      weeklySubtitle: subtitle,
      typeLabel: type,
      description: transferRoute ?? entry.account.title,
      amountText: transaction.isHoldingMove
          ? '—'
          : _signedAmountText(transaction, formatAmount(amountValue)),
      amountColor: _transactionAmountColor(context, entry),
      priceDetail: entry.account.isCash
          ? null
          : transactionHistoryPriceDetail(
              transaction,
              assetType: entry.account.assetType,
              formatAmount: formatAmount,
            ),
      isTrade: !entry.account.isCash && isTransactionHistoryTrade(transaction),
      showColumns: showColumns,
      onEdit: transaction.isHoldingMove || entry.isReadOnly ? null : onTap,
      onReverse: onReverse,
      onOpenOriginal: transaction.relatedMoveClientId == null
          ? null
          : () => showOriginalHoldingMove(
              context,
              transaction.relatedMoveClientId!,
            ),
      onOpenSource: transaction.moveSourceHoldingId == null
          ? null
          : () => context.openHoldingDetail(
              HoldingDetailRouteArgs(
                holdingId: transaction.moveSourceHoldingId!,
                holdingClientId: transaction.moveSourceHoldingClientId,
                focusHistory: true,
              ),
            ),
    );
  }
}

enum _TransactionCreateKind {
  investment(
    '종목 거래',
    '매수 · 매도 · 배당 · 이자',
    Icons.trending_up_rounded,
  ),
  cash(
    '현금 계좌 거래',
    '입금 · 출금 · 이체 · 환전',
    Icons.account_balance_wallet_rounded,
  );

  const _TransactionCreateKind(this.title, this.subtitle, this.icon);

  final String title;
  final String subtitle;
  final IconData icon;

  String get disabledSubtitle => switch (this) {
    _TransactionCreateKind.investment => '보유 종목 필요',
    _TransactionCreateKind.cash => '현금 계좌 필요',
  };
}

class _TransactionKindPickerSheet extends StatelessWidget {
  const _TransactionKindPickerSheet({required this.accounts});

  final List<_TransactionAccountOption> accounts;

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final hasInvestmentAccount = accounts.any((account) => !account.isCash);
    final hasCashAccount = accounts.any((account) => account.isCash);

    return AppSheetSurface(
      heightFactor: 0.42,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              context.spacing.md,
              context.spacing.sm,
              context.spacing.md,
              context.spacing.sm,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Center(child: AppSheetHandle()),
                SizedBox(height: context.spacing.xs),
                Text('거래 유형 선택', style: context.typography.sectionTitle),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.fromLTRB(
                context.spacing.md,
                context.spacing.xs,
                context.spacing.md,
                context.spacing.md + bottomInset,
              ),
              children: [
                _TransactionKindTile(
                  kind: _TransactionCreateKind.investment,
                  enabled: hasInvestmentAccount,
                ),
                SizedBox(height: context.spacing.sm),
                _TransactionKindTile(
                  kind: _TransactionCreateKind.cash,
                  enabled: hasCashAccount,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TransactionKindTile extends StatelessWidget {
  const _TransactionKindTile({required this.kind, required this.enabled});

  final _TransactionCreateKind kind;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(context.radius.rLg),
      onTap: enabled ? () => Navigator.of(context).pop(kind) : null,
      child: Ink(
        padding: EdgeInsets.symmetric(
          horizontal: context.spacing.sm,
          vertical: context.spacing.sm,
        ),
        decoration: BoxDecoration(
          color: enabled
              ? colorScheme.surfaceContainerLow
              : colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(context.radius.rLg),
          border: Border.all(color: colorScheme.outlineVariant),
        ),
        child: Row(
          children: [
            Icon(
              kind.icon,
              size: 24,
              color: enabled
                  ? colorScheme.primary
                  : colorScheme.onSurfaceVariant,
            ),
            SizedBox(width: context.spacing.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    kind.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.typography.cardTitle.copyWith(
                      color: enabled
                          ? colorScheme.onSurface
                          : colorScheme.onSurfaceVariant,
                    ),
                  ),
                  SizedBox(height: context.spacing.xs),
                  Text(
                    enabled ? kind.subtitle : kind.disabledSubtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.typography.meta.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(width: context.spacing.sm),
            Icon(
              Icons.chevron_right_rounded,
              size: 24,
              color: enabled
                  ? colorScheme.onSurfaceVariant
                  : colorScheme.outline,
            ),
          ],
        ),
      ),
    );
  }
}

class _TransactionsPageData {
  _TransactionsPageData({required this.entries, required this.accounts})
    : options = _FilterOptions(entries);

  _TransactionsPageData.empty() : this(entries: const [], accounts: const []);

  final _FilterOptions options;
  final List<_TransactionEntry> entries;
  final List<_TransactionAccountOption> accounts;
}

class _TransactionEntry {
  const _TransactionEntry({
    required this.transaction,
    required this.account,
    required this.currencyCode,
    required this.exchangeRate,
    required this.originalIndex,
    this.relatedAccounts = const <_TransactionAccountOption>[],
    this.isReadOnly = false,
    this.transferDestination,
  });

  final TransactionItem transaction;
  final _TransactionAccountOption account;
  final String currencyCode;
  final double? exchangeRate;
  final int originalIndex;
  final List<_TransactionAccountOption> relatedAccounts;
  final bool isReadOnly;
  final _TransactionAccountOption? transferDestination;

  Iterable<_TransactionAccountOption> get participants =>
      relatedAccounts.isEmpty ? [account] : relatedAccounts;

  Object get entryKey =>
      transaction.ledgerEventId ?? transaction.id ?? hashCode;

  String get statementPeriodKey =>
      _transactionStatementPeriodKey(transaction.date);

  static final _distributionTitle = RegExp(r'(?:배당(?:금)?|분배금)(?:\s*입금)?$');

  bool get isDistributionDeposit {
    final action = transaction.ledgerAction ?? transaction.type.trim();
    return (action == 'deposit' || action == '입금') &&
        _distributionTitle.hasMatch(transaction.name.trim());
  }

  bool get showsMemo =>
      !account.isCash ||
      isDistributionDeposit ||
      isTransfer ||
      transaction.ledgerKind == 'fx_exchange';

  bool get isTransfer =>
      switch (transaction.ledgerAction ?? transaction.type.trim()) {
        'transfer_out' || 'transfer_in' || '이체' => true,
        _ => false,
      };

  String? get transferRoute {
    final destination = transferDestination;
    if (transaction.ledgerAction != 'transfer_out' ||
        destination == null ||
        destination.holdingId == account.holdingId) {
      return null;
    }
    return [account, destination]
        .map(
          (account) => [
            account.subtitle,
            account.title,
          ].where((part) => part.isNotEmpty).join(' '),
        )
        .join(' → ');
  }

  String get searchText {
    return [
      transaction.name,
      if (showsMemo) transaction.memo,
      transaction.type,
      transaction.date,
      transaction.amount,
      transaction.quantity,
      account.title,
      account.symbol,
      transaction.assetTitle ?? account.subtitle,
      for (final relatedAccount in relatedAccounts) ...[
        relatedAccount.title,
        relatedAccount.symbol,
        relatedAccount.subtitle,
        relatedAccount.isCash ? '현금' : '투자',
      ],
      account.isCash ? '현금' : '투자',
      transaction.includeInCalculations ? '계산반영' : '기록전용 계산미반영',
    ].join(' ').toLowerCase();
  }
}

class _TransactionAccountOption {
  String get groupKey =>
      (assetClientId ?? '').isEmpty ? 'local:$assetId' : assetClientId!;
  String get accountKey =>
      '$isCash:${(holdingClientId ?? '').isEmpty ? holdingId : holdingClientId}';
  final String? assetClientId;
  final String symbol;
  const _TransactionAccountOption({
    this.assetClientId,
    this.symbol = '',
    required this.assetId,
    required this.holdingId,
    required this.holdingClientId,
    required this.title,
    required this.subtitle,
    required this.isCash,
    this.assetType,
    required this.currencyCode,
    required this.exchangeRate,
  });

  final int assetId;
  final int holdingId;
  final String? holdingClientId;
  final String title;
  final String subtitle;
  final bool isCash;
  final String? assetType;
  final String currencyCode;
  final double? exchangeRate;
}

List<_TransactionEntry> _groupEntriesByLedgerEvent(
  List<_TransactionEntry> entries, {
  Set<int> lockedEventIds = const {},
}) {
  final ungrouped = <_TransactionEntry>[];
  final byEvent = <int, List<_TransactionEntry>>{};

  for (final entry in entries) {
    final eventId = entry.transaction.ledgerEventId;
    if (eventId == null) {
      ungrouped.add(entry);
      continue;
    }
    byEvent.putIfAbsent(eventId, () => <_TransactionEntry>[]).add(entry);
  }

  return [
    ...ungrouped,
    for (final event in byEvent.entries)
      _representativeEventEntry(
        event.value,
        isReadOnly: lockedEventIds.contains(event.key),
      ),
  ];
}

_TransactionEntry _representativeEventEntry(
  List<_TransactionEntry> group, {
  required bool isReadOnly,
}) {
  final sorted = group.toList(growable: false)
    ..sort(_compareRepresentativeEntries);
  final representative = sorted.first;
  return _TransactionEntry(
    transaction: representative.transaction,
    account: representative.account,
    currencyCode: representative.currencyCode,
    exchangeRate: representative.exchangeRate,
    originalIndex: representative.originalIndex,
    relatedAccounts: _uniqueEventAccounts(representative, group),
    isReadOnly: isReadOnly || group.any((entry) => entry.isReadOnly),
    transferDestination: group
        .where((entry) => entry.transaction.ledgerAction == 'transfer_in')
        .map((entry) => entry.account)
        .singleOrNull,
  );
}

int _compareRepresentativeEntries(_TransactionEntry a, _TransactionEntry b) {
  final byPriority = _representativePriority(
    a,
  ).compareTo(_representativePriority(b));
  if (byPriority != 0) return byPriority;
  final byLineId = (a.transaction.ledgerLineId ?? 0).compareTo(
    b.transaction.ledgerLineId ?? 0,
  );
  if (byLineId != 0) return byLineId;
  return a.originalIndex.compareTo(b.originalIndex);
}

int _representativePriority(_TransactionEntry entry) {
  final action = entry.transaction.ledgerAction;
  if (!entry.account.isCash) return 0;
  if (action == 'transfer_out' ||
      action == 'fx_out' ||
      (entry.transaction.cashFlowAmount ?? 0) < 0) {
    return 1;
  }
  return 2;
}

List<_TransactionAccountOption> _uniqueEventAccounts(
  _TransactionEntry representative,
  List<_TransactionEntry> group,
) {
  final result = <_TransactionAccountOption>[];
  final seen = <String>{};

  void addAccount(_TransactionAccountOption account) {
    final key = '${account.isCash}:${account.holdingId}';
    if (seen.add(key)) result.add(account);
  }

  addAccount(representative.account);
  for (final entry in group) {
    addAccount(entry.account);
  }
  return List.unmodifiable(result);
}

@visibleForTesting
List<TransactionItem> groupTransactionEventsForTesting(
  List<TransactionItem> transactions, {
  Set<int> cashHoldingIds = const <int>{},
}) {
  final entries = <_TransactionEntry>[];
  for (var index = 0; index < transactions.length; index++) {
    final transaction = transactions[index];
    final holdingId = transaction.holdingId ?? index;
    final isCash = cashHoldingIds.contains(holdingId);
    entries.add(
      _TransactionEntry(
        transaction: transaction,
        account: _TransactionAccountOption(
          assetId: transaction.assetId ?? 0,
          holdingId: holdingId,
          holdingClientId: null,
          title: 'account-$holdingId',
          subtitle: '',
          isCash: isCash,
          currencyCode: 'KRW',
          exchangeRate: 1,
        ),
        currencyCode: 'KRW',
        exchangeRate: 1,
        originalIndex: index,
      ),
    );
  }
  return _groupEntriesByLedgerEvent(
    entries,
  ).map((entry) => entry.transaction).toList(growable: false);
}

int _compareTransactionEntries(_TransactionEntry a, _TransactionEntry b) {
  final byTransaction = TransactionItem.compareNewestFirst(
    a.transaction,
    b.transaction,
  );
  return byTransaction == 0
      ? b.originalIndex.compareTo(a.originalIndex)
      : byTransaction;
}

enum _TransactionPeriodFilter {
  week('1주', Duration(days: 7)),
  month('1개월', Duration(days: 31)),
  threeMonths('3개월', Duration(days: 93)),
  sixMonths('6개월', Duration(days: 186)),
  year('1년', Duration(days: 366)),
  all('전체 기간', null);

  const _TransactionPeriodFilter(this.label, this.duration);

  final String label;
  final Duration? duration;

  bool matches(_TransactionEntry entry) {
    final duration = this.duration;
    if (duration == null) return true;
    final transactionDate = TransactionItem.parseDay(entry.transaction.date);
    if (transactionDate == null) return false;
    final today = DateTime.now();
    final todayDate = DateTime(today.year, today.month, today.day);
    final fromDate = todayDate.subtract(duration);
    return !transactionDate.isBefore(fromDate) &&
        !transactionDate.isAfter(todayDate);
  }
}

enum _TransactionCategoryFilter {
  all('전체 유형', {}),
  buy('매수', {'buy', '매수'}),
  sell('매도', {'sell', '매도'}),
  dividend('배당·분배금', {'dividend', '배당'}),
  interest('이자', {'interest', '이자'}),
  cashFlow('입출금', {'deposit', 'opening_cash', '입금', 'withdrawal', '출금'}),
  deposit('입금', {'deposit', 'opening_cash', '입금'}),
  withdrawal('출금', {'withdrawal', '출금'}),
  transfer('이체', {'transfer_out', 'transfer_in', '이체'}),
  move('이동', {
    'holding_move_in',
    'holding_split_out',
    'holding_split_in',
    'holding_merge_out',
    'holding_merge_in',
    'holding_reversal_out',
    'holding_reversal_in',
    'holding_return_out',
    'holding_return_in',
    '이동',
    '이동 취소',
    '되옮기기',
  }),
  exchange('환전', {'fx_out', 'fx_in', '환전'}),
  fee('수수료', {'fee', '수수료'}),
  tax('세금', {'tax', '세금'}),
  adjustment('조정', {'adjustment', 'opening_quantity', '초기', '조정'});

  const _TransactionCategoryFilter(this.label, this.actions);

  final String label;
  final Set<String> actions;

  bool matches(_TransactionEntry entry) {
    if (this == _TransactionCategoryFilter.all) return true;
    if (this == _TransactionCategoryFilter.dividend &&
        entry.isDistributionDeposit) {
      return true;
    }
    final transaction = entry.transaction;
    final action = transaction.ledgerAction ?? transaction.type.trim();
    return actions.contains(action) ||
        actions.contains(transaction.type.trim());
  }
}

String _transactionStatementPeriodKey(String date) {
  final parsed = TransactionItem.parseDay(date);
  if (parsed == null) return date;
  final start = MonthlyPivot.current.periodStart(parsed);
  final month = start.month.toString().padLeft(2, '0');
  final day = start.day.toString().padLeft(2, '0');
  return '${start.year}-$month-$day';
}

String _weekLabel(DateTime? start) {
  if (start == null) return '날짜 미확인';
  final end = DateTime(start.year, start.month, start.day + 6);
  final year = start.year == DateTime.now().year && start.year == end.year
      ? ''
      : '${start.year}년 ';
  final endLabel = start.year != end.year
      ? '${end.year}년 ${end.month}월 ${end.day}일'
      : start.month != end.month
      ? '${end.month}월 ${end.day}일'
      : '${end.day}일';
  return '$year${start.month}월 ${start.day}일 ~ $endLabel';
}

String _signedAmountText(TransactionItem transaction, String amountText) {
  return switch (transaction.ledgerAction ?? transaction.type.trim()) {
    'sell' ||
    'dividend' ||
    'interest' ||
    'deposit' ||
    'fx_in' ||
    '매도' ||
    '배당' ||
    '이자' ||
    '입금' => '+$amountText',
    'buy' ||
    'withdrawal' ||
    'fx_out' ||
    'fee' ||
    'tax' ||
    '매수' ||
    '출금' ||
    '환전' => '-$amountText',
    _ => amountText,
  };
}

Color _transactionAmountColor(BuildContext context, _TransactionEntry entry) {
  final colors = context.colors;
  if (entry.isTransfer) return colors.neutralText;
  return switch (TransactionFlowCategory.normalize(
    entry.transaction.flowCategory,
  )) {
    TransactionFlowCategory.externalDeposit => colors.positiveOn,
    TransactionFlowCategory.externalWithdrawal => colors.negativeOn,
    _ => colors.neutralText,
  };
}

double _transactionDisplayAmountValue(TransactionItem transaction) {
  final grossAmount = transaction.grossAmount ?? 0;
  if (grossAmount.abs() > 0.0000001) {
    return grossAmount;
  }
  final amount =
      double.tryParse(transaction.amount.replaceAll(',', '').trim()) ?? 0;
  final quantity =
      double.tryParse(transaction.quantity.replaceAll(',', '').trim()) ?? 0;
  final action = transaction.ledgerAction ?? transaction.type.trim();
  if ((action == 'buy' ||
          action == 'sell' ||
          action == 'opening_quantity' ||
          action == '매수' ||
          action == '매도' ||
          action == '초기') &&
      quantity.abs() > 0.0000001) {
    return amount * quantity;
  }
  return amount;
}

String _formatTransactionAmountInKrw(
  double amount, {
  required String sourceCurrency,
  required double? exchangeRate,
}) {
  if (sourceCurrency.toUpperCase() == 'USD' &&
      !isUsableUsdKrwRate(exchangeRate)) {
    return MoneyfyDisplayCurrencySettings.formatAmountFromSource(
      amount.abs(),
      sourceCurrency: sourceCurrency,
    );
  }
  final amountKrw = amountInKrw(amount.abs(), sourceCurrency, exchangeRate);
  return MoneyfyDisplayCurrencySettings.formatAmountFromKrw(amountKrw);
}
