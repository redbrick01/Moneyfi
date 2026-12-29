import 'package:moneyfy/db/transaction_preview.dart';
import 'package:moneyfy/features/transactions/screens/forms/transaction_form_page.dart';
import 'package:moneyfy/features/portfolio/widgets/position_comparison_panel.dart';
import 'package:flutter/material.dart';

import 'package:moneyfy/components/buttons/app_buttons.dart';
import 'package:moneyfy/components/icons/app_icon.dart';
import 'package:moneyfy/components/icons/app_icon_button.dart';
import 'package:moneyfy/components/panels/app_detail_section.dart';
import 'package:moneyfy/components/rows/transaction_history_row.dart';
import 'package:moneyfy/design_system/context_extensions.dart';
import 'package:moneyfy/design_system/spec.dart';
import 'package:moneyfy/db/app_database.dart';
import 'package:moneyfy/features/portfolio/models/asset_item.dart';
import 'package:moneyfy/features/portfolio/widgets/portfolio_transaction_history_card.dart';
import 'package:moneyfy/navigation/moneyfy_navigation.dart';
import 'package:moneyfy/features/sync/services/sync_service.dart';
import 'package:moneyfy/utils/display_currency.dart';
import 'package:moneyfy/widgets/moneyfy_ui.dart';
import 'forms/cash_account_form_page.dart';
import 'package:moneyfy/features/transactions/screens/forms/cash_transaction_form_page.dart';


class CashAccountDetailPage extends StatefulWidget {
  const CashAccountDetailPage({
    super.key,
    required this.holdingId,
    this.holdingClientId,
  });

  final int holdingId;
  final String? holdingClientId;

  @override
  State<CashAccountDetailPage> createState() => _CashAccountDetailPageState();
}

class _CashAccountDetailPageState extends State<CashAccountDetailPage> {
  late Future<HoldingItem?> _holdingFuture;

  @override
  void initState() {
    super.initState();
    _holdingFuture = _loadHoldingWithRetry();
  }

  Future<HoldingItem?> _loadHoldingWithRetry() async {
    for (var attempt = 0; attempt < 3; attempt++) {
      final holdingById = await AppDatabase.instance.fetchHoldingById(
        widget.holdingId,
      );
      if (holdingById != null) return holdingById;

      final clientId = widget.holdingClientId;
      if (clientId != null && clientId.trim().isNotEmpty) {
        final holdingByClientId = await AppDatabase.instance
            .fetchHoldingByClientId(clientId);
        if (holdingByClientId != null) return holdingByClientId;
      }
      if (attempt < 2) {
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
    }
    return null;
  }

  void _reloadHolding() {
    if (!mounted) return;
    setState(() {
      _holdingFuture = _loadHoldingWithRetry();
    });
  }

  Future<void> _editHolding(HoldingItem holding) async {
    final assetId = holding.assetId;
    if (assetId == null) return;

    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => CashAccountFormPage(assetId: assetId, item: holding),
      ),
    );

    if (changed == true && mounted) {
      _reloadHolding();
    }
  }

  Future<void> _deleteHolding(HoldingItem holding) async {
    final currentHolding = await _resolveCurrentHolding(holding);
    final holdingId = currentHolding?.id;
    if (holdingId == null) return;
    final confirmed = await _confirmDelete(
      title: '현금 계좌 삭제',
      message: '${holding.name} 계좌를 삭제하시겠습니까?',
    );
    if (confirmed != true) return;
    await AppDatabase.instance.deleteHoldingItem(holdingId);
    if (SyncService.instance.canSync) {
      await SyncService.instance.syncNow(reason: 'delete_cash_account');
    }
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  Future<HoldingItem?> _resolveCurrentHolding(HoldingItem holding) async {
    final id = holding.id;
    if (id != null) {
      final byId = await AppDatabase.instance.fetchHoldingById(id);
      if (byId != null) return byId;
    }

    final clientId = holding.clientId;
    if (clientId != null && clientId.trim().isNotEmpty) {
      return AppDatabase.instance.fetchHoldingByClientId(clientId);
    }
    return null;
  }

  Future<void> _openSettlementSource(TransactionItem settlement) async {
    try {
      final (:holding, :item) = await AppDatabase.instance.settlementSource(
        settlement,
      );
      if (!mounted) return;
      final changed = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => TransactionFormPage(
            assetId: holding.assetId!,
            holdingId: holding.id!,
            holdingClientId: holding.clientId,
            item: item,
            defaultName: holding.name,
          ),
        ),
      );
      if (changed == true && mounted) _reloadHolding();
    } on StateError catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    }
  }

  Future<void> _openTransactionForm(
    HoldingItem holding, {
    TransactionItem? item,
    String? defaultType,
  }) async {
    final assetId = holding.assetId;
    final holdingId = holding.id;
    if (assetId == null || holdingId == null) return;
    if (item != null &&
        item.isLedgerBacked &&
        !item.canOpenCashFormFromLedger) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('이 원장 라인은 원본 투자 거래에서 관리됩니다.')),
      );
      return;
    }

    final bool? changed;
    if (item == null) {
      changed = await context.openCashTransactionCreate(
        assetId: assetId,
        holdingId: holdingId,
        holdingClientId: holding.clientId,
        defaultName: holding.name,
        defaultType: defaultType,
      );
    } else {
      changed = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => CashTransactionFormPage(
            assetId: assetId,
            holdingId: holdingId,
            holdingClientId: holding.clientId,
            item: item,
            defaultName: holding.name,
          ),
        ),
      );
    }

    if (changed == true && mounted) {
      _reloadHolding();
    }
  }

  Future<bool?> _confirmDelete({
    required String title,
    required String message,
  }) {
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          AppGhostButton(
            expand: false,
            onPressed: () => Navigator.of(context).pop(false),
            label: '취소',
          ),
          AppDestructiveButton(
            expand: false,
            onPressed: () => Navigator.of(context).pop(true),
            label: '삭제',
            icon: Icons.delete_outline_rounded,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: context.colors.neutralBackground,
      body: FutureBuilder<HoldingItem?>(
        future: _holdingFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }

          final holding = snapshot.data;
          if (holding == null) {
            return const Center(child: Text('현금 계좌 정보를 찾을 수 없습니다.'));
          }

          return SafeArea(
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                context.contentHorizontalPadding,
                context.spacing.md,
                context.contentHorizontalPadding,
                context.spacing.sectionGap,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      AppIconButton(
                        tooltip: '뒤로',
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: AppIconName.back,
                      ),
                    ],
                  ),
                  SizedBox(height: context.spacing.xs),
                  MoneyfySurfaceCard(
                    padding: EdgeInsets.all(context.cardPadding()),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: context.colors.neutralSurfaceRaised,
                                borderRadius: BorderRadius.circular(
                                  VisualSpec.surface.radiusCard,
                                ),
                              ),
                              child: Icon(
                                Icons.account_balance_wallet_rounded,
                                color: Theme.of(
                                  context,
                                ).colorScheme.onSurfaceVariant,
                                size: VisualSpec.icon.sizeSmall,
                              ),
                            ),
                            SizedBox(width: context.spacing.sm),
                            Expanded(
                              child: Text(
                                holding.name,
                                style: context.typography.cardTitle.copyWith(
                                  fontWeight: AppFontWeights.semibold,
                                ),
                              ),
                            ),
                            AppIconButton(
                              tooltip: '현금 계좌 수정',
                              onPressed: () => _editHolding(holding),
                              icon: AppIconName.edit,
                              size: VisualSpec.icon.sizeSmall,
                            ),
                            SizedBox(width: context.spacing.xs),
                            Container(
                              width: 1,
                              height: 24,
                              color: Theme.of(context)
                                  .colorScheme
                                  .outlineVariant
                                  .withValues(alpha: 0.7),
                            ),
                            SizedBox(width: context.spacing.xs),
                            AppIconButton(
                              tooltip: '현금 계좌 삭제',
                              onPressed: () => _deleteHolding(holding),
                              icon: AppIconName.delete,
                              size: VisualSpec.icon.sizeSmall,
                            ),
                          ],
                        ),
                        SizedBox(height: context.spacing.xs),
                        Align(
                          alignment: Alignment.centerRight,
                          child: Text(
                            holding.value,
                            style: context.typography.heroNumber.copyWith(
                              fontWeight: AppFontWeights.semibold,
                              height: 1,
                            ),
                            textAlign: TextAlign.right,
                          ),
                        ),
                        SizedBox(height: context.spacing.xs),
                        if (holding.needsExchangeRate)
                          const Text('환율 미확인')
                        else
                          PositionComparisonPanel(item: holding),
                      ],
                    ),
                  ),
                  SizedBox(height: context.spacing.sectionGap),
                  Row(
                    spacing: context.spacing.sm,
                    children: [
                      Expanded(
                        child: AppPrimaryButton(
                          label: '입금',
                          onPressed: () =>
                              _openTransactionForm(holding, defaultType: '입금'),
                        ),
                      ),
                      Expanded(
                        child: AppSecondaryButton(
                          label: '출금',
                          onPressed: () =>
                              _openTransactionForm(holding, defaultType: '출금'),
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: context.spacing.sm),
                  Row(
                    spacing: context.spacing.sm,
                    children: [
                      for (final type in ['이체', '환전'])
                        Expanded(
                          child: AppSecondaryButton(
                            label: type,
                            onPressed: () => _openTransactionForm(
                              holding,
                              defaultType: type,
                            ),
                          ),
                        ),
                    ],
                  ),
                  SizedBox(height: context.spacing.sectionGap),
                  PortfolioTransactionHistoryCard(
                    transactions: holding.transactions,
                    showPriceDetailColumn: false,
                    onAdd: () => _openTransactionForm(holding),
                    rowBuilder: (context, transaction, showColumns) {
                      final canEdit =
                          !transaction.isLedgerBacked ||
                          transaction.canOpenCashFormFromLedger;
                      return TransactionHistoryRow(
                        key: ValueKey(
                          transaction.ledgerLineId != null
                              ? 'cash-line-${transaction.ledgerLineId}'
                              : 'cash-tx-${transaction.id ?? transaction.hashCode}',
                        ),
                        date: transaction.date,
                        typeLabel: transaction.type,
                        description: [
                          transaction.memo.trim(),
                          _ledgerLineMeta(transaction),
                          if (!transaction.includeInCalculations) '기록전용',
                        ].where((value) => value.isNotEmpty).join(' · '),
                        amountText:
                            MoneyfyDisplayCurrencySettings.formatAmountFromSource(
                              double.tryParse(
                                    transaction.amount
                                        .replaceAll(',', '')
                                        .trim(),
                                  ) ??
                                  0,
                              sourceCurrency: holding.currencyCode,
                              exchangeRate: holding.exchangeRate,
                            ),
                        amountColor: transactionHistoryAmountColor(
                          context,
                          transaction,
                        ),
                        priceDetail: null,
                        showColumns: showColumns,
                        showPriceDetailColumn: false,
                        onOpenOriginal: transaction.ledgerAction == 'settlement'
                            ? () => _openSettlementSource(transaction)
                            : null,
                        onEdit: canEdit
                            ? () => _openTransactionForm(
                                holding,
                                item: transaction,
                              )
                            : null,
                      );
                    },
                  ),
                  SizedBox(height: context.spacing.sectionGap),
                  _CashCardSection(
                    title: '메모',
                    trailing: AppIconButton(
                      tooltip: '메모 수정',
                      onPressed: () => _editHolding(holding),
                      icon: AppIconName.edit,
                      size: VisualSpec.icon.sizeSmall,
                    ),
                    child: Text(
                      holding.note,
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

String _ledgerLineMeta(TransactionItem item) {
  final action = item.ledgerAction;
  if (action == null || action.trim().isEmpty) return '';
  return switch (action) {
    'settlement' =>
      item.ledgerKind == 'income' ? '배당·이자 입금 · 원거래 보기' : '매매 정산 라인 · 원거래 보기',
    'transfer_out' => '이체 출금 라인',
    'transfer_in' => '이체 입금 라인',
    'fx_out' => '환전 출금 라인',
    'fx_in' => '환전 입금 라인',
    'deposit' => '외부 입금 라인',
    'withdrawal' => '외부 출금 라인',
    'dividend' => '배당 수입 라인',
    'interest' => '이자 수입 라인',
    'fee' => '비용 라인',
    'tax' => '세금 라인',
    'opening_cash' => '초기 잔고 라인',
    _ => '조정 라인',
  };
}

class _CashCardSection extends StatelessWidget {
  const _CashCardSection({
    required this.title,
    required this.child,
    this.trailing,
  });

  final String title;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return AppDetailSection(title: title, trailing: trailing, child: child);
  }
}
