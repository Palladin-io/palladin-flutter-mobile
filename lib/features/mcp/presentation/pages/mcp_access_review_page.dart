import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/utils/supplied_text.dart';
import '../../../../core/widgets/app_bar_title.dart';
import '../../../../core/widgets/app_screen.dart';
import '../../../../core/widgets/sheet_action_buttons.dart';
import '../../../../core/widgets/skeleton_box.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../agents/presentation/widgets/agent_metadata_card.dart';
import '../../../approval/domain/repositories/approval_repository.dart';
import '../../../approval/presentation/widgets/grant_limit_selector.dart';
import '../../../vault/presentation/widgets/entry_field_row.dart';
import '../../../vault/presentation/widgets/entry_list_icon.dart';
import '../../domain/entities/mcp_server.dart';
import '../../domain/repositories/mcp_repository.dart';
import '../cubit/mcp_access_review_cubit.dart';
import '../mcp_format.dart';
import '../widgets/mcp_scope_fields.dart';

/// How a review ended; a denial runs the Inbox's existing deny flow.
enum McpAccessReviewResult { approved, deny }

/// Reviews a pending MCP access request: who asks, for which server and
/// tools, and why. Approval may only narrow the requested scope.
class McpAccessReviewPage extends StatelessWidget {
  const McpAccessReviewPage({
    super.key,
    required this.vaultId,
    required this.entryId,
    required this.grantId,
  });

  final String vaultId;
  final String entryId;
  final String grantId;

  static Future<McpAccessReviewResult?> push(
    BuildContext context, {
    required String vaultId,
    required String entryId,
    required String grantId,
  }) => Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute(
      builder: (_) => McpAccessReviewPage(
        vaultId: vaultId,
        entryId: entryId,
        grantId: grantId,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => BlocProvider(
    create: (_) => McpAccessReviewCubit(
      repository: getIt<McpRepository>(),
      vaultId: vaultId,
      entryId: entryId,
      grantId: grantId,
    )..load(),
    child: const _McpAccessReviewView(),
  );
}

/// What an approval may grant instead of the requested [kind].
List<McpScopeKind> mcpNarrowerScopes(McpScopeKind kind) => switch (kind) {
  McpScopeKind.all => McpScopeKind.values,
  McpScopeKind.readWrite => const [
    McpScopeKind.readWrite,
    McpScopeKind.readOnly,
    McpScopeKind.selected,
  ],
  McpScopeKind.readOnly => const [McpScopeKind.readOnly, McpScopeKind.selected],
  McpScopeKind.selected => const [McpScopeKind.selected],
};

class _McpAccessReviewView extends StatefulWidget {
  const _McpAccessReviewView();

  @override
  State<_McpAccessReviewView> createState() => _McpAccessReviewViewState();
}

class _McpAccessReviewViewState extends State<_McpAccessReviewView> {
  McpGrantScope? _scope;
  GrantLimit _limit = const GrantLifetime();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    return BlocConsumer<McpAccessReviewCubit, McpAccessReviewState>(
      listener: (context, state) {
        final messenger = ScaffoldMessenger.of(context);
        if (state is McpAccessReviewApproved) {
          messenger.showSnackBar(
            SnackBar(content: Text(l10n.mcpReviewAccessApproved)),
          );
          Navigator.of(context).pop(McpAccessReviewResult.approved);
        } else if (state case McpAccessReviewLoaded(:final error?)) {
          messenger.showSnackBar(
            SnackBar(content: Text(mcpErrorMessage(l10n, error))),
          );
        }
      },
      builder: (context, state) => AppScreen.appBar(
        safeAreaBottom: false,
        gapAfterHeader: false,
        appBar: AppBar(
          backgroundColor: AppColors.transparent,
          surfaceTintColor: AppColors.transparent,
          scrolledUnderElevation: 0,
          elevation: 0,
          titleSpacing: 0,
          centerTitle: false,
          iconTheme: IconThemeData(color: AppColors.onSurface(brightness)),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_ios_new, size: 18),
            onPressed: () => Navigator.of(context).pop(),
          ),
          title: AppBarTitle(title: l10n.mcpReviewAccessTitle),
        ),
        body: switch (state) {
          McpAccessReviewLoaded(:final request, :final busy) => _loaded(
            l10n,
            request,
            busy,
          ),
          McpAccessReviewFailed(:final kind) => Padding(
            padding: AppScreen.screenPadding,
            child: Text(mcpErrorMessage(l10n, kind)),
          ),
          _ => const Padding(
            padding: AppScreen.screenPadding,
            child: SkeletonBox(height: 240),
          ),
        },
      ),
    );
  }

  Widget _loaded(AppLocalizations l10n, McpAccessRequest request, bool busy) {
    final requested = request.requestedScope;
    final scope = _scope ?? requested;
    final tools = [
      for (final tool in request.server.tools ?? const <McpTool>[])
        if (requested.includes(tool)) tool,
    ];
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
                    SliverToBoxAdapter(child: _SummaryCard(request: request)),
                    const SliverToBoxAdapter(
                      child: SizedBox(height: AppSpacing.section),
                    ),
                    McpScopeFields(
                      tools: tools,
                      value: scope,
                      allowedKinds: mcpNarrowerScopes(requested.kind),
                      onChanged: (next) => setState(() => _scope = next),
                    ),
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.only(top: AppSpacing.section),
                        child: GrantLimitSelector(
                          value: _limit,
                          enabled: !busy,
                          onChanged: (limit) => setState(() => _limit = limit),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        SheetActionButtons(
          cancelLabel: l10n.approvalDeny,
          onCancel: busy
              ? null
              : () => Navigator.of(context).pop(McpAccessReviewResult.deny),
          confirmLabel: l10n.approvalApprove,
          confirmColor: AppColors.positiveAccent,
          busy: busy,
          onConfirm: scope.isComplete && request.server.tools != null
              ? () => context.read<McpAccessReviewCubit>().approve(
                  scope,
                  expiresAt: switch (_limit) {
                    GrantExpiry(:final expiresAt) => expiresAt,
                    _ => null,
                  },
                  queryLimit: switch (_limit) {
                    GrantUseLimit(:final maxUses) => maxUses,
                    _ => null,
                  },
                )
              : null,
        ),
      ],
    );
  }
}

/// Who asks for which server and why; every name the Agent supplied is
/// isolated, and the host is never cut.
class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.request});

  final McpAccessRequest request;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final server = request.server.entry;
    final unknown = request.unknownTools;
    return AgentMetadataCard(
      rows: [
        _row(
          l10n.mcpReviewAgent,
          isolatedSuppliedText(request.agentName ?? request.agentId),
        ),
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
        _row(
          l10n.mcpReviewRequested,
          mcpScopeSummary(l10n, request.requestedScope),
          wrap: true,
        ),
        if (unknown.isNotEmpty)
          _row(
            l10n.mcpReviewRequested,
            l10n.mcpToolsNotInCatalog(
              unknown.map(isolatedSuppliedText).join(', '),
            ),
            wrap: true,
          ),
        _row(
          l10n.orgGrantRowReason,
          isolatedSuppliedText(request.reason),
          wrap: true,
        ),
      ],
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
