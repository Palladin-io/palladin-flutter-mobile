import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mobile_palladin/features/agents/domain/entities/agent.dart';
import 'package:mobile_palladin/features/agents/domain/repositories/agents_repository.dart';
import 'package:mobile_palladin/features/agents/presentation/bloc/agents_cubit.dart';
import 'package:mobile_palladin/features/audit/domain/entities/audit_log_entry.dart';
import 'package:mobile_palladin/features/audit/domain/exceptions/audit_exceptions.dart';
import 'package:mobile_palladin/features/audit/domain/repositories/audit_repository.dart';
import 'package:mobile_palladin/features/audit/presentation/audit_presentation_resolver.dart';
import 'package:mobile_palladin/features/audit/presentation/cubit/audit_log_cubit.dart';
import 'package:mobile_palladin/features/audit/presentation/widgets/audit_log_content.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_entity.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_member.dart';
import 'package:mobile_palladin/features/vault/domain/repositories/vault_members_repository.dart';
import 'package:mobile_palladin/features/vault/domain/entities/member_index_entry.dart';
import 'package:mobile_palladin/features/vault/data/services/member_sync_service.dart';
import 'package:mobile_palladin/features/vault/presentation/cubit/vault_list_cubit.dart';

class _MockAuditRepository extends Mock implements AuditRepository {}

class _MockAgentsRepository extends Mock implements AgentsRepository {}

class _MockVaultListCubit extends Mock implements VaultListCubit {
  VaultListState current = const VaultListLoaded([]);

  @override
  VaultListState get state => current;
}

class _MockMemberIndex extends Mock implements MemberIndexReader {}

class _MockVaultMembersRepository extends Mock
    implements VaultMembersRepository {}

AuditLogEntry _entry(String id, {String? agentId, String? vaultId}) {
  return AuditLogEntry(
    id: id,
    eventType: AuditEventType.credentialAccessed,
    rawEventType: 'credential.accessed',
    actorType: AuditActorType.agent,
    createdAt: DateTime(2026, 6, 1, 10),
    agentId: agentId,
    vaultId: vaultId,
  );
}

Agent _agent(String id, String name) {
  return Agent(
    agentId: id,
    name: name,
    status: AgentStatus.active,
    publicKeySuffix: 'abcd',
    createdAt: DateTime(2026, 1, 1),
  );
}

VaultEntity _vault(String id, String name) {
  return VaultEntity(
    id: id,
    name: name,
    grantMode: GrantMode.granular,
    createdAt: DateTime(2026, 1, 1),
    updatedAt: DateTime(2026, 1, 1),
    entryCount: 0,
    activeGrantCount: 0,
    memberCount: 1,
  );
}

void main() {
  late AuditRepository audit;
  late AgentsRepository agents;
  late _MockVaultListCubit vaults;
  late MemberIndexReader memberIndex;
  late VaultMembersRepository vaultMembers;

  setUp(() {
    audit = _MockAuditRepository();
    agents = _MockAgentsRepository();
    vaults = _MockVaultListCubit();
    memberIndex = _MockMemberIndex();
    vaultMembers = _MockVaultMembersRepository();
    when(() => memberIndex.waitForCurrent(any())).thenAnswer((_) async {});
    when(() => memberIndex.entries(any())).thenReturn(const []);
    when(() => vaultMembers.list(any())).thenAnswer((_) async => const []);
  });

  AuditPresentationResolver presentationResolver({AgentsCubit? agentsCubit}) =>
      LocalAuditPresentationResolver(
        agentsRepository: agents,
        agentsCubit: agentsCubit,
        vaultListCubit: vaults,
        vaultMembersRepository: vaultMembers,
        memberIndex: memberIndex,
      );

  AuditLogCubit vaultCubit() => AuditLogCubit(
    auditRepository: audit,
    presentationResolver: presentationResolver(),
    scope: AuditLogScope.vault,
    vaultId: 'v-1',
    entryNameRefreshDelay: Duration.zero,
  );

  AuditLogCubit orgCubit() => AuditLogCubit(
    auditRepository: audit,
    presentationResolver: presentationResolver(),
    scope: AuditLogScope.org,
    vaultId: null,
    entryNameRefreshDelay: Duration.zero,
  );

  for (final fail in [false, true]) {
    test(
      'closing during audit fetch ignores completion (failure: $fail)',
      () async {
        final response = Completer<AuditLogPage>();
        when(
          () => audit.listOrgLogs(cursor: null, pageSize: 50),
        ).thenAnswer((_) => response.future);
        final cubit = orgCubit();
        final load = cubit.load();
        await cubit.close();
        if (fail) {
          response.completeError(const AuditException(AuditErrorKind.unknown));
        } else {
          response.complete(const AuditLogPage(entries: []));
        }
        await expectLater(load, completes);
      },
    );
  }

  test('closing during audit name resolution ignores completion', () async {
    final names = Completer<List<Agent>>();
    when(() => audit.listOrgLogs(cursor: null, pageSize: 50)).thenAnswer(
      (_) async => AuditLogPage(entries: [_entry('e', agentId: 'a')]),
    );
    when(() => agents.listAgents()).thenAnswer((_) => names.future);
    final cubit = orgCubit();
    final load = cubit.load();
    await Future<void>.delayed(Duration.zero);
    await cubit.close();
    names.complete([_agent('a', 'Agent')]);
    await expectLater(load, completes);
  });

  test('closed pagination ignores its pending response', () async {
    final response = Completer<AuditLogPage>();
    when(() => audit.listOrgLogs(cursor: null, pageSize: 50)).thenAnswer(
      (_) async => const AuditLogPage(entries: [], nextCursor: 'next'),
    );
    when(
      () => audit.listOrgLogs(cursor: 'next', pageSize: 50),
    ).thenAnswer((_) => response.future);
    final cubit = orgCubit();
    await cubit.load();
    final more = cubit.loadMore();
    await cubit.close();
    response.complete(const AuditLogPage(entries: []));
    await expectLater(more, completes);
  });

  test('an Agent feed reads its own history for every page', () async {
    when(
      () => audit.listAgentLogs('agent-1', cursor: null, pageSize: 50),
    ).thenAnswer(
      (_) async => const AuditLogPage(entries: [], nextCursor: 'next'),
    );
    when(
      () => audit.listAgentLogs('agent-1', cursor: 'next', pageSize: 50),
    ).thenAnswer((_) async => const AuditLogPage(entries: []));
    final cubit = AuditLogCubit(
      auditRepository: audit,
      presentationResolver: presentationResolver(),
      scope: AuditLogScope.org,
      agentId: 'agent-1',
      entryNameRefreshDelay: Duration.zero,
    );
    await cubit.load();
    expect(cubit.state.status, AuditLogStatus.loaded);
    await cubit.loadMore();
    verify(
      () => audit.listAgentLogs('agent-1', cursor: null, pageSize: 50),
    ).called(1);
    verify(
      () => audit.listAgentLogs('agent-1', cursor: 'next', pageSize: 50),
    ).called(1);
    expect(cubit.state.nextCursor, isNull);
    verifyNever(
      () => audit.listOrgLogs(
        agentId: any(named: 'agentId'),
        cursor: any(named: 'cursor'),
        pageSize: any(named: 'pageSize'),
      ),
    );
    await cubit.close();
  });

  testWidgets('a feed keeps paging while no loaded page matches', (
    tester,
  ) async {
    for (final (cursor, next) in [(null, 'p2'), ('p2', 'p3'), ('p3', null)]) {
      when(
        () => audit.listAgentLogs('agent-1', cursor: cursor, pageSize: 50),
      ).thenAnswer(
        (_) async => AuditLogPage(entries: const [], nextCursor: next),
      );
    }
    final cubit = AuditLogCubit(
      auditRepository: audit,
      presentationResolver: presentationResolver(),
      scope: AuditLogScope.org,
      agentId: 'agent-1',
      entryNameRefreshDelay: Duration.zero,
    );
    addTearDown(cubit.close);
    await cubit.load();
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: BlocProvider.value(
            value: cubit,
            child: const AuditLogContent(
              groups: AuditEventType.orgGroups,
              showVaultFilter: false,
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    verify(
      () => audit.listAgentLogs('agent-1', cursor: 'p3', pageSize: 50),
    ).called(1);
    expect(cubit.state.nextCursor, isNull);
  });

  group('vault scope', () {
    test(
      'does not present the Vault name as an unresolved Entry name',
      () async {
        when(() => agents.listAgents()).thenAnswer((_) async => []);
        vaults.current = VaultListLoaded([_vault('v-1', 'Personal')]);
        when(
          () => audit.listVaultLogs(
            'v-1',
            actions: any(named: 'actions'),
            agentId: any(named: 'agentId'),
            userId: any(named: 'userId'),
            entryId: any(named: 'entryId'),
            from: any(named: 'from'),
            to: any(named: 'to'),
            cursor: any(named: 'cursor'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer(
          (_) async => AuditLogPage(
            entries: [
              AuditLogEntry(
                id: 'audit-1',
                eventType: AuditEventType.entryCreated,
                rawEventType: 'entry.created',
                actorType: AuditActorType.user,
                createdAt: DateTime(2026),
                vaultId: 'v-1',
                entryId: 'entry-unresolved',
              ),
            ],
          ),
        );

        final cubit = vaultCubit();
        await cubit.load();

        expect(cubit.state.entries.single.resolvedObjectName, isNull);
        expect(cubit.state.entries.single.resolvedVaultName, 'Personal');
        await cubit.close();
      },
    );

    test('load() calls the vault endpoint and exposes the page', () async {
      when(
        () => agents.listAgents(),
      ).thenAnswer((_) async => [_agent('a-1', 'claude')]);
      when(
        () => audit.listVaultLogs(
          'v-1',
          actions: any(named: 'actions'),
          agentId: any(named: 'agentId'),
          userId: any(named: 'userId'),
          entryId: any(named: 'entryId'),
          from: any(named: 'from'),
          to: any(named: 'to'),
          cursor: any(named: 'cursor'),
          pageSize: any(named: 'pageSize'),
        ),
      ).thenAnswer(
        (_) async => AuditLogPage(
          entries: [_entry('1', agentId: 'a-1', vaultId: 'v-1')],
          nextCursor: 'c1',
        ),
      );

      final cubit = vaultCubit();
      await cubit.load();

      expect(cubit.state.status, AuditLogStatus.loaded);
      expect(cubit.state.entries.single.id, '1');
      expect(cubit.state.agentNames['a-1'], 'claude');
      expect(cubit.state.nextCursor, 'c1');
      verifyNever(() => audit.listOrgLogs());
      await cubit.close();
    });

    test(
      'load() resolves Vault and Entry names only from local state',
      () async {
        when(() => agents.listAgents()).thenAnswer((_) async => []);
        vaults.current = VaultListLoaded([_vault('v-1', 'Production')]);
        when(() => memberIndex.entries('v-1')).thenReturn(const [
          MemberIndexEntry(
            entryId: 'e-1',
            entryType: 1,
            memberLabel: 'Stripe Key',
            searchFields: [],
            revision: 'r-1',
            state: MemberEntryState.active,
          ),
        ]);
        when(
          () => audit.listVaultLogs(
            'v-1',
            actions: any(named: 'actions'),
            agentId: any(named: 'agentId'),
            userId: any(named: 'userId'),
            entryId: any(named: 'entryId'),
            from: any(named: 'from'),
            to: any(named: 'to'),
            cursor: any(named: 'cursor'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer(
          (_) async => AuditLogPage(
            entries: [
              AuditLogEntry(
                id: '1',
                eventType: AuditEventType.entryUpdated,
                rawEventType: 'entry.updated',
                actorType: AuditActorType.user,
                createdAt: DateTime(2026),
                userId: 'user-opaque',
                vaultId: 'v-1',
                entryId: 'e-1',
                actorName: 'Server User',
                entryLabel: 'Server Entry',
              ),
            ],
          ),
        );

        final cubit = vaultCubit();
        await cubit.load();

        expect(cubit.state.entries.single.entryLabel, 'Stripe Key');
        expect(cubit.state.entries.single.actorName, isNull);
        expect(cubit.state.entries.single.resolvedObjectName, 'Stripe Key');
        expect(cubit.state.entries.single.localPresentationOnly, isTrue);
        verify(() => memberIndex.waitForCurrent('v-1')).called(1);
        await cubit.close();
      },
    );

    test(
      'refreshes unresolved Entry names when MemberIndex sync starts just after load',
      () async {
        when(() => agents.listAgents()).thenAnswer((_) async => []);
        vaults.current = VaultListLoaded([_vault('v-1', 'Production')]);
        var indexReady = false;
        var waitCalls = 0;
        when(() => memberIndex.waitForCurrent('v-1')).thenAnswer((_) async {
          waitCalls++;
          // The first lookup wins the race and observes no running sync. By
          // the delayed pass, synchronization has been registered/completed.
          if (waitCalls == 2) indexReady = true;
        });
        when(() => memberIndex.entries('v-1')).thenAnswer((_) {
          if (!indexReady) return const [];
          return const [
            MemberIndexEntry(
              entryId: 'e-1',
              entryType: 1,
              memberLabel: 'Stripe Key',
              searchFields: [],
              revision: 'r-1',
              state: MemberEntryState.active,
            ),
          ];
        });
        when(
          () => audit.listVaultLogs(
            'v-1',
            actions: any(named: 'actions'),
            agentId: any(named: 'agentId'),
            userId: any(named: 'userId'),
            entryId: any(named: 'entryId'),
            from: any(named: 'from'),
            to: any(named: 'to'),
            cursor: any(named: 'cursor'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer(
          (_) async => AuditLogPage(
            entries: [
              AuditLogEntry(
                id: '1',
                eventType: AuditEventType.entryCreated,
                rawEventType: 'entry.created',
                actorType: AuditActorType.user,
                createdAt: DateTime(2026),
                vaultId: 'v-1',
                entryId: 'e-1',
              ),
            ],
          ),
        );

        final cubit = AuditLogCubit(
          auditRepository: audit,
          presentationResolver: presentationResolver(),
          scope: AuditLogScope.vault,
          vaultId: 'v-1',
          entryNameRefreshDelay: const Duration(milliseconds: 1),
        );
        await cubit.load();

        expect(indexReady, isTrue);
        expect(cubit.state.entries.single.entryLabel, 'Stripe Key');
        expect(cubit.state.entries.single.resolvedObjectName, 'Stripe Key');
        verify(() => memberIndex.waitForCurrent('v-1')).called(2);
        await cubit.close();
      },
    );
  });

  group('org scope', () {
    test(
      'waits for an active quiet agent refresh before resolving names',
      () async {
        final refresh = Completer<List<Agent>>();
        var calls = 0;
        when(() => agents.listAgents()).thenAnswer((_) {
          calls += 1;
          return calls == 1
              ? Future.value([_agent('a-1', 'Old name')])
              : refresh.future;
        });
        final agentsCubit = AgentsCubit(repository: agents);
        await agentsCubit.load();
        final activeRefresh = agentsCubit.refresh();

        final names = presentationResolver(
          agentsCubit: agentsCubit,
        ).resolveNames([_entry('1', agentId: 'a-1')]);
        refresh.complete([_agent('a-1', 'Current name')]);

        await activeRefresh;
        expect((await names).agents['a-1'], 'Current name');
        verify(() => agents.listAgents()).called(2);
        await agentsCubit.close();
      },
    );

    test(
      'repairs a loaded agent list once when a row references a newer agent',
      () async {
        var calls = 0;
        when(() => agents.listAgents()).thenAnswer((_) async {
          calls += 1;
          return [
            _agent('a-1', 'Existing agent'),
            if (calls > 1) _agent('a-2', 'New agent'),
          ];
        });
        final agentsCubit = AgentsCubit(repository: agents);
        await agentsCubit.load();

        final names = await presentationResolver(agentsCubit: agentsCubit)
            .resolveNames([
              _entry('1', agentId: 'a-1'),
              _entry('2', agentId: 'a-2'),
            ]);

        expect(names.agents['a-2'], 'New agent');
        verify(() => agents.listAgents()).called(2);

        await presentationResolver(
          agentsCubit: agentsCubit,
        ).resolveNames([_entry('3', agentId: 'a-1')]);
        verifyNever(() => agents.listAgents());
        await agentsCubit.close();
      },
    );

    test(
      'prefers scoped local names and preserves canonical metadata',
      () async {
        const vaultId = '11111111-1111-1111-1111-111111111111';
        when(
          () => agents.listAgents(),
        ).thenAnswer((_) async => [_agent('a-1', 'Local Agent')]);
        vaults.current = VaultListLoaded([_vault(vaultId, 'Local Vault')]);
        when(() => memberIndex.entries(vaultId)).thenReturn(const [
          MemberIndexEntry(
            entryId: 'e-1',
            entryType: 1,
            memberLabel: 'Local Entry',
            searchFields: [],
            revision: 'r',
            state: MemberEntryState.active,
          ),
        ]);
        when(() => vaultMembers.list(vaultId)).thenAnswer(
          (_) async => [
            VaultMember(
              id: 'u-1',
              name: 'Local Member',
              addedAt: DateTime(2026),
              status: VaultMemberStatus.active,
            ),
          ],
        );
        when(
          () => audit.listOrgLogs(
            actions: any(named: 'actions'),
            vaultId: any(named: 'vaultId'),
            agentId: any(named: 'agentId'),
            userId: any(named: 'userId'),
            entryId: any(named: 'entryId'),
            from: any(named: 'from'),
            to: any(named: 'to'),
            cursor: any(named: 'cursor'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer(
          (_) async => AuditLogPage(
            entries: [
              AuditLogEntry(
                id: 'log-1',
                eventType: AuditEventType.entryUpdated,
                rawEventType: 'entry.updated',
                actorType: AuditActorType.user,
                createdAt: DateTime(2026),
                userId: 'u-1',
                agentId: 'a-1',
                agentName: 'Hostile Agent',
                actorName: 'Hostile Member',
                vaultId: vaultId,
                entryId: 'e-1',
                entryLabel: 'Hostile Entry',
                agentReason: 'plaintext',
                metadata: const {'grantId': 'g-1'},
              ),
            ],
          ),
        );

        final cubit = orgCubit();
        await cubit.load();
        final row = cubit.state.entries.single;
        expect(row.agentName, 'Local Agent');
        expect(row.actorName, 'Local Member');
        expect(row.entryLabel, 'Local Entry');
        expect(row.resolvedVaultName, 'Local Vault');
        expect(row.agentReason, isNull);
        expect(row.metadata, {'grantId': 'g-1'});
        await cubit.close();
      },
    );

    test(
      'distinguishes same-name Entries by the current login bound to entryId',
      () async {
        const vaultId = '11111111-1111-1111-1111-111111111111';
        when(() => agents.listAgents()).thenAnswer((_) async => const []);
        vaults.current = VaultListLoaded([_vault(vaultId, 'Team')]);
        when(() => memberIndex.entries(vaultId)).thenReturn(const [
          MemberIndexEntry(
            entryId: 'x-1',
            entryType: 1,
            memberLabel: 'X',
            searchFields: [],
            revision: 'r',
            state: MemberEntryState.active,
            username: 'synthetic.one',
          ),
          MemberIndexEntry(
            entryId: 'x-2',
            entryType: 1,
            memberLabel: 'X',
            searchFields: [],
            revision: 'r',
            state: MemberEntryState.active,
            username: 'synthetic.two',
          ),
        ]);
        AuditLogEntry access(String id, String entryId) => AuditLogEntry(
          id: id,
          eventType: AuditEventType.credentialAccessed,
          rawEventType: 'credential.accessed',
          actorType: AuditActorType.agent,
          createdAt: DateTime(2026),
          vaultId: vaultId,
          entryId: entryId,
        );
        when(
          () => audit.listOrgLogs(
            actions: any(named: 'actions'),
            vaultId: any(named: 'vaultId'),
            agentId: any(named: 'agentId'),
            userId: any(named: 'userId'),
            entryId: any(named: 'entryId'),
            from: any(named: 'from'),
            to: any(named: 'to'),
            cursor: any(named: 'cursor'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer(
          (_) async => AuditLogPage(
            entries: [
              access('log-1', 'x-1'),
              access('log-2', 'x-2'),
              access('log-3', 'x-deleted'),
            ],
          ),
        );

        final cubit = orgCubit();
        await cubit.load();
        final logins = {
          for (final row in cubit.state.entries)
            row.entryId: row.entryCurrentLogin,
        };
        expect(logins, {
          'x-1': 'synthetic.one',
          'x-2': 'synthetic.two',
          'x-deleted': null,
        });
        await cubit.close();
      },
    );

    test('does not resolve or query a vault outside the local scope', () async {
      const foreignVault = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
      when(() => agents.listAgents()).thenAnswer((_) async => []);
      vaults.current = const VaultListLoaded([]);
      when(
        () => audit.listOrgLogs(
          actions: any(named: 'actions'),
          vaultId: any(named: 'vaultId'),
          agentId: any(named: 'agentId'),
          userId: any(named: 'userId'),
          entryId: any(named: 'entryId'),
          from: any(named: 'from'),
          to: any(named: 'to'),
          cursor: any(named: 'cursor'),
          pageSize: any(named: 'pageSize'),
        ),
      ).thenAnswer(
        (_) async =>
            AuditLogPage(entries: [_entry('1', vaultId: foreignVault)]),
      );

      final cubit = orgCubit();
      await cubit.load();
      expect(cubit.state.vaultOptions.single.name, 'aaaaaaaa…eeeeee');
      verifyNever(() => memberIndex.waitForCurrent(foreignVault));
      verifyNever(() => vaultMembers.list(foreignVault));
      await cubit.close();
    });

    test('load() calls the org endpoint and resolves vault names', () async {
      when(() => agents.listAgents()).thenAnswer((_) async => []);
      vaults.current = VaultListLoaded([_vault('v-1', 'Production')]);
      when(
        () => audit.listOrgLogs(
          actions: any(named: 'actions'),
          vaultId: any(named: 'vaultId'),
          agentId: any(named: 'agentId'),
          userId: any(named: 'userId'),
          entryId: any(named: 'entryId'),
          from: any(named: 'from'),
          to: any(named: 'to'),
          cursor: any(named: 'cursor'),
          pageSize: any(named: 'pageSize'),
        ),
      ).thenAnswer(
        (_) async => AuditLogPage(
          entries: [_entry('1', vaultId: 'v-1')],
          nextCursor: null,
        ),
      );

      final cubit = orgCubit();
      await cubit.load();

      expect(cubit.state.status, AuditLogStatus.loaded);
      expect(cubit.state.vaultNames['v-1'], 'Production');
      expect(cubit.state.nextCursor, isNull);
      await cubit.close();
    });

    test('loadMore appends the next page and updates the cursor', () async {
      when(() => agents.listAgents()).thenAnswer((_) async => []);
      vaults.current = const VaultListLoaded([]);
      var call = 0;
      when(
        () => audit.listOrgLogs(
          actions: any(named: 'actions'),
          vaultId: any(named: 'vaultId'),
          agentId: any(named: 'agentId'),
          userId: any(named: 'userId'),
          entryId: any(named: 'entryId'),
          from: any(named: 'from'),
          to: any(named: 'to'),
          cursor: any(named: 'cursor'),
          pageSize: any(named: 'pageSize'),
        ),
      ).thenAnswer((_) async {
        call++;
        return call == 1
            ? AuditLogPage(entries: [_entry('1')], nextCursor: 'c1')
            : AuditLogPage(entries: [_entry('2')], nextCursor: null);
      });

      final cubit = orgCubit();
      await cubit.load();
      await cubit.loadMore();

      expect(cubit.state.entries.map((e) => e.id), ['1', '2']);
      expect(cubit.state.nextCursor, isNull);
      await cubit.close();
    });

    test(
      'loadMore stops on a repeated cursor and respects the bound',
      () async {
        when(() => agents.listAgents()).thenAnswer((_) async => []);
        vaults.current = const VaultListLoaded([]);
        var call = 0;
        when(
          () => audit.listOrgLogs(
            actions: any(named: 'actions'),
            vaultId: any(named: 'vaultId'),
            agentId: any(named: 'agentId'),
            userId: any(named: 'userId'),
            entryId: any(named: 'entryId'),
            from: any(named: 'from'),
            to: any(named: 'to'),
            cursor: any(named: 'cursor'),
            pageSize: any(named: 'pageSize'),
          ),
        ).thenAnswer((_) async {
          call++;
          return call == 1
              ? AuditLogPage(entries: [_entry('1')], nextCursor: 'same')
              : AuditLogPage(
                  entries: [_entry('2'), _entry('3')],
                  nextCursor: 'same',
                );
        });
        final cubit = AuditLogCubit(
          auditRepository: audit,
          presentationResolver: presentationResolver(),
          scope: AuditLogScope.org,
          maximumLoadedEntries: 2,
        );
        await cubit.load();
        await cubit.loadMore();
        expect(cubit.state.entries.map((entry) => entry.id), ['1', '2']);
        expect(cubit.state.nextCursor, isNull);
        await cubit.loadMore();
        expect(call, 2);
        await cubit.close();
      },
    );
  });

  group('error handling', () {
    test('a typed AuditException surfaces its kind', () async {
      when(() => agents.listAgents()).thenAnswer((_) async => []);
      when(
        () => audit.listVaultLogs(
          'v-1',
          actions: any(named: 'actions'),
          agentId: any(named: 'agentId'),
          userId: any(named: 'userId'),
          entryId: any(named: 'entryId'),
          from: any(named: 'from'),
          to: any(named: 'to'),
          cursor: any(named: 'cursor'),
          pageSize: any(named: 'pageSize'),
        ),
      ).thenThrow(const AuditException(AuditErrorKind.forbidden));

      final cubit = vaultCubit();
      await cubit.load();

      expect(cubit.state.status, AuditLogStatus.error);
      expect(cubit.state.error, AuditErrorKind.forbidden);
      await cubit.close();
    });
  });

  group('client-side controls', () {
    test('applyFilter / search update state without refetch', () async {
      when(() => agents.listAgents()).thenAnswer((_) async => []);
      vaults.current = const VaultListLoaded([]);
      when(
        () => audit.listOrgLogs(
          actions: any(named: 'actions'),
          vaultId: any(named: 'vaultId'),
          agentId: any(named: 'agentId'),
          userId: any(named: 'userId'),
          entryId: any(named: 'entryId'),
          from: any(named: 'from'),
          to: any(named: 'to'),
          cursor: any(named: 'cursor'),
          pageSize: any(named: 'pageSize'),
        ),
      ).thenAnswer((_) async => const AuditLogPage(entries: []));

      final cubit = orgCubit();
      await cubit.load();

      cubit.applyFilter(
        const AuditLogFilter(
          groups: {AuditEventGroup.grants},
          agentIds: {'a-9', 'a-8'},
          userIds: {'u-9'},
        ),
      );
      expect(cubit.state.groupFilters, {AuditEventGroup.grants});
      expect(cubit.state.agentFilters, {'a-9', 'a-8'});
      expect(cubit.state.userFilters, {'u-9'});

      cubit.applyFilter(const AuditLogFilter());
      expect(cubit.state.groupFilters, isEmpty);
      expect(cubit.state.agentFilters, isEmpty);
      expect(cubit.state.userFilters, isEmpty);

      cubit.search('hello');
      expect(cubit.state.query, 'hello');

      // Only the initial load hit the network.
      verify(
        () => audit.listOrgLogs(
          actions: any(named: 'actions'),
          vaultId: any(named: 'vaultId'),
          agentId: any(named: 'agentId'),
          userId: any(named: 'userId'),
          entryId: any(named: 'entryId'),
          from: any(named: 'from'),
          to: any(named: 'to'),
          cursor: any(named: 'cursor'),
          pageSize: any(named: 'pageSize'),
        ),
      ).called(1);
      await cubit.close();
    });
  });
}
