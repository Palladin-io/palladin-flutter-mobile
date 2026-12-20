import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/utils/supplied_text.dart';
import '../../../../core/widgets/app_dropdown_field.dart';
import '../../../../core/widgets/app_toggle.dart';
import '../../../../core/widgets/sheet_action_buttons.dart';
import '../../../../core/widgets/warning_zone.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../agents/presentation/widgets/agent_avatar.dart';
import '../../../agents/presentation/widgets/agent_metadata_card.dart';
import '../../../mcp/domain/entities/mcp_server.dart';
import '../../../mcp/presentation/mcp_format.dart';
import '../../../mcp/presentation/widgets/mcp_tool_browser.dart';
import '../../../vault/domain/entities/vault_entity.dart';
import '../../../vault/presentation/widgets/entry_field_row.dart';
import '../../../vault/presentation/widgets/vault_card.dart';
import '../../domain/entities/submission_review.dart';

/// Review of a proposed MCP server: where it is saved and whether the
/// submitting Agent may use it. Every value the Agent supplied is isolated,
/// and hosts are never cut.
class McpSubmissionReviewBody extends StatefulWidget {
  const McpSubmissionReviewBody({
    super.key,
    required this.review,
    required this.server,
    required this.vault,
    required this.onChooseVault,
    required this.busy,
    required this.canApprove,
    required this.canGrant,
    required this.onApprove,
    required this.onDeny,
  });

  final SubmissionReview review;
  final McpSubmission server;
  final VaultEntity? vault;
  final VoidCallback? onChooseVault;
  final bool busy;

  /// The member may create a server in the chosen Vault.
  final bool canApprove;

  /// The member may give access and the Agent can receive it.
  final bool canGrant;
  final ValueChanged<McpSubmissionGrant?> onApprove;
  final VoidCallback onDeny;

  @override
  State<McpSubmissionReviewBody> createState() =>
      _McpSubmissionReviewBodyState();
}

class _McpSubmissionReviewBodyState extends State<McpSubmissionReviewBody> {
  // A quick review offers only whole-catalog scopes; a tool selection belongs
  // in the full grant sheet.
  static const _scopes = [
    McpScopeKind.readOnly,
    McpScopeKind.readWrite,
    McpScopeKind.all,
  ];

  bool _grantChosen = true;
  McpScopeKind _scope = McpScopeKind.all;
  int? _hours;

  bool get _grant => _grantChosen && widget.canGrant;

  void _approve() => widget.onApprove(
    _grant
        ? McpSubmissionGrant(
            scope: McpGrantScope(_scope),
            expiresAt: _hours == null
                ? null
                : DateTime.now().toUtc().add(Duration(hours: _hours!)),
          )
        : null,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final server = widget.server;
    final agentName = isolatedSuppliedText(widget.review.agentName);
    return Column(
      children: [
        Expanded(
          child: CustomScrollView(
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.screenH,
                  AppSpacing.section,
                  AppSpacing.screenH,
                  AppSpacing.section,
                ),
                sliver: SliverMainAxisGroup(
                  slivers: [
                    SliverToBoxAdapter(
                      child: AgentMetadataCard(
                        rows: [
                          ..._serverRows(l10n, agentName),
                          _row(
                            l10n.mcpReviewAccess,
                            l10n.mcpReviewGrantToAgent(agentName),
                            trailing: AppToggle(
                              value: _grant,
                              onChanged: widget.busy || !widget.canGrant
                                  ? null
                                  : (value) =>
                                        setState(() => _grantChosen = value),
                            ),
                          ),
                          _grantFields(l10n, server.tools),
                        ],
                      ),
                    ),
                    const SliverToBoxAdapter(
                      child: SizedBox(height: AppSpacing.section),
                    ),
                    McpToolBrowser(
                      tools: server.tools,
                      skippedToolCount: server.skippedToolCount,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        // Pinned with the decision: below a long tool list the member could
        // approve without seeing it.
        if (server.keyHeader != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.screenH,
              AppSpacing.md,
              AppSpacing.screenH,
              AppSpacing.md,
            ),
            child: WarningZone(
              title: l10n.approvalMethodWarningZone,
              message: l10n.mcpReviewKeySeen(agentName),
            ),
          ),
        SheetActionButtons(
          cancelLabel: l10n.approvalDeny,
          onCancel: widget.busy ? null : widget.onDeny,
          confirmLabel: l10n.approvalApprove,
          confirmColor: AppColors.positiveAccent,
          busy: widget.busy,
          onConfirm: widget.canApprove && widget.vault != null
              ? _approve
              : null,
        ),
      ],
    );
  }

  List<Widget> _serverRows(AppLocalizations l10n, String agentName) {
    final review = widget.review;
    final server = widget.server;
    final vault = widget.vault;
    return [
      _row(
        l10n.mcpReviewAgent,
        agentName,
        trailing: AgentAvatar(
          agentId: review.agentId,
          name: review.agentName,
          iconKey: review.agentIconKey,
          iconColor: review.agentIconColor,
          size: 40,
        ),
      ),
      _row(l10n.mcpReviewServer, isolatedSuppliedText(review.label ?? '')),
      _row(l10n.mcpFieldHost, server.host, wrap: true),
      _row(l10n.mcpFieldAddress, server.address, wrap: true),
      if (server.signInHost case final host?)
        _row(l10n.mcpFieldSignInHost, host, wrap: true),
      InkWell(
        onTap: widget.busy ? null : widget.onChooseVault,
        child: _row(
          l10n.orgGrantRowVault,
          vault?.name ?? '—',
          trailing: vault == null
              ? null
              : VaultIcon(
                  icon: vault.icon,
                  color: vault.color,
                  vaultId: vault.id,
                  size: 36,
                ),
        ),
      ),
      _row(l10n.mcpFieldAuth, mcpAuthLabel(l10n, server.authKind)),
      if (server.authKind == McpAuthKind.oauth)
        _row(l10n.mcpAddAccount, switch (server.account) {
          // Nothing confirms the account the Agent names.
          final account? =>
            '${isolatedSuppliedText(account)}\n${l10n.mcpProvidedByAgent}',
          null => l10n.mcpAccountUnknown,
        }, wrap: true),
      if (server.keyHeader case final header?)
        _row(l10n.mcpAddKeyHeader, isolatedSuppliedText(header), wrap: true),
      if (server.extraHeaderNames.isNotEmpty)
        _row(
          l10n.mcpAddExtraHeaders,
          server.extraHeaderNames.map(isolatedSuppliedText).join(', '),
          wrap: true,
        ),
      _row(
        l10n.approvalPendingRowRequested,
        DateFormat.yMMMd(l10n.localeName).add_Hm().format(review.createdAt),
      ),
    ];
  }

  /// Scope and duration of the optional access; disabled, not hidden, while
  /// off so the layout stays put.
  Widget _grantFields(AppLocalizations l10n, List<McpTool> tools) {
    final enabled = _grant && !widget.busy;
    // Read & write also covers tools whose effect nobody stated.
    final unmarked = _scope == McpScopeKind.readWrite
        ? tools.where((tool) => tool.access == McpToolAccess.unknown).length
        : 0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.lg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: AppDropdownField<McpScopeKind>(
                  label: l10n.mcpGrantScopeLabel,
                  value: _scope,
                  enabled: enabled,
                  items: [
                    for (final kind in _scopes)
                      DropdownMenuItem(
                        value: kind,
                        child: Text(
                          mcpScopeKindLabel(l10n, kind),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (kind) {
                    if (kind != null) setState(() => _scope = kind);
                  },
                ),
              ),
              const SizedBox(width: AppSpacing.innerGap),
              Expanded(
                child: AppDropdownField<int?>(
                  label: l10n.mcpGrantDurationLabel,
                  value: _hours,
                  enabled: enabled,
                  items: [
                    DropdownMenuItem(child: Text(l10n.approvalPolicyLifetime)),
                    for (final hours in const [1, 6, 24])
                      DropdownMenuItem(
                        value: hours,
                        child: Text(l10n.approvalQuickHours(hours)),
                      ),
                  ],
                  onChanged: (hours) => setState(() => _hours = hours),
                ),
              ),
            ],
          ),
          if (_grant && unmarked > 0)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Text(
                l10n.mcpUnmarkedTools(unmarked),
                style: TextStyle(
                  color: AppColors.onSurfaceSubtle(
                    Theme.of(context).brightness,
                  ),
                  fontSize: 12,
                ),
              ),
            ),
        ],
      ),
    );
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
}
