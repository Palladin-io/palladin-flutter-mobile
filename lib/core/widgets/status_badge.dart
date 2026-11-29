import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';

/// A compact status label; meaning is carried by text, never color alone.
class StatusBadge extends StatelessWidget {
  const StatusBadge({
    super.key,
    required this.label,
    required this.color,
    this.icon,
    this.leading,
    this.separated = false,
  });

  /// Extra width a [separated] badge adds after its icon.
  static const double separatorWidth = AppSpacing.xs + 1;

  static const labelStyle = TextStyle(
    fontSize: 11,
    fontWeight: FontWeight.w500,
  );

  static TextStyle resolvedLabelStyle(BuildContext context) => Theme.of(
    context,
  ).textTheme.bodyMedium!.merge(labelStyle).copyWith(inherit: false);

  static double naturalWidth(BuildContext context, String label) {
    final painter = TextPainter(
      text: TextSpan(text: label, style: resolvedLabelStyle(context)),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width.ceilToDouble() + AppSpacing.innerGap * 2 + 3;
    painter.dispose();
    return width;
  }

  final String label;
  final Color color;
  final IconData? icon;

  /// Replaces [icon] with a resource identity mark such as an avatar.
  final Widget? leading;

  /// Divides the icon from the label with a full-height line; used by the
  /// audit row chips.
  final bool separated;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final hasIcon = icon != null || leading != null;
    final mark = leading ?? Icon(icon, size: 12, color: color);
    final decoration = BoxDecoration(
      color: AppColors.cardFill(brightness),
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: AppColors.cardBorder(brightness)),
    );
    if (separated && hasIcon) {
      // The vertical padding sits on the icon and label so the divider can
      // span the chip from border to border.
      const vertical = EdgeInsets.symmetric(vertical: AppSpacing.xxs);
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.innerGap),
        decoration: decoration,
        child: IntrinsicHeight(
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: vertical,
                child: Center(child: mark),
              ),
              const SizedBox(width: AppSpacing.xs),
              VerticalDivider(
                width: 1,
                thickness: 1,
                color: AppColors.cardBorder(brightness),
              ),
              const SizedBox(width: AppSpacing.xs),
              Flexible(
                child: Padding(
                  padding: vertical,
                  child: Center(widthFactor: 1, child: _label(context)),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.innerGap,
        vertical: AppSpacing.xxs,
      ),
      decoration: decoration,
      child: !hasIcon
          ? _label(context)
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                mark,
                const SizedBox(width: AppSpacing.xs),
                Flexible(child: _label(context)),
              ],
            ),
    );
  }

  Widget _label(BuildContext context) => Text(
    label,
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: resolvedLabelStyle(context).copyWith(color: color),
  );
}
