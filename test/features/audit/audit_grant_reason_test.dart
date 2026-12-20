import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mobile_palladin/features/agents/domain/repositories/agents_repository.dart';
import 'package:mobile_palladin/features/audit/domain/entities/audit_log_entry.dart';
import 'package:mobile_palladin/features/audit/presentation/audit_presentation_resolver.dart';
import 'package:mobile_palladin/features/grants/domain/entities/grant.dart';
import 'package:mobile_palladin/features/grants/domain/repositories/grants_repository.dart';
import 'package:mobile_palladin/features/vault/data/services/member_sync_service.dart';
import 'package:mobile_palladin/features/vault/domain/repositories/vault_members_repository.dart';
import 'package:mobile_palladin/features/vault/presentation/cubit/vault_list_cubit.dart';

class _Grants extends Mock implements GrantsRepository {
  _Grants(this.grants);

  final Map<String, Grant> grants;
  final reads = <String>[];

  @override
  Future<T> withPresentationReads<T>(
    Future<T> Function(GrantReader read) operation,
  ) => operation((vaultId, grantId) async {
    reads.add('$vaultId/$grantId');
    final grant = grants[grantId];
    if (grant == null) throw StateError('not found');
    return grant;
  });
}

class _Agents extends Mock implements AgentsRepository {}

class _Vaults extends Mock implements VaultListCubit {}

class _Members extends Mock implements VaultMembersRepository {}

class _Index extends Mock implements MemberIndexReader {}

Grant _grant(
  String id, {
  String vaultId = 'vault-1',
  String agentId = 'agent-1',
  String? entryId = 'entry-1',
  GrantScope? scope,
  String reason = 'Deploy the staging build',
}) => Grant(
  id: id,
  vaultId: vaultId,
  agentId: agentId,
  status: GrantStatus.active,
  scope: scope ?? (entryId == null ? GrantScope.full : GrantScope.granular),
  entryId: entryId,
  reason: reason,
  createdAt: DateTime(2026),
);

AuditLogEntry _log(
  String id, {
  AuditEventType type = AuditEventType.grantApproved,
  String? grantId = 'grant-1',
  String? grantType,
  String vaultId = 'vault-1',
  String? agentId = 'agent-1',
  String? entryId = 'entry-1',
}) => AuditLogEntry(
  id: id,
  eventType: type,
  rawEventType: type.wire,
  actorType: AuditActorType.user,
  createdAt: DateTime(2026),
  vaultId: vaultId,
  agentId: agentId,
  entryId: entryId,
  metadata: {'grantId': ?grantId, 'grantType': ?grantType},
);

void main() {
  LocalAuditPresentationResolver resolver(_Grants grants) =>
      LocalAuditPresentationResolver(
        agentsRepository: _Agents(),
        vaultListCubit: _Vaults(),
        vaultMembersRepository: _Members(),
        memberIndex: _Index(),
        grantsRepository: grants,
      );

  test(
    'opens the reason of a granular grant matching every coordinate',
    () async {
      final grants = _Grants({'grant-1': _grant('grant-1')});
      final page = [
        _log('a', type: AuditEventType.grantRequested),
        _log('b', type: AuditEventType.credentialAccessed),
      ];

      final reasons = await resolver(grants).resolveReasons(page);

      expect(reasons, {
        'a': 'Deploy the staging build',
        'b': 'Deploy the staging build',
      });
      expect(grants.reads, ['vault-1/grant-1']);
      final applied = resolver(
        grants,
      ).applyNames(page, AuditPresentationNames(reasons: reasons));
      expect(applied.first.agentReason, 'Deploy the staging build');
    },
  );

  test('a FULL grant binds to the Vault, not the accessed Entry', () async {
    final grants = _Grants({'grant-1': _grant('grant-1', entryId: null)});

    final reasons = await resolver(grants).resolveReasons([
      _log('a', type: AuditEventType.credentialAccessed, grantType: 'Full'),
    ]);

    expect(reasons, {'a': 'Deploy the staging build'});
  });

  group('mismatched bindings never show a reason', () {
    final cases = <String, (Grant, AuditLogEntry)>{
      'agent': (_grant('grant-1', agentId: 'agent-2'), _log('a')),
      'vault': (_grant('grant-1', vaultId: 'vault-2'), _log('a')),
      'entry': (_grant('grant-1', entryId: 'entry-2'), _log('a')),
      'grant id': (_grant('grant-2'), _log('a', grantId: 'grant-1')),
      'row claims FULL for a granular grant': (
        _grant('grant-1'),
        _log('a', grantType: 'full'),
      ),
      'row claims granular for a FULL grant': (
        _grant('grant-1', entryId: null),
        _log('a', grantType: 'granular'),
      ),
      'FULL scope with an Entry': (
        _grant('grant-1', scope: GrantScope.full),
        _log('a'),
      ),
      'unsupported grant scope': (
        _grant('grant-1', scope: GrantScope.scriptExecution),
        _log('a'),
      ),
    };
    for (final MapEntry(key: name, value: (grant, row)) in cases.entries) {
      test(name, () async {
        final grants = _Grants({row.metadata['grantId']!: grant});
        expect(await resolver(grants).resolveReasons([row]), isEmpty);
      });
    }
  });

  test('skips rows that cannot be bound to a grant', () async {
    final grants = _Grants({'grant-1': _grant('grant-1')});

    final reasons = await resolver(grants).resolveReasons([
      _log('revoked', type: AuditEventType.grantRevoked),
      _log('no-grant', grantId: null),
      _log('no-agent', agentId: null),
      _log('other-vault', vaultId: 'vault-2'),
    ], scopedVaultId: 'vault-1');

    expect(reasons, isEmpty);
    expect(grants.reads, isEmpty);
  });

  test('a failed grant read leaves the row without a reason', () async {
    final grants = _Grants({});

    expect(await resolver(grants).resolveReasons([_log('a')]), isEmpty);
  });

  test('server-supplied reasons are never shown without a local grant', () {
    final grants = _Grants({});
    final row = AuditLogEntry(
      id: 'a',
      eventType: AuditEventType.grantApproved,
      rawEventType: 'grant.approved',
      actorType: AuditActorType.user,
      createdAt: DateTime(2026),
      agentReason: 'server text',
    );

    final applied = resolver(
      grants,
    ).applyNames([row], const AuditPresentationNames());

    expect(applied.single.agentReason, isNull);
  });

  test(
    'MCP tool names come only for server rows of the scoped Vault',
    () async {
      final index = _Index();
      when(() => index.waitForCurrent(any())).thenAnswer((_) async {});
      when(() => index.entries(any())).thenReturn(const []);
      final asked = <(String, String)>[];
      final names =
          await LocalAuditPresentationResolver(
            agentsRepository: _Agents(),
            vaultListCubit: _Vaults(),
            vaultMembersRepository: _Members(),
            memberIndex: index,
            mcpToolNames: (vaultId, entryId) async {
              asked.add((vaultId, entryId));
              return {'ref': 'query-run'};
            },
          ).resolveEntryNames([
            _log('call', type: AuditEventType.mcpToolCalled, entryId: 'server'),
            _log(
              'again',
              type: AuditEventType.mcpToolFailed,
              entryId: 'server',
            ),
            _log('plain', entryId: 'entry-1'),
            _log(
              'other',
              type: AuditEventType.mcpToolCalled,
              vaultId: 'vault-2',
              entryId: 'elsewhere',
            ),
          ], scopedVaultId: 'vault-1');
      expect(asked, [('vault-1', 'server')]);
      expect(names.tools, {
        'server': {'ref': 'query-run'},
      });
    },
  );
}
