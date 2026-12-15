import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../l10n/generated/app_localizations.dart';

/// Asks before an Entry moves to Recently Deleted.
Future<bool> confirmEntryDelete(BuildContext context) async {
  final l10n = AppLocalizations.of(context)!;
  final brightness = Theme.of(context).brightness;
  return await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.modalBackground(brightness),
          title: Text(
            l10n.entryDeleteTitle,
            style: TextStyle(color: AppColors.onSurface(brightness)),
          ),
          content: Text(
            l10n.entryDeleteConfirm,
            style: TextStyle(
              color: AppColors.onSurfaceMuted(brightness),
              fontSize: 13,
              height: 1.4,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(
                l10n.vaultCancel,
                style: TextStyle(color: AppColors.onSurfaceMuted(brightness)),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(
                l10n.entryDeleteAction,
                style: const TextStyle(color: AppColors.brandRed),
              ),
            ),
          ],
        ),
      ) ??
      false;
}
