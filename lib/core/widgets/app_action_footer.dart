import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import 'app_sheet_frame.dart';

class AppActionFooter extends StatelessWidget {
  const AppActionFooter({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    // Inside a sheet the footer mirrors the settings drawer footer surface.
    final inSheet =
        context.findAncestorWidgetOfExactType<AppSheetFrame>() != null;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: inSheet ? null : AppColors.cardFill(brightness),
        gradient: inSheet ? AppColors.navigationGradient(brightness) : null,
        border: Border(
          top: BorderSide(
            color: inSheet
                ? AppColors.cardBorder(brightness)
                : AppColors.navBorder(brightness),
          ),
        ),
      ),
      child: SafeArea(
        top: false,
        left: false,
        right: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.screenH,
            vertical: AppSpacing.md,
          ),
          child: child,
        ),
      ),
    );
  }
}
