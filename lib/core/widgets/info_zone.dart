import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';
import '../theme/app_colors.dart';
import 'action_zone.dart';

/// Neutral `ActionZone` that informs without alarming: plain text heading,
/// card border, no semantic accent.
class InfoZone extends StatelessWidget {
  const InfoZone({super.key, required this.heading, required this.child});

  final String heading;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return ActionZone(
      title: AppLocalizations.of(context)!.infoZoneTitle,
      heading: heading,
      semanticColor: AppColors.onSurface(brightness),
      borderColor: AppColors.cardBorder(brightness),
      child: child,
    );
  }
}
