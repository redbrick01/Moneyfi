import 'package:flutter/material.dart';

import 'package:moneyfy/components/buttons/app_buttons.dart';
import 'package:moneyfy/components/section_card.dart';
import 'package:moneyfy/design_system/spec.dart';
import 'package:moneyfy/components/formatters/thousands_input_formatter.dart';
import 'package:moneyfy/components/panels/app_sheet_surface.dart';
import 'package:moneyfy/design_system/context_extensions.dart';
import 'package:moneyfy/utils/display_currency.dart';
import 'package:moneyfy/utils/number_formatters.dart';

class MoneyfyFormScaffold extends StatefulWidget {
  const MoneyfyFormScaffold({
    super.key,
    required this.title,
    required this.actionLabel,
    required this.isSaving,
    required this.onSave,
    this.onDelete,
    required this.children,
    this.actionEnabled = true,
  });

  final String title;
  final String actionLabel;
  final bool isSaving;
  final VoidCallback onSave;
  final Future<void> Function()? onDelete;
  final bool actionEnabled;
  final List<Widget> children;

  @override
  State<MoneyfyFormScaffold> createState() => _MoneyfyFormScaffoldState();
}

class _MoneyfyFormScaffoldState extends State<MoneyfyFormScaffold> {
  bool _isDeleting = false;

  Future<void> _delete() async {
    final onDelete = widget.onDelete;
    if (onDelete == null || widget.isSaving || _isDeleting) return;
    FocusScope.of(context).unfocus();
    setState(() => _isDeleting = true);
    try {
      await onDelete();
    } finally {
      if (mounted) setState(() => _isDeleting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    // Sections reserve the last 8dp for either a card inset or plain text.
    final gutter = context.contentHorizontalPadding - context.spacing.xs;
    final busy = widget.isSaving || _isDeleting;
    final saveButton = AppPrimaryButton(
      label: widget.isSaving ? '저장 중...' : widget.actionLabel,
      onPressed: widget.actionEnabled && !busy
          ? () {
              FocusScope.of(context).unfocus();
              widget.onSave();
            }
          : null,
    );

    return Scaffold(
      backgroundColor: context.colors.neutralBackground,
      resizeToAvoidBottomInset: true,
      appBar: AppBar(
        titleSpacing: context.contentHorizontalPadding,
        title: Text(widget.title),
        backgroundColor: context.colors.neutralBackground,
      ),
      body: SafeArea(
        child: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onTap: () => FocusScope.of(context).unfocus(),
          child: ListView(
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            padding: EdgeInsets.fromLTRB(
              gutter,
              context.spacing.md,
              gutter,
              context.spacing.sectionGap,
            ),
            children: [
              for (final (index, section) in widget.children.indexed) ...[
                if (index > 0) SizedBox(height: context.spacing.sectionGap),
                section,
              ],
            ],
          ),
        ),
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            context.contentHorizontalPadding,
            context.spacing.sm,
            context.contentHorizontalPadding,
            context.spacing.md + bottomInset,
          ),
          child: widget.onDelete == null
              ? saveButton
              : PopScope(
                  canPop: !_isDeleting,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      saveButton,
                      SizedBox(height: context.spacing.sm),
                      AppPrimaryButton(
                        label: '삭제',
                        destructive: true,
                        onPressed: busy ? null : _delete,
                      ),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

class MoneyfyFormSection extends StatelessWidget {
  const MoneyfyFormSection({
    super.key,
    required this.title,
    required this.child,
    this.caption,
    this.inCard = false,
  });

  final String? title;
  final String? caption;
  final bool inCard;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (title case final sectionTitle?) ...[
          Text(
            sectionTitle,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: AppFontWeights.semibold,
            ),
          ),
          SizedBox(height: context.spacing.sm),
        ],
        child,
      ],
    );
    return inCard
        ? SectionCard(
            padding: EdgeInsets.all(context.spacing.xs),
            child: content,
          )
        : Padding(
            padding: EdgeInsets.symmetric(horizontal: context.spacing.xs),
            child: content,
          );
  }
}

class MoneyfyFormInfoPanel extends StatelessWidget {
  const MoneyfyFormInfoPanel({
    super.key,
    required this.icon,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(context.spacing.md),
      decoration: BoxDecoration(
        color: context.colors.primaryContainer,
        borderRadius: BorderRadius.circular(context.radius.rLg),
        border: Border.all(
          color: context.colors.primary.withValues(alpha: 0.2),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: context.colors.primary, size: 20),
          SizedBox(width: context.spacing.xs),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    color: context.colors.neutralText,
                    fontWeight: AppFontWeights.semibold,
                  ),
                ),
                SizedBox(height: context.spacing.xs),
                Text(
                  body,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: context.colors.neutralText,
                    height: 1.45,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

typedef MoneyfyFlowEndpoint = ({
  Widget summary,
  MoneyfyBalanceEquation? equation,
});

class MoneyfyFlowRow extends StatelessWidget {
  const MoneyfyFlowRow({super.key, required this.source, required this.target});

  final MoneyfyFlowEndpoint source;
  final MoneyfyFlowEndpoint target;

  @override
  Widget build(BuildContext context) {
    const arrowSize = 24.0;
    final gutter = arrowSize + context.spacing.sm * 2;
    final sourceLines = source.equation?._lines(context);
    final targetLines = target.equation?._lines(context);
    TableRow row(Widget? left, Widget? right) => TableRow(
      children: [
        Align(alignment: Alignment.topLeft, child: left),
        const SizedBox.shrink(),
        Align(alignment: Alignment.topRight, child: right),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final columnWidth = (constraints.maxWidth - gutter) / 2;
        final split =
            _needsSplit(context, sourceLines?.operands, columnWidth) ||
            _needsSplit(context, targetLines?.operands, columnWidth);
        return Stack(
          alignment: Alignment.center,
          children: [
            Table(
              columnWidths: {1: FixedColumnWidth(gutter)},
              children: [
                row(source.summary, target.summary),
                if (sourceLines != null || targetLines != null) ...[
                  row(SizedBox(height: context.spacing.xs), null),
                  if (split) ...[
                    row(sourceLines?.balance, targetLines?.balance),
                    row(sourceLines?.change, targetLines?.change),
                  ] else
                    row(sourceLines?.operands, targetLines?.operands),
                  row(sourceLines?.result, targetLines?.result),
                ],
              ],
            ),
            IgnorePointer(
              child: Icon(
                Icons.arrow_forward_rounded,
                size: arrowSize,
                color: context.colors.primary,
              ),
            ),
          ],
        );
      },
    );
  }
}

bool _needsSplit(BuildContext context, Text? operands, double width) {
  if (operands == null) return false;
  return TextPainter.computeWidth(
        text: TextSpan(
          text: operands.data,
          style: DefaultTextStyle.of(context).style.merge(operands.style),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
      ) >
      width;
}

class MoneyfyBalanceEquation extends StatelessWidget {
  const MoneyfyBalanceEquation({
    super.key,
    required this.balance,
    required this.change,
    this.currency,
    this.changeMagnitudeText,
    this.alignment = Alignment.centerLeft,
  });

  final double balance;
  final double change;
  final String? currency;
  final String? changeMagnitudeText;
  final Alignment alignment;

  ({Text balance, Text change, Text operands, Text result}) _lines(
    BuildContext context,
  ) {
    final sourceCurrency = currency;
    String format(double value) => sourceCurrency == null
        ? ThousandsInputFormatter.format(formatPlainQuantity(value))
        : MoneyfyDisplayCurrencySettings.formatAmountFromSource(
            value,
            sourceCurrency: sourceCurrency,
            exchangeRate: 1,
          );
    final operator = change < 0 ? '-' : '+';
    final magnitude = changeMagnitudeText ?? format(change.abs());
    final alignRight = alignment == Alignment.centerRight;
    final textAlign = alignRight ? TextAlign.right : TextAlign.left;
    final style = context.typography.meta.copyWith(
      color: change < 0 ? context.colors.negativeOn : context.colors.primary,
    );
    final initial = format(balance);
    return (
      balance: Text(initial, style: style, textAlign: textAlign),
      change: Text('$operator$magnitude', style: style, textAlign: textAlign),
      operands: Text(
        '$initial $operator $magnitude',
        style: style,
        textAlign: textAlign,
      ),
      result: Text(
        '= ${format(balance + change)}',
        style: style.copyWith(fontWeight: AppFontWeights.bold),
        textAlign: textAlign,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final equation = _lines(context);
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: alignment == Alignment.centerRight
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          if (_needsSplit(
            context,
            equation.operands,
            constraints.maxWidth,
          )) ...[
            equation.balance,
            equation.change,
          ] else
            equation.operands,
          equation.result,
        ],
      ),
    );
  }
}

class MoneyfyFormField extends StatelessWidget {
  const MoneyfyFormField({
    super.key,
    required this.label,
    required this.controller,
    this.maxLines = 1,
    this.helperText,
    this.unit,
    this.errorText,
    this.onChanged,
    this.focusNode,
    this.keyboardType,
    this.groupThousands = false,
  });

  final String label;
  final TextEditingController controller;
  final int maxLines;
  final String? helperText;
  final String? unit;
  final String? errorText;
  final ValueChanged<String>? onChanged;
  final FocusNode? focusNode;
  final TextInputType? keyboardType;
  final bool groupThousands;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          unit == null ? label : '$label ($unit)',
          style: theme.textTheme.bodySmall?.copyWith(
            color: context.colors.neutralTextMuted,
            fontWeight: AppFontWeights.semibold,
          ),
        ),
        SizedBox(height: context.spacing.xs),
        TextField(
          controller: controller,
          focusNode: focusNode,
          onChanged: onChanged,
          maxLines: maxLines,
          keyboardType: keyboardType,
          inputFormatters: groupThousands
              ? const [ThousandsInputFormatter()]
              : null,
          textInputAction: maxLines == 1
              ? TextInputAction.done
              : TextInputAction.newline,
          onTapOutside: (_) => FocusScope.of(context).unfocus(),
          onEditingComplete: () => FocusScope.of(context).unfocus(),
          decoration: InputDecoration(
            hintText: label,
            helperText: helperText,
            helperMaxLines: 2,
            errorText: errorText,
            errorMaxLines: 3,
            filled: true,
            fillColor: context.colors.neutralSurfaceBase,
            contentPadding: EdgeInsets.all(context.spacing.md),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(context.radius.rPill),
              borderSide: BorderSide(color: context.colors.neutralOutline),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(context.radius.rPill),
              borderSide: BorderSide(color: context.colors.neutralOutline),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(context.radius.rPill),
              borderSide: BorderSide(color: context.colors.primary, width: 1.4),
            ),
          ),
        ),
      ],
    );
  }
}

class MoneyfyAssetTitle extends StatelessWidget {
  const MoneyfyAssetTitle({
    super.key,
    required this.name,
    this.assetName,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
  });

  final String name;
  final String? assetName;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext context) {
    final titleStyle = style ?? context.typography.cardTitle;
    final asset = assetName;
    if (asset == null || asset.isEmpty) {
      return Text(
        name,
        style: titleStyle,
        textAlign: textAlign,
        maxLines: maxLines,
        overflow: overflow,
      );
    }
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(
            text: asset,
            style: TextStyle(
              color: context.colors.primary,
              fontWeight: AppFontWeights.bold,
            ),
          ),
          TextSpan(text: ' · $name'),
        ],
      ),
      style: titleStyle,
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
    );
  }
}

class MoneyfySelectionOption<T> {
  const MoneyfySelectionOption({
    required this.value,
    required this.title,
    this.assetName,
    this.subtitle,
    this.meta,
  });

  final T value;
  final String title;
  final String? assetName;
  final String? subtitle;
  final String? meta;
}

class MoneyfySelectionField<T> extends StatelessWidget {
  const MoneyfySelectionField({
    super.key,
    required this.label,
    required this.options,
    required this.value,
    required this.onChanged,
    this.placeholder = '선택',
    this.trigger,
  });

  final String label;
  final List<MoneyfySelectionOption<T>> options;
  final T? value;
  final ValueChanged<T> onChanged;
  final String placeholder;
  final Widget? trigger;

  Future<void> _showOptions(BuildContext context) async {
    final selectedValue = await showModalBottomSheet<T>(
      context: context,
      backgroundColor: Theme.of(
        context,
      ).colorScheme.surface.withValues(alpha: 0),
      builder: (context) => _MoneyfySelectionSheet<T>(
        title: label,
        options: options,
        value: value,
      ),
    );
    if (context.mounted && selectedValue != null) onChanged(selectedValue);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = _selectedOption;
    final onTap = options.isEmpty ? null : () => _showOptions(context);
    if (trigger case final trigger?) {
      return InkWell(onTap: onTap, child: trigger);
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.bodySmall?.copyWith(
            color: context.colors.neutralTextMuted,
            fontWeight: AppFontWeights.semibold,
          ),
        ),
        SizedBox(height: context.spacing.xs),
        InkWell(
          borderRadius: BorderRadius.circular(context.radius.rPill),
          onTap: onTap,
          child: Ink(
            padding: EdgeInsets.all(context.spacing.md),
            decoration: BoxDecoration(
              color: context.colors.neutralSurfaceBase,
              borderRadius: BorderRadius.circular(context.radius.rPill),
              border: Border.all(color: context.colors.neutralOutline),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      MoneyfyAssetTitle(
                        name: selected?.title ?? placeholder,
                        assetName: selected?.assetName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: selected == null
                              ? context.colors.neutralTextMuted
                              : context.colors.neutralText,
                          fontWeight: AppFontWeights.semibold,
                        ),
                      ),
                      if (selected?.subtitle case final subtitle?) ...[
                        SizedBox(height: context.spacing.xs),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: context.colors.neutralTextMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                SizedBox(width: context.spacing.sm),
                const Icon(Icons.expand_more_rounded),
              ],
            ),
          ),
        ),
      ],
    );
  }

  MoneyfySelectionOption<T>? get _selectedOption {
    for (final option in options) {
      if (option.value == value) return option;
    }
    return null;
  }
}

class _MoneyfySelectionSheet<T> extends StatelessWidget {
  const _MoneyfySelectionSheet({
    required this.title,
    required this.options,
    required this.value,
  });

  final String title;
  final List<MoneyfySelectionOption<T>> options;
  final T? value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AppSheetSurface(
      backgroundColor: context.colors.neutralBackground,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          context.contentHorizontalPadding,
          context.spacing.sm,
          context.contentHorizontalPadding,
          0,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(child: AppSheetHandle()),
            SizedBox(height: context.spacing.xs),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: context.cardPadding()),
              child: Text(title, style: theme.textTheme.titleLarge),
            ),
            SizedBox(height: context.spacing.xs),
            Flexible(
              child: ListView.separated(
                padding: EdgeInsets.only(bottom: context.spacing.sectionGap),
                shrinkWrap: true,
                itemCount: options.length,
                separatorBuilder: (context, index) =>
                    SizedBox(height: context.spacing.xs),
                itemBuilder: (context, index) {
                  final option = options[index];
                  // Keep Ink decorations inside the scrolling viewport.
                  return Material(
                    type: MaterialType.transparency,
                    child: _MoneyfySelectionOptionTile<T>(
                      option: option,
                      isSelected: option.value == value,
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MoneyfySelectionOptionTile<T> extends StatelessWidget {
  const _MoneyfySelectionOptionTile({
    required this.option,
    required this.isSelected,
  });

  final MoneyfySelectionOption<T> option;
  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subtitle = [?option.assetName, ?option.subtitle].join(' · ');

    return InkWell(
      borderRadius: BorderRadius.circular(context.radius.rLg),
      onTap: () => Navigator.of(context).pop(option.value),
      child: Ink(
        padding: EdgeInsets.symmetric(
          horizontal: context.cardPadding(),
          vertical: context.spacing.xs,
        ),
        decoration: BoxDecoration(
          color: isSelected
              ? context.colors.primaryContainer
              : context.colors.neutralSurfaceBase,
          borderRadius: BorderRadius.circular(context.radius.rLg),
          border: Border.all(
            color: isSelected
                ? context.colors.primary
                : context.colors.neutralOutline,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    option.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: context.colors.neutralText,
                      fontWeight: AppFontWeights.semibold,
                    ),
                  ),
                  if (subtitle.isNotEmpty) ...[
                    SizedBox(height: context.spacing.xs),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: context.colors.neutralTextMuted,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (option.meta case final meta?) ...[
              SizedBox(width: context.spacing.sm),
              Text(
                meta,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: context.colors.neutralText,
                  fontWeight: AppFontWeights.semibold,
                ),
              ),
            ],
            SizedBox(width: context.spacing.sm),
            Icon(
              isSelected ? Icons.check_circle_rounded : Icons.circle_outlined,
              color: isSelected
                  ? context.colors.primary
                  : context.colors.neutralTextMuted,
            ),
          ],
        ),
      ),
    );
  }
}

class MoneyfyChoiceWrap<T> extends StatelessWidget {
  const MoneyfyChoiceWrap({
    super.key,
    required this.options,
    required this.value,
    required this.labelBuilder,
    required this.onChanged,
    this.iconBuilder,
  });

  final List<T> options;
  final T value;
  final String Function(T option) labelBuilder;
  final Widget? Function(T option)? iconBuilder;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Wrap(
      spacing: context.spacing.xs,
      runSpacing: context.spacing.xs,
      children: [
        for (final option in options)
          InkWell(
            borderRadius: BorderRadius.circular(context.radius.rPill),
            onTap: () => onChanged(option),
            child: Container(
              constraints: BoxConstraints(
                minHeight: VisualSpec.icon.minTapTarget,
              ),
              padding: EdgeInsets.symmetric(
                horizontal: context.spacing.md,
                vertical: context.spacing.xs,
              ),
              decoration: BoxDecoration(
                color: option == value
                    ? context.colors.primaryContainer
                    : context.colors.neutralSurfaceBase,
                borderRadius: BorderRadius.circular(context.radius.rPill),
                border: Border.all(
                  color: option == value
                      ? context.colors.primary
                      : context.colors.neutralOutline,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (iconBuilder?.call(option) case final icon?) ...[
                    icon,
                    SizedBox(width: context.spacing.xs),
                  ],
                  Text(
                    labelBuilder(option),
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: option == value
                          ? context.colors.primaryOnContainer
                          : context.colors.neutralText,
                      fontWeight: AppFontWeights.regular,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
