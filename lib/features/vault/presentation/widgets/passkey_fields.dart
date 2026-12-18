import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_symbols.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../domain/entities/passkey_payload.dart';
import 'entry_field_row.dart';
import 'passkey_danger_zone.dart';

/// Read-only service, account, signature and creation date of a passkey.
List<Widget> passkeyIdentityFields(
  AppLocalizations l10n,
  PasskeyPayload passkey,
) {
  final signature = passkey.signature;
  final createdAt = passkey.createdAt;
  return [
    for (final (label, value, icon) in [
      (l10n.passkeyServiceLabel, passkey.rpId, Icons.language),
      (l10n.passkeyAccountLabel, passkey.username, Icons.person),
      (
        l10n.passkeySignatureLabel,
        signature == null
            ? ''
            : signature.postQuantum
            ? l10n.passkeySignaturePostQuantum(signature.label)
            : l10n.passkeySignatureStandard(signature.label),
        Icons.verified_outlined,
      ),
      (
        l10n.passkeyCreatedLabel,
        createdAt == null
            ? ''
            : DateFormat.yMMMd(l10n.localeName).format(createdAt.toLocal()),
        Icons.calendar_month,
      ),
    ])
      EntryFieldRow(
        icon: icon,
        value: value,
        isMasked: false,
        revealed: true,
        onToggleReveal: null,
        onCopy: null,
      ).labeled(label),
  ];
}

/// The private key, masked like a password. While it is revealed, a danger
/// zone says what the key allows.
class PasskeyPrivateKeyField extends StatelessWidget {
  const PasskeyPrivateKeyField({
    super.key,
    required this.value,
    required this.revealed,
    required this.onToggleReveal,
    required this.onCopy,
  });

  final String value;
  final bool revealed;
  final VoidCallback onToggleReveal;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        EntryFieldRow(
          icon: AppSymbols.passkey,
          value: value,
          isMasked: true,
          revealed: revealed,
          multiline: revealed,
          onToggleReveal: onToggleReveal,
          onCopy: onCopy,
        ).labeled(l10n.passkeyPrivateKeyLabel),
        if (revealed)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.lg,
              0,
              AppSpacing.lg,
              AppSpacing.lg,
            ),
            child: PasskeyDangerZone(message: l10n.passkeyPrivateKeyDanger),
          ),
      ],
    );
  }
}
