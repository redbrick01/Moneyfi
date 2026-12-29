import 'package:flutter/material.dart';

import 'package:moneyfy/components/chips/moneyfy_pill.dart';
import 'package:moneyfy/design_system/context_extensions.dart';
import 'package:moneyfy/design_system/spec.dart';
import 'package:moneyfy/features/portfolio/models/asset_item.dart';

class TransactionHistoryLayout extends StatelessWidget {
  const TransactionHistoryLayout({super.key, required this.builder});

  final Widget Function(BuildContext context, bool showColumns) builder;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final fontSize = context.typography.cardTitle.fontSize!;
        final textScale =
            MediaQuery.textScalerOf(context).scale(fontSize) / fontSize;
        return builder(context, constraints.maxWidth >= 640 * textScale);
      },
    );
  }
}

class TransactionHistoryDivider extends StatelessWidget {
  const TransactionHistoryDivider({super.key, required this.showColumns});

  final bool showColumns;

  @override
  Widget build(BuildContext context) {
    return Divider(
      height: showColumns ? context.spacing.xs : context.spacing.md,
      color:
          (showColumns
                  ? context.colors.neutralOutline
                  : Theme.of(context).colorScheme.outlineVariant)
              .withValues(alpha: 0.65),
    );
  }
}

class TransactionHistoryHeader extends StatelessWidget {
  const TransactionHistoryHeader({
    super.key,
    this.showPriceDetailColumn = true,
  });

  final bool showPriceDetailColumn;

  @override
  Widget build(BuildContext context) {
    final style = context.typography.caption.copyWith(
      color: context.colors.neutralTextMuted,
    );
    return Padding(
      padding: EdgeInsets.only(bottom: context.spacing.xs),
      child: _TransactionHistoryColumns(
        showPriceDetailColumn: showPriceDetailColumn,
        cells: [
          Text('거래일', style: style),
          Text('유형', style: style),
          Text('거래 정보', style: style),
          if (showPriceDetailColumn)
            Text('수량 × 단가', style: style, textAlign: TextAlign.end),
          Text('거래 금액', style: style, textAlign: TextAlign.end),
        ],
      ),
    );
  }
}

class _TransactionHistoryColumns extends StatelessWidget {
  static const amountPercent = 24;
  const _TransactionHistoryColumns({
    required this.cells,
    required this.showPriceDetailColumn,
  });

  final List<Widget> cells;
  final bool showPriceDetailColumn;

  @override
  Widget build(BuildContext context) {
    final widths = showPriceDetailColumn
        ? const [18, 10, 25, 23, amountPercent]
        : const [18, 10, 48, amountPercent];
    return Row(
      children: [
        for (final (index, cell) in cells.indexed) ...[
          if (index > 0) SizedBox(width: context.spacing.sm),
          Expanded(flex: widths[index], child: cell),
        ],
      ],
    );
  }
}

class TransactionHistoryRow extends StatelessWidget {
  const TransactionHistoryRow({
    super.key,
    required this.date,
    this.weeklySubtitle,
    required this.typeLabel,
    required this.description,
    required this.amountText,
    required this.amountColor,
    required this.priceDetail,
    required this.showColumns,
    this.showPriceDetailColumn = true,
    this.isTrade = false,
    this.onEdit,
    this.onOpenSource,
    this.onReverse,
    this.onOpenOriginal,
  });

  final String date;

  /// Weekly lists group dates outside the row. Null uses the dated layout.
  final String? weeklySubtitle;
  final String typeLabel;
  final String description;
  final String amountText;
  final Color amountColor;
  final String? priceDetail;
  final bool showColumns;
  final bool showPriceDetailColumn;
  final bool isTrade;
  final VoidCallback? onEdit;
  final VoidCallback? onOpenSource;
  final VoidCallback? onReverse;
  final VoidCallback? onOpenOriginal;

  Widget _weeklyBadge(BuildContext context) {
    final colors = context.colors;
    final accent = switch (typeLabel) {
      '매수' || '출금' => colors.negativeOn,
      '매도' || '입금' => colors.positiveOn,
      '배당' || '분배금' || '이자' => colors.warningOn,
      _ => null,
    };
    if (accent == null) return MoneyfyBadge(label: typeLabel, maxLines: null);

    final cash = typeLabel == '입금' || typeLabel == '출금';
    final dark = Theme.of(context).brightness == Brightness.dark;
    final tint = Color.alphaBlend(
      accent.withValues(alpha: dark ? .18 : .10),
      context.surfaces.surfaceBase,
    );
    return MoneyfyBadge(
      label: typeLabel,
      maxLines: null,
      textColor: Color.lerp(accent, colors.neutralText, dark ? .4 : .2),
      backgroundColor: cash ? colors.neutralBackground : tint,
      borderColor: cash ? accent.withValues(alpha: dark ? .65 : .4) : tint,
    );
  }

  Widget _weeklyContent(
    BuildContext context, {
    required Widget amount,
    required bool stackAmount,
    required double width,
    required double amountWidth,
  }) {
    final spacing = context.spacing;
    final typography = context.typography;
    final title = Text(description, style: typography.cardTitle);
    final badge = _weeklyBadge(context);
    final subtitle = weeklySubtitle!.isEmpty
        ? null
        : Text(weeklySubtitle!, style: typography.meta);
    final detail = priceDetail == null
        ? null
        : Text(priceDetail!, style: typography.meta, textAlign: TextAlign.end);
    final gap = SizedBox(height: spacing.xs);
    if (showColumns && !stackAmount) {
      return Row(
        children: [
          Expanded(
            flex: 3,
            child: Align(alignment: Alignment.centerLeft, child: badge),
          ),
          Expanded(
            flex: 6,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                title,
                if (subtitle != null) ...[gap, subtitle],
              ],
            ),
          ),
          Expanded(flex: 4, child: detail ?? const SizedBox.shrink()),
          SizedBox(width: spacing.sm),
          Expanded(flex: 5, child: amount),
        ],
      );
    }

    // Reserve two Korean characters so common types share a stable column.
    final scaler = MediaQuery.textScalerOf(context);
    final badgeWidth =
        2 *
        (scaler.scale(typography.caption.fontSize!) +
            VisualSpec.pill.paddingHSm +
            VisualSpec.pill.borderWidth);
    final remaining = width - badgeWidth - spacing.xs;
    final badgeAbove =
        typeLabel.length > 2 ||
        remaining < amountWidth ||
        remaining < scaler.scale(typography.cardTitle.fontSize!) * 8;
    final bodyWidth = badgeAbove ? width : remaining;
    final fullWidthTitle =
        stackAmount ||
        amountWidth > (bodyWidth - spacing.xs) / 2 ||
        TextPainter.computeWidth(
                  text: TextSpan(
                    text: description,
                    style: typography.cardTitle,
                  ),
                  textScaler: scaler,
                  textDirection: Directionality.of(context),
                ).ceil() +
                spacing.xs +
                amountWidth >
            bodyWidth;

    Widget line(Widget leading, Widget trailing) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: leading),
        SizedBox(width: spacing.xs),
        trailing,
      ],
    );
    final info = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (badgeAbove) ...[
          Align(alignment: Alignment.centerLeft, child: badge),
          gap,
        ],
        if (fullWidthTitle) ...[
          title,
          gap,
          if (stackAmount) ...[
            if (subtitle != null) ...[subtitle, gap],
            amount,
          ] else
            line(subtitle ?? const SizedBox.shrink(), amount),
          ?detail,
        ] else ...[
          line(title, amount),
          if (subtitle != null || detail != null) gap,
          if (subtitle != null && detail != null)
            OverflowBar(
              alignment: MainAxisAlignment.spaceBetween,
              spacing: spacing.xs,
              overflowAlignment: OverflowBarAlignment.start,
              children: [subtitle, detail],
            )
          else
            ?(subtitle ?? detail),
        ],
      ],
    );
    if (badgeAbove) return info;
    return Row(
      children: [
        SizedBox(width: badgeWidth, child: badge),
        SizedBox(width: spacing.xs),
        Expanded(child: info),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final typography = context.typography;
    final metaStyle = typography.caption.copyWith(
      color: colors.neutralTextMuted,
    );
    final dateText = Text(
      date,
      style: showColumns
          ? typography.cardTitle
          : typography.meta.copyWith(
              color: colors.neutralText,
              fontWeight: AppFontWeights.semibold,
            ),
    );
    final badge = MoneyfyBadge.transactionType(typeLabel);
    final amountStyle = typography.cardTitle.copyWith(color: amountColor);
    final detail = Text(
      priceDetail ?? '',
      style: metaStyle,
      textAlign: TextAlign.end,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final actionCount =
            (onReverse != null ? 1 : 0) + (onOpenSource != null ? 1 : 0);
        final width =
            constraints.maxWidth - actionCount * kMinInteractiveDimension;
        final double amountLimit;
        if (weeklySubtitle != null) {
          amountLimit = showColumns
              ? (width - context.spacing.sm) * 5 / 18
              : width / 2;
        } else if (!showColumns) {
          amountLimit = (width - context.spacing.xs) * 3 / 7;
        } else {
          amountLimit =
              (width - context.spacing.sm * (showPriceDetailColumn ? 4 : 3)) *
              _TransactionHistoryColumns.amountPercent /
              100;
        }
        final amountWidth = TextPainter.computeWidth(
          text: TextSpan(text: amountText, style: amountStyle),
          textScaler: MediaQuery.textScalerOf(context),
          textDirection: Directionality.of(context),
        ).ceilToDouble();
        final stackAmount = amountWidth > amountLimit.floor();
        final amount = Text(
          amountText,
          semanticsLabel: isTrade ? '총액 $amountText' : null,
          softWrap:
              amountWidth >
              (weeklySubtitle == null ? constraints.maxWidth : width),
          textAlign: TextAlign.end,
          style: amountStyle,
        );
        final actions = <Widget>[
          if (onOpenSource != null)
            IconButton(
              tooltip: '출발 종목 내역 보기',
              icon: Icon(Icons.history, size: VisualSpec.icon.sizeSmall),
              onPressed: onOpenSource,
            ),
          if (onReverse != null)
            IconButton(
              tooltip: '이동 되돌리기',
              icon: Icon(Icons.undo_rounded, size: VisualSpec.icon.sizeSmall),
              onPressed: onReverse,
            ),
        ];
        final summary = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: context.spacing.xs,
              runSpacing: context.spacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [dateText, badge],
            ),
            if (description.isNotEmpty) Text(description, style: metaStyle),
          ],
        );
        final value = Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [amount, if (priceDetail != null) detail],
        );
        final Widget content;
        if (weeklySubtitle != null) {
          content = Row(
            children: [
              Expanded(
                child: _weeklyContent(
                  context,
                  amount: amount,
                  stackAmount: stackAmount,
                  width: width,
                  amountWidth: amountWidth,
                ),
              ),
              ...actions,
            ],
          );
        } else if (stackAmount) {
          content = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(child: summary),
                  ...actions,
                ],
              ),
              value,
            ],
          );
        } else {
          content = Row(
            children: [
              Expanded(
                child: showColumns
                    ? _TransactionHistoryColumns(
                        showPriceDetailColumn: showPriceDetailColumn,
                        cells: [
                          dateText,
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: badge,
                          ),
                          Text(description, style: metaStyle),
                          if (showPriceDetailColumn) detail,
                          amount,
                        ],
                      )
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 4, child: summary),
                          SizedBox(width: context.spacing.xs),
                          Expanded(flex: 3, child: value),
                        ],
                      ),
              ),
              ...actions,
            ],
          );
        }
        return InkWell(
          borderRadius: BorderRadius.circular(context.radius.rMd),
          onTap: onEdit ?? onOpenOriginal,
          child: Padding(
            padding: EdgeInsets.symmetric(vertical: context.spacing.xs),
            child: content,
          ),
        );
      },
    );
  }
}

Color transactionHistoryAmountColor(
  BuildContext context,
  TransactionItem transaction,
) {
  return switch (TransactionFlowCategory.normalize(transaction.flowCategory)) {
    TransactionFlowCategory.externalDeposit => context.colors.positiveOn,
    TransactionFlowCategory.externalWithdrawal => context.colors.negativeOn,
    _ => context.colors.neutralText,
  };
}

bool isTransactionHistoryTrade(TransactionItem transaction) =>
    switch (transaction.ledgerAction ?? transaction.type.trim()) {
      'buy' || 'sell' || '매수' || '매도' => true,
      _ => false,
    };

String? transactionHistoryPriceDetail(
  TransactionItem transaction, {
  required String? assetType,
  required String Function(double) formatAmount,
}) {
  final rawQuantity = transaction.quantity.trim();
  final value = double.tryParse(rawQuantity.replaceAll(',', ''));
  final quantity = value == null || !value.isFinite || value == 0
      ? null
      : assetType == '주식' || assetType == '펀드'
      ? '$rawQuantity주'
      : '수량 $rawQuantity';
  final price = isTransactionHistoryTrade(transaction)
      ? transaction.unitPrice ??
            double.tryParse(transaction.amount.replaceAll(',', '').trim())
      : null;
  final unitPrice = price != null && price.isFinite && price > 0 ? price : null;
  return switch ((quantity, unitPrice)) {
    (final units?, final price?) => '$units × ${formatAmount(price)}',
    (final units?, null) => units,
    (null, final price?) => '단가 ${formatAmount(price)}',
    _ => null,
  };
}
