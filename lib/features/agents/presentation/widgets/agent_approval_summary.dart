import 'package:flutter/material.dart';

import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_record_row.dart';
import '../../../../l10n/generated/app_localizations.dart';
import 'agent_avatar.dart';
import 'agent_format.dart';
import 'agent_metadata_card.dart';

/// Who is being approved: an identity card, then read-only data rows. Shared
/// by both Agent approval sheets; the identity follows the edited values.
class AgentApprovalSummary extends StatelessWidget {
  const AgentApprovalSummary({
    super.key,
    required this.agentId,
    required this.name,
    required this.type,
    this.iconKey,
    this.iconColor,
    this.rows = const [],
  });

  /// Seeds the initials tint; the pairing id before an Agent id exists.
  final String agentId;
  final String name;
  final String? type;
  final String? iconKey;
  final String? iconColor;
  final List<Widget> rows;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final trimmed = name.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AgentMetadataCard(
          rows: [
            AppRecordRow(
              leading: AgentAvatar(
                agentId: agentId,
                name: trimmed,
                iconKey: iconKey,
                iconColor: iconColor,
              ),
              title: trimmed.isEmpty ? l10n.agentsUnnamed : trimmed,
              subtitle: agentTypeLabel(l10n, type) ?? l10n.agentsTypeUnknown,
            ),
          ],
        ),
        if (rows.isNotEmpty) ...[
          const SizedBox(height: AppSpacing.section),
          AgentMetadataCard(rows: rows),
        ],
      ],
    );
  }
}
