import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../grants/domain/entities/grant.dart';
import '../../../grants/domain/repositories/grants_repository.dart';
import '../../domain/entities/mcp_server.dart';
import '../../domain/exceptions/mcp_exceptions.dart';
import '../../domain/repositories/mcp_repository.dart';

enum McpSetting { agentsCanReconnect, autoApproveToolChanges }

sealed class McpServerState {
  const McpServerState();
}

final class McpServerLoading extends McpServerState {
  const McpServerLoading();
}

final class McpServerFailed extends McpServerState {
  const McpServerFailed(this.kind);

  final McpErrorKind kind;
}

/// The Vault was locked; nothing decrypted is kept.
final class McpServerLocked extends McpServerState {
  const McpServerLocked();
}

final class McpServerLoaded extends McpServerState {
  const McpServerLoaded(
    this.server, {
    this.busy = false,
    this.pendingSetting,
    this.error,
    this.errorTick = 0,
    this.accessTick = 0,
    this.keyChangedGrantIds = const {},
    this.accessNotEnded = false,
  });

  final McpServer server;

  /// A write is on its way; the next one needs its revision.
  final bool busy;

  /// The value a member just chose, shown until it is saved or fails.
  final (McpSetting, bool)? pendingSetting;

  /// A failed write; [errorTick] changes with each one.
  final McpErrorKind? error;
  final int errorTick;

  /// Changes when access was renewed and its cards must be read again.
  final int accessTick;

  /// Grants whose Agent key no member approved; they need a revoke.
  final Set<String> keyChangedGrantIds;

  /// A revoke is not complete until the state key rotation is committed.
  final bool accessNotEnded;

  bool isOn(McpSetting setting) => switch (pendingSetting) {
    (final pending, final value) when pending == setting => value,
    _ => switch (setting) {
      McpSetting.agentsCanReconnect => server.agentsCanReconnect,
      McpSetting.autoApproveToolChanges => server.autoApproveToolChanges,
    },
  };
}

/// One MCP server Entry. It follows the local index and forgets everything on
/// lock.
class McpServerCubit extends Cubit<McpServerState> {
  McpServerCubit({
    required this.repository,
    required this.vaultId,
    required this.entryId,
    required Stream<String> indexUpdates,
    this.grants,
  }) : super(const McpServerLoading()) {
    _updates = indexUpdates
        .where((updated) => updated == vaultId)
        .listen((_) => _refresh());
    unawaited(load());
  }

  final McpRepository repository;

  /// For the Agents a changed tool affects.
  final GrantsRepository? grants;
  final String vaultId;
  final String entryId;
  late final StreamSubscription<String> _updates;

  /// The Entry revision whose access was checked.
  String? _checkedRevision;
  int _accessTick = 0;
  Set<String> _keyChanged = const {};
  bool _accessNotEnded = false;

  /// Replaced by every load, write and lock, so a late answer is dropped.
  Object _turn = Object();

  Future<void> load() {
    if (state is! McpServerLoaded) emit(const McpServerLoading());
    return _read();
  }

  void lock() {
    _turn = Object();
    _checkedRevision = null;
    emit(const McpServerLocked());
  }

  Future<void> _refresh() async {
    final current = state;
    // A write reads the server again when it ends, and a locked page waits for
    // the unlock.
    if (current is McpServerLocked ||
        (current is McpServerLoaded && current.busy)) {
      return;
    }
    await _read();
  }

  Future<void> _read({McpErrorKind? error}) async {
    final turn = _turn = Object();
    final previous = state;
    McpServerState next;
    try {
      final server = await repository.server(vaultId, entryId);
      final tick = previous is McpServerLoaded ? previous.errorTick : 0;
      next = McpServerLoaded(
        server,
        error: error,
        errorTick: error == null ? tick : tick + 1,
        accessTick: _accessTick,
        keyChangedGrantIds: _keyChanged,
        accessNotEnded: _accessNotEnded,
      );
    } on McpException catch (failure) {
      next = McpServerFailed(failure.kind);
    } catch (_) {
      next = const McpServerFailed(McpErrorKind.unknown);
    }
    if (isClosed || !identical(turn, _turn)) return;
    emit(next);
    if (next is McpServerLoaded) unawaited(_renewAccess(next.server));
  }

  /// Agents whose package stopped working, e.g. after a restore, get a new one
  /// when a member who may do it opens the server. Checked once per revision.
  Future<void> _renewAccess(McpServer server) async {
    if (_checkedRevision == server.entry.currentRevision) return;
    _checkedRevision = server.entry.currentRevision;
    // The rotation commits a new revision, which loads and repairs again.
    if (server.stateKeyRotationRequired) {
      await _rotate();
      return;
    }
    final McpRepair result;
    try {
      result = await repository.repairGrants(server);
    } catch (_) {
      // The next opening tries again; nothing on this page depends on it.
      return;
    }
    if (isClosed || (result.repaired.isEmpty && result.keyChanged.isEmpty)) {
      return;
    }
    if (result.repaired.isNotEmpty) _accessTick++;
    _keyChanged = result.keyChanged;
    final current = state;
    if (current is! McpServerLoaded) return;
    emit(
      McpServerLoaded(
        current.server,
        busy: current.busy,
        pendingSetting: current.pendingSetting,
        errorTick: current.errorTick,
        accessTick: _accessTick,
        keyChangedGrantIds: _keyChanged,
        accessNotEnded: _accessNotEnded,
      ),
    );
  }

  /// Agents whose active access covers the approved version of a changed or
  /// removed tool, including whole-Vault access with Call.
  Future<List<String>> agentsUsing(McpToolChange change) async {
    final grants = this.grants;
    final approved =
        change.before ??
        (change.kind == McpCatalogChangeKind.removed ? change.tool : null);
    if (grants == null || approved == null) return const [];
    final names = <String>{};
    String? cursor;
    do {
      final page = await grants.listOrgGrants(
        vaultId: vaultId,
        status: GrantStatus.active.name,
        cursor: cursor,
        pageSize: 100,
      );
      for (final grant in page.grants) {
        final covers = switch (grant.scope) {
          GrantScope.mcpAccess =>
            grant.entryId == entryId &&
                (grant.mcpScope?.includes(approved) ?? false),
          GrantScope.full => grant.allowsMcpCalls,
          _ => false,
        };
        if (covers) names.add(grant.agentName ?? grant.agentId ?? '');
      }
      cursor = page.nextCursor;
    } while (cursor != null);
    return names.toList()..sort();
  }

  /// Tries the state key rotation again after it did not commit.
  Future<void> retryRotation() async {
    await _rotate();
    if (!isClosed) await _read();
  }

  Future<void> _rotate() async {
    try {
      await repository.rotateStateKey(vaultId, entryId);
      _accessNotEnded = false;
    } on McpException catch (error) {
      if (error.kind == McpErrorKind.locked) return;
      _accessNotEnded = true;
    }
    if (isClosed) return;
    final current = state;
    if (current is! McpServerLoaded) return;
    emit(
      McpServerLoaded(
        current.server,
        busy: current.busy,
        pendingSetting: current.pendingSetting,
        errorTick: current.errorTick,
        accessTick: _accessTick,
        keyChangedGrantIds: _keyChanged,
        accessNotEnded: _accessNotEnded,
      ),
    );
  }

  Future<void> changeSetting(McpSetting setting, {required bool enabled}) {
    return _write(
      (server) => switch (setting) {
        McpSetting.agentsCanReconnect => repository.setAgentsCanReconnect(
          server,
          enabled: enabled,
        ),
        McpSetting.autoApproveToolChanges =>
          repository.setAutoApproveToolChanges(server, enabled: enabled),
      },
      pendingSetting: (setting, enabled),
    );
  }

  /// [shown] is the server the member chose from; a newer one refuses the
  /// write. A null [value] restores the server's own label.
  Future<void> classifyTool(
    McpServer shown,
    McpTool tool,
    McpToolClassification? value,
  ) => _write((_) => repository.classifyTool(shown, tool, value));

  /// Decides the change on [shown]; a newer one shows instead when it moved.
  Future<void> decideCatalogChange(McpServer shown, {required bool approve}) =>
      _write((_) => repository.decideCatalogChange(shown, approve: approve));

  Future<void> _write(
    Future<void> Function(McpServer server) action, {
    (McpSetting, bool)? pendingSetting,
  }) async {
    final current = state;
    if (current is! McpServerLoaded || current.busy) return;
    final turn = _turn = Object();
    emit(
      McpServerLoaded(
        current.server,
        busy: true,
        pendingSetting: pendingSetting,
        errorTick: current.errorTick,
        accessTick: _accessTick,
        keyChangedGrantIds: _keyChanged,
        accessNotEnded: _accessNotEnded,
      ),
    );
    McpErrorKind? error;
    try {
      await action(current.server);
    } on McpException catch (failure) {
      error = failure.kind;
    } catch (_) {
      error = McpErrorKind.unknown;
    }
    if (isClosed || !identical(turn, _turn)) return;
    if (error == McpErrorKind.networkError) {
      // Nothing can be read either; keep what the member sees.
      emit(
        McpServerLoaded(
          current.server,
          error: error,
          errorTick: current.errorTick + 1,
          accessTick: _accessTick,
          keyChangedGrantIds: _keyChanged,
          accessNotEnded: _accessNotEnded,
        ),
      );
      return;
    }
    await _read(error: error);
  }

  @override
  Future<void> close() async {
    await _updates.cancel();
    return super.close();
  }
}
