import '../../../core/utils/app_logger.dart';
import '../../agents/domain/entities/agent.dart';
import '../../agents/domain/repositories/agents_repository.dart';
import '../../agents/presentation/bloc/agents_cubit.dart';
import '../../grants/domain/entities/grant.dart';
import '../../grants/domain/repositories/grants_repository.dart';
import '../../vault/data/services/member_sync_service.dart';
import '../../vault/domain/entities/vault_entity.dart';
import '../../vault/domain/repositories/vault_members_repository.dart';
import '../../vault/presentation/cubit/vault_list_cubit.dart';
import '../data/services/mcp_call_details_opener.dart';
import '../domain/entities/audit_log_entry.dart';
import '../domain/entities/mcp_call_details.dart';

/// A resource's chosen icon reference and optional `#RRGGBB` colour.
typedef AuditIdentityIcon = ({String? icon, String? color});

final class AuditPresentationNames {
  const AuditPresentationNames({
    this.agents = const {},
    this.vaults = const {},
    this.entries = const {},
    this.entryLogins = const {},
    this.members = const {},
    this.agentIcons = const {},
    this.vaultIcons = const {},
    this.entryIcons = const {},
    this.reasons = const {},
    this.mcpCallDetails = const {},
  });

  final Map<String, String> agents;
  final Map<String, String> vaults;
  final Map<String, String> entries;
  final Map<String, String> entryLogins;
  final Map<String, String> members;
  final Map<String, AuditIdentityIcon> agentIcons;
  final Map<String, AuditIdentityIcon> vaultIcons;
  final Map<String, String> entryIcons;

  /// Decrypted Agent request reasons keyed by audit log id; memory only.
  final Map<String, String> reasons;

  /// Opened MCP call details keyed by audit log id; memory only.
  final Map<String, McpCallDetails> mcpCallDetails;

  AuditPresentationNames merge(AuditPresentationNames other) =>
      AuditPresentationNames(
        agents: {...agents, ...other.agents},
        vaults: {...vaults, ...other.vaults},
        entries: {...entries, ...other.entries},
        entryLogins: {...entryLogins, ...other.entryLogins},
        members: {...members, ...other.members},
        agentIcons: {...agentIcons, ...other.agentIcons},
        vaultIcons: {...vaultIcons, ...other.vaultIcons},
        entryIcons: {...entryIcons, ...other.entryIcons},
        reasons: {...reasons, ...other.reasons},
        mcpCallDetails: {...mcpCallDetails, ...other.mcpCallDetails},
      );

  AuditPresentationNames retain({
    required Set<String> auditIds,
    required Set<String> agentIds,
    required Set<String> vaultIds,
    required Set<String> entryIds,
    required Set<String> memberIds,
  }) {
    Map<String, V> only<V>(Map<String, V> map, Set<String> ids) =>
        Map.fromEntries(map.entries.where((entry) => ids.contains(entry.key)));
    return AuditPresentationNames(
      agents: only(agents, agentIds),
      vaults: only(vaults, vaultIds),
      entries: only(entries, entryIds),
      entryLogins: only(entryLogins, entryIds),
      members: only(members, memberIds),
      agentIcons: only(agentIcons, agentIds),
      vaultIcons: only(vaultIcons, vaultIds),
      entryIcons: only(entryIcons, entryIds),
      reasons: only(reasons, auditIds),
      mcpCallDetails: only(mcpCallDetails, auditIds),
    );
  }
}

/// Resolves audit presentation text exclusively from the unlocked, current
/// organization state. Server-supplied labels are never trusted here.
abstract interface class AuditPresentationResolver {
  Future<AuditPresentationNames> resolveNames(
    List<AuditLogEntry> page, {
    String? scopedVaultId,
  });

  Future<AuditPresentationNames> resolveEntryNames(
    List<AuditLogEntry> page, {
    required String scopedVaultId,
  });

  /// Opens Agent request reasons for reason-bearing rows, keyed by audit id.
  Future<Map<String, String>> resolveReasons(
    List<AuditLogEntry> page, {
    String? scopedVaultId,
  });

  /// Opens MCP call details for rows that carry them, keyed by audit id.
  Future<Map<String, McpCallDetails>> resolveMcpCallDetails(
    List<AuditLogEntry> page, {
    String? scopedVaultId,
  });

  List<AuditLogEntry> applyNames(
    List<AuditLogEntry> page,
    AuditPresentationNames names,
  );
}

final class LocalAuditPresentationResolver
    implements AuditPresentationResolver {
  const LocalAuditPresentationResolver({
    required this._agentsRepository,
    this._agentsCubit,
    required this._vaultListCubit,
    required this._vaultMembersRepository,
    required this._memberIndex,
    this._grantsRepository,
    this._resolveMemberNames,
    this._mcpCallDetails,
  });

  /// Organization member directory; names the people in Agent guardianship
  /// events, which carry only their ids.
  final Future<Map<String, String>> Function(Set<String> userIds)?
  _resolveMemberNames;

  /// The person an Agent guardianship event is about, besides its actor.
  static String? guardianshipMemberId(AuditLogEntry entry) =>
      switch (entry.eventType) {
        AuditEventType.agentOwnerChanged =>
          entry.metadata['newOwnerId'] ?? entry.metadata['previousOwnerId'],
        AuditEventType.agentGuardianAdded ||
        AuditEventType.agentGuardianRemoved => entry.metadata['guardianId'],
        _ => null,
      };

  final AgentsRepository _agentsRepository;
  final AgentsCubit? _agentsCubit;
  final VaultListCubit _vaultListCubit;
  final VaultMembersRepository _vaultMembersRepository;
  final MemberIndexReader _memberIndex;
  final GrantsRepository? _grantsRepository;
  final McpCallDetailsOpener? _mcpCallDetails;

  static const _reasonEvents = {
    AuditEventType.credentialAccessed,
    AuditEventType.grantRequested,
    AuditEventType.grantApproved,
    AuditEventType.grantDenied,
  };

  @override
  Future<AuditPresentationNames> resolveNames(
    List<AuditLogEntry> page, {
    String? scopedVaultId,
  }) async {
    if (page.isEmpty) return const AuditPresentationNames();
    final requestedAgentIds = page
        .map((entry) => entry.agentId)
        .whereType<String>()
        .toSet();
    final agents = await _resolveAgents(requestedAgentIds);
    final vaults = _resolveVaults();
    final requestedVaultIds = page
        .map((entry) => entry.vaultId)
        .whereType<String>()
        .toSet();
    final allowedVaultIds = scopedVaultId != null
        ? {scopedVaultId}
        : requestedVaultIds.intersection({for (final v in vaults) v.id});
    final scopedVaults = vaults.where((v) => allowedVaultIds.contains(v.id));
    final entries = <String, String>{};
    final entryLogins = <String, String>{};
    final entryIcons = <String, String>{};
    final members = <String, String>{};
    for (final vaultId in allowedVaultIds) {
      final requestedEntryIds = page
          .where((entry) => entry.vaultId == vaultId)
          .map((entry) => entry.entryId)
          .whereType<String>()
          .toSet();
      if (requestedEntryIds.isNotEmpty) {
        final resolved = await _resolveEntries(vaultId, requestedEntryIds);
        entries.addAll(resolved.names);
        entryLogins.addAll(resolved.logins);
        entryIcons.addAll(resolved.icons);
      }
      final requestedMemberIds = page
          .where((entry) => entry.vaultId == vaultId)
          .map((entry) => entry.userId)
          .whereType<String>()
          .toSet();
      if (requestedMemberIds.isNotEmpty) {
        try {
          final directory = await _vaultMembersRepository.list(vaultId);
          for (final member in directory) {
            final name = member.name?.trim();
            if (requestedMemberIds.contains(member.id) &&
                name != null &&
                name.isNotEmpty) {
              members[member.id] = name;
            }
          }
        } catch (_) {
          AppLogger.w('Audit', 'Local member-name resolution failed');
        }
      }
    }
    final resolveMemberNames = _resolveMemberNames;
    final guardianshipIds = {
      for (final entry in page)
        if (entry.eventType.group == AuditEventGroup.agentGuardians) ...[
          ?entry.userId,
          ?guardianshipMemberId(entry),
        ],
    }..removeAll(members.keys);
    if (resolveMemberNames != null && guardianshipIds.isNotEmpty) {
      try {
        members.addAll(await resolveMemberNames(guardianshipIds));
      } catch (_) {
        AppLogger.w('Audit', 'Member directory resolution failed');
      }
    }
    return AuditPresentationNames(
      agents: {
        for (final agent in agents)
          if (agent.name?.trim().isNotEmpty == true)
            agent.agentId: agent.name!.trim(),
      },
      vaults: {for (final vault in scopedVaults) vault.id: vault.name},
      entries: entries,
      entryLogins: entryLogins,
      members: members,
      agentIcons: {
        for (final agent in agents)
          if (agent.iconKey?.isNotEmpty == true)
            agent.agentId: (icon: agent.iconKey, color: agent.iconColor),
      },
      vaultIcons: {
        for (final vault in scopedVaults)
          if (vault.icon?.isNotEmpty == true)
            vault.id: (icon: vault.icon, color: vault.color),
      },
      entryIcons: entryIcons,
    );
  }

  @override
  Future<AuditPresentationNames> resolveEntryNames(
    List<AuditLogEntry> page, {
    required String scopedVaultId,
  }) async {
    final requestedEntryIds = page
        .where((entry) => entry.vaultId == scopedVaultId)
        .map((entry) => entry.entryId)
        .whereType<String>()
        .toSet();
    if (requestedEntryIds.isEmpty) return const AuditPresentationNames();
    final resolved = await _resolveEntries(scopedVaultId, requestedEntryIds);
    return AuditPresentationNames(
      entries: resolved.names,
      entryLogins: resolved.logins,
      entryIcons: resolved.icons,
    );
  }

  @override
  Future<Map<String, String>> resolveReasons(
    List<AuditLogEntry> page, {
    String? scopedVaultId,
  }) async {
    final grants = _grantsRepository;
    final coordinates = {
      for (final entry in page)
        entry.id: ?_reasonCoordinate(entry, scopedVaultId),
    };
    if (grants == null || coordinates.isEmpty) return const {};
    try {
      return await grants.withPresentationReads((read) async {
        final fetched = <(String, String), Future<Grant?>>{};
        final reasons = <String, String>{};
        await Future.wait([
          for (final MapEntry(key: auditId, value: coordinate)
              in coordinates.entries)
            (fetched[(coordinate.vaultId, coordinate.grantId)] ??= read(
              coordinate.vaultId,
              coordinate.grantId,
            ).then<Grant?>((grant) => grant, onError: (_, _) => null)).then((
              grant,
            ) {
              if (grant == null) return;
              if (_boundReason(grant, coordinate) case final reason?) {
                reasons[auditId] = reason;
              }
            }),
        ]);
        return reasons;
      });
    } catch (_) {
      AppLogger.w('Audit', 'Local grant-reason resolution failed');
      return const {};
    }
  }

  _ReasonCoordinate? _reasonCoordinate(
    AuditLogEntry entry,
    String? scopedVaultId,
  ) {
    final grantId = entry.metadata['grantId'];
    final vaultId = entry.vaultId;
    final agentId = entry.agentId;
    if (!_reasonEvents.contains(entry.eventType) ||
        grantId == null ||
        grantId.isEmpty ||
        vaultId == null ||
        agentId == null ||
        (scopedVaultId != null && vaultId != scopedVaultId)) {
      return null;
    }
    return (
      grantId: grantId,
      vaultId: vaultId,
      agentId: agentId,
      entryId: entry.entryId,
      grantType: entry.metadata['grantType']?.toLowerCase(),
    );
  }

  /// The audit row and the separately fetched grant must agree on every
  /// coordinate. The grant's own scope decides the Entry binding: a FULL grant
  /// covers the whole Vault and has no Entry. Its reason is bound to the grant
  /// by the authenticated envelope that the grants repository verifies.
  String? _boundReason(Grant grant, _ReasonCoordinate coordinate) {
    final scopeMatches = switch (grant.scope) {
      GrantScope.full =>
        grant.entryId == null && coordinate.grantType != 'granular',
      GrantScope.granular =>
        grant.entryId != null &&
            grant.entryId == coordinate.entryId &&
            coordinate.grantType != 'full',
      _ => false,
    };
    if (!scopeMatches ||
        grant.id != coordinate.grantId ||
        grant.vaultId != coordinate.vaultId ||
        grant.agentId != coordinate.agentId) {
      return null;
    }
    final reason = grant.reason?.trim();
    return reason == null || reason.isEmpty ? null : reason;
  }

  @override
  Future<Map<String, McpCallDetails>> resolveMcpCallDetails(
    List<AuditLogEntry> page, {
    String? scopedVaultId,
  }) async =>
      await _mcpCallDetails?.open(page, scopedVaultId: scopedVaultId) ??
      const {};

  @override
  List<AuditLogEntry> applyNames(
    List<AuditLogEntry> page,
    AuditPresentationNames names,
  ) => page
      .map((entry) {
        final entryName = entry.entryId == null
            ? null
            : names.entries[entry.entryId];
        final vaultName = entry.vaultId == null
            ? null
            : names.vaults[entry.vaultId];
        final agentName = entry.agentId == null
            ? null
            : names.agents[entry.agentId];
        final memberName = entry.userId == null
            ? null
            : names.members[entry.userId];
        final agentIcon = entry.agentId == null
            ? null
            : names.agentIcons[entry.agentId];
        final vaultIcon = entry.vaultId == null
            ? null
            : names.vaultIcons[entry.vaultId];
        return AuditLogEntry(
          id: entry.id,
          eventType: entry.eventType,
          rawEventType: entry.rawEventType,
          actorType: entry.actorType,
          result: entry.result,
          occurredAt: entry.occurredAt,
          createdAt: entry.createdAt,
          userId: entry.userId,
          agentId: entry.agentId,
          agentName: agentName,
          actorName: memberName,
          vaultId: entry.vaultId,
          entryId: entry.entryId,
          entryLabel: entryName,
          entryCurrentLogin: entry.entryId == null
              ? null
              : names.entryLogins[entry.entryId],
          // A Vault name must never masquerade as an unresolved Entry label.
          resolvedObjectName: entry.entryId == null ? vaultName : entryName,
          resolvedVaultName: vaultName,
          agentIconKey: agentIcon?.icon,
          agentIconColor: agentIcon?.color,
          entryIcon: entry.entryId == null
              ? null
              : names.entryIcons[entry.entryId],
          vaultIcon: vaultIcon?.icon,
          vaultColor: vaultIcon?.color,
          agentReason: names.reasons[entry.id],
          localPresentationOnly: true,
          metadata: switch (guardianshipMemberId(entry)) {
            final id? when names.members[id] != null => {
              ...entry.metadata,
              'memberName': names.members[id]!,
            },
            _ => entry.metadata,
          },
          encryptedMcpDetails: entry.encryptedMcpDetails,
          mcpCallDetails: names.mcpCallDetails[entry.id],
        );
      })
      .toList(growable: false);

  Future<List<Agent>> _resolveAgents(Set<String> requestedAgentIds) async {
    if (requestedAgentIds.isEmpty) return const [];
    try {
      final cubit = _agentsCubit;
      if (cubit != null) {
        if (cubit.state.status != AgentsStatus.loaded) {
          await cubit.refresh();
        } else {
          await cubit.waitForCurrent();
          // An Agent enrolled after the list was loaded is otherwise shown by
          // ID; one whole-list repair covers every unknown ID on this page.
          final known = {for (final agent in cubit.state.agents) agent.agentId};
          if (!known.containsAll(requestedAgentIds)) {
            await cubit.refresh(ensureFresh: true);
          }
        }
      }
      final agents =
          cubit?.state.agents ?? await _agentsRepository.listAgents();
      return agents
          .where((agent) => requestedAgentIds.contains(agent.agentId))
          .toList(growable: false);
    } catch (_) {
      AppLogger.w('Audit', 'Local agent-name resolution failed');
      return const [];
    }
  }

  Future<
    ({
      Map<String, String> names,
      Map<String, String> logins,
      Map<String, String> icons,
    })
  >
  _resolveEntries(String vaultId, Set<String> requestedEntryIds) async {
    try {
      await _memberIndex.waitForCurrent(vaultId);
      final names = <String, String>{};
      final logins = <String, String>{};
      final icons = <String, String>{};
      for (final entry in _memberIndex.entries(vaultId)) {
        if (entry.corrupt || !requestedEntryIds.contains(entry.entryId)) {
          continue;
        }
        names[entry.entryId] = entry.memberLabel;
        final login = entry.username?.trim();
        if (login != null && login.isNotEmpty) logins[entry.entryId] = login;
        final icon = entry.iconReference;
        if (icon != null && icon.isNotEmpty) icons[entry.entryId] = icon;
      }
      return (names: names, logins: logins, icons: icons);
    } catch (_) {
      AppLogger.w('Audit', 'Local entry-name resolution failed');
      return (
        names: const <String, String>{},
        logins: const <String, String>{},
        icons: const <String, String>{},
      );
    }
  }

  List<VaultEntity> _resolveVaults() {
    try {
      return switch (_vaultListCubit.state) {
        VaultListLoaded(:final vaults) => vaults,
        _ => const <VaultEntity>[],
      };
    } catch (_) {
      AppLogger.w('Audit', 'Local vault-name resolution failed');
      return const [];
    }
  }
}

typedef _ReasonCoordinate = ({
  String grantId,
  String vaultId,
  String agentId,
  String? entryId,
  String? grantType,
});
