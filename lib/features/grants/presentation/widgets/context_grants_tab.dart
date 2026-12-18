import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/permissions.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_sheet_frame.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../approval/presentation/widgets/regrant_sheet.dart';
import '../../../auth/presentation/bloc/auth_bloc.dart';
import '../../../mcp/presentation/widgets/mcp_grant_scope_sheet.dart';
import '../../../grants/presentation/widgets/revoke_grant_sheet.dart';
import '../../domain/entities/grant.dart';
import '../../domain/exceptions/grants_exceptions.dart';
import '../cubit/org_grants_cubit.dart';
import 'grant_format.dart';
import 'org_grant_card.dart';

/// Reusable grants list scoped to a single agent / vault / entry — the body of the
/// Agent→Grants, Vault→Agents and Entry→Agents detail tabs. Mirrors the web
/// `OrgGrantsPanel` filtered by `agentId` / `vaultId` / `entryId`: same `OrgGrantCard`, same
/// revoke / re-grant flow. Provides its own [OrgGrantsCubit] scoped to the given filter. The "add"
/// affordance is a FAB owned by the host screen (consistent with the rest of the app), which
/// remounts this widget (via key) to refresh after a grant is created.
///
/// Exactly one of [agentId] / [vaultId] / [entryId] is expected.
class ContextGrantsTab extends StatelessWidget {
  const ContextGrantsTab({
    super.key,
    this.agentId,
    this.vaultId,
    this.entryId,
    this.mcpVaultId,
    this.keyChangedGrantIds = const {},
    required this.emptyTitle,
    required this.emptyHint,
    // Leading gap is owned by the host (AppScreen.appBar, a tab bar, or a
    // TabBarView wrapper) — the tab itself starts flush at the top.
    this.contentPadding = const EdgeInsets.fromLTRB(
      AppSpacing.screenH,
      0,
      AppSpacing.screenH,
      AppSpacing.listBottom,
    ),
  });

  final String? agentId;
  final String? vaultId;
  final String? entryId;

  /// Set for an MCP server [entryId]: its Vault, whose whole-Vault access also
  /// covers the server.
  final String? mcpVaultId;

  /// MCP grants whose Agent key no member approved.
  final Set<String> keyChangedGrantIds;
  final String emptyTitle;
  final String emptyHint;

  /// List/empty padding. Defaults to the standard screen padding; pass zero
  /// horizontal when the host already provides it (e.g. the vault TabBarView).
  final EdgeInsets contentPadding;

  @override
  Widget build(BuildContext context) {
    return BlocProvider<OrgGrantsCubit>(
      create: (_) => getIt<OrgGrantsCubit>()
        ..load(
          agentId: agentId,
          vaultId: vaultId,
          entryId: entryId,
          mcpVaultId: mcpVaultId,
        ),
      child: _ContextGrantsView(
        forMcpServer: mcpVaultId != null,
        keyChangedGrantIds: keyChangedGrantIds,
        emptyTitle: emptyTitle,
        emptyHint: emptyHint,
        contentPadding: contentPadding,
      ),
    );
  }
}

class _ContextGrantsView extends StatelessWidget {
  const _ContextGrantsView({
    required this.forMcpServer,
    required this.keyChangedGrantIds,
    required this.emptyTitle,
    required this.emptyHint,
    required this.contentPadding,
  });

  final bool forMcpServer;
  final Set<String> keyChangedGrantIds;
  final String emptyTitle;
  final String emptyHint;
  final EdgeInsets contentPadding;

  /// The server is opened first: the member chooses from its current tools,
  /// and only that revision of it is sealed.
  Future<void> _changeScope(BuildContext context, Grant grant) async {
    final cubit = context.read<OrgGrantsCubit>();
    final server = await cubit.openMcpServer(grant);
    if (server == null || !context.mounted) return;
    final scope = await McpGrantScopeSheet.show(
      context,
      agentName: grantAgentDisplayName(AppLocalizations.of(context)!, grant),
      server: server,
      initial: grant.mcpScope!,
    );
    if (scope == null || cubit.isClosed) return;
    await cubit.changeMcpScope(server, grant, scope);
  }

  Future<void> _revoke(BuildContext context, Grant grant) async {
    final l10n = AppLocalizations.of(context)!;
    final cubit = context.read<OrgGrantsCubit>();
    final result = await RevokeGrantSheet.show(
      context,
      grant.agentName?.trim().isNotEmpty == true
          ? grant.agentName!.trim()
          : l10n.grantUnnamedAgent,
    );
    if (result == null) return;
    await cubit.revokeGrant(grant.vaultId, grant.id);
  }

  Future<void> _regrant(BuildContext context, Grant grant) async {
    final cubit = context.read<OrgGrantsCubit>();
    final done = await RegrantSheet.show(context, grant);
    if (done == true) await cubit.reload();
  }

  Future<void> _reviewPending(BuildContext context) async {
    final cubit = context.read<OrgGrantsCubit>();
    await context.push<void>('/inbox');
    if (!context.mounted || cubit.isClosed) return;
    await cubit.reload();
  }

  Future<void> _showActiveGrant(BuildContext context, Grant source) async {
    final coveringId = source.activeCoveringGrantIds.firstOrNull;
    if (coveringId == null) return;
    final cubit = context.read<OrgGrantsCubit>();
    Grant? active;
    for (final candidate in cubit.state.grants) {
      if (candidate.id == coveringId) {
        active = candidate;
        break;
      }
    }
    active ??= await cubit.getGrant(source.vaultId, coveringId);
    if (active == null || !context.mounted) return;
    final activeGrant = active;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: AppColors.transparent,
      builder: (sheetContext) => AppSheetFrame(
        title: AppLocalizations.of(sheetContext)!.grantDetailTitle,
        body: OrgGrantCard(
          grant: activeGrant,
          onRevoke: () {
            Navigator.of(sheetContext).pop();
            _revoke(context, activeGrant);
          },
          onRegrant: () {},
          onReviewPending: () {},
          onShowActiveGrant: () {},
          onViewContext: () => _viewContext(context, activeGrant),
        ),
      ),
    );
  }

  void _viewContext(BuildContext context, Grant grant) {
    final agentId = grant.agentId;
    context.push(
      agentId != null
          ? AppRoutes.agentDetail(agentId)
          : AppRoutes.vaultDetail(grant.vaultId),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final auth = context.watch<AuthBloc?>()?.state;
    final canManage =
        auth is! AuthAuthenticated ||
        (auth.permissions & Permissions.grantManage) != 0;
    // MCP grant work opens the server's MemberSecret, so it also needs
    // VaultManage; revoking does not.
    const mcpWork = Permissions.grantManage | Permissions.vaultManage;
    final canChangeMcpScope =
        auth is! AuthAuthenticated || (auth.permissions & mcpWork) == mcpWork;

    return BlocConsumer<OrgGrantsCubit, OrgGrantsState>(
      listenWhen: (p, c) =>
          p.mutationError != c.mutationError && c.mutationError != null,
      listener: (context, state) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                grantsErrorMessage(
                  l10n,
                  state.mutationError!,
                  agentName: state.mutationAgentName,
                ),
              ),
            ),
          );
        context.read<OrgGrantsCubit>().acknowledgeMutationError();
      },
      builder: (context, state) {
        return switch (state.status) {
          OrgGrantsStatus.initial || OrgGrantsStatus.loading => const Center(
            child: Padding(
              padding: EdgeInsets.all(AppSpacing.xxxl),
              child: CircularProgressIndicator(color: AppColors.brandRed),
            ),
          ),
          OrgGrantsStatus.error => _ErrorState(
            message: grantsErrorMessage(
              l10n,
              state.error ?? GrantsErrorKind.unknown,
            ),
            brightness: brightness,
            onRetry: () => context.read<OrgGrantsCubit>().reload(),
          ),
          OrgGrantsStatus.loaded =>
            state.grants.isEmpty
                ? _EmptyState(
                    title: emptyTitle,
                    hint: emptyHint,
                    brightness: brightness,
                    padding: contentPadding,
                  )
                : RefreshIndicator(
                    color: AppColors.brandRed,
                    onRefresh: () => context.read<OrgGrantsCubit>().reload(),
                    child: ListView.separated(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: contentPadding,
                      itemCount: state.grants.length,
                      separatorBuilder: (_, _) =>
                          const SizedBox(height: AppSpacing.cardGap),
                      itemBuilder: (_, i) => OrgGrantCard(
                        grant: state.grants[i],
                        isRevoking: state.revokingGrantId == state.grants[i].id,
                        isChangingScope:
                            state.changingGrantId == state.grants[i].id,
                        coversMcpServer: forMcpServer,
                        agentKeyNotApproved: keyChangedGrantIds.contains(
                          state.grants[i].id,
                        ),
                        canManage: canManage,
                        onChangeScope:
                            state.grants[i].mcpScope == null ||
                                !canChangeMcpScope
                            ? null
                            : () => _changeScope(context, state.grants[i]),
                        onRevoke: () => _revoke(context, state.grants[i]),
                        onRegrant: () => _regrant(context, state.grants[i]),
                        onReviewPending: () => _reviewPending(context),
                        onShowActiveGrant: () =>
                            _showActiveGrant(context, state.grants[i]),
                        onViewContext: () =>
                            _viewContext(context, state.grants[i]),
                      ),
                    ),
                  ),
        };
      },
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.title,
    required this.hint,
    required this.brightness,
    required this.padding,
  });

  final String title;
  final String hint;
  final Brightness brightness;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: padding.copyWith(top: AppSpacing.xxxl),
      children: [
        Icon(
          Icons.key_off_outlined,
          size: 40,
          color: AppColors.onSurfaceSubtle(brightness),
        ),
        const SizedBox(height: AppSpacing.md),
        Text(
          title,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: AppColors.onSurface(brightness),
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: AppSpacing.xs),
        Text(
          hint,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: AppColors.onSurfaceMuted(brightness),
            fontSize: 12,
            height: 1.4,
          ),
        ),
      ],
    );
  }
}

class _ErrorState extends StatelessWidget {
  const _ErrorState({
    required this.message,
    required this.brightness,
    required this.onRetry,
  });

  final String message;
  final Brightness brightness;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            message,
            style: TextStyle(
              color: AppColors.onSurfaceMuted(brightness),
              fontSize: 12,
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          TextButton(onPressed: onRetry, child: Text(l10n.vaultRetry)),
        ],
      ),
    );
  }
}
