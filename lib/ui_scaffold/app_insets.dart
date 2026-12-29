import 'package:flutter/material.dart';

import 'package:moneyfy/design_system/context_extensions.dart';

class AppInsets {
  const AppInsets._();

  static double floatingNavBottom(BuildContext context) {
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    return safeBottom > 0 ? safeBottom : context.spacing.md;
  }

  static double floatingNavHeight(BuildContext context) {
    final caption = context.typography.caption;
    final height =
        MediaQuery.textScalerOf(context).scale(caption.fontSize!) *
        caption.height!;
    return 72 + (height.ceilToDouble() - 17).clamp(0.0, double.infinity);
  }

  static double bottomContentInset(
    BuildContext context, {
    bool hasFloatingNav = true,
    double? extraGap,
    double additional = 0,
  }) {
    final safeAreaBottom = hasFloatingNav
        ? floatingNavBottom(context)
        : MediaQuery.paddingOf(context).bottom;
    final gap =
        extraGap ??
        (hasFloatingNav ? context.spacing.sm : context.spacing.sectionGap);
    final navInset = hasFloatingNav ? floatingNavHeight(context) : 0;

    return safeAreaBottom + navInset + gap + additional;
  }

  static EdgeInsets pagePadding(
    BuildContext context, {
    bool hasFloatingNav = true,
    double? top,
    double bottomAdditional = 0,
    double? extraBottomGap,
  }) {
    final horizontal = context.contentHorizontalPadding;
    return EdgeInsets.fromLTRB(
      horizontal,
      top ?? context.spacing.pageTop,
      horizontal,
      // The page's SafeArea already accounts for the system inset.
      bottomContentInset(
            context,
            hasFloatingNav: hasFloatingNav,
            extraGap: extraBottomGap,
            additional: bottomAdditional,
          ) -
          MediaQuery.paddingOf(context).bottom,
    );
  }
}
