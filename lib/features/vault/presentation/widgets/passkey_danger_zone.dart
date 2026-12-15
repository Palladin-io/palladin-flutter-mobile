import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/action_zone.dart';
import '../../../../l10n/generated/app_localizations.dart';

/// Red zone for giving away a passkey: key reveal, sharing and Agent access.
class PasskeyDangerZone extends StatelessWidget {
  const PasskeyDangerZone({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) => ActionZone(
    title: AppLocalizations.of(context)!.entryDangerZone,
    semanticColor: AppColors.brandRed,
    child: Text(
      message,
      style: TextStyle(
        color: AppColors.onSurface(Theme.of(context).brightness),
        fontSize: 13,
        height: 1.4,
      ),
    ),
  );
}
