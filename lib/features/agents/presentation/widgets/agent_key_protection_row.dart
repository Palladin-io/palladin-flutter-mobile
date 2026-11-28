import 'package:flutter/material.dart';

import '../../../../l10n/generated/app_localizations.dart';
import '../../domain/entities/agent_key_protection.dart';

/// Localized tier name and explanation shared by Agent details and approvals.
({String label, String value, String hint}) agentKeyProtectionText(
  AppLocalizations l10n,
  AgentKeyProtection value,
) => (
  label: l10n.agentKeyProtectionLabel,
  value: switch (value) {
    AgentKeyProtection.hardened => l10n.agentKeyProtectionHardened,
    AgentKeyProtection.convenience => l10n.agentKeyProtectionConvenience,
  },
  hint: switch (value) {
    AgentKeyProtection.hardened => l10n.agentKeyProtectionHardenedHint,
    AgentKeyProtection.convenience => l10n.agentKeyProtectionConvenienceHint,
  },
);

/// Wraps a key-protection row so a tap reveals the explanation; touch has no hover.
class AgentKeyProtectionHint extends StatelessWidget {
  const AgentKeyProtectionHint({
    super.key,
    required this.hint,
    required this.child,
  });

  final String hint;
  final Widget child;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: hint,
    triggerMode: TooltipTriggerMode.tap,
    showDuration: const Duration(seconds: 8),
    child: child,
  );
}
