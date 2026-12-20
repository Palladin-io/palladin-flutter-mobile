// Offline, synthetic fixtures for the Agent guardians mockup (CVT-940).
//
// `?as=patryk|ania|piotr|member` selects the signed-in person. All people share
// one in-memory organization, so a decision by one is visible to the others.
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:mobile_palladin/features/agents/presentation/guardians/guardian_flows.dart';
import 'package:mobile_palladin/core/di/injection.dart';
import 'package:mobile_palladin/core/permissions.dart';
import 'package:mobile_palladin/core/theme/app_colors.dart';
import 'package:mobile_palladin/features/agents/domain/agent_guardians.dart';
import 'package:mobile_palladin/features/agents/domain/entities/agent.dart';
import 'package:mobile_palladin/features/agents/domain/exceptions/agents_exceptions.dart';
import 'package:mobile_palladin/features/agents/domain/entities/agent_key_protection.dart';
import 'package:mobile_palladin/features/agents/presentation/bloc/agents_cubit.dart';
import 'package:mobile_palladin/features/approval/data/services/grant_approval_review_service.dart';
import 'package:mobile_palladin/features/approval/presentation/cubit/grant_approval_cubit.dart';
import 'package:mobile_palladin/features/approval/presentation/cubit/pending_grants_cubit.dart';
import 'package:mobile_palladin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:mobile_palladin/features/dashboard/presentation/cubit/dashboard_cubit.dart';
import 'package:mobile_palladin/features/grants/domain/entities/grant.dart';
import 'package:mobile_palladin/features/grants/domain/repositories/grants_repository.dart';
import 'package:mobile_palladin/features/notifications/domain/entities/inbox_notification.dart';
import 'package:mobile_palladin/features/notifications/presentation/cubit/notification_center_cubit.dart';
import 'package:mobile_palladin/features/settings/domain/entities/organization_management.dart';
import 'package:mobile_palladin/features/settings/domain/repositories/settings_repository.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_entity.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_member.dart';
import 'package:mobile_palladin/features/vault/domain/repositories/vault_members_repository.dart';
import 'package:mobile_palladin/features/vault/presentation/cubit/vault_list_cubit.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import 'activity_adapters.dart';
import 'bootstrap.dart';
import 'guardians_devops.dart';
import 'pairing_adapters.dart';
import 'settings_adapters.dart';
import 'vault_adapters.dart';

const _memberPermissions = 0x7fffffff & ~(1 | 2 | 16 | 128);

typedef PreviewPerson = ({
  String id,
  String name,
  String email,
  int permissions,
});
typedef _VaultSeed = (
  String id,
  String name,
  String icon,
  String color,
  Set<String> members,
  List<String> entries,
);

/// Extra members of the `scenario=team` organization (about 25 people).
const _crowd = [
  'Adam Kaczmarek',
  'Agnieszka Mazur',
  'Bartosz Krawczyk',
  'Beata Piotrowska',
  'Damian Grabowski',
  'Ewa Pawłowska',
  'Filip Michalski',
  'Gabriela Król',
  'Hubert Wieczorek',
  'Iwona Jabłońska',
  'Jakub Wróbel',
  'Joanna Nowakowska',
  'Karol Majewski',
  'Katarzyna Olszewska',
  'Łukasz Stępień',
  'Magdalena Malinowska',
  'Michał Jaworski',
  'Natalia Adamczyk',
  'Oskar Dudek',
  'Zofia Nowicka',
];

/// Same people, Vaults, Agents and access as the web workbench proposal.
const _viewers = {
  'patryk': 'demo-user',
  'ania': 'demo-ania',
  'piotr': 'demo-piotr',
  'member': 'demo-marta',
  'kamil': devopsId,
};

const _extraVaults = [
  'Klienci kluczowi i partnerzy strategiczni — region Europa Środkowo-Wschodnia',
  'Analityka',
  'Aplikacja mobilna',
  'Archiwum',
  'CI',
  'Domeny',
  'Hurtownia danych',
  'Magazyn',
  'Poczta',
  'Projekty',
  'Sprzedaż',
  'Staging',
  'Szkolenia',
  'Wsparcie klienta',
  'Zakupy',
];

class PreviewGuard {
  PreviewGuard({
    required this.owner,
    Set<String>? guardians,
    Map<String, Set<String>>? shown,
  }) : guardians = guardians ?? {},
       shown = shown ?? {};

  String? owner;
  final Set<String> guardians;

  /// People showing each Vault to the Agent.
  final Map<String, Set<String>> shown;

  PreviewGuard copy() => PreviewGuard(
    owner: owner,
    guardians: {...guardians},
    shown: {
      for (final entry in shown.entries) entry.key: {...entry.value},
    },
  );

  Set<String> get people => {?owner, ...guardians};
}

typedef _Request = ({
  String id,
  String agentId,
  String vaultId,
  String entryId,
  GrantMethod method,
  String reason,
  DateTime at,
});

class GuardiansPreview extends AgentGuardians {
  /// Error state: every preview fails, as when the connection drops.
  bool previewsFail = false;

  GuardiansPreview({
    this.viewerId = 'demo-user',
    bool many = false,
    bool devops = false,
    String? access,
    bool crowd = false,
  }) {
    final everyone = <PreviewPerson>[
      (
        id: 'demo-user',
        name: 'Patryk',
        email: 'patryk@example.com',
        permissions: 0x7fffffff,
      ),
      (
        id: 'demo-ania',
        name: 'Ania Kowalska',
        email: 'ania@example.com',
        permissions: _memberPermissions,
      ),
      (
        id: 'demo-piotr',
        name: many
            ? 'Piotr Konstantynopolitańczykowski-Brzęczyszczykiewicz'
            : 'Piotr Nowak',
        email: 'piotr@example.com',
        permissions: _memberPermissions,
      ),
      (
        id: 'demo-marta',
        name: 'Marta Zielińska',
        email: 'marta@example.com',
        permissions: _memberPermissions,
      ),
      if (devops)
        (
          id: devopsId,
          name: 'Kamil Wójcik',
          email: 'kamil@example.com',
          permissions: _memberPermissions,
        ),
    ];
    if (crowd) {
      everyone.addAll([
        for (final (index, name) in _crowd.indexed)
          (
            id: 'demo-crowd-$index',
            name: name,
            email: 'crowd$index@example.com',
            permissions: _memberPermissions,
          ),
      ]);
    }
    // `team` manages the team without Agent administration; `agentsOwn` has
    // Agent management only: own and guarded Agents.
    int? permissionsFor(PreviewPerson p) => switch (access) {
      'team' =>
        p.permissions |
            Permissions.addUser |
            Permissions.organizationManagement,
      'agentsOwn' =>
        Permissions.vaultCreate |
            Permissions.vaultManage |
            Permissions.agentOwn,
      _ => null,
    };
    people = [
      for (final p in everyone)
        if (p.id == viewerId ? permissionsFor(p) : null case final permissions?)
          (id: p.id, name: p.name, email: p.email, permissions: permissions)
        else
          p,
    ];
    const patryk = {'demo-user'};
    final seeds = <_VaultSeed>[
      (
        'board',
        'Zarząd',
        'lock',
        '#E54645',
        patryk,
        ['Bank firmowy', 'Dokumenty spółki'],
      ),
      (
        'finance',
        'Finanse',
        'payments',
        '#60A5FA',
        patryk,
        ['Fakturownia', 'Biuro rachunkowe'],
      ),
      ('hr', 'Kadry', 'person', '#FFAB87', patryk, ['System płacowy']),
      ('legal', 'Umowy', 'description', '#8A95A6', patryk, ['Autenti']),
      ('private', 'Personal', 'star', '#A78BFA', patryk, ['Kalendarz']),
      (
        'a',
        'Marketing',
        'language',
        '#A78BFA',
        const {'demo-ania'},
        ['Google Ads', 'Mailchimp'],
      ),
      (
        'b',
        'Produkcja',
        'database',
        '#10B981',
        const {'demo-ania', 'demo-piotr', 'demo-marta'},
        ['Stripe', 'Panel hostingu'],
      ),
      (
        'c',
        'Serwery',
        'dns',
        '#60A5FA',
        const {'demo-piotr'},
        ['Grafana', 'Bastion SSH'],
      ),
      if (many)
        for (final (index, name) in _extraVaults.indexed)
          (
            'many-$index',
            name,
            'folder',
            '#8A95A6',
            const {'demo-user', 'demo-ania'},
            const [],
          ),
      if (devops) ...devopsVaults,
    ];
    // Everyone has a private Vault; Patryk's is the seeded "Personal".
    seeds.addAll([
      for (final person in people)
        if (person.id != 'demo-user')
          (
            'personal-${person.id}',
            'Personal',
            'star',
            '#A78BFA',
            {person.id},
            const ['Kalendarz'],
          ),
    ]);
    final date = DateTime.utc(2026, 11, 12, 10);
    vaultPreview
      ..vaults.clear()
      ..records.clear()
      ..payloads.clear()
      ..history.clear();
    for (final (id, name, icon, color, members, entries) in seeds) {
      final vaultId = 'demo-vault-$id';
      vaultMembers[vaultId] = {...members};
      vaultPreview.vaults[vaultId] = VaultEntity(
        id: vaultId,
        name: name,
        icon: icon,
        color: color,
        grantMode: GrantMode.granular,
        createdAt: date,
        updatedAt: date,
        entryCount: 0,
        activeGrantCount: 0,
        memberCount: members.length,
      );
      for (final (index, label) in entries.indexed) {
        vaultPreview.put(
          id: 'entry-$id-$index',
          vaultId: vaultId,
          label: label,
          type: EntryType.credential,
          icon: 'language',
          payload: {
            'v': 2,
            'type': 'CREDENTIAL',
            'username': 'demo@example.com',
            'password': 'Preview-only-example-42!',
          },
        );
      }
    }
    _allVaults.addAll(vaultPreview.vaults);
    _allEntries.addAll(vaultPreview.records);
    Map<String, Set<String>> showing(List<String> userIds) => {
      for (final MapEntry(key: vaultId, value: members) in vaultMembers.entries)
        if (members.intersection(userIds.toSet()) case final people
            when people.isNotEmpty &&
                !vaultId.startsWith('demo-vault-personal-'))
          vaultId: people,
    };
    guards.addAll({
      'demo-agent-personal': PreviewGuard(
        owner: 'demo-user',
        shown: showing(['demo-user']),
      ),
      'demo-agent-shared': PreviewGuard(
        owner: 'demo-ania',
        guardians: {
          'demo-piotr',
          if (crowd)
            for (final index in [0, 1, 2, 3, 4, 5]) 'demo-crowd-$index',
        },
        shown: showing(['demo-ania', 'demo-piotr']),
      ),
      'demo-agent-foreign': PreviewGuard(
        owner: 'demo-piotr',
        shown: showing(['demo-piotr']),
      ),
      for (final id in ['demo-agent-reports', 'demo-agent-marta'])
        id: PreviewGuard(owner: 'demo-marta', shown: showing(['demo-marta'])),
      if (devops)
        for (final (id, _, _, vaults, _, piotr) in devopsAgents)
          'demo-agent-$id': PreviewGuard(
            owner: devopsId,
            guardians: {if (piotr) 'demo-piotr'},
            shown: {
              for (final vault in vaults)
                'demo-vault-$vault': {
                  devopsId,
                  if (piotr && vault == 'k8s') 'demo-piotr',
                },
            },
          ),
    });
    activity = GuardiansActivity(this, many: many, devops: devops);
    _enterVaults();
  }

  late final List<PreviewPerson> people;
  late final GuardiansActivity activity;
  String viewerId;
  final vaultMembers = <String, Set<String>>{};
  final guards = <String, PreviewGuard>{};
  final _allVaults = <String, VaultEntity>{};
  final _allEntries = <String, EntryEntity>{};
  Set<String> _hideOnApproval = const {};
  final _deactivating = <String>{};

  PreviewPerson get viewer => people.firstWhere((p) => p.id == viewerId);

  GuardianPerson? person(String? id) {
    final match = people.where((p) => p.id == id).firstOrNull;
    return match == null ? null : (id: match.id, name: match.name);
  }

  Iterable<String> _vaultsOf(String userId) => vaultMembers.entries
      .where((entry) => entry.value.contains(userId))
      .map((entry) => entry.key);

  String vaultName(String id) => _allVaults[id]?.name ?? '';
  String entryName(String? id) => _allEntries[id]?.label ?? '';

  /// Takes over Vaults and Entries the current person created in the real
  /// screens. A new Vault is visible to every Agent its creator owns, not to
  /// those the creator only guards.
  void collect() {
    for (final vault in vaultPreview.vaults.values) {
      if (_allVaults.containsKey(vault.id)) {
        _allVaults[vault.id] = vault;
        continue;
      }
      _allVaults[vault.id] = vault;
      vaultMembers[vault.id] = {viewerId};
      for (final guard in guards.values) {
        if (guard.owner == viewerId) {
          guard.shown[vault.id] = {viewerId};
        }
      }
    }
    _allEntries.addAll(vaultPreview.records);
  }

  void _enterVaults() {
    final mine = _vaultsOf(viewerId).toSet();
    vaultPreview.vaults
      ..clear()
      ..addAll({
        for (final vault in _allVaults.values)
          if (mine.contains(vault.id)) vault.id: vault,
      });
    vaultPreview.records
      ..clear()
      ..addAll({
        for (final entry in _allEntries.values)
          if (mine.contains(entry.vaultId)) entry.id: entry,
      });
  }

  /// Signs in another person without losing what earlier people changed.
  Future<void> switchTo(String userId) async {
    collect();
    viewerId = userId;
    _enterVaults();
    previewViewer = viewer;
    final auth = getIt<AuthBloc>() as PreviewAuth..switchViewer();
    final session = auth.state as AuthAuthenticated;
    getIt<NotificationCenterCubit>().reset();
    await getIt<VaultListCubit>().loadVaults(session.privateKey);
    await getIt<AgentsCubit>().refresh(ensureFresh: true);
    await getIt<PendingGrantsCubit>().refresh(ensureFresh: true);
    await getIt<NotificationCenterCubit>().load();
    await getIt<DashboardCubit>().load();
    notifyListeners();
  }

  @override
  GuardianPerson get me => person(viewerId)!;
  List<GuardianPerson> get members => [
    for (final p in people) (id: p.id, name: p.name),
  ];

  @override
  Future<List<GuardianPerson>> candidates(
    String agentId, {
    required bool owner,
  }) async {
    final guard = guards[agentId];
    return [
      for (final person in members)
        if (owner
            ? person.id != guard?.owner
            : person.id != guard?.owner &&
                  !(guard?.guardians.contains(person.id) ?? false))
          person,
    ];
  }

  @override
  bool get isAdministrator => viewerId == 'demo-user';

  /// Same permission as rotation in the web panel.
  bool get canRotate => (viewer.permissions & Permissions.vaultManage) != 0;
  @override
  List<VaultEntity> get myVaults {
    collect();
    return [for (final id in _vaultsOf(viewerId)) _allVaults[id]!]
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
  }

  @override
  bool hasVault(String vaultId) =>
      vaultMembers[vaultId]?.contains(viewerId) ?? false;
  bool isVaultVisible(String agentId, String vaultId) =>
      activity.isActive(agentId) &&
      !_deactivating.contains(agentId) &&
      (guards[agentId]?.shown[vaultId]?.isNotEmpty ?? false);

  @override
  bool canGrant(String agentId, {String? vaultId}) =>
      _guards(agentId) &&
      (vaultId == null ? _vaultsOf(viewerId) : [vaultId]).any(
        (id) => hasVault(id) && isVaultVisible(agentId, id),
      );

  bool _guards(String agentId) =>
      guards[agentId]?.people.contains(viewerId) ?? false;

  @override
  Future<int> nextOwnerVaultCount(String agentId, String userId) async {
    final guard = guards[agentId]!;
    return guard.shown.entries
        .where(
          (entry) =>
              entry.value.contains(userId) ||
              (guard.owner != viewerId &&
                  entry.value.contains(guard.owner) &&
                  vaultMembers[entry.key]!.contains(userId)),
        )
        .length;
  }

  /// Owner and guardians who are in the Vault the Agent asks about.
  Set<String> recipients(String agentId, String vaultId) =>
      isVaultVisible(agentId, vaultId)
      ? guards[agentId]!.people.intersection(vaultMembers[vaultId] ?? const {})
      : const {};

  /// Other Vault members meet the Agent only through its access there.
  bool seesAgent(String agentId) => isAdministrator || _guards(agentId);

  @override
  AgentGuardianship of(String agentId) {
    final guard = guards[agentId] ?? PreviewGuard(owner: null);
    final others = <String, int>{};
    for (final MapEntry(key: vaultId, value: showing) in guard.shown.entries) {
      if (hasVault(vaultId)) continue;
      for (final id in showing) {
        others.update(id, (count) => count + 1, ifAbsent: () => 1);
      }
    }
    return AgentGuardianship(
      owner: person(guard.owner),
      guardians: [for (final id in guard.guardians) ?person(id)],
      isOwner: guard.owner == viewerId,
      isGuardian: guard.guardians.contains(viewerId),
      isAdministrator: isAdministrator,
      vaults: [
        for (final vault in myVaults)
          GuardedVault(
            vault: vault,
            shownByMe: guard.shown[vault.id]?.contains(viewerId) ?? false,
            shownByOthers: [
              for (final id in guard.shown[vault.id] ?? const <String>{})
                if (id != viewerId) ?person(id),
            ],
            accessCount: activity.accessCount(agentId, vault.id),
          ),
      ],
      otherVaults: [
        for (final entry in others.entries)
          if (person(entry.key) case final person?)
            (person: person, count: entry.value),
      ],
    );
  }

  @override
  Future<List<({Agent agent, GuardedVault vault})>> agentsForVault(
    String vaultId,
  ) async => [
    for (final agent in activity.agents)
      if (agent.isActive && _guards(agent.agentId))
        (
          agent: agent,
          vault: of(
            agent.agentId,
          ).vaults.firstWhere((item) => item.vault.id == vaultId),
        ),
  ];

  @override
  List<({Agent agent, bool isOwner})> agentsOf(String userId) => [
    for (final agent in ownedBy(userId)) (agent: agent, isOwner: true),
    for (final agent in activity.agents)
      if (guards[agent.agentId]?.guardians.contains(userId) ?? false)
        (agent: agent, isOwner: false),
  ];

  int personOnlyVaultCount(String userId) => vaultMembers.values
      .where((members) => members.length == 1 && members.contains(userId))
      .length;

  List<Agent> ownedBy(String userId) => [
    for (final agent in activity.agents)
      if (guards[agent.agentId]?.owner == userId) agent,
  ];

  @override
  GuardianPerson? pairedBy(String agentId) => person(guards[agentId]?.owner);

  @override
  void hideOnApproval(Set<String> vaultIds) => _hideOnApproval = vaultIds;

  @override
  Set<String> takeHiddenOnApproval() => _hideOnApproval;

  /// The approver becomes the owner and shows every Vault not hidden before.
  ///
  /// An Agent a member paired keeps that member as its owner, showing all
  /// their Vaults; the approver's choice applies only to the approver's own.
  void approved(String agentId) {
    final owner = guards[agentId]?.owner ?? viewerId;
    guards[agentId] = PreviewGuard(
      owner: owner,
      shown: {
        for (final MapEntry(key: vaultId, value: members)
            in vaultMembers.entries)
          if (members.contains(owner) &&
              (owner != viewerId || !_hideOnApproval.contains(vaultId)))
            vaultId: {owner},
      },
    );
    _hideOnApproval = const {};
    notifyListeners();
  }

  Set<(String agentId, String vaultId)> get _visible => {
    for (final MapEntry(key: agentId, value: guard) in guards.entries)
      for (final vaultId in guard.shown.keys)
        if (isVaultVisible(agentId, vaultId)) (agentId, vaultId),
  };

  /// Applies [change], revokes access in Vaults nobody shows any more and
  /// recommends their rotation: seeing a Vault already gave the Agent its keys.
  RevokedAccess _apply(void Function() change, {required bool dryRun}) {
    if (dryRun && previewsFail) {
      throw const AgentsException(AgentsErrorKind.networkError);
    }
    final before = {
      for (final entry in guards.entries) entry.key: entry.value.copy(),
    };
    final members = {
      for (final entry in vaultMembers.entries) entry.key: {...entry.value},
    };
    final visible = _visible;
    change();
    for (final guard in guards.values) {
      guard.shown.updateAll(
        (vaultId, showing) => showing
            .intersection(guard.people)
            .intersection(vaultMembers[vaultId]!),
      );
    }
    // A Vault whose last member leaves is gone, so its access is not counted.
    final gone = {
      for (final MapEntry(key: vaultId, value: people) in vaultMembers.entries)
        if (people.isEmpty) vaultId,
    };
    final cut = [
      for (final grant in activity.uncovered())
        if (!gone.contains(grant.vaultId)) grant,
    ];
    final lost = {
      for (final item in visible.difference(_visible))
        if (!gone.contains(item.$2)) item,
    };
    final own = [
      for (final grant in cut)
        if (members[grant.vaultId]!.contains(viewerId)) grant,
    ];
    final result = (
      names: [for (final grant in own) entryName(grant.entryId)],
      foreign: cut.length - own.length,
      foreignVaults: {
        for (final grant in cut)
          if (!own.contains(grant)) grant.vaultId,
      }.length,
      byAgent: [
        for (final agentId in {for (final grant in cut) grant.agentId!})
          (
            agentId: agentId,
            names: [
              for (final grant in own)
                if (grant.agentId == agentId) entryName(grant.entryId),
            ],
            foreign: cut
                .where(
                  (grant) => grant.agentId == agentId && !own.contains(grant),
                )
                .length,
          ),
      ],
      hiddenVaults: [
        for (final id in {for (final (_, vaultId) in lost) vaultId})
          if (members[id]!.contains(viewerId)) _allVaults[id]!,
      ],
    );
    if (dryRun) {
      guards
        ..clear()
        ..addAll(before);
      vaultMembers
        ..clear()
        ..addAll(members);
    } else {
      activity
        ..revokeUncovered(activity.uncovered())
        ..recommendRotation(lost);
      for (final vaultId in gone) {
        vaultMembers.remove(vaultId);
        _allVaults.remove(vaultId);
      }
      notifyListeners();
    }
    return result;
  }

  void _hide(PreviewGuard guard, Set<String> vaultIds) {
    for (final id in vaultIds) {
      guard.shown[id]?.remove(viewerId);
    }
  }

  @override
  Future<RevokedAccess> setVaultShown(
    String agentId,
    String vaultId,
    bool shown, {
    bool dryRun = false,
  }) async => _apply(() {
    final showing = guards[agentId]!.shown.putIfAbsent(vaultId, () => {});
    shown ? showing.add(viewerId) : showing.remove(viewerId);
  }, dryRun: dryRun);

  @override
  Future<RevokedAccess> addGuardians(
    String agentId,
    List<String> userIds, {
    Set<String> hiddenVaultIds = const {},
    bool dryRun = false,
  }) async => _apply(() {
    final guard = guards[agentId]!;
    _hide(guard, hiddenVaultIds);
    guard.guardians.addAll(userIds);
  }, dryRun: dryRun);

  @override
  Future<RevokedAccess> removeGuardian(
    String agentId,
    String userId, {
    bool dryRun = false,
  }) async =>
      _apply(() => guards[agentId]!.guardians.remove(userId), dryRun: dryRun);

  @override
  Future<RevokedAccess> handOver(
    String agentId,
    String userId, {
    Set<String> hiddenVaultIds = const {},
    bool dryRun = false,
  }) async => _apply(() {
    final guard = guards[agentId]!;
    _hide(guard, hiddenVaultIds);
    guard.guardians
      ..remove(userId)
      ..addAll([?guard.owner]);
    guard.owner = userId;
  }, dryRun: dryRun);

  @override
  Future<RevokedAccess> reassignOwner(
    String agentId,
    String userId, {
    bool dryRun = false,
  }) async =>
      _apply(() => _replaceOwner(guards[agentId]!, userId), dryRun: dryRun);

  void _replaceOwner(PreviewGuard guard, String userId) {
    for (final MapEntry(key: vaultId, value: showing) in guard.shown.entries) {
      if (showing.contains(guard.owner) &&
          vaultMembers[vaultId]!.contains(userId)) {
        showing.add(userId);
      }
    }
    guard
      ..guardians.remove(userId)
      ..owner = userId;
  }

  void deactivate(String agentId) {
    _apply(() => _deactivating.add(agentId), dryRun: false);
    _deactivating.clear();
    activity.markDeactivated(agentId);
  }

  @override
  Future<MemberRemovalPreview> previewMemberRemoval(
    String userId,
    Map<String, String> successors,
  ) async {
    final revoked = await _removeMember(userId, successors, dryRun: true);
    return (
      revoked: revoked,
      deletedVaultCount: personOnlyVaultCount(userId),
      ownedAgents: [
        for (final agent in ownedBy(userId))
          (
            agent: agent,
            revokedCount: [
              for (final item in revoked.byAgent)
                if (item.agentId == agent.agentId)
                  item.names.length + item.foreign,
            ].fold(0, (sum, count) => sum + count),
          ),
      ],
      ownerCandidates: [
        for (final person in members)
          if (person.id != userId) person,
      ],
    );
  }

  @override
  Future<void> removeMember(String userId, Map<String, String> successors) =>
      _removeMember(userId, successors);

  Future<RevokedAccess> _removeMember(
    String userId,
    Map<String, String> successors, {
    bool dryRun = false,
  }) async {
    final owned = [
      for (final agent in ownedBy(userId))
        if (!agent.isDeactivated) agent.agentId,
    ];
    final deleted = {
      for (final agent in ownedBy(userId))
        if (agent.isDeactivated) agent.agentId,
    };
    final result = _apply(() {
      for (final entry in guards.entries) {
        final guard = entry.value;
        if (deleted.contains(entry.key)) continue;
        if (guard.owner == userId) {
          if (successors[entry.key] case final successor?) {
            _replaceOwner(guard, successor);
          } else {
            guard.owner = null;
            _deactivating.add(entry.key);
          }
        }
        guard.guardians.remove(userId);
      }
      for (final members in vaultMembers.values) {
        members.remove(userId);
      }
    }, dryRun: dryRun);
    _deactivating.clear();
    if (dryRun) return result;
    for (final agentId in owned) {
      if (successors[agentId] == null) activity.markDeactivated(agentId);
    }
    for (final agentId in deleted) {
      guards.remove(agentId);
      activity.deleteAgent(agentId);
    }
    people.removeWhere((person) => person.id == userId);
    _syncSettings();
    notifyListeners();
    return result;
  }

  void _syncSettings() {
    final settings = getIt<SettingsRepository>() as MemorySettingsRepository;
    settings.members
      ..clear()
      ..addAll([
        for (final person in people)
          OrganizationMember(
            userId: person.id,
            displayName: person.name,
            email: person.email,
            publicKey: null,
            roles: [
              settings.roles.firstWhere(
                (role) =>
                    role.id ==
                    (person.id == 'demo-user' ? 'role-admin' : 'role-user'),
              ),
            ],
            effectivePermissions: person.permissions,
            isOwner: person.id == 'demo-user',
            joinedAt: DateTime.utc(2026, 9, 12),
            status: 'Active',
          ),
      ]);
  }
}

/// Agents, access and Inbox of the shared organization, projected for the
/// signed-in person.
class GuardiansActivity extends ActivityPreviewStore {
  GuardiansActivity(this.guardians, {bool many = false, bool devops = false}) {
    final now = DateTime.now();
    Agent agent(
      String id,
      String name,
      String? icon, {
      String type = 'other',
      String? color,
      String? host,
      AgentStatus status = AgentStatus.active,
    }) => Agent(
      agentId: 'demo-agent-$id',
      name: name,
      type: type,
      iconKey: icon,
      iconColor: color,
      status: status,
      publicKeyPrefix: 'DEMO0000',
      publicKeySuffix: 'A12345',
      publicKey: 'synthetic-public-key-$id',
      createdAt: now.subtract(const Duration(days: 12)),
      enrolledAt: status == AgentStatus.active
          ? now.subtract(const Duration(days: 12))
          : null,
      lastHostname: host ?? '$id-mac',
      lastIp: '192.0.2.14',
      keyProtection: AgentKeyProtection.hardened,
    );
    agents
      ..clear()
      ..addAll([
        agent(
          'personal',
          many
              ? 'Asystent Patryka do spraw finansów, umów i korespondencji'
              : 'Asystent Patryka',
          'assistant',
        ),
        agent('shared', 'Asystent wdrożeń', 'terminal'),
        agent('foreign', 'Monitoring', 'dns'),
        agent(
          'reports',
          'Raporty tygodniowe',
          'cloud',
          type: 'claudeCode',
          color: '#A78BFA',
        ),
        agent('marta', 'Asystent Marty', null, type: 'claudeCode'),
        agent(
          'pending',
          'Nocne kopie',
          null,
          host: 'build-runner-07',
          status: AgentStatus.pending,
        ),
      ]);
    grants.clear();
    pending.clear();
    notifications.clear();
    logs.clear();
    for (final (id, agentId, entry, hours, by, method, reason) in [
      (
        'board',
        'personal',
        'board-0',
        26,
        'user',
        GrantMethod.inject,
        'Pobranie wyciągu za listopad.',
      ),
      (
        'finance',
        'personal',
        'finance-0',
        5,
        'user',
        GrantMethod.inject,
        'Wystawienie faktury.',
      ),
      (
        'ads',
        'shared',
        'a-0',
        30,
        'ania',
        GrantMethod.exec,
        'Pobranie wyników kampanii.',
      ),
      (
        'stripe',
        'shared',
        'b-0',
        4,
        'piotr',
        GrantMethod.exec,
        'Sprawdzenie webhooków po wdrożeniu.',
      ),
      (
        'grafana',
        'shared',
        'c-0',
        50,
        'piotr',
        GrantMethod.exec,
        'Odczyt wykresów po wdrożeniu.',
      ),
      (
        'bastion',
        'foreign',
        'c-1',
        90,
        'piotr',
        GrantMethod.exec,
        'Kontrola miejsca na dyskach.',
      ),
      (
        'weekly',
        'reports',
        'b-0',
        70,
        'marta',
        GrantMethod.exec,
        'Raport przychodów.',
      ),
    ]) {
      _grant(
        'demo-access-$id',
        'demo-agent-$agentId',
        'demo-vault-${entry.split('-').first}',
        'entry-$entry',
        'demo-$by',
        now.subtract(Duration(hours: hours)),
        methods: [method],
        reason: reason,
      );
    }
    for (final (id, entry, minutes, method, reason) in [
      (
        'request-a',
        'a-1',
        3,
        GrantMethod.exec,
        'Wysyłka informacji o nowej wersji.',
      ),
      (
        'request-b',
        'b-1',
        6,
        GrantMethod.inject,
        'Restart usługi po wdrożeniu.',
      ),
      ('request-c', 'c-1', 9, GrantMethod.exec, 'Sprawdzenie logów wdrożenia.'),
    ]) {
      _requests.add((
        id: 'demo-access-$id',
        agentId: 'demo-agent-shared',
        vaultId: 'demo-vault-${entry.split('-').first}',
        entryId: 'entry-$entry',
        method: method,
        reason: reason,
        at: now.subtract(Duration(minutes: minutes)),
      ));
    }
    if (devops) _seedDevops(agent, now);
  }

  void _seedDevops(
    Agent Function(String id, String name, String? icon, {AgentStatus status})
    agent,
    DateTime now,
  ) {
    for (final (id, name, icon, _, status, _) in devopsAgents) {
      agents.add(
        agent(
          id,
          name,
          icon,
          status: switch (status) {
            'pending' => AgentStatus.pending,
            'deactivated' => AgentStatus.deactivated,
            _ => AgentStatus.active,
          },
        ),
      );
    }
    for (final (id, agentId, entry, minutes, method, reason) in devopsAccess) {
      final vaultId = 'demo-vault-${entry.split('-').first}';
      final at = now.subtract(Duration(minutes: minutes));
      if (id.startsWith('request-')) {
        _requests.add((
          id: 'demo-access-$id',
          agentId: 'demo-agent-$agentId',
          vaultId: vaultId,
          entryId: 'entry-$entry',
          method: method,
          reason: reason,
          at: at,
        ));
      } else {
        _grant(
          'demo-access-$id',
          'demo-agent-$agentId',
          vaultId,
          'entry-$entry',
          devopsId,
          at,
          methods: [method],
          reason: reason,
        );
      }
    }
  }

  final GuardiansPreview guardians;
  final _requests = <_Request>[];
  final _updates = <String, List<InboxNotification>>{};
  final _read = <String, Set<String>>{};

  /// One open recommendation per person and Agent.
  final _rotations =
      <
        (String userId, String agentId),
        ({Set<String> vaultIds, DateTime at})
      >{};
  var _sequence = 0;

  Set<String> get _readByMe => _read.putIfAbsent(guardians.viewerId, () => {});

  Agent? _agent(String id) =>
      agents.where((agent) => agent.agentId == id).firstOrNull;

  bool isActive(String agentId) => _agent(agentId)?.isActive ?? false;

  int accessCount(String agentId, String vaultId) =>
      _active(agentId).where((grant) => grant.vaultId == vaultId).length;

  Iterable<Grant> _active(String agentId) => grants.where(
    (grant) => grant.agentId == agentId && grant.status == GrantStatus.active,
  );

  /// Active access in Vaults that nobody shows to the Agent.
  List<Grant> uncovered() => [
    for (final grant in grants)
      if (grant.status == GrantStatus.active &&
          !guardians.isVaultVisible(grant.agentId!, grant.vaultId))
        grant,
  ];

  /// Revokes [cut] and drops requests nobody can decide.
  void revokeUncovered(List<Grant> cut) {
    for (final grant in cut) {
      _setStatus(grant, GrantStatus.revoked);
    }
    _requests.removeWhere(
      (request) =>
          guardians.recipients(request.agentId, request.vaultId).isEmpty,
    );
  }

  static String _rotationId(String userId, String agentId) =>
      'rotation-$userId-$agentId';

  /// Every member of the Vault sees the recommendation.
  void recommendRotation(Set<(String agentId, String vaultId)> lost) {
    for (final (agentId, vaultId) in lost) {
      for (final userId in guardians.vaultMembers[vaultId]!) {
        _rotations[(userId, agentId)] = (
          vaultIds: {...?_rotations[(userId, agentId)]?.vaultIds, vaultId},
          at: DateTime.now(),
        );
        _read[userId]?.remove(_rotationId(userId, agentId));
      }
    }
  }

  void _notify(String userId, InboxNotification Function(String id) build) =>
      _updates
          .putIfAbsent(userId, () => [])
          .insert(0, build('update-${++_sequence}'));

  void deleteAgent(String agentId) {
    agents.removeWhere((agent) => agent.agentId == agentId);
    grants.removeWhere((grant) => grant.agentId == agentId);
  }

  void markDeactivated(String agentId) => _replaceAgent(
    agents.indexWhere((agent) => agent.agentId == agentId),
    AgentStatus.deactivated,
  );

  void _replaceAgent(
    int index,
    AgentStatus status, {
    String? name,
    String? type,
    String? iconKey,
    String? iconColor,
  }) {
    final old = agents[index];
    agents[index] = Agent(
      agentId: old.agentId,
      name: name ?? old.name,
      type: type ?? old.type,
      description: old.description,
      iconKey: iconKey ?? old.iconKey,
      iconColor: iconColor ?? old.iconColor,
      status: status,
      publicKeyPrefix: old.publicKeyPrefix,
      publicKeySuffix: old.publicKeySuffix,
      publicKey: old.publicKey,
      createdAt: old.createdAt,
      enrolledAt: old.enrolledAt ?? DateTime.now(),
      lastHostname: old.lastHostname,
      lastIp: old.lastIp,
      keyProtection: old.keyProtection,
    );
  }

  void _grant(
    String id,
    String agentId,
    String vaultId,
    String? entryId,
    String by,
    DateTime at, {
    GrantScope scope = GrantScope.granular,
    GrantLimit limit = const GrantLifetime(),
    List<GrantMethod> methods = const [GrantMethod.inject],
    GrantStatus status = GrantStatus.active,
    String? reason,
  }) {
    final name = guardians.person(by)?.name;
    final agent = _agent(agentId)!;
    grants.insert(
      0,
      Grant(
        id: id,
        vaultId: vaultId,
        agentId: agentId,
        agentName: agent.name,
        agentIconKey: agent.iconKey,
        agentIconColor: agent.iconColor,
        vaultName: guardians.vaultName(vaultId),
        entryId: entryId,
        entryLabel: entryId == null ? null : guardians.entryName(entryId),
        scope: scope,
        status: status,
        createdAt: at,
        methods: methods,
        expiresAt: limit is GrantExpiry ? limit.expiresAt : null,
        queryLimit: limit is GrantUseLimit ? limit.maxUses : null,
        queryCount: 0,
        createdBy: by,
        createdByName: name,
        approvedByName: name,
        deniedByName: status == GrantStatus.denied ? name : null,
        reason: reason,
        recipientAgentKeyVersion: 1,
        agentAccessEpoch: 1,
      ),
    );
  }

  void _setStatus(Grant grant, GrantStatus status) {
    grants[grants.indexOf(grant)] = _copy(
      grant,
      status: status,
      revokedByName: guardians.me.name,
    );
  }

  Grant _copy(
    Grant g, {
    GrantStatus? status,
    String? revokedByName,
    bool named = true,
    bool canRevoke = false,
    bool canGrantAgain = false,
  }) => Grant(
    id: g.id,
    vaultId: g.vaultId,
    agentId: g.agentId,
    agentName: _agent(g.agentId!)?.name,
    agentIconKey: g.agentIconKey,
    agentIconColor: g.agentIconColor,
    vaultName: named ? g.vaultName : null,
    entryId: named ? g.entryId : null,
    entryLabel: named ? g.entryLabel : null,
    scope: g.scope,
    status: status ?? g.status,
    createdAt: g.createdAt,
    methods: g.methods,
    expiresAt: g.expiresAt,
    queryLimit: g.queryLimit,
    queryCount: g.queryCount,
    createdBy: g.createdBy,
    createdByName: g.createdByName,
    approvedByName: g.approvedByName,
    deniedByName: g.deniedByName,
    revokedByName: revokedByName ?? g.revokedByName,
    reason: named ? g.reason : null,
    canRevoke: canRevoke,
    canGrantAgain: canGrantAgain,
    recipientAgentKeyVersion: 1,
    agentAccessEpoch: 1,
  );

  /// Names and actions exist only in Vaults the person belongs to.
  Grant _project(Grant grant) {
    final agentId = grant.agentId!;
    final inVault = guardians.hasVault(grant.vaultId);
    return _copy(
      grant,
      named: inVault,
      canRevoke: inVault && grant.status == GrantStatus.active,
      canGrantAgain:
          grant.status.isTerminal &&
          guardians.canGrant(agentId, vaultId: grant.vaultId),
    );
  }

  @override
  Future<List<Agent>> listAgents() async => [
    for (final agent in agents)
      if (agent.isPending
          ? guardians.isAdministrator
          : guardians.seesAgent(agent.agentId))
        agent,
  ];

  @override
  Future<void> approveAgent(
    String agentId, {
    String? name,
    String? type,
    String? iconKey,
    String? iconColor,
  }) async {
    _replaceAgent(
      agents.indexWhere((agent) => agent.agentId == agentId),
      AgentStatus.active,
      name: name,
      type: type,
      iconKey: iconKey,
      iconColor: iconColor,
    );
    guardians.approved(agentId);
  }

  @override
  Future<void> deactivateAgent(String agentId) async {
    if (_agent(agentId)!.isPending) {
      agents.removeWhere((agent) => agent.agentId == agentId);
    } else {
      guardians.deactivate(agentId);
    }
  }

  @override
  Future<void> reactivateAgent(String agentId) async => _replaceAgent(
    agents.indexWhere((agent) => agent.agentId == agentId),
    AgentStatus.active,
  );

  @override
  Future<GrantListPage> listOrgGrants({
    String? status,
    String? agentId,
    String? vaultId,
    String? entryId,
    String? query,
    String? cursor,
    int pageSize = 50,
  }) async {
    final projected = [
      for (final grant in grants)
        if ((agentId == null
                ? guardians.hasVault(grant.vaultId)
                : grant.agentId == agentId) &&
            (status == null || grant.status.name == status) &&
            (vaultId == null || grant.vaultId == vaultId) &&
            (entryId == null || grant.entryId == entryId))
          _project(grant),
    ];
    final needle = query?.toLowerCase();
    return GrantListPage(
      grants: [
        for (final grant in projected)
          if (needle == null ||
              '${grant.agentName} ${grant.entryLabel} ${grant.vaultName}'
                  .toLowerCase()
                  .contains(needle))
            grant,
      ],
    );
  }

  @override
  Future<Grant> getGrant(String vaultId, String grantId) async =>
      _project(grants.firstWhere((grant) => grant.id == grantId));

  @override
  Future<void> revokeGrant(String vaultId, String grantId) async => _setStatus(
    grants.firstWhere((grant) => grant.id == grantId),
    GrantStatus.revoked,
  );

  Iterable<_Request> get _myRequests => _requests.where(
    (request) => guardians
        .recipients(request.agentId, request.vaultId)
        .contains(guardians.viewerId),
  );

  @override
  Future<List<PendingGrant>> listPendingGrants() async => [
    for (final request in _myRequests)
      PendingGrant(
        grantId: request.id,
        vaultId: request.vaultId,
        agentId: request.agentId,
        entryId: request.entryId,
        agentPublicKey: 'synthetic-public-key',
        encryptedReason: null,
        agentName: _agent(request.agentId)?.name,
        vaultName: guardians.vaultName(request.vaultId),
        entryLabel: guardians.entryName(request.entryId),
        createdAt: request.at,
        requestedMethods: [request.method],
        recipientAgentKeyVersion: 1,
        agentKeyProtection: AgentKeyProtection.hardened,
      ),
  ];

  String reasonOf(String grantId) =>
      _requests.where((r) => r.id == grantId).firstOrNull?.reason ?? '';

  /// The first decision closes the request for every recipient.
  void _decide(
    String grantId,
    GrantStatus status, {
    GrantLimit limit = const GrantLifetime(),
    List<GrantMethod> methods = const [GrantMethod.inject],
  }) {
    final request = _requests.where((r) => r.id == grantId).firstOrNull;
    if (request == null) return;
    final recipients = guardians.recipients(request.agentId, request.vaultId);
    _requests.remove(request);
    _grant(
      request.id,
      request.agentId,
      request.vaultId,
      request.entryId,
      guardians.viewerId,
      DateTime.now(),
      limit: limit,
      methods: methods,
      status: status,
      reason: request.reason,
    );
    // Stands in for the live update the backend sends after a decision.
    Timer(
      const Duration(milliseconds: 600),
      () => getIt<NotificationCenterCubit>().refreshSummary(),
    );
    for (final userId in recipients) {
      _notify(
        userId,
        (id) => _item(
          id: id,
          type: status == GrantStatus.active
              ? 'grant_approved'
              : 'grant_denied',
          subjectId: request.id,
          agentId: request.agentId,
          vaultId: request.vaultId,
          entryId: request.entryId,
          reason: request.reason,
          at: DateTime.now(),
          actor: guardians.me.name,
          method: request.method,
        ),
      );
    }
  }

  InboxNotification _item({
    required String id,
    required String type,
    required String subjectId,
    required String agentId,
    required DateTime at,
    String? vaultId,
    String? entryId,
    String? reason,
    String? actor,
    GrantMethod? method,
    String? rotationVaults,
    bool open = false,
  }) {
    final agent = _agent(agentId);
    return InboxNotification(
      id: id,
      subjectId: subjectId,
      type: type,
      titleKey: type,
      category: open
          ? NotificationCategory.actionRequired
          : NotificationCategory.update,
      actionState: open
          ? NotificationActionState.pending
          : NotificationActionState.none,
      occurredAt: at,
      readAt: _readByMe.contains(id) ? at : null,
      metadata: {
        'agentId': agentId,
        'agentName': ?agent?.name,
        'agentIconKey': ?agent?.iconKey,
        'agentIconColor': ?agent?.iconColor,
        'agentType': ?agent?.type,
        'grantId': subjectId,
        'grantType': 'granular',
        'methods': ?method?.wireName,
        'rotationVaults': ?rotationVaults,
        'vaultId': ?vaultId,
        if (vaultId != null) 'vaultName': guardians.vaultName(vaultId),
        'entryId': ?entryId,
        if (entryId != null) ...{
          'entryLabel': guardians.entryName(entryId),
          'entryUsername': 'demo@example.com',
        },
        'reason': ?reason,
        'actorName': ?actor,
        'host': ?agent?.lastHostname,
        'ip': '192.0.2.14',
        'keyHint': 'DEMO0000…A12345',
      },
    );
  }

  List<InboxNotification> get _inbox => [
    if (guardians.isAdministrator)
      for (final agent in agents)
        if (agent.isPending)
          _item(
            id: 'pending-${agent.agentId}',
            type: 'agent_pending',
            subjectId: agent.agentId,
            agentId: agent.agentId,
            at: DateTime.now().subtract(const Duration(minutes: 2)),
            open: true,
          ),
    for (final request in _myRequests)
      _item(
        id: 'pending-${request.id}',
        type: 'grant_pending',
        subjectId: request.id,
        agentId: request.agentId,
        vaultId: request.vaultId,
        entryId: request.entryId,
        reason: request.reason,
        method: request.method,
        at: request.at,
        open: true,
      ),
    for (final MapEntry(key: (userId, agentId), value: rotation)
        in _rotations.entries)
      if (userId == guardians.viewerId)
        _item(
          id: _rotationId(userId, agentId),
          type: 'key_rotation_required',
          subjectId: agentId,
          agentId: agentId,
          at: rotation.at,
          // Like the server summary: three names, then "+N".
          rotationVaults: [
            rotation.vaultIds.take(3).map(guardians.vaultName).join(', '),
            if (rotation.vaultIds.length > 3)
              '+${rotation.vaultIds.length - 3}',
          ].join('\u00A0'),
          open: guardians.canRotate,
        ),
    ...?_updates[guardians.viewerId],
  ];

  @override
  Future<NotificationPage> list({String? cursor}) async =>
      NotificationPage(items: _inbox);
  @override
  Future<NotificationSummary> summary() async {
    final inbox = _inbox;
    return NotificationSummary(
      unreadCount: inbox.where((item) => !_readByMe.contains(item.id)).length,
      pendingActionCount: inbox.where((item) => item.isOpenAction).length,
    );
  }

  @override
  Future<void> markRead(String id) async => _readByMe.add(id);
  @override
  Future<void> markAllRead() async =>
      _readByMe.addAll(_inbox.map((item) => item.id));

  @override
  Future<void> approveGrant({
    required PendingGrant grant,
    required core.SecretKeyHandle privateKey,
    required GrantLimit limit,
    required List<GrantMethod> methods,
    required List<String> fieldIds,
    required String reviewedEntryRevision,
  }) async => _decide(
    grant.grantId,
    GrantStatus.active,
    limit: limit,
    methods: methods,
  );

  @override
  Future<void> denyGrant({required PendingGrant grant}) async =>
      _decide(grant.grantId, GrantStatus.denied);

  void _createAccess(
    String agentId,
    String vaultId,
    String? entryId,
    GrantScope scope,
    GrantLimit limit,
    List<GrantMethod> methods,
  ) => _grant(
    'grant-local-${++_sequence}',
    agentId,
    vaultId,
    entryId,
    guardians.viewerId,
    DateTime.now(),
    scope: scope,
    limit: limit,
    methods: methods,
  );

  @override
  Future<void> createFullGrant({
    required String vaultId,
    required String agentId,
    required String agentPublicKey,
    required String agentKeySuiteId,
    required int recipientKeyVersion,
    required int agentAccessEpoch,
    required core.SecretKeyHandle privateKey,
    required GrantLimit limit,
    required List<GrantMethod> methods,
  }) async =>
      _createAccess(agentId, vaultId, null, GrantScope.full, limit, methods);

  @override
  Future<void> createGranularGrant({
    required String vaultId,
    required String entryId,
    List<String>? selectedFieldIds,
    required String agentId,
    required String agentPublicKey,
    required String agentKeySuiteId,
    required int recipientKeyVersion,
    required int agentAccessEpoch,
    required core.SecretKeyHandle privateKey,
    required GrantLimit limit,
    required List<GrantMethod> methods,
  }) async => _createAccess(
    agentId,
    vaultId,
    entryId,
    GrantScope.granular,
    limit,
    methods,
  );

  @override
  Future<void> createScriptExecutionGrant({
    required String vaultId,
    required String scriptEntryId,
    required String agentId,
    required String agentPublicKey,
    required String agentKeySuiteId,
    required int recipientKeyVersion,
    required int agentAccessEpoch,
    required core.SecretKeyHandle privateKey,
    required GrantLimit limit,
  }) async => _createAccess(
    agentId,
    vaultId,
    scriptEntryId,
    GrantScope.scriptExecution,
    limit,
    const [GrantMethod.exec],
  );
}

class _GuardianVaultMembers implements VaultMembersRepository {
  _GuardianVaultMembers(this.guardians);
  final GuardiansPreview guardians;

  @override
  Future<List<VaultMember>> list(String vaultId) async => [
    for (final person in guardians.people)
      if (guardians.vaultMembers[vaultId]?.contains(person.id) ?? false)
        VaultMember(
          id: person.id,
          name: person.name,
          addedAt: DateTime.utc(2026, 9, 12),
          status: VaultMemberStatus.active,
        ),
  ];

  @override
  Future<void> requestRemoval(String memberId) =>
      throw UnsupportedError('Guardian fixtures remove through the sheet');
}

class _GuardianApprovalReviewer extends PreviewApprovalReviewer {
  _GuardianApprovalReviewer(this.guardians);
  final GuardiansPreview guardians;

  @override
  Future<GrantApprovalReview> open({
    required PendingGrant grant,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    final review = await super.open(
      grant: grant,
      memberPrivateKey: memberPrivateKey,
    );
    return GrantApprovalReview(
      reason: guardians.activity.reasonOf(grant.grantId),
      entryLabel: review.entryLabel,
      entryRevision: review.entryRevision,
      agentName: review.agentName,
      fields: review.fields,
    );
  }
}

/// Seeds the shared organization before any other preview registration.
GuardiansPreview? prepareGuardiansPreview(Map<String, String> params) {
  final viewerId = _viewers[params['as']];
  if (viewerId == null) return null;
  final preview = GuardiansPreview(
    viewerId: viewerId,
    many: params['scenario'] == 'many',
    devops: params['scenario'] == 'devops' || params['as'] == 'kamil',
    access: params['access'],
    crowd: params['scenario'] == 'team',
  );
  previewViewer = preview.viewer;
  activityPreview = preview.activity;
  return preview;
}

/// Replaces member fixtures and registers the guardians boundary.
Future<void> registerGuardiansPreview(GuardiansPreview preview) async {
  getIt.registerSingleton<AgentGuardians>(preview);
  await getIt.unregister<VaultMembersRepository>();
  getIt.registerSingleton<VaultMembersRepository>(
    _GuardianVaultMembers(preview),
  );
  await getIt.unregister<GrantApprovalCubit>();
  getIt.registerFactoryParam<GrantApprovalCubit, PendingGrant, void>(
    (grant, _) => GrantApprovalCubit(
      repository: preview.activity,
      reviewService: _GuardianApprovalReviewer(preview),
      grant: grant,
    ),
  );
  previewAgentPaired = preview.approved;
  preview._syncSettings();
}

/// Preview chrome beside the phone: signs in another person in the same
/// organization, which a reload would reset.
class GuardiansViewerSwitch extends StatelessWidget {
  const GuardiansViewerSwitch({
    super.key,
    required this.preview,
    required this.onSwitched,
  });

  final GuardiansPreview preview;
  final VoidCallback onSwitched;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: preview,
    builder: (context, _) => Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final person in preview.people)
          TextButton(
            onPressed: () async {
              await preview.switchTo(person.id);
              onSwitched();
            },
            style: TextButton.styleFrom(
              alignment: Alignment.centerLeft,
              foregroundColor: person.id == preview.viewerId
                  ? AppColors.onBrandRed
                  : AppColors.textTertiary,
            ),
            child: Text(person.name.split(' ').first),
          ),
      ],
    ),
  );
}

/// `sheet=addGuardian|changeOwner` opens that sheet over the Agent route.
void openPreviewSheet(
  BuildContext context,
  GuardiansPreview preview,
  String sheet,
  String route,
) {
  final agentId = Uri.parse(route).pathSegments.lastOrNull;
  if (agentId == null) return;
  final agent = preview.activity.agents
      .where((item) => item.agentId == agentId)
      .firstOrNull;
  if (agent == null) return;
  final flows = GuardianFlows(context, preview, agent);
  switch (sheet) {
    case 'addGuardian':
      flows.addGuardians();
    case 'changeOwner':
      flows.changeOwner();
  }
}
