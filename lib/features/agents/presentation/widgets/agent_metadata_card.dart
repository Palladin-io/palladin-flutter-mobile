import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../vault/presentation/widgets/entry_field_row.dart';
import '../../domain/entities/agent_key_protection.dart';
import '../../../../l10n/generated/app_localizations.dart';
import 'agent_key_protection_row.dart';

/// Read-only Agent metadata surface with full-width separators, shared by
/// Agent details and pairing approval.
class AgentMetadataCard extends StatelessWidget {
  const AgentMetadataCard({super.key, required this.rows});

  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.cardFill(brightness),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.cardBorder(brightness)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < rows.length; i++) ...[
            if (i > 0)
              Divider(height: 1, color: AppColors.cardBorder(brightness)),
            rows[i],
          ],
        ],
      ),
    );
  }
}

class AgentMetadataRow extends StatelessWidget {
  const AgentMetadataRow({super.key, required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => EntryFieldRow(
    icon: Icons.info_outline,
    value: value,
    isMasked: false,
    revealed: true,
    onToggleReveal: null,
    onCopy: null,
  ).labeled(label);
}

/// Key-protection tier row; a tap explains the level.
class AgentKeyProtectionRow extends StatelessWidget {
  const AgentKeyProtectionRow({super.key, required this.value});

  final AgentKeyProtection value;

  @override
  Widget build(BuildContext context) {
    final text = agentKeyProtectionText(AppLocalizations.of(context)!, value);
    return AgentKeyProtectionHint(
      hint: text.hint,
      child: AgentMetadataRow(label: text.label, value: text.value),
    );
  }
}
