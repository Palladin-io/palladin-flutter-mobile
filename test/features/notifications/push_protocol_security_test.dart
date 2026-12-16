import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mobile_palladin/core/analytics/analytics_service.dart';
import 'package:mobile_palladin/features/agents/domain/entities/agent.dart';
import 'package:mobile_palladin/features/agents/domain/repositories/agents_repository.dart';
import 'package:mobile_palladin/features/grants/domain/entities/grant.dart';
import 'package:mobile_palladin/features/grants/domain/repositories/grants_repository.dart';
import 'package:mobile_palladin/features/notifications/data/services/notification_presentation_resolver.dart';
import 'package:mobile_palladin/features/notifications/data/services/push_event_deduplicator.dart';
import 'package:mobile_palladin/features/notifications/domain/entities/inbox_notification.dart';
import 'package:mobile_palladin/features/notifications/domain/entities/push_message.dart';
import 'package:mobile_palladin/features/notifications/domain/repositories/notification_center_repository.dart';
import 'package:mobile_palladin/features/notifications/presentation/cubit/push_navigation_cubit.dart';
import 'package:mobile_palladin/features/vault/data/services/member_sync_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/member_index_entry.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_entity.dart';

import '../../support/member_directory_fixture.dart';

class _Index extends Mock implements MemberIndexReader {}

class _Repository extends Mock implements NotificationCenterRepository {}

class _Grants extends Mock implements GrantsRepository {
  @override
  Future<T> withPresentationReads<T>(
    Future<T> Function(GrantReader) operation,
  ) => operation(getGrant);
}

class _Agents extends Mock implements AgentsRepository {}

final _occurredAt = DateTime.utc(2026, 7, 26, 20);

PushMessage _push() => PushMessage(
  type: PushNotificationType.credentialStale,
  category: 'update',
  subjectId: 'subject',
  occurredAt: _occurredAt,
);

InboxNotification _inbox({
  String id = 'notification',
  String subjectId = 'subject',
  String type = 'credential_stale',
  Map<String, dynamic>? metadata,
}) => InboxNotification(
  id: id,
  subjectId: subjectId,
  type: type,
  category: NotificationCategory.update,
  titleKey: 'credential_stale',
  metadata: metadata ?? const {},
  actionState: NotificationActionState.none,
  occurredAt: _occurredAt,
);

final _vault = VaultEntity(
  id: 'vault',
  name: 'Personal',
  grantMode: GrantMode.granular,
  createdAt: DateTime.fromMillisecondsSinceEpoch(0),
  updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
  entryCount: 1,
  activeGrantCount: 0,
  memberCount: 1,
);

void main() {
  test(
    'deduplicates foreground/background delivery with a bounded session set',
    () {
      final dedupe = PushEventDeduplicator(capacity: 2);
      expect(dedupe.accept(_push()), isTrue);
      expect(dedupe.accept(_push()), isFalse);
      final second = PushMessage(
        type: PushNotificationType.credentialStale,
        category: 'update',
        subjectId: 'second',
        occurredAt: _occurredAt,
      );
      final third = PushMessage(
        type: PushNotificationType.credentialStale,
        category: 'update',
        subjectId: 'third',
        occurredAt: _occurredAt,
      );
      expect(dedupe.accept(second), isTrue);
      expect(dedupe.accept(third), isTrue);
      expect(dedupe.accept(_push()), isTrue);
    },
  );

  test(
    'locked and cross-account references stay generic without index access',
    () async {
      final index = _Index();
      final resolver = NotificationPresentationResolver(index: index);
      final source = _inbox(
        metadata: {
          'vaultId': 'foreign',
          'entryId': 'entry',
          'vaultName': 'forged',
          'entryLabel': 'forged',
          'entryUsername': 'forged@example.test',
          'actionDeepLink': '/vaults/foreign',
        },
      );

      final locked = await resolver.resolve(
        items: [source],
        unlocked: false,
        activeAccountId: 'account',
        activeOrganizationId: 'organization',
        activeVaults: [_vault],
      );
      final foreign = await resolver.resolve(
        items: [source],
        unlocked: true,
        activeAccountId: 'account',
        activeOrganizationId: 'organization',
        activeVaults: [_vault],
      );

      expect(locked.single.metadata['entryLabel'], isNull);
      expect(locked.single.metadata['entryUsername'], isNull);
      expect(foreign.single.metadata['entryUsername'], isNull);
      expect(foreign.single.metadata['vaultId'], isNull);
      verifyNever(() => index.entries(any()));
      verifyNever(() => index.waitForCurrent(any()));
    },
  );

  test(
    'unlocked resolver uses exact vault index and deleted entry is generic',
    () async {
      final index = _Index();
      when(() => index.waitForCurrent('vault')).thenAnswer((_) async {});
      when(() => index.entries('vault')).thenReturn(const [
        MemberIndexEntry(
          entryId: 'deleted',
          entryType: 1,
          memberLabel: 'Must not render',
          searchFields: [],
          revision: '1',
          state: MemberEntryState.deleted,
        ),
      ]);
      final resolved = await NotificationPresentationResolver(index: index)
          .resolve(
            items: [
              _inbox(
                metadata: const {'vaultId': 'vault', 'entryId': 'deleted'},
              ),
            ],
            unlocked: true,
            activeAccountId: 'account',
            activeOrganizationId: 'organization',
            activeVaults: [_vault],
          );
      expect(resolved.single.metadata['vaultName'], 'Personal');
      expect(resolved.single.metadata['entryLabel'], isNull);
      verify(() => index.entries('vault')).called(1);
    },
  );

  for (final scope in [GrantScope.granular, GrantScope.scriptExecution]) {
    test('historical $scope label failure preserves the Inbox', () async {
      final index = _Index();
      final grants = _Grants();
      when(
        () => index.waitForCurrent('vault'),
      ).thenAnswer((_) async => throw StateError('sync failed'));
      when(() => grants.getGrant('vault', 'grant')).thenAnswer(
        (_) async => Grant(
          id: 'grant',
          vaultId: 'vault',
          entryId: 'entry',
          status: GrantStatus.active,
          scope: scope,
          createdAt: DateTime.utc(2026, 9, 1),
        ),
      );
      final resolved =
          await NotificationPresentationResolver(
            index: index,
            grants: grants,
          ).resolve(
            items: [
              _inbox(
                type: 'grant_approved',
                metadata: const {
                  'vaultId': 'vault',
                  'grantId': 'grant',
                  'entryLabel': 'Untrusted',
                },
              ),
              _inbox(
                id: 'unrelated',
                type: 'agent_approved',
                metadata: const {'agentId': 'agent'},
              ),
            ],
            unlocked: true,
            activeAccountId: 'account',
            activeOrganizationId: 'organization',
            activeVaults: [_vault],
          );
      expect(resolved.map((item) => item.id), ['notification', 'unrelated']);
      expect(resolved.first.metadata['entryId'], 'entry');
      expect(resolved.first.metadata['grantType'], scope.name);
      expect(resolved.first.metadata['entryLabel'], isNull);
      expect(resolved.last.metadata['agentId'], 'agent');
      verifyNever(() => index.entries(any()));
    });
  }

  test(
    'grant notifications resolve decrypted reason and actor from authoritative data',
    () async {
      final index = _Index();
      final grants = _Grants();
      final agents = _Agents();
      final members = MemberDirectoryFixture(
        organizationId: 'organization',
        accountId: 'member',
      );
      when(() => index.waitForCurrent('vault')).thenAnswer((_) async {});
      when(() => index.entries('vault')).thenReturn(const [
        MemberIndexEntry(
          entryId: 'entry',
          entryType: 1,
          memberLabel: 'Production token',
          searchFields: [],
          revision: '1',
          state: MemberEntryState.active,
        ),
      ]);
      when(() => agents.listAgents()).thenAnswer(
        (_) async => [
          Agent(
            agentId: 'agent',
            name: 'Deploy bot',
            status: AgentStatus.active,
            publicKeySuffix: 'suffix',
            createdAt: DateTime.utc(2026, 8, 1),
          ),
        ],
      );
      when(() => grants.getGrant('vault', 'grant')).thenAnswer(
        (_) async => Grant(
          id: 'grant',
          vaultId: 'vault',
          agentId: 'agent',
          status: GrantStatus.active,
          scope: GrantScope.granular,
          entryId: 'entry',
          reason: 'Deploy release',
          createdBy: 'member',
          createdAt: DateTime.utc(2026, 8, 7),
        ),
      );
      members.read = () async => [
        {'userId': 'member', 'displayName': 'Alice'},
      ];

      final resolved =
          await NotificationPresentationResolver(
            index: index,
            grants: grants,
            agents: agents,
            memberDirectory: members.service,
          ).resolve(
            items: [
              _inbox(
                type: 'grant_approved',
                metadata: const {
                  'vaultId': 'vault',
                  'entryId': 'entry',
                  'grantId': 'grant',
                  'agentId': 'agent',
                  'reason': 'FORGED',
                  'actorName': 'FORGED',
                },
              ),
              _inbox(
                id: 'pending-notification',
                type: 'grant_pending',
                metadata: const {
                  'vaultId': 'vault',
                  'entryId': 'entry',
                  'grantId': 'grant',
                  'agentId': 'agent',
                  'reason': 'FORGED',
                },
              ),
            ],
            unlocked: true,
            activeAccountId: 'member',
            activeOrganizationId: 'organization',
            activeVaults: [_vault],
          );

      expect(resolved[0].metadata['entryLabel'], 'Production token');
      expect(resolved[0].metadata['grantType'], 'granular');
      expect(resolved[0].metadata['entryId'], 'entry');
      expect(resolved[0].metadata['agentName'], 'Deploy bot');
      expect(resolved[0].metadata['reason'], 'Deploy release');
      expect(resolved[0].metadata['actorName'], 'Alice');
      expect(resolved[1].metadata['reason'], 'Deploy release');
      expect(resolved[1].metadata['actorName'], isNull);
    },
  );

  for (final nextState in [MemberEntryState.active, MemberEntryState.deleted]) {
    test('Entry navigation waits for in-flight $nextState sync', () async {
      final index = _Index();
      final sync = Completer<void>();
      var current = const MemberIndexEntry(
        entryId: 'entry',
        entryType: 1,
        memberLabel: 'Previous',
        searchFields: [],
        revision: '1',
        state: MemberEntryState.active,
      );
      when(() => index.waitForCurrent('vault')).thenAnswer((_) => sync.future);
      when(() => index.entries('vault')).thenAnswer((_) => [current]);
      final resolver = NotificationPresentationResolver(index: index);
      final pending = Future.sync(
        () => resolver.resolveEntry('vault', 'entry'),
      );
      await Future<void>.delayed(Duration.zero);
      verifyNever(() => index.entries('vault'));
      current = MemberIndexEntry(
        entryId: 'entry',
        entryType: 1,
        memberLabel: 'Current',
        searchFields: [],
        revision: '2',
        currentKeyVersion: 3,
        state: nextState,
      );
      sync.complete();
      final entry = await pending;
      if (nextState == MemberEntryState.deleted) {
        expect(entry, isNull);
      } else {
        expect(entry?.label, 'Current');
        expect(entry?.currentRevision, '2');
        expect(entry?.currentKeyVersion, 3);
      }
    });
  }

  test(
    'Entry navigation uses the current exact Vault-scoped index head',
    () async {
      final index = _Index();
      when(() => index.waitForCurrent(any())).thenAnswer((_) async {});
      when(() => index.entries('vault')).thenReturn(const [
        MemberIndexEntry(
          entryId: 'entry',
          entryType: 1,
          memberLabel: 'Current credential',
          searchFields: [],
          revision: '42',
          currentKeyVersion: 3,
          state: MemberEntryState.active,
          iconReference: 'key',
        ),
      ]);
      when(() => index.entries('other-vault')).thenReturn(const []);
      final resolver = NotificationPresentationResolver(index: index);
      final entry = (await resolver.resolveEntry('vault', 'entry'))!;
      expect(entry.id, 'entry');
      expect(entry.vaultId, 'vault');
      expect(entry.label, 'Current credential');
      expect(entry.icon, 'key');
      expect(entry.currentRevision, '42');
      expect(entry.currentKeyVersion, 3);
      expect(await resolver.resolveEntry('other-vault', 'entry'), isNull);
      expect(await resolver.resolveEntry('vault', 'missing'), isNull);
    },
  );

  test(
    'Entry navigation refuses removed, corrupt, ambiguous and locked rows',
    () async {
      final index = _Index();
      when(() => index.waitForCurrent(any())).thenAnswer((_) async {});
      final resolver = NotificationPresentationResolver(index: index);
      for (final scenario in [
        (state: MemberEntryState.deleted, corrupt: false, count: 1),
        (state: MemberEntryState.active, corrupt: true, count: 1),
        (state: MemberEntryState.active, corrupt: false, count: 2),
        (state: MemberEntryState.active, corrupt: false, count: 0),
      ]) {
        when(() => index.entries('vault')).thenReturn(
          List.generate(
            scenario.count,
            (_) => MemberIndexEntry(
              entryId: 'entry',
              entryType: 1,
              memberLabel: 'Unavailable',
              searchFields: [],
              revision: '1',
              state: scenario.state,
              corrupt: scenario.corrupt,
            ),
          ),
        );
        expect(await resolver.resolveEntry('vault', 'entry'), isNull);
      }
    },
  );

  test(
    'Inbox account comes only from the unlocked exact Vault index',
    () async {
      final index = _Index();
      when(() => index.waitForCurrent('vault')).thenAnswer((_) async {});
      when(() => index.entries('vault')).thenReturn(const [
        MemberIndexEntry(
          entryId: 'entry',
          entryType: 2,
          memberLabel: 'Notion',
          username: 'work@example.test',
          searchFields: [],
          revision: '1',
          state: MemberEntryState.active,
        ),
      ]);
      final result = await NotificationPresentationResolver(index: index)
          .resolve(
            items: [
              _inbox(
                metadata: const {
                  'vaultId': 'vault',
                  'entryId': 'entry',
                  'entryUsername': 'forged@example.test',
                },
              ),
            ],
            unlocked: true,
            activeAccountId: 'account',
            activeOrganizationId: 'organization',
            activeVaults: [_vault],
          );
      expect(result.single.metadata['entryUsername'], 'work@example.test');
      verify(() => index.waitForCurrent('vault')).called(1);
    },
  );

  test('Entry navigation does not use stale rows after sync failure', () async {
    final index = _Index();
    when(
      () => index.waitForCurrent('vault'),
    ).thenAnswer((_) async => throw StateError('sync failed'));
    final resolver = NotificationPresentationResolver(index: index);
    await expectLater(
      resolver.resolveEntry('vault', 'entry'),
      throwsStateError,
    );
    verifyNever(() => index.entries(any()));
  });

  test('redaction removes decrypted reason and actor on lock', () {
    final resolver = NotificationPresentationResolver(index: _Index());
    final redacted = resolver.redact([
      _inbox(
        type: 'grant_approved',
        metadata: const {
          'vaultId': 'vault',
          'grantId': 'grant',
          'reason': 'Deploy release',
          'actorName': 'Alice',
          'entryUsername': 'local@example.test',
        },
      ),
    ]);

    expect(redacted.single.metadata['reason'], isNull);
    expect(redacted.single.metadata['entryUsername'], isNull);
    expect(redacted.single.metadata['actorName'], isNull);
    expect(redacted.single.metadata['grantId'], isNull);
  });

  test('tap navigates only after authoritative inbox match', () async {
    final repository = _Repository();
    when(
      () => repository.list(cursor: any(named: 'cursor')),
    ).thenAnswer((_) async => NotificationPage(items: [_inbox()]));
    final cubit = PushNavigationCubit(
      analytics: AnalyticsService.instance,
      repository: repository,
    );
    await cubit.sessionReady();
    await cubit.onNotificationTapped(_push());
    expect(cubit.state, '/inbox?focus=notification');

    when(() => repository.list(cursor: any(named: 'cursor'))).thenAnswer(
      (_) async => NotificationPage(items: [_inbox(subjectId: 'other')]),
    );
    cubit.consumed();
    await cubit.onNotificationTapped(_push());
    expect(cubit.state, isNull);
    await cubit.close();
  });

  test('a submission tap resolves only its authoritative Inbox row', () async {
    final repository = _Repository();
    final row = InboxNotification(
      id: 'submission-row',
      subjectId: 'submission',
      type: 'submission_pending',
      category: NotificationCategory.actionRequired,
      titleKey: 'notification.submission_pending.title',
      metadata: const {'submissionId': 'submission'},
      actionState: NotificationActionState.pending,
      occurredAt: _occurredAt,
    );
    when(
      () => repository.list(cursor: any(named: 'cursor')),
    ).thenAnswer((_) async => NotificationPage(items: [row]));
    final cubit = PushNavigationCubit(
      analytics: AnalyticsService.instance,
      repository: repository,
    );
    await cubit.sessionReady();
    final tap = PushMessage.fromData({
      'type': 'submission_pending',
      'category': 'actionRequired',
      'subjectId': 'submission',
      'occurredAt': _occurredAt.toIso8601String(),
    })!;
    expect(tap.type, PushNotificationType.submissionPending);
    await cubit.onNotificationTapped(tap);
    expect(cubit.state, '/inbox?focus=submission-row');
    await cubit.close();
  });

  test('tap on a locked app opens the Inbox item after unlock', () async {
    final repository = _Repository();
    when(
      () => repository.list(cursor: any(named: 'cursor')),
    ).thenAnswer((_) async => NotificationPage(items: [_inbox()]));
    final cubit = PushNavigationCubit(
      analytics: AnalyticsService.instance,
      repository: repository,
    );

    await cubit.onNotificationTapped(_push());
    expect(cubit.state, isNull);
    verifyNever(() => repository.list(cursor: any(named: 'cursor')));

    await cubit.sessionReady();
    expect(cubit.state, '/inbox?focus=notification');
    await cubit.close();
  });

  test('a lock keeps the tap, sign-out drops it', () async {
    final repository = _Repository();
    when(
      () => repository.list(cursor: any(named: 'cursor')),
    ).thenAnswer((_) async => NotificationPage(items: [_inbox()]));
    final cubit = PushNavigationCubit(
      analytics: AnalyticsService.instance,
      repository: repository,
    );

    await cubit.sessionReady();
    cubit.sessionLocked();
    await cubit.onNotificationTapped(_push());
    expect(cubit.state, isNull);
    await cubit.sessionReady();
    expect(cubit.state, '/inbox?focus=notification');

    cubit.consumed();
    cubit.sessionLocked();
    await cubit.onNotificationTapped(_push());
    cubit.reset();
    await cubit.sessionReady();
    expect(cubit.state, isNull);
    verify(() => repository.list(cursor: any(named: 'cursor'))).called(1);
    await cubit.close();
  });

  test('a lock during the Inbox lookup keeps the tap for the next unlock', () async {
    final repository = _Repository();
    final firstLookup = Completer<NotificationPage>();
    var calls = 0;
    when(() => repository.list(cursor: any(named: 'cursor'))).thenAnswer((_) {
      calls++;
      return calls == 1
          ? firstLookup.future
          : Future.value(NotificationPage(items: [_inbox()]));
    });
    final cubit = PushNavigationCubit(
      analytics: AnalyticsService.instance,
      repository: repository,
    );

    await cubit.sessionReady();
    final tap = cubit.onNotificationTapped(_push());
    cubit.sessionLocked();
    firstLookup.complete(NotificationPage(items: [_inbox()]));
    await tap;
    expect(cubit.state, isNull);

    await cubit.sessionReady();
    expect(cubit.state, '/inbox?focus=notification');
    expect(calls, 2);
    await cubit.close();
  });

  test('a sign-out during the Inbox lookup discards its result', () async {
    final repository = _Repository();
    final firstLookup = Completer<NotificationPage>();
    when(
      () => repository.list(cursor: any(named: 'cursor')),
    ).thenAnswer((_) => firstLookup.future);
    final cubit = PushNavigationCubit(
      analytics: AnalyticsService.instance,
      repository: repository,
    );

    await cubit.sessionReady();
    final tap = cubit.onNotificationTapped(_push());
    cubit.reset();
    final nextSession = cubit.sessionReady();
    firstLookup.complete(NotificationPage(items: [_inbox()]));
    await tap;
    await nextSession;
    expect(cubit.state, isNull);
    verify(() => repository.list(cursor: any(named: 'cursor'))).called(1);
    await cubit.close();
  });
}
