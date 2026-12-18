import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';

/// Neutral outlined toggle shared by the grant access-type, duration and
/// delivery choices; the selected state uses the onSurface outline.
class GrantSegmentButton extends StatelessWidget {
  const GrantSegmentButton({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
    this.trailing,
  });

  final String label;
  final bool selected;

  /// Null disables the button.
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final text = Text(
      label,
      textAlign: TextAlign.center,
      style: TextStyle(
        color: selected
            ? AppColors.onSurface(brightness)
            : AppColors.onSurfaceMuted(brightness),
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
    );
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          constraints: const BoxConstraints(
            minHeight: AppSpacing.controlHeight,
          ),
          padding: const EdgeInsets.symmetric(
            vertical: AppSpacing.innerGap,
            horizontal: AppSpacing.xs,
          ),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: AppColors.cardFill(brightness),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected
                  ? AppColors.onSurface(brightness)
                  : AppColors.cardBorder(brightness),
            ),
          ),
          child: trailing == null
              ? text
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(child: text),
                    const SizedBox(width: AppSpacing.xs),
                    trailing!,
                  ],
                ),
        ),
      ),
    );
  }
}
