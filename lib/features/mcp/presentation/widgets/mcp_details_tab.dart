import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/utils/supplied_text.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/utils/secure_clipboard.dart';
import '../../../../core/widgets/warning_zone.dart';
import '../../../../core/widgets/action_zone.dart';
import '../../../../core/widgets/app_toggle.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../agents/presentation/widgets/agent_metadata_card.dart';
import '../../../grants/presentation/widgets/grant_format.dart';
import '../../../vault/presentation/pages/entry_detail_page.dart';
import '../../../vault/presentation/widgets/entry_field_row.dart';
import '../../domain/entities/mcp_server.dart';
import '../cubit/mcp_server_cubit.dart';
import '../mcp_format.dart';

/// Host, authentication, connection and the two settings of an MCP server.
class McpDetailsTab extends StatelessWidget {
  const McpDetailsTab({
    super.key,
    required this.state,
    required this.canChangeSettings,
    required this.onDelete,
    required this.padding,
  });

  final McpServerLoaded state;
  final bool canChangeSettings;

  /// Null while deleting; absent for a member who may not delete.
  final ({VoidCallback? onPressed})? onDelete;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final server = state.server;
    final host = server.entry.urlDomain ?? '';
    final tools = server.tools;
    return ListView(
      padding: padding,
      children: [
        if (state.accessNotEnded) ...[
          WarningZone(
            title: l10n.vaultTabAgents,
            message: l10n.mcpAccessNotEnded,
          ),
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: TextButton(
              onPressed: state.busy
                  ? null
                  : context.read<McpServerCubit>().retryRotation,
              style: TextButton.styleFrom(foregroundColor: AppColors.brandRed),
              child: Text(l10n.vaultRetry),
            ),
          ),
          const SizedBox(height: AppSpacing.innerGap),
        ],
        if (server.behind) ...[
          WarningZone(title: l10n.mcpBehindTitle, message: l10n.mcpErrorBehind),
          const SizedBox(height: AppSpacing.section),
        ],
        AgentMetadataCard(
          rows: [
            if (server.description.isNotEmpty)
              _row(
                l10n.entryDescriptionLabel,
                isolatedSuppliedText(server.description),
                wrap: true,
              ),
            _row(
              l10n.mcpFieldHost,
              host,
              wrap: true,
              onCopy: () => SecureClipboard.copy(host),
            ),
            _row(l10n.mcpFieldServerUrl, server.address, wrap: true),
            if (server.signInHost case final signInHost?)
              _row(l10n.mcpFieldSignInHost, signInHost, wrap: true),
            _row(l10n.mcpFieldAuth, mcpAuthLabel(l10n, server.authKind)),
            if (server.keyEntry case final entry?)
              _linkedRow(context, l10n.mcpFieldKeyEntry, entry),
            if (server.extraHeaderNames.isNotEmpty)
              _row(
                l10n.mcpAddExtraHeaders,
                server.extraHeaderNames.map(isolatedSuppliedText).join(', '),
                wrap: true,
              ),
            if (server.signInEntry case final entry?)
              _linkedRow(context, l10n.mcpFieldSignInCredential, entry),
            // Only an OAuth session can be renewed by signing in.
            if (server.authKind == McpAuthKind.oauth)
              _settingRow(
                context,
                McpSetting.agentsCanReconnect,
                l10n.mcpFieldReconnectByAgents,
                l10n.mcpAgentsCanReconnect,
              ),
            _settingRow(
              context,
              McpSetting.autoApproveToolChanges,
              l10n.mcpFieldToolChanges,
              l10n.mcpAutoApproveToolChanges,
            ),
            if (server.status case final status?)
              _row(l10n.mcpFieldStatus, mcpStatusLabel(l10n, status)),
            _row(
              l10n.mcpFieldLastRefresh,
              server.lastRefreshedAt == null
                  ? ''
                  : grantRelativeTime(l10n, server.lastRefreshedAt!),
            ),
            if (server.autoRefresh == false)
              _row(l10n.mcpFieldRefresh, l10n.mcpRefreshManual),
            _row(
              l10n.mcpTabTools,
              tools == null ? '' : l10n.mcpToolCount(tools.length),
            ),
          ],
        ),
        if (onDelete case final delete?) ...[
          const SizedBox(height: AppSpacing.section),
          CompactDangerZone(
            title: l10n.entryDangerZone,
            heading: l10n.entryDeleteAction,
            onPressed: delete.onPressed,
          ),
        ],
      ],
    );
  }

  Widget _row(
    String label,
    String value, {
    bool wrap = false,
    VoidCallback? onCopy,
    Widget? trailing,
  }) => EntryFieldRow(
    icon: Icons.info_outline,
    value: value,
    wrap: wrap,
    isMasked: false,
    revealed: true,
    onToggleReveal: null,
    onCopy: onCopy,
    extraTrailing: trailing,
  ).labeled(label);

  Widget _linkedRow(BuildContext context, String label, McpLinkedEntry linked) {
    final entry = linked.entry;
    final id = linked.entryId;
    return _row(
      label,
      entry?.label ?? '${id.substring(0, 8)}…${id.substring(id.length - 6)}',
      trailing: entry == null
          ? null
          : EntrySmallIconButton(
              icon: Icons.chevron_right,
              size: 18,
              tooltip: AppLocalizations.of(context)!.inboxViewEntry,
              onPressed: () => EntryDetailPage.push(context, entry: entry),
            ),
    );
  }

  Widget _settingRow(
    BuildContext context,
    McpSetting setting,
    String label,
    String value,
  ) => _row(
    label,
    value,
    wrap: true,
    trailing: Semantics(
      label: value,
      child: AppToggle(
        value: state.isOn(setting),
        onChanged: state.busy || !canChangeSettings
            ? null
            : (enabled) => context.read<McpServerCubit>().changeSetting(
                setting,
                enabled: enabled,
              ),
      ),
    ),
  );
}
