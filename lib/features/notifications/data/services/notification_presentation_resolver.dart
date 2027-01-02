import '../../../../core/identity/organization_member_directory_service.dart';
import '../../../../core/utils/app_logger.dart';
import '../../../agents/domain/entities/agent.dart';
import '../../../agents/domain/repositories/agents_repository.dart';
import '../../../grants/domain/entities/grant.dart';
import '../../../grants/domain/repositories/grants_repository.dart';
import '../../../vault/data/services/member_sync_service.dart';
import '../../../vault/domain/entities/entry_entity.dart';
import '../../../vault/domain/entities/member_index_entry.dart';
import '../../../vault/domain/entities/vault_entity.dart';
import '../../domain/entities/inbox_notification.dart';

/// Resolves zero-knowledge notification labels from the unlocked local index.
final class NotificationPresentationResolver {
  const NotificationPresentationResolver({
    required this._index,
    this._grants,
    this._agents,
    this._memberDirectory,
  });

  final MemberIndexReader _index;
  final GrantsRepository? _grants;
  final AgentsRepository? _agents;
  final OrganizationMemberDirectoryService? _memberDirectory;

  Future<List<InboxNotification>> resolve({
    required List<InboxNotification> items,
    required bool unlocked,
    required String activeAccountId,
    required String activeOrganizationId,
    required List<VaultEntity> activeVaults,
    void Function(InboxNotification)? onResolved,
  }) {
    Future<List<InboxNotification>> run(GrantReader? readGrant) => _resolve(
      items: items,
      unlocked: unlocked,
      activeAccountId: activeAccountId,
      activeOrganizationId: activeOrganizationId,
      activeVaults: activeVaults,
      onResolved: onResolved,
      readGrant: readGrant,
    );
    final grants = _grants;
    return grants == null ? run(null) : grants.withPresentationReads(run);
  }

  Future<List<InboxNotification>> _resolve({
    required List<InboxNotification> items,
    required bool unlocked,
    required String activeAccountId,
    required String activeOrganizationId,
    required List<VaultEntity> activeVaults,
    void Function(InboxNotification)? onResolved,
    required GrantReader? readGrant,
  }) async {
    if (!unlocked || activeAccountId.isEmpty || activeOrganizationId.isEmpty) {
      return _generic(items);
    }
    final prepared = prepare(items: items, activeVaults: activeVaults);
    var agents = const <String, Agent>{};
    final missingActors = <int, String>{};
    Future<MemberDirectorySnapshot>? memberSnapshot;
    final grants = <(String, String), Future<Grant?>>{};
    final output = List<InboxNotification>.of(prepared);
    final actorWorkers = List.generate(4, (_) => Future<void>.value());
    var nextActorWorker = 0;
    Future<void> resolveActor(int position, String actorId) async {
      final snapshot = await (memberSnapshot ??= _memberSnapshot(
        activeAccountId,
        activeOrganizationId,
      ));
      final actorName = snapshot.names[actorId];
      if (actorName == null) {
        if (snapshot.canRepair) missingActors[position] = actorId;
        return;
      }
      final item = output[position];
      final resolved = item.copyWith(
        metadata: {...item.metadata, 'actorName': actorName},
      );
      output[position] = resolved;
      onResolved?.call(resolved);
    }

    var next = 0;
    Future<void> worker() async {
      while (next < prepared.length) {
        final position = next++;
        final item = prepared[position];
        final metadata = Map<String, dynamic>.from(item.metadata);
        final vaultId = _string(metadata, 'vaultId');
        String? actorId = _decidedBy(item.type, metadata);
        if (vaultId != null) {
          final grant = await _grantFor(
            item,
            metadata,
            vaultId,
            grants,
            readGrant,
          );
          if (grant != null) {
            metadata['grantType'] = grant.scope.name;
            metadata['entryId'] = grant.entryId;
          }
          final entryId = _string(metadata, 'entryId');
          if (entryId != null) {
            final entry = await _entryPresentation(vaultId, entryId);
            if (entry != null) {
              metadata['entryLabel'] = entry.memberLabel;
              if (entry.username != null) {
                metadata['entryUsername'] = entry.username;
              }
              final host = entry.autofillDomains.firstOrNull;
              if (host != null) metadata['entryHost'] = host;
            }
          }
          if (grant != null) {
            final reason = grant.reason?.trim();
            if (reason != null && reason.isNotEmpty) {
              metadata['reason'] = reason;
            }
            actorId = _actorId(item.type, grant);
          }
        }
        final agent = agents[_string(metadata, 'agentId')];
        if (agent != null) metadata.addAll(_agentPresentation(item, agent));
        final resolved = _withMetadata(item, metadata);
        output[position] = resolved;
        onResolved?.call(resolved);
        final actor = actorId;
        if (actor != null) {
          final slot = nextActorWorker++ % actorWorkers.length;
          actorWorkers[slot] = actorWorkers[slot].then(
            (_) => resolveActor(position, actor),
          );
        }
      }
    }

    Future<void> resolveAgents() async {
      agents = await _agentsById();
      for (var i = 0; i < output.length; i++) {
        final item = output[i];
        final agent = agents[item.agentId];
        if (agent == null) continue;
        final resolved = item.copyWith(
          metadata: {...item.metadata, ..._agentPresentation(item, agent)},
        );
        output[i] = resolved;
        onResolved?.call(resolved);
      }
    }

    // Directory reads cannot occupy the bounded per-row HTTP/crypto workers.
    await Future.wait([
      resolveAgents(),
      ...List.generate(items.length.clamp(0, 4), (_) => worker()),
    ]);
    await Future.wait(actorWorkers);
    if (missingActors.isNotEmpty) {
      final names = await _memberNames(
        missingActors.values.toSet(),
        activeAccountId,
        activeOrganizationId,
      );
      for (final actor in missingActors.entries) {
        final name = names[actor.value];
        if (name == null) continue;
        final item = output[actor.key];
        final resolved = item.copyWith(
          metadata: {...item.metadata, 'actorName': name},
        );
        output[actor.key] = resolved;
        onResolved?.call(resolved);
      }
    }
    return output;
  }

  List<InboxNotification> prepare({
    required List<InboxNotification> items,
    required List<VaultEntity> activeVaults,
  }) {
    final vaults = {for (final vault in activeVaults) vault.id: vault};
    return items
        .map((item) {
          final metadata = _structural(item.metadata);
          final vault = vaults[_string(metadata, 'vaultId')];
          if (vault == null) {
            metadata.remove('vaultId');
            metadata.remove('entryId');
            metadata.remove('grantId');
          } else {
            metadata['vaultName'] = vault.name;
          }
          return _withMetadata(item, metadata);
        })
        .toList(growable: false);
  }

  /// Removes locally resolved names and decrypted free text on lock/logout.
  List<InboxNotification> redact(List<InboxNotification> items) =>
      _generic(items);

  Future<MemberIndexEntry?> _entryPresentation(
    String vaultId,
    String entryId,
  ) async {
    try {
      await _index.waitForCurrent(vaultId);
      final matches = _index
          .entries(vaultId)
          .where(
            (entry) =>
                entry.entryId == entryId &&
                entry.state != MemberEntryState.deleted &&
                !entry.corrupt,
          )
          .toList(growable: false);
      return matches.length == 1 ? matches.single : null;
    } catch (_) {
      AppLogger.w('Notifications', 'Local Entry-label resolution failed');
      return null;
    }
  }

  Future<EntryEntity?> resolveEntry(String vaultId, String entryId) async {
    await _index.waitForCurrent(vaultId);
    final matches = _index
        .entries(vaultId)
        .where(
          (entry) =>
              entry.entryId == entryId &&
              entry.state != MemberEntryState.deleted &&
              !entry.corrupt,
        )
        .toList(growable: false);
    if (matches.length != 1) return null;
    final entry = matches.single;
    final epoch = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
    return EntryEntity(
      id: entry.entryId,
      vaultId: vaultId,
      label: entry.memberLabel,
      icon: entry.iconReference,
      type: EntryTypeExtension.fromWire(entry.entryType),
      createdAt: epoch,
      updatedAt: epoch,
      lifecycleState: entry.state,
      currentRevision: entry.revision,
      currentKeyVersion: entry.currentKeyVersion,
    );
  }

  List<InboxNotification> _generic(List<InboxNotification> items) => items
      .map((item) {
        final metadata = _structural(item.metadata);
        for (final key in const [
          'vaultId',
          'entryId',
          'grantId',
          'agentId',
          'reason',
          'denyReason',
          'note',
        ]) {
          metadata.remove(key);
        }
        return _withMetadata(item, metadata);
      })
      .toList(growable: false);

  Map<String, dynamic> _structural(Map<String, dynamic> source) {
    final copy = Map<String, dynamic>.from(source);
    for (final key in const [
      'vaultName',
      'entryLabel',
      'entryUsername',
      'agentName',
      'actorName',
      'actionDeepLink',
      'reason',
      'denyReason',
      'entryHost',
      'submissionSite',
    ]) {
      copy.remove(key);
    }
    return copy;
  }

  /// Current Agent identity. Agent cards also show its type, last connection
  /// and who decided, which the directory knows better than the event.
  Map<String, dynamic> _agentPresentation(InboxNotification item, Agent agent) {
    final name = agent.name?.trim();
    return {
      if (name != null && name.isNotEmpty) 'agentName': name,
      'agentIconKey': ?agent.iconKey,
      'agentIconColor': ?agent.iconColor,
      if (item.type.startsWith('agent_')) ...{
        'agentType': ?agent.type,
        'host': ?agent.lastHostname,
        'ip': ?agent.lastIp,
        'actorName': ?switch (item.type) {
          'agent_approved' => agent.enrolledByName,
          'agent_deactivated' => agent.deactivatedByName,
          _ => null,
        },
      },
    };
  }

  Future<Map<String, Agent>> _agentsById() async {
    final repository = _agents;
    if (repository == null) return const {};
    try {
      final agents = await repository.listAgents();
      return {for (final agent in agents) agent.agentId: agent};
    } catch (_) {
      AppLogger.w('Notifications', 'Local Agent resolution failed');
      return const {};
    }
  }

  Future<MemberDirectorySnapshot> _memberSnapshot(
    String accountId,
    String organizationId,
  ) async {
    try {
      return await _memberDirectory?.availableSnapshot(
            expectedAccountId: accountId,
            expectedOrganizationId: organizationId,
          ) ??
          const MemberDirectorySnapshot({}, canRepair: false);
    } catch (_) {
      AppLogger.w('Notifications', 'Local member-name resolution failed');
      return const MemberDirectorySnapshot({}, canRepair: false);
    }
  }

  Future<Map<String, String>> _memberNames(
    Set<String> actorIds,
    String accountId,
    String organizationId,
  ) async {
    try {
      return await _memberDirectory?.resolve(
            actorIds,
            expectedAccountId: accountId,
            expectedOrganizationId: organizationId,
          ) ??
          const {};
    } catch (_) {
      AppLogger.w('Notifications', 'Local member-name resolution failed');
      return const {};
    }
  }

  Future<Grant?> _grantFor(
    InboxNotification item,
    Map<String, dynamic> metadata,
    String vaultId,
    Map<(String, String), Future<Grant?>> grants,
    GrantReader? readGrant,
  ) async {
    if (!const {
      'grant_pending',
      'grant_approved',
      'grant_denied',
      'grant_revoked',
    }.contains(item.type)) {
      return null;
    }
    final grantId = _string(metadata, 'grantId');
    if (readGrant == null || grantId == null) return null;
    final grant = await (grants[(vaultId, grantId)] ??= _readGrant(
      readGrant,
      vaultId,
      grantId,
    ));
    if (grant == null) return null;
    final entryId = _string(metadata, 'entryId');
    final agentId = _string(metadata, 'agentId');
    if (grant.id != grantId ||
        grant.vaultId != vaultId ||
        (entryId != null && grant.entryId != entryId) ||
        (agentId != null && grant.agentId != agentId)) {
      return null;
    }
    return grant;
  }

  Future<Grant?> _readGrant(
    GrantReader readGrant,
    String vaultId,
    String grantId,
  ) async {
    try {
      return await readGrant(vaultId, grantId);
    } catch (_) {
      AppLogger.w('Notifications', 'Grant presentation resolution failed');
      return null;
    }
  }

  String? _decidedBy(String type, Map<String, dynamic> metadata) =>
      type == 'submission_approved' || type == 'submission_denied'
      ? _string(metadata, 'decidedBy')
      : null;

  String? _actorId(String type, Grant grant) => switch (type) {
    'grant_approved' => grant.createdBy,
    'grant_denied' => grant.deniedBy,
    'grant_revoked' => grant.revokedBy,
    _ => null,
  };

  String? _string(Map<String, dynamic> source, String key) {
    final value = source[key];
    return value is String && value.isNotEmpty ? value : null;
  }

  InboxNotification _withMetadata(
    InboxNotification item,
    Map<String, dynamic> metadata,
  ) => InboxNotification(
    id: item.id,
    subjectId: item.subjectId,
    type: item.type,
    category: item.category,
    titleKey: item.titleKey,
    metadata: metadata,
    actionState: item.actionState,
    occurredAt: item.occurredAt,
    readAt: item.readAt,
  );
}
