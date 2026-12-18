import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/supplied_text.dart';
import '../../../../core/widgets/app_sheet_frame.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../agents/presentation/widgets/agent_metadata_card.dart';
import '../../../vault/presentation/widgets/entry_field_row.dart';
import '../../domain/entities/mcp_server.dart';
import '../mcp_format.dart';
import 'mcp_tool_row.dart';

/// A tool of a pending catalog change; a changed tool shows its approved
/// version next to the proposed one.
class McpToolChangeSheet extends StatelessWidget {
  const McpToolChangeSheet({
    super.key,
    required this.change,
    required this.usedBy,
  });

  final McpToolChange change;

  /// Agents whose access covers the approved version of the tool.
  final Future<List<String>> usedBy;

  static Future<void> show(
    BuildContext context,
    McpToolChange change, {
    required Future<List<String>> usedBy,
  }) => showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: AppColors.transparent,
    builder: (_) => McpToolChangeSheet(change: change, usedBy: usedBy),
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final before = change.before;
    final tool = change.tool;
    return AppSheetFrame(
      title: isolatedSuppliedText(tool.name),
      subtitle: Align(
        alignment: AlignmentDirectional.centerStart,
        child: McpChangeBadge(change: change.kind),
      ),
      body: AgentMetadataCard(
        rows: [
          if (before != null) ...[
            _row(
              '${l10n.mcpCatalogBefore} · ${l10n.entryDescriptionLabel}',
              before.description,
            ),
            _row(
              '${l10n.mcpCatalogBefore} · ${l10n.mcpToolClassification}',
              mcpAccessLabel(l10n, before.access),
            ),
          ],
          _row(
            before == null
                ? l10n.entryDescriptionLabel
                : '${l10n.mcpCatalogAfter} · ${l10n.entryDescriptionLabel}',
            tool.description,
          ),
          _row(
            before == null
                ? l10n.mcpToolClassification
                : '${l10n.mcpCatalogAfter} · ${l10n.mcpToolClassification}',
            mcpAccessLabel(l10n, tool.access),
          ),
          if (change.kind != McpCatalogChangeKind.added)
            FutureBuilder<List<String>>(
              future: usedBy,
              builder: (context, snapshot) =>
                  _row(l10n.mcpToolUsedBy, switch (snapshot.data) {
                    null || [] => '—',
                    final names => names.map(isolatedSuppliedText).join(', '),
                  }),
            ),
        ],
      ),
    );
  }

  Widget _row(String label, String value) => EntryFieldRow(
    icon: Icons.info_outline,
    value: value.isEmpty ? '' : isolatedSuppliedText(value),
    wrap: true,
    isMasked: false,
    revealed: true,
    onToggleReveal: null,
    onCopy: null,
  ).labeled(label);
}
