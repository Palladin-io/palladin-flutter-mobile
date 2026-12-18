import 'package:flutter/material.dart';

import '../../../../core/utils/supplied_text.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_sheet_frame.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../agents/presentation/widgets/agent_metadata_card.dart';
import '../../domain/entities/mcp_server.dart';
import 'mcp_tool_row.dart';

/// Chooses the class of one tool. The current one is checked, and a class set
/// by hand can be returned to the server's label.
class McpClassificationSheet extends StatelessWidget {
  const McpClassificationSheet({super.key, required this.tool});

  final McpTool tool;

  /// Null when dismissed or when the current choice was tapped again.
  static Future<({McpToolClassification? value})?> show(
    BuildContext context,
    McpTool tool,
  ) => showModalBottomSheet<({McpToolClassification? value})>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: AppColors.transparent,
    builder: (_) => McpClassificationSheet(tool: tool),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AppSheetFrame(
      title: isolatedSuppliedText(tool.name),
      subtitle: Text(
        l10n.mcpToolClassification,
        style: TextStyle(
          color: AppColors.onSurfaceSubtle(Theme.of(context).brightness),
          fontSize: 13,
        ),
      ),
      body: AgentMetadataCard(
        rows: [
          for (final value in McpToolClassification.values)
            _ChoiceRow(
              access: value.access,
              selected: value.access == tool.access,
              onTap: () => Navigator.of(context).pop(
                tool.classified && value.access == tool.access
                    ? null
                    : (value: value),
              ),
            ),
          if (tool.classified)
            _ChoiceRow(
              caption: l10n.mcpAccessServerLabel,
              access: tool.serverAccess,
              selected: false,
              onTap: () => Navigator.of(context).pop((value: null)),
            ),
        ],
      ),
    );
  }
}

class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    required this.access,
    required this.selected,
    required this.onTap,
    this.caption,
  });

  final McpToolAccess access;
  final bool selected;
  final VoidCallback onTap;
  final String? caption;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return Material(
      color: AppColors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Semantics(
          selected: selected,
          button: true,
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Row(
              children: [
                if (caption case final caption?) ...[
                  Text(
                    caption,
                    style: TextStyle(
                      color: AppColors.onSurfaceMuted(brightness),
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(width: AppSpacing.innerGap),
                ],
                McpAccessBadge(access: access),
                const Spacer(),
                if (selected)
                  Icon(
                    Icons.check_circle,
                    size: 18,
                    color: AppColors.onSurface(brightness),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
