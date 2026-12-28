import 'dart:async';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../core/permissions.dart';
import '../../../../core/utils/app_logger.dart';
import '../../../auth/presentation/bloc/auth_state.dart';
import '../../../vault/data/services/member_entry_list_service.dart';
import '../../../vault/domain/entities/vault_entity.dart';
import '../../domain/agent_guardians.dart';
import '../../domain/entities/agent.dart';
import '../../domain/entities/agent_guardianship.dart';
import '../../domain/repositories/agent_guardianship_repository.dart';
import '../bloc/agents_cubit.dart';

/// [AgentGuardians] backed by the backend.
///
/// Guardianship is cached per Agent and dropped whenever the Agents list
/// refreshes, so screens re-read it after pushes and changes. Vault names come
/// from the unlocked Vault list and Entry names from the local Member index;
/// person names come from the organization member directory.
class RemoteAgentGuardians extends AgentGuardians {
  RemoteAgentGuardians({
    required this._repository,
    required this._agents,
    required this._vaults,
    required Stream<Object?> vaultChanges,
    required this._resolveNames,
    required this._entries,
    required AuthState auth,
    required Stream<AuthState> authChanges,
  }) {
    _onAuth(auth);
    _subscriptions.addAll([
      authChanges.listen(_onAuth),
      _agents.stream.listen((_) => _invalidate()),
      vaultChanges.listen((_) => notifyListeners()),
    ]);
  }

  final AgentGuardianshipRepository _repository;
  final AgentsCubit _agents;
  final List<VaultEntity> Function() _vaults;

  /// Names from the organization member directory, by user id.
  final Future<Map<String, String>> Function(Set<String> userIds) _resolveNames;
  final MemberEntryListLoader _entries;
  final _subscriptions = <StreamSubscription<Object?>>[];

  String _userId = '';
  int _permissions = 0;
  core.SecretKeyHandle? _memberKey;
  Map<String, String> _names = const {};
  final _requestedNames = <String>{};
  final _snapshots = <String, AgentGuardianshipSnapshot>{};
  final _loading = <String, Future<bool>>{};
  final _visibility =
      <String, Future<List<({Agent agent, GuardedVault vault})>>>{};
  Set<String> _hiddenOnApproval = const {};

  void _onAuth(AuthState state) {
    final (userId, permissions, key) = switch (state) {
      AuthAuthenticated(
        :final userId,
        :final permissions,
        :final isVaultLocked,
        :final privateKey,
      ) =>
        (userId, permissions, isVaultLocked ? null : privateKey),
      _ => ('', 0, null),
    };
    if (userId != _userId) {
      _names = const {};
      _requestedNames.clear();
      _snapshots.clear();
      _loading.clear();
      _visibility.clear();
      _hiddenOnApproval = const {};
    }
    _userId = userId;
    _permissions = permissions;
    _memberKey = key;
    notifyListeners();
  }

  void _invalidate() {
    _snapshots.clear();
    _loading.clear();
    _visibility.clear();
    notifyListeners();
  }

  @override
  void dispose() {
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    super.dispose();
  }

  GuardianPerson _person(String id, {String? fallback}) {
    final name = _names[id];
    if (name == null) _requestName(id);
    return (id: id, name: name ?? fallback ?? '');
  }

  /// One directory repair for every name a rebuild needed but did not have.
  void _requestName(String id) {
    if (!_requestedNames.add(id)) return;
    scheduleMicrotask(() async {
      try {
        final names = await _resolveNames(_requestedNames.toSet());
        if (names.isEmpty) return;
        _names = {..._names, ...names};
        notifyListeners();
      } catch (_) {
        // Rows keep the fallback name; the next rebuild does not retry.
      }
    });
  }

  @override
  GuardianPerson get me => _person(_userId);

  @override
  bool get isAdministrator => (_permissions & Permissions.agentManage) != 0;

  @override
  List<VaultEntity> get myVaults => _vaults();

  Agent? _agent(String agentId) => _agents.state.agentById(agentId);

  @override
  AgentGuardianship of(String agentId) {
    if (!_snapshots.containsKey(agentId)) unawaited(_load(agentId));
    return listed(agentId);
  }

  @override
  AgentGuardianship listed(String agentId) {
    final snapshot = _snapshots[agentId];
    final agent = _agent(agentId);
    final role = snapshot?.viewerRole ?? agent?.viewerRole;
    final ownerId = snapshot?.ownerId ?? agent?.ownerId;
    final listed = {
      for (final guardian in agent?.guardians ?? const [])
        guardian.userId: guardian.displayName,
    };
    final guardianIds = snapshot?.guardianIds ?? listed.keys.toList();
    final mine = {for (final vault in myVaults) vault.id: vault};
    return AgentGuardianship(
      owner: ownerId == null
          ? null
          : _person(ownerId, fallback: agent?.ownerName),
      guardians: [
        for (final id in guardianIds) _person(id, fallback: listed[id]),
      ],
      vaults: [
        for (final item in snapshot?.myVaults ?? const <AgentVaultVisibility>[])
          if (mine[item.vaultId] case final vault?)
            GuardedVault(
              vault: vault,
              shownByMe: item.shownByMe,
              shownByOthers: [
                for (final id in item.shownBy)
                  if (id != _userId) _person(id),
              ],
              accessCount: item.activeGrantCount,
            ),
      ],
      otherVaults: [
        for (final item in snapshot?.otherVaults ?? const <AgentOtherVaults>[])
          (person: _person(item.shownBy), count: item.vaultCount),
      ],
      isOwner: role == AgentViewerRole.owner,
      isGuardian: role == AgentViewerRole.guardian,
      isAdministrator: role == AgentViewerRole.admin || isAdministrator,
    );
  }

  @override
  Future<AgentGuardianship> loaded(String agentId) async {
    while (!_snapshots.containsKey(agentId)) {
      if (await _load(agentId)) break;
    }
    return listed(agentId);
  }

  /// `null` when the guardianship could not be loaded.
  Future<Set<String>?> _visibleVaultIds(String agentId) async {
    final guardianship = await loaded(agentId);
    if (!_snapshots.containsKey(agentId)) return null;
    return {
      for (final item in guardianship.vaults)
        if (item.isVisible) item.vault.id,
    };
  }

  /// Completes with whether this load was still current: a load the cache
  /// dropped meanwhile is discarded, so its answer may predate a change.
  Future<bool> _load(String agentId) {
    final pending = _loading[agentId];
    if (pending != null) return pending;
    late final Future<bool> load;
    load = () async {
      try {
        final snapshot = await _repository.guardianship(agentId);
        if (!identical(_loading[agentId], load)) return false;
        _snapshots[agentId] = snapshot;
        notifyListeners();
      } catch (e) {
        if (!identical(_loading[agentId], load)) return false;
        AppLogger.w('AgentGuardians', 'Guardianship unavailable: $e');
      }
      _loading.remove(agentId);
      return true;
    }();
    return _loading[agentId] = load;
  }

  @override
  Future<List<({Agent agent, GuardedVault vault})>> agentsForVault(
    String vaultId,
  ) => _visibility[vaultId] ??= () async {
    final vault = myVaults.where((item) => item.id == vaultId).firstOrNull;
    if (vault == null) return const <({Agent agent, GuardedVault vault})>[];
    final items = await _repository.agentVisibility(vaultId);
    return [
      for (final item in items)
        if (_agent(item.agentId) case final agent? when agent.isActive)
          (
            agent: agent,
            vault: GuardedVault(
              vault: vault,
              shownByMe: item.visibility.shownByMe,
              shownByOthers: [
                for (final id in item.visibility.shownBy)
                  if (id != _userId) _person(id),
              ],
              accessCount: 0,
            ),
          ),
    ];
  }();

  @override
  bool hasVault(String vaultId) => myVaults.any((vault) => vault.id == vaultId);

  @override
  bool canGrant(String agentId, {String? vaultId}) {
    final guardianship = of(agentId);
    return guardianship.isMine &&
        guardianship.vaults.any(
          (item) =>
              item.isVisible && (vaultId == null || item.vault.id == vaultId),
        );
  }

  @override
  Future<List<GuardianPerson>> candidates(
    String agentId, {
    required bool owner,
  }) async => [
    for (final person in await _repository.candidates(agentId, owner: owner))
      (id: person.userId, name: person.displayName),
  ];

  @override
  Future<int> nextOwnerVaultCount(String agentId, String userId) async {
    if (of(agentId).isOwner) {
      // A hand-over shows only the Vaults the next owner already shows.
      final snapshot = _snapshots[agentId];
      return [
            for (final item
                in snapshot?.myVaults ?? const <AgentVaultVisibility>[])
              if (item.shownBy.contains(userId)) item,
          ].length +
          [
            for (final item
                in snapshot?.otherVaults ?? const <AgentOtherVaults>[])
              if (item.shownBy == userId) item.vaultCount,
          ].fold(0, (sum, count) => sum + count);
    }
    final preview = await _repository.reassignPreview(agentId, userId);
    return preview.newOwnerVaultCount ?? 0;
  }

  @override
  List<({Agent agent, bool isOwner})> agentsOf(String userId) {
    final agents = _agents.state.agents;
    return [
      for (final agent in agents)
        if (agent.ownerId == userId) (agent: agent, isOwner: true),
      for (final agent in agents)
        if (agent.ownerId != userId &&
            agent.guardians.any((guardian) => guardian.userId == userId))
          (agent: agent, isOwner: false),
    ];
  }

  /// Pairing makes the pairing member the owner at once; an API-key Agent
  /// waiting for approval gets the approving administrator as its owner.
  @override
  GuardianPerson? pairedBy(String agentId) => null;

  @override
  void hideOnApproval(Set<String> vaultIds) => _hiddenOnApproval = vaultIds;

  /// `POST api/agents/{id}/approve` takes no hidden Vaults.
  @override
  bool get hidesOnAgentApproval => false;

  @override
  Set<String> get hiddenOnApproval => _hiddenOnApproval;

  /// Names the caller's revoked Entries; Vault-wide access is named by its
  /// Vault. Without the unlocked key only the counts remain.
  Future<RevokedAccess> _revoked(RevocationPreview preview) async {
    final key = _memberKey;
    final vaultNames = {for (final vault in myVaults) vault.id: vault.name};
    final labels = <String, String>{};
    if (key != null) {
      final vaultIds = {
        for (final grant in preview.revokedGrants)
          if (grant.entryId != null) grant.vaultId,
      };
      for (final vaultId in vaultIds) {
        try {
          for (final entry in await _entries.load(
            vaultId: vaultId,
            memberPrivateKey: key,
          )) {
            if (!entry.corrupt) labels[entry.entryId] = entry.memberLabel;
          }
        } catch (_) {
          // An unreadable index leaves those Entries counted, not named.
        }
      }
    }
    final names = [
      for (final grant in preview.revokedGrants)
        if (grant.entryId == null
                ? vaultNames[grant.vaultId]
                : labels[grant.entryId]
            case final name? when name.trim().isNotEmpty)
          name.trim(),
    ];
    return (
      names: names,
      foreign: preview.revokedGrantCount - names.length,
      foreignVaults: preview.foreignVaultCount,
      hiddenVaults: const <VaultEntity>[],
      byAgent: const <({String agentId, List<String> names, int foreign})>[],
    );
  }

  /// Applies a change, then reports the caller's Vaults the Agent stopped
  /// seeing: it held their keys, so they need rotation. Without both
  /// snapshots nothing is compared.
  Future<RevokedAccess> _change(
    String agentId,
    Future<Object?> Function() change,
  ) async {
    final before = await _visibleVaultIds(agentId);
    await change();
    _snapshots.remove(agentId);
    _loading.remove(agentId);
    _visibility.clear();
    final after = await _visibleVaultIds(agentId);
    return (
      names: const <String>[],
      foreign: 0,
      foreignVaults: 0,
      hiddenVaults: [
        if (before != null && after != null)
          for (final vault in myVaults)
            if (before.contains(vault.id) && !after.contains(vault.id)) vault,
      ],
      byAgent: const <({String agentId, List<String> names, int foreign})>[],
    );
  }

  @override
  Future<RevokedAccess> setVaultShown(
    String agentId,
    String vaultId,
    bool shown, {
    bool dryRun = false,
  }) async {
    if (shown) {
      if (dryRun) return noRevokedAccess;
      return _change(agentId, () => _repository.showVault(agentId, vaultId));
    }
    if (dryRun) {
      return _revoked(await _repository.hidePreview(agentId, vaultId));
    }
    return _change(agentId, () => _repository.hideVault(agentId, vaultId));
  }

  @override
  Future<RevokedAccess> addGuardians(
    String agentId,
    List<String> userIds, {
    Set<String> hiddenVaultIds = const {},
    bool dryRun = false,
  }) async => dryRun
      ? _revoked(
          await _repository.addGuardiansPreview(
            agentId,
            userIds,
            hiddenVaultIds,
          ),
        )
      : _change(
          agentId,
          () => _repository.addGuardians(agentId, userIds, hiddenVaultIds),
        );

  @override
  Future<RevokedAccess> removeGuardian(
    String agentId,
    String userId, {
    bool dryRun = false,
  }) async => dryRun
      ? _revoked(await _repository.guardianRemovalPreview(agentId, userId))
      : _change(agentId, () => _repository.removeGuardian(agentId, userId));

  @override
  Future<RevokedAccess> handOver(
    String agentId,
    String userId, {
    Set<String> hiddenVaultIds = const {},
    bool dryRun = false,
  }) async => dryRun
      ? _revoked(
          await _repository.handOverPreview(agentId, userId, hiddenVaultIds),
        )
      : _change(
          agentId,
          () => _repository.handOver(agentId, userId, hiddenVaultIds),
        );

  @override
  Future<RevokedAccess> reassignOwner(
    String agentId,
    String userId, {
    bool dryRun = false,
  }) async => dryRun
      ? _revoked(await _repository.reassignPreview(agentId, userId))
      : _change(agentId, () => _repository.reassign(agentId, userId));

  @override
  Future<MemberRemovalPreview> previewMemberRemoval(
    String userId,
    Map<String, String> successors,
  ) async {
    final preflight = await _repository.memberRemovalPreflight(
      userId,
      successors,
    );
    return (
      revoked: await _revoked(preflight.revocation),
      deletedVaultCount: preflight.deletedVaultCount,
      ownedAgents: [
        for (final item in preflight.ownedAgents)
          (
            agent:
                _agent(item.agentId) ??
                Agent(
                  agentId: item.agentId,
                  name: item.name,
                  status: switch (item.status) {
                    'pending' => AgentStatus.pending,
                    'active' => AgentStatus.active,
                    _ => AgentStatus.deactivated,
                  },
                  publicKeySuffix: '',
                  createdAt: DateTime.fromMillisecondsSinceEpoch(0),
                ),
            revokedCount: item.revokedGrantCount,
          ),
      ],
      ownerCandidates: [
        for (final person in preflight.ownerCandidates)
          if (person.userId != userId)
            (id: person.userId, name: person.displayName),
      ],
    );
  }

  @override
  Future<void> removeMember(
    String userId,
    Map<String, String> successors,
  ) async {
    await _repository.removeMember(userId, successors);
    await _agents.refresh(ensureFresh: true);
  }
}
