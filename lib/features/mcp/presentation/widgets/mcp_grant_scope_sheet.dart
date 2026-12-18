import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_sheet_frame.dart';
import '../../../../core/widgets/sheet_action_buttons.dart';
import '../../../../l10n/generated/app_localizations.dart';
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
    final brightness = Theme.of(context).brightness;
    final server = widget.server.entry;
    return AppSheetFrame(
      title: l10n.mcpGrantChangeScope,
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${widget.agentName} · ${server.label}',
            style: TextStyle(
              color: AppColors.onSurfaceSubtle(brightness),
              fontSize: 13,
            ),
          ),
          if (server.urlDomain case final host?) ...[
            const SizedBox(height: AppSpacing.xs),
            Text(
              host,
              style: TextStyle(
                color: AppColors.onSurfaceMuted(brightness),
                fontSize: 12,
              ),
            ),
          ],
        ],
      ),
      scrollable: false,
      bodyPadding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenH),
      body: CustomScrollView(
        shrinkWrap: true,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.only(
              top: AppSpacing.lg,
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
