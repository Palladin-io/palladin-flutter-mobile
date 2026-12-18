import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/utils/app_logger.dart';
import '../../../mcp/domain/entities/mcp_server.dart';
import '../../../mcp/domain/exceptions/mcp_exceptions.dart';
import '../../../mcp/domain/repositories/mcp_repository.dart';
import '../../domain/entities/grant.dart';
import '../../domain/exceptions/grants_exceptions.dart';
import '../../domain/repositories/grants_repository.dart';
import 'org_grants_state.dart';

export 'org_grants_state.dart';

/// Drives the Approvals "history" feed — every org-wide grant except pending
/// (those are handled by the Pending segment). Loads once, then filters
/// (status multi-select + search) client-side. Supports inline revoke.
class OrgGrantsCubit extends Cubit<OrgGrantsState> {
  OrgGrantsCubit({required this.repository, this.mcp})
    : super(const OrgGrantsState());

  final GrantsRepository repository;
  final McpRepository? mcp;

  static const _pageSize = 100;

  // Context filter: when set, the feed is scoped server-side to a single
  // agent / vault / entry (the detail-screen Agents/Grants tabs). Stored so revoke→reload keeps the
  // same scope. All null = the Approvals org-wide history feed.
  String? _agentId;
  String? _vaultId;
  String? _entryId;
  String? _mcpVaultId;

  /// Loads the grants feed (newest-first). With no context filter this is the Approvals history
  /// feed and pending grants are dropped (they live in the Pending segment). With a context filter
  /// (agent/vault/entry detail tab) ALL statuses are kept — mirrors the web OrgGrantsPanel.
  ///
  /// [mcpVaultId] is the Vault of an MCP server [entryId]: whole-Vault access that covers its
  /// servers is added, because the Entry filter leaves FULL grants out.
  Future<void> load({
    String? agentId,
    String? vaultId,
    String? entryId,
    String? mcpVaultId,
  }) async {
    _agentId = agentId;
    _vaultId = vaultId;
    _entryId = entryId;
    _mcpVaultId = mcpVaultId;
    final scoped = agentId != null || vaultId != null || entryId != null;
    emit(state.copyWith(status: OrgGrantsStatus.loading, clearError: true));
    try {
      final page = await repository.listOrgGrants(
        agentId: agentId,
        vaultId: vaultId,
        entryId: entryId,
        pageSize: _pageSize,
      );
      final grants = scoped
          ? [
              if (mcpVaultId != null) ...await _vaultWideMcpAccess(mcpVaultId),
              ...page.grants,
            ]
          : page.grants
                .where((g) => g.status != GrantStatus.pending)
                .toList(growable: false);
      AppLogger.i('Grants', 'Loaded ${grants.length} org grants');
      emit(state.copyWith(status: OrgGrantsStatus.loaded, grants: grants));
    } on GrantsException catch (e) {
      AppLogger.w('Grants', 'Org grant load failed: ${e.kind.name}');
      emit(state.copyWith(status: OrgGrantsStatus.error, error: e.kind));
    } catch (e, s) {
      AppLogger.e(
        'Grants',
        'Org grant load failed unexpectedly',
        error: e,
        stackTrace: s,
      );
      emit(
        state.copyWith(
          status: OrgGrantsStatus.error,
          error: GrantsErrorKind.unknown,
        ),
      );
    }
  }

  /// Reloads keeping the current context scope (agent/vault/entry). Use after a mutation that
  /// changes the feed (revoke, re-grant) so a scoped tab stays scoped.
  Future<void> reload() => load(
    agentId: _agentId,
    vaultId: _vaultId,
    entryId: _entryId,
    mcpVaultId: _mcpVaultId,
  );

  Future<List<Grant>> _vaultWideMcpAccess(String vaultId) async {
    final grants = <Grant>[];
    String? cursor;
    do {
      final page = await repository.listOrgGrants(
        vaultId: vaultId,
        status: GrantStatus.active.name,
        cursor: cursor,
        pageSize: _pageSize,
      );
      grants.addAll(
        page.grants.where(
          (grant) => grant.scope == GrantScope.full && grant.allowsMcpCalls,
        ),
      );
      cursor = page.nextCursor;
    } while (cursor != null);
    return grants;
  }

  /// Opens the server of an `mcpAccess` [grant], whose tools the scope sheet
  /// shows. Null after an error, which the state carries.
  Future<McpServer?> openMcpServer(Grant grant) async {
    McpServer? server;
    await _mutateMcp(grant, (mcp) async {
      final opened = await mcp.server(grant.vaultId, grant.entryId!);
      // Without verified tools the member cannot see what a scope covers.
      if (opened.tools == null) {
        throw const McpException(McpErrorKind.unverified);
      }
      if (opened.behind) throw const McpException(McpErrorKind.behind);
      server = opened;
    });
    return server;
  }

  /// Replaces the scope shown on [grant] for exactly the [server] shown.
  Future<void> changeMcpScope(
    McpServer server,
    Grant grant,
    McpGrantScope scope,
  ) => _mutateMcp(grant, (mcp) async {
    await mcp.changeGrantScope(server, grant, scope);
    await reload();
  });

  Future<void> _mutateMcp(
    Grant grant,
    Future<void> Function(McpRepository mcp) action,
  ) async {
    emit(state.copyWith(changingGrantId: grant.id, clearMutationError: true));
    GrantsErrorKind? error;
    try {
      await action(mcp!);
    } on McpException catch (failure) {
      AppLogger.w('Grants', 'MCP access failed: ${failure.kind.name}');
      error = switch (failure.kind) {
        McpErrorKind.changed => GrantsErrorKind.changed,
        McpErrorKind.notFound => GrantsErrorKind.notFound,
        McpErrorKind.forbidden => GrantsErrorKind.forbidden,
        McpErrorKind.unverified => GrantsErrorKind.cryptoFailure,
        McpErrorKind.behind => GrantsErrorKind.olderData,
        McpErrorKind.recipientChanged => GrantsErrorKind.agentKeyChanged,
        McpErrorKind.expired => GrantsErrorKind.expired,
        McpErrorKind.rotationPending => GrantsErrorKind.unknown,
        McpErrorKind.accessNotEnded => GrantsErrorKind.accessNotEnded,
        McpErrorKind.networkError => GrantsErrorKind.networkError,
        McpErrorKind.locked ||
        McpErrorKind.extraHeadersUndecided ||
        McpErrorKind.signInNotCompleted ||
        McpErrorKind.signInUnavailable ||
        McpErrorKind.unknown => GrantsErrorKind.unknown,
      };
    } catch (_) {
      error = GrantsErrorKind.unknown;
    }
    if (isClosed) return;
    // The card must show the scope that is in force now.
    if (error == GrantsErrorKind.changed) await reload();
    if (isClosed) return;
    emit(
      state.copyWith(
        clearChangingGrantId: true,
        mutationError: error,
        mutationAgentName: grant.agentName,
      ),
    );
  }

  /// Resolves a newer covering grant for the history-card detail sheet. It may
  /// be outside the current Entry-scoped list when a FULL grant provides the
  /// active coverage.
  Future<Grant?> getGrant(String vaultId, String grantId) async {
    try {
      return await repository.getGrant(vaultId, grantId);
    } on GrantsException catch (e) {
      if (isClosed) return null;
      emit(state.copyWith(mutationError: e.kind));
    } catch (e, s) {
      if (isClosed) return null;
      AppLogger.e(
        'Grants',
        'getGrant failed unexpectedly',
        error: e,
        stackTrace: s,
      );
      emit(state.copyWith(mutationError: GrantsErrorKind.unknown));
    }
    return null;
  }

  /// Toggles a status in the client-side filter (no refetch).
  void toggleStatus(GrantStatus status) {
    final next = Set<GrantStatus>.from(state.statusFilter);
    if (!next.remove(status)) next.add(status);
    emit(state.copyWith(statusFilter: next));
  }

  /// Clears the status filter.
  void clearStatusFilter() => emit(state.copyWith(statusFilter: const {}));

  /// Updates the search query (no refetch).
  void search(String query) => emit(state.copyWith(query: query));

  /// Revokes a grant then reloads so its status reflects the change.
  Future<void> revokeGrant(String vaultId, String grantId) async {
    emit(state.copyWith(revokingGrantId: grantId, clearMutationError: true));
    final mcpEntry = _mcpEntryOf(grantId);
    try {
      if (mcpEntry != null) await mcp!.noteRevoked(vaultId, mcpEntry, grantId);
      await repository.revokeGrant(vaultId, grantId);
      // A revoked Agent may still read the stored state until the state key
      // changes; a member without both permissions leaves it to the next one.
      if (mcpEntry != null) await mcp!.rotateStateKey(vaultId, mcpEntry);
      // Reload within the same scope so a context-filtered tab stays filtered.
      await reload();
      emit(state.copyWith(clearRevokingGrantId: true));
    } on McpException catch (e) {
      AppLogger.w('Grants', 'MCP access not fully ended: ${e.kind.name}');
      await reload();
      emit(
        state.copyWith(
          mutationError: GrantsErrorKind.accessNotEnded,
          clearRevokingGrantId: true,
        ),
      );
    } on GrantsException catch (e) {
      AppLogger.w('Grants', 'revokeGrant failed: ${e.kind.name}');
      // Only a refusal proves the grant still stands; a lost answer may not.
      if (mcpEntry != null && e.kind != GrantsErrorKind.networkError) {
        await mcp!.forgetRevoked(vaultId, mcpEntry, grantId);
      }
      emit(state.copyWith(mutationError: e.kind, clearRevokingGrantId: true));
    } catch (e, s) {
      AppLogger.e(
        'Grants',
        'revokeGrant failed unexpectedly',
        error: e,
        stackTrace: s,
      );
      emit(
        state.copyWith(
          mutationError: GrantsErrorKind.unknown,
          clearRevokingGrantId: true,
        ),
      );
    }
  }

  /// The server of an `McpAccess` grant shown in this list.
  String? _mcpEntryOf(String grantId) {
    if (mcp == null) return null;
    for (final grant in state.grants) {
      if (grant.id == grantId && grant.scope == GrantScope.mcpAccess) {
        return grant.entryId;
      }
    }
    return null;
  }

  /// Clears the transient mutation error after the UI shows its snackbar.
  void acknowledgeMutationError() {
    if (state.mutationError == null) return;
    emit(state.copyWith(clearMutationError: true));
  }
}
