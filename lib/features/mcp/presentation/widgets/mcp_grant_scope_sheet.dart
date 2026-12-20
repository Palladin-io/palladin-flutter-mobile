import 'package:flutter/material.dart';

import '../../../../core/utils/supplied_text.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_sheet_frame.dart';
import '../../../../core/widgets/sheet_action_buttons.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../agents/presentation/widgets/agent_metadata_card.dart';
import '../../../vault/presentation/widgets/entry_field_row.dart';
import '../../../vault/presentation/widgets/entry_list_icon.dart';
import '../../domain/entities/mcp_server.dart';
import 'mcp_scope_fields.dart';

/// Changes the tool scope of an active `McpAccess` grant; resolves to the new
/// scope, or null when dismissed. It names the server and its full host,
/// because saving seals access to exactly that address.
class McpGrantScopeSheet extends StatefulWidget {
  const McpGrantScopeSheet({
    super.key,
    required this.agentName,
    required this.server,
    required this.initial,
  });

  final String agentName;

  /// Has verified tools.
  final McpServer server;
  final McpGrantScope initial;

  static Future<McpGrantScope?> show(
    BuildContext context, {
    required String agentName,
    required McpServer server,
    required McpGrantScope initial,
  }) => showModalBottomSheet<McpGrantScope>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: AppColors.transparent,
    builder: (context) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      ),
      child: McpGrantScopeSheet(
        agentName: agentName,
        server: server,
        initial: initial,
      ),
    ),
  );

  @override
  State<McpGrantScopeSheet> createState() => _McpGrantScopeSheetState();
}

class _McpGrantScopeSheetState extends State<McpGrantScopeSheet> {
  late McpGrantScope _scope = widget.initial;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final server = widget.server.entry;
    return AppSheetFrame(
      title: l10n.mcpGrantChangeScope,
      subtitle: Text(
        widget.agentName,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: AppColors.onSurfaceSubtle(Theme.of(context).brightness),
          fontSize: 13,
        ),
      ),
      scrollable: false,
      bodyPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenH),
      body: CustomScrollView(
        shrinkWrap: true,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.only(top: AppSpacing.lg),
            sliver: SliverToBoxAdapter(
              child: AgentMetadataCard(
                rows: [
                  _row(
                    l10n.mcpReviewServer,
                    isolatedSuppliedText(server.label),
                    trailing: SizedBox.square(
                      dimension: 28,
                      child: FittedBox(child: EntryListIcon(entry: server)),
                    ),
                  ),
                  if (server.urlDomain case final host?)
                    _row(l10n.mcpFieldHost, host, wrap: true),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.only(
              top: AppSpacing.section,
              bottom: AppSpacing.xl,
            ),
            sliver: McpScopeFields(
              tools: widget.server.tools!,
              value: _scope,
              onChanged: (scope) => setState(() => _scope = scope),
            ),
          ),
        ],
      ),
      footer: SheetActionButtons(
        cancelLabel: l10n.vaultCancel,
        onCancel: () => Navigator.of(context).pop(),
        confirmLabel: l10n.entrySaveAction,
        confirmColor: AppColors.primaryAction,
        onConfirm: _scope.isComplete && !_scope.sameAs(widget.initial)
            ? () => Navigator.of(context).pop(_scope)
            : null,
      ),
    );
  }
}

Widget _row(
  String label,
  String value, {
  Widget? trailing,
  bool wrap = false,
}) => EntryFieldRow(
  icon: Icons.info_outline,
  value: value,
  wrap: wrap,
  isMasked: false,
  revealed: true,
  onToggleReveal: null,
  onCopy: null,
  extraTrailing: trailing,
).labeled(label);
