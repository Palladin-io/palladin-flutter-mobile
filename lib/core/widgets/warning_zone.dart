import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import 'action_zone.dart';

/// Amber counterpart of the Danger Zone: neutral card, amber outline and an
/// inline "Warning Zone | title" heading above the message.
class WarningZone extends StatelessWidget {
  const WarningZone({super.key, this.title, required this.message});

  /// Specific heading after the label; omit when it would only say "Warning".
  final String? title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final amber = AppColors.premium(brightness);
    return ActionZone(
      title: AppLocalizations.of(context)!.warningZoneTitle,
      heading: title,
      semanticColor: amber,
      titleFontSize: 12,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      child: Text(
        message,
        style: TextStyle(
          color: AppColors.onSurfaceMuted(brightness),
          fontSize: 12,
          height: 1.4,
        ),
      ),
    );
  }
}
