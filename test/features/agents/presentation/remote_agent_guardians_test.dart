import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/agents/domain/agent_guardians.dart';
import 'package:mobile_palladin/features/agents/domain/entities/agent.dart';
import 'package:mobile_palladin/features/agents/domain/entities/agent_guardianship.dart';
import 'package:mobile_palladin/features/agents/domain/repositories/agent_guardianship_repository.dart';
import 'package:mobile_palladin/features/agents/domain/repositories/agents_repository.dart';
import 'package:mobile_palladin/features/agents/presentation/bloc/agents_cubit.dart';
import 'package:mobile_palladin/features/agents/presentation/guardians/remote_agent_guardians.dart';
import 'package:mobile_palladin/features/auth/presentation/bloc/auth_state.dart';
import 'package:mobile_palladin/features/vault/data/services/member_entry_list_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/member_index_entry.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_entity.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../support/vector_helpers.dart';

void main() {
  late _Guardianship repository;
  late RemoteAgentGuardians guardians;
  late AgentsCubit agents;

  VaultEntity vault(String id, String name) => VaultEntity(
    id: id,
    name: name,
    grantMode: GrantMode.granular,
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
    entryCount: 1,
    activeGrantCount: 0,
    memberCount: 1,
  );

  setUp(() async {
    repository = _Guardianship();
    agents = AgentsCubit(repository: _Agents());
    await agents.load();
    guardians = RemoteAgentGuardians(
      repository: repository,
      agents: agents,
      vaults: () => [vault('vault-a', 'Produkcja'), vault('vault-b', 'Kadry')],
      vaultChanges: const Stream.empty(),
      resolveNames: (ids) async => {for (final id in ids) id: ?_names[id]},
      entries: _Entries(),
      auth: AuthAuthenticated(
        userId: 'user-ania',
        isOnboarded: true,
        isVaultLocked: false,
        privateKey: testMemberPrivateKey(),
      ),
      authChanges: const Stream.empty(),
    );
  });

  tearDown(() => guardians.dispose());

  test('lists without loading, then loads the Agent once opened', () async {
    expect(guardians.canOpen('agent-1'), isTrue);
    expect(repository.calls, isEmpty);

    guardians.of('agent-1');
    await pumpEventQueue();
    // The loaded guardianship names more people; the directory answers once.
    guardians.of('agent-1');
    await pumpEventQueue();
    final data = guardians.of('agent-1');

    expect(repository.calls, ['guardianship agent-1']);
    expect(data.isOwner, isTrue);
    expect(data.owner?.name, 'Ania');
    expect(data.guardians.single.name, 'Piotr');
    expect(data.vaults.map((item) => item.vault.name), ['Produkcja', 'Kadry']);
    expect(data.vaults.first.shownByOthers.single.name, 'Piotr');
    expect(data.vaults.first.accessCount, 2);
    expect(data.otherVaults.single.count, 3);
  });

  test('a preview names own Entries and counts the rest', () async {
    final revoked = await guardians.setVaultShown(
      'agent-1',
      'vault-a',
      false,
      dryRun: true,
    );

    expect(repository.calls, ['hidePreview agent-1 vault-a']);
    expect(revoked.names, ['Stripe', 'Kadry']);
    expect(revoked.count, 5);
    expect(revoked.foreignVaults, 1);
  });

  test('a change reports own Vaults the Agent no longer sees', () async {
    guardians.of('agent-1');
    await pumpEventQueue();
    repository.hideB = true;

    final revoked = await guardians.removeGuardian('agent-1', 'user-piotr');

    expect(repository.calls.skip(1), [
      'removeGuardian agent-1 user-piotr',
      'guardianship agent-1',
    ]);
    expect(revoked.hiddenVaults.map((item) => item.id), ['vault-b']);
  });

  test(
    'a change on an unopened Agent compares with its loaded Vaults',
    () async {
      repository.hideBOnChange = true;

      final revoked = await guardians.removeGuardian('agent-1', 'user-piotr');

      expect(repository.calls, [
        'guardianship agent-1',
        'removeGuardian agent-1 user-piotr',
        'guardianship agent-1',
      ]);
      expect(revoked.hiddenVaults.map((item) => item.id), ['vault-b']);
    },
  );

  test('a failed reload after a change gives no rotation advice', () async {
    repository.failAfterChange = true;

    final revoked = await guardians.removeGuardian('agent-1', 'user-piotr');

    expect(revoked.hiddenVaults, isEmpty);
  });

  test('loaded waits for the load already in flight', () async {
    expect(guardians.canGrant('agent-1', vaultId: 'vault-a'), isFalse);

    final data = await guardians.loaded('agent-1');

    expect(repository.calls, ['guardianship agent-1']);
    expect(data.vaults, isNotEmpty);
    expect(guardians.canGrant('agent-1', vaultId: 'vault-a'), isTrue);
  });

  test('a load started before the Agents refreshed is discarded', () async {
    final stale = Completer<void>();
    repository.gate = stale;
    guardians.of('agent-1');
    await pumpEventQueue();
    repository.hideB = true;
    await agents.load();
    await pumpEventQueue();

    final data = guardians.loaded('agent-1');
    await pumpEventQueue();
    stale.complete();
    final fresh = await data;
    await pumpEventQueue();

    bool visible(AgentGuardianship guardianship) => guardianship.vaults
        .firstWhere((item) => item.vault.id == 'vault-b')
        .isVisible;
    expect(visible(fresh), isFalse);
    expect(visible(guardians.of('agent-1')), isFalse);
  });

  test('hidden Vaults survive a failed approval attempt', () {
    guardians.hideOnApproval({'vault-b'});

    expect(guardians.hiddenOnApproval, {'vault-b'});
    expect(guardians.hiddenOnApproval, {'vault-b'});
  });
}

const _names = {'user-ania': 'Ania', 'user-piotr': 'Piotr'};

class _Agents implements AgentsRepository {
  @override
  Future<List<Agent>> listAgents() async => [
    Agent(
      agentId: 'agent-1',
      name: 'Deploy',
      status: AgentStatus.active,
      publicKeySuffix: '',
      createdAt: DateTime.utc(2026),
      ownerId: 'user-ania',
      viewerRole: AgentViewerRole.owner,
    ),
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Guardianship implements AgentGuardianshipRepository {
  final calls = <String>[];
  bool hideB = false;
  bool hideBOnChange = false;
  bool failAfterChange = false;
  bool changed = false;

  /// Holds the next guardianship answer, taken before it waits.
  Completer<void>? gate;

  @override
  Future<AgentGuardianshipSnapshot> guardianship(String agentId) async {
    calls.add('guardianship $agentId');
    if (failAfterChange && changed) throw StateError('offline');
    final hideB = this.hideB;
    final gate = this.gate;
    this.gate = null;
    await gate?.future;
    return AgentGuardianshipSnapshot(
      agentId: agentId,
      ownerId: 'user-ania',
      guardianIds: const ['user-piotr'],
      viewerRole: AgentViewerRole.owner,
      myVaults: [
        const AgentVaultVisibility(
          vaultId: 'vault-a',
          visible: true,
          shownByMe: true,
          shownBy: ['user-ania', 'user-piotr'],
          activeGrantCount: 2,
        ),
        AgentVaultVisibility(
          vaultId: 'vault-b',
          visible: !hideB,
          shownByMe: !hideB,
          shownBy: hideB ? const [] : const ['user-ania'],
        ),
      ],
      otherVaults: const [
        AgentOtherVaults(shownBy: 'user-piotr', vaultCount: 3),
      ],
    );
  }

  @override
  Future<RevocationPreview> hidePreview(String agentId, String vaultId) async {
    calls.add('hidePreview $agentId $vaultId');
    return const RevocationPreview(
      revokedGrantCount: 5,
      revokedGrants: [
        RevokedGrantRef(grantId: 'g1', vaultId: 'vault-a', entryId: 'e1'),
        RevokedGrantRef(grantId: 'g2', vaultId: 'vault-b'),
      ],
      foreignVaultCount: 1,
    );
  }

  @override
  Future<int> removeGuardian(String agentId, String userId) async {
    calls.add('removeGuardian $agentId $userId');
    changed = true;
    if (hideBOnChange) hideB = true;
    return 0;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Entries implements MemberEntryListLoader {
  @override
  Future<List<MemberIndexEntry>> load({
    required String vaultId,
    required core.SecretKeyHandle memberPrivateKey,
  }) async => [
    if (vaultId == 'vault-a')
      const MemberIndexEntry(
        entryId: 'e1',
        entryType: 1,
        memberLabel: 'Stripe',
        searchFields: [],
        revision: '1',
        state: MemberEntryState.active,
      ),
  ];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
