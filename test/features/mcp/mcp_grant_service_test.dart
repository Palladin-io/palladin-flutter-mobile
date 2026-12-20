import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/grants/data/models/grant_model.dart';
import 'package:mobile_palladin/features/grants/domain/entities/grant.dart';
import 'package:mobile_palladin/features/mcp/data/repositories/mcp_repository_impl.dart';
import 'package:mobile_palladin/features/mcp/data/services/mcp_grant_service.dart';
import 'package:mobile_palladin/features/mcp/domain/entities/mcp_server.dart';
import 'package:mobile_palladin/features/mcp/domain/exceptions/mcp_exceptions.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mocktail/mocktail.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../support/mcp_fixture.dart';

Matcher failsWith(McpErrorKind kind) =>
    throwsA(isA<McpException>().having((e) => e.kind, 'kind', kind));

DioException httpError(int? status) {
  final options = RequestOptions(path: '/scope');
  return DioException(
    requestOptions: options,
    response: status == null
        ? null
        : Response<void>(requestOptions: options, statusCode: status),
  );
}

void main() {
  late McpReaderHarness harness;
  late FakeMcpRemote remote;
  late MockGrantsRemote grants;
  late McpGrantService service;
  late McpRepositoryImpl repository;
  var mayRepair = true;

  void start(String server) {
    harness = McpReaderHarness(server: server);
    remote = FakeMcpRemote();
    if (server == 'header') {
      remote.body['tokenState'] = null;
      remote.body['stateRevision'] = null;
      remote.body['policy'] = sealMcpPolicyFor(server);
    }
    grants = MockGrantsRemote();
    service = mcpGrantService(harness, remote, grants: grants);
    repository = McpRepositoryImpl(
      editing: mcpEditing(harness, remote),
      rotation: MockRotation(),
      revoked: MemoryRevisionFloors(),
      crypto: hostMcpCrypto,
      remote: remote,
      reader: harness.reader,
      grants: service,
      canRepairGrants: () async => mayRepair,
    );
  }

  setUp(() {
    mayRepair = true;
    start('oauth');
  });

  Future<McpServer> load() => repository.server(mcpVaultId, mcpEntryId);

  /// Serves [json] as the current grant and returns it as the card shows it.
  Future<Grant> show(Map<String, dynamic> json) async {
    final model = GrantModel.fromJson(json);
    when(
      () => grants.getGrant(mcpVaultId, model.id),
    ).thenAnswer((_) async => model);
    return model.toEntity(
      mcpScope: (await service.openScopes([model]))[model.id],
    );
  }

  Map<String, dynamic> openScope(
    (String, Map<String, dynamic>) change, {
    required String packageRevision,
    String server = 'oauth',
  }) => openMcpDocument('mcpGrantScope', change.$2['memberScope'], {
    'grantId': change.$1,
    'packageRevision': packageRevision,
    'stateKeyVersion': 1,
  }, server: server);

  group('openScopes', () {
    test('opens each scope at the revision of its own row', () async {
      final selected = GrantModel.fromJson(
        mcpGrantJson(
          scope: {
            'kind': 'selected',
            'tools': ['delete_all', 'query-run'],
          },
        ),
      );
      final other = mcpIds['otherId']!;
      final moved = GrantModel.fromJson(
        // The copy of revision 1 served as revision 2.
        mcpGrantJson(id: other)..['packageRevision'] = '2',
      );
      final scopes = await service.openScopes([moved, selected]);
      expect(scopes.keys, [selected.id]);
      expect(scopes[selected.id]!.kind, McpScopeKind.selected);
      expect(scopes[selected.id]!.tools, ['delete_all', 'query-run']);
    });

    test('a malformed scope hides no other grant', () async {
      final future = GrantModel.fromJson(
        mcpGrantJson()..['memberScope'] = {'descriptor': 'x'},
      );
      final other = GrantModel.fromJson(mcpGrantJson(id: mcpIds['otherId']));
      expect((await service.openScopes([future, other])).keys, [other.id]);
    });

    test('a server whose secret does not parse hides no grant', () async {
      when(
        () => harness.entries.openSecretBytes(
          expected: any(named: 'expected'),
          memberPrivateKey: any(named: 'memberPrivateKey'),
        ),
      ).thenAnswer((_) async => Uint8List.fromList(utf8.encode('{')));
      expect(
        await service.openScopes([GrantModel.fromJson(mcpGrantJson())]),
        isEmpty,
      );
    });

    test('a server this member cannot open hides no other grant', () async {
      harness.index.rows.clear();
      expect(
        await service.openScopes([GrantModel.fromJson(mcpGrantJson())]),
        isEmpty,
      );
    });
  });

  group('changeScope', () {
    test('seals the next package and the Member copy of its scope', () async {
      final grant = await show(mcpGrantJson());
      await repository.changeGrantScope(
        await load(),
        grant,
        const McpGrantScope.selected(['query-run', 'delete_all']),
      );
      final change = remote.scopes.single;
      expect(change.$2['expectedPackageRevision'], '1');
      final package = change.$2['package'] as Map;
      expect(package['packageRevision'], '2');
      expect(package['mcpRevision'], '3');
      expect(package['scopeKind'], 'selected');
      expect(package['grantId'], grant.id);
      expect(package['agentAccessEpoch'], 2);
      expect(
        package['vaultSigningKeyVersion'],
        mcpSigningPublication.keyVersion,
      );
      expect(package['scopes'], [
        {'entryId': mcpEntryId, 'entryRevision': '3', 'isMcp': true},
      ]);
      final copy = openScope(change, packageRevision: '2');
      expect(copy['kind'], 'selected');
      expect(copy['tools'], ['delete_all', 'query-run']);
      // The approved recipient and the expiry stay as they were.
      final before = openScope((
        grant.id,
        {'memberScope': mcpGrantJson()['memberScope']},
      ), packageRevision: '1');
      expect(copy['recipient'], before['recipient']);
      expect(copy['expiresAt'], isNull);
      expect(
        harness.opened.every((bytes) => bytes.every((byte) => byte == 0)),
        isTrue,
      );
    });

    test('the copy of another grant never carries its scope over', () async {
      final json = mcpGrantJson()
        ..['memberScope'] = mcpGrantJson(id: mcpIds['otherId'])['memberScope'];
      final grant = await show(json);
      await expectLater(
        service.changeScope(
          await load(),
          grant,
          const McpGrantScope.selected(['query-run']),
        ),
        // The core opens the copy under this grant's descriptor itself.
        throwsA(
          isA<core.PalladinCryptoException>().having(
            (error) => error.message,
            'message',
            'cryptographic envelope descriptor is invalid',
          ),
        ),
      );
      expect(remote.scopes, isEmpty);
    });

    test('joins a server with the key revision the member saw', () async {
      start('header');
      final grant = await show(mcpGrantJson(server: 'header'));
      await repository.changeGrantScope(
        await load(),
        grant,
        const McpGrantScope(McpScopeKind.all),
      );
      expect((remote.scopes.single.$2['package'] as Map)['scopes'], [
        {'entryId': mcpKeyEntryId, 'entryRevision': '5', 'isMcp': false},
        {'entryId': mcpEntryId, 'entryRevision': '3', 'isMcp': true},
      ]);
    });

    for (final (name, type, revision, kind) in [
      ('a newer address', EntryType.mcp, '4', McpErrorKind.changed),
      ('a newer key', EntryType.key, '6', McpErrorKind.changed),
      ('an older address', EntryType.mcp, '2', McpErrorKind.behind),
      ('an older key', EntryType.key, '4', McpErrorKind.behind),
    ]) {
      test('never signs $name than the member saw', () async {
        start('header');
        final grant = await show(mcpGrantJson(server: 'header'));
        remote.dependents = [mcpDependentJson(mcpGrantJson(server: 'header'))];
        final server = await load();
        harness.index.put(
          type == EntryType.mcp ? mcpEntryId : mcpKeyEntryId,
          type,
          revision,
        );
        await expectLater(
          repository.changeGrantScope(
            server,
            grant,
            const McpGrantScope(McpScopeKind.all),
          ),
          failsWith(kind),
        );
        await expectLater(repository.repairGrants(server), failsWith(kind));
        expect(remote.scopes, isEmpty);
      });
    }

    test('an Agent key the member did not approve is never sealed', () async {
      final grant = await show(
        mcpGrantJson(approvedRecipient: mcpRecipient(keyVersion: 1)),
      );
      await expectLater(
        repository.changeGrantScope(
          await load(),
          grant,
          const McpGrantScope(McpScopeKind.all),
        ),
        failsWith(McpErrorKind.recipientChanged),
      );
      expect(remote.scopes, isEmpty);
    });

    test('expired access is not sealed again', () async {
      final grant = await show(mcpGrantJson(expiresAt: '2020-01-01T00:00:00Z'));
      await expectLater(
        repository.changeGrantScope(
          await load(),
          grant,
          const McpGrantScope(McpScopeKind.all),
        ),
        failsWith(McpErrorKind.expired),
      );
      expect(remote.scopes, isEmpty);
    });

    test('refuses a grant that changed after it was shown', () async {
      final grant = await show(mcpGrantJson());
      for (final change in [
        {'packageRevision': '2'},
        {'agentId': mcpIds['otherId']},
        {'entryId': mcpIds['otherId']},
        {'type': 'full'},
      ]) {
        await show({...mcpGrantJson(), ...change});
        await expectLater(
          repository.changeGrantScope(
            await load(),
            grant,
            const McpGrantScope(McpScopeKind.all),
          ),
          failsWith(McpErrorKind.changed),
        );
      }
      expect(remote.scopes, isEmpty);
    });

    test('reports a change another member saved first', () async {
      final grant = await show(mcpGrantJson());
      remote.scopeFailures[grant.id] = httpError(409);
      await expectLater(
        repository.changeGrantScope(
          await load(),
          grant,
          const McpGrantScope(McpScopeKind.all),
        ),
        failsWith(McpErrorKind.changed),
      );
    });

    test('sends nothing sealed before a lock', () async {
      final grant = await show(mcpGrantJson());
      final server = await load();
      final pending = repository.changeGrantScope(
        server,
        grant,
        const McpGrantScope(McpScopeKind.all),
      );
      harness.sessions.clear();
      await expectLater(pending, failsWith(McpErrorKind.locked));
      expect(remote.scopes, isEmpty);
    });
  });

  group('repairGrants', () {
    const tools = {
      'kind': 'selected',
      'tools': ['query-run'],
    };

    test('renews outdated access with the same scope', () async {
      final current = mcpGrantJson(id: mcpIds['otherId']);
      remote.dependents = [
        mcpDependentJson(current, needsRefresh: false),
        mcpDependentJson(mcpGrantJson(scope: tools)),
      ];
      expect((await repository.repairGrants(await load())).repaired, {
        mcpIds['grantId'],
      });
      final change = remote.scopes.single;
      expect(change.$1, mcpIds['grantId']);
      expect(change.$2['expectedPackageRevision'], '1');
      expect(openScope(change, packageRevision: '2')['tools'], ['query-run']);
    });

    test('one grant that fails does not stop the others', () async {
      final ids = [
        for (final digit in ['1', '2', '3', '4'])
          mcpIds['otherId']!.replaceRange(35, 36, digit),
      ];
      remote.dependents = [
        for (final id in ids) mcpDependentJson(mcpGrantJson(id: id)),
      ];
      // Served at a revision it was not sealed for.
      remote.dependents[0]['packageRevision'] = '7';
      remote.scopeFailures[ids[1]] = httpError(409);
      remote.scopeFailures[ids[2]] = httpError(500);
      expect((await repository.repairGrants(await load())).repaired, {ids[3]});
      expect(remote.scopes.single.$1, ids[3]);
    });

    test('a member without both permissions changes nothing', () async {
      mayRepair = false;
      remote.dependents = [mcpDependentJson(mcpGrantJson())];
      expect((await repository.repairGrants(await load())).repaired, isEmpty);
      expect(remote.scopes, isEmpty);
    });

    test('an Agent key no member approved is never sealed', () async {
      final current = mcpGrantJson(id: mcpIds['otherId']);
      remote.dependents = [
        mcpDependentJson(
          mcpGrantJson(approvedRecipient: mcpRecipient(keyVersion: 1)),
        ),
        mcpDependentJson(current),
      ];
      final result = await repository.repairGrants(await load());
      expect(result.keyChanged, {mcpIds['grantId']});
      expect(result.repaired, {mcpIds['otherId']});
      expect(remote.scopes.single.$1, mcpIds['otherId']);
    });

    test('expired access is left out', () async {
      remote.dependents = [
        mcpDependentJson(mcpGrantJson(expiresAt: '2020-01-01T00:00:00Z')),
      ];
      final result = await repository.repairGrants(await load());
      expect(result.repaired, isEmpty);
      expect(result.keyChanged, isEmpty);
      expect(remote.scopes, isEmpty);
    });
  });

  group('a grant revoked on this device', () {
    late MemoryRevisionFloors revoked;

    setUp(() {
      revoked = MemoryRevisionFloors();
      service = mcpGrantService(
        harness,
        remote,
        grants: grants,
        revoked: revoked,
      );
      repository = McpRepositoryImpl(
        editing: mcpEditing(harness, remote),
        rotation: MockRotation(),
        revoked: MemoryRevisionFloors(),
        crypto: hostMcpCrypto,
        remote: remote,
        reader: harness.reader,
        grants: service,
        canRepairGrants: () async => true,
      );
    });

    test('is never sealed again, whatever the server lists', () async {
      final current = mcpGrantJson(id: mcpIds['otherId']);
      remote.dependents = [
        mcpDependentJson(mcpGrantJson()),
        mcpDependentJson(current),
      ];
      await revoked.addRevoked(mcpVaultId, mcpEntryId, mcpIds['grantId']!);
      final result = await repository.repairGrants(await load());
      expect(result.repaired, {mcpIds['otherId']});
      expect(remote.scopes.single.$1, mcpIds['otherId']);
    });

    test('cannot get a new scope', () async {
      final grant = await show(mcpGrantJson());
      await revoked.addRevoked(mcpVaultId, mcpEntryId, grant.id);
      await expectLater(
        repository.changeGrantScope(
          await load(),
          grant,
          const McpGrantScope(McpScopeKind.all),
        ),
        failsWith(McpErrorKind.changed),
      );
      expect(remote.scopes, isEmpty);
    });
  });
}
