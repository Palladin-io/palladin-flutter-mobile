import 'package:flutter/cupertino.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

/// STAND-IN for the biometric prompt the operating system draws, preview only.
/// Tapping the glyph accepts; Cancel falls back to the master password.
Future<bool> showBiometricPromptPreview(BuildContext context) async =>
    await showCupertinoDialog<bool>(
      context: context,
      builder: (context) => CupertinoTheme(
        data: CupertinoThemeData(
          brightness: CupertinoTheme.brightnessOf(context),
          primaryColor: CupertinoColors.systemBlue,
        ),
        child: CupertinoAlertDialog(
          title: const Text('Face ID'),
          content: CupertinoButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Icon(CupertinoIcons.viewfinder, size: 56),
          ),
          actions: [
            CupertinoDialogAction(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(AppLocalizations.of(context)!.vaultCancel),
            ),
          ],
        ),
      ),
    ) ??
    false;
