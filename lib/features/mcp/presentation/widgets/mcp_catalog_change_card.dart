import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/card_action_footer.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../agents/presentation/widgets/agent_metadata_card.dart';
import '../../domain/entities/mcp_server.dart';
import 'mcp_tool_row.dart';

/// Only the tools a pending catalog change touches, each with its change
/// chip; a tap opens the before and after. Reject and Approve when allowed.
class McpCatalogChangeCard extends StatelessWidget {
  const McpCatalogChangeCard({
    super.key,
    required this.change,
    required this.onOpen,
    this.onDecide,
    this.busy = false,
  });

  final McpCatalogChange change;
  final ValueChanged<McpToolChange> onOpen;
  final ValueChanged<bool>? onDecide;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final decide = onDecide;
    return AgentMetadataCard(
      rows: [
        for (final item in change.tools)
          McpToolRow(
            key: ValueKey('${item.kind.name}:${item.tool.name}'),
            tool: item.tool,
            change: item.kind,
            onTap: () => onOpen(item),
          ),
        if (decide != null)
          IntrinsicHeight(
            child: Row(
              children: [
                Expanded(
                  child: CardFooterAction(
                    label: l10n.mcpCatalogReject,
                    icon: Icons.close,
                    color: AppColors.onSurfaceMuted(brightness),
                    onPressed: busy ? null : () => decide(false),
                  ),
                ),
                VerticalDivider(
                  width: 1,
                  thickness: 1,
                  color: AppColors.cardBorder(brightness),
                ),
                Expanded(
                  child: CardFooterAction(
                    label: l10n.mcpCatalogApprove,
                    icon: Icons.check,
                    color: AppColors.positiveAccent,
                    loading: busy,
                    onPressed: busy ? null : () => decide(true),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
