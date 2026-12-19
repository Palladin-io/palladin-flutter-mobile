import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/mcp/data/repositories/mcp_repository_impl.dart';
import 'package:mobile_palladin/features/mcp/data/services/mcp_crypto_service.dart';
import 'package:mobile_palladin/features/mcp/domain/entities/mcp_server.dart';
import 'package:mobile_palladin/features/mcp/domain/exceptions/mcp_exceptions.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../support/mcp_fixture.dart';

Matcher failsWith(McpErrorKind kind) =>
    throwsA(isA<McpException>().having((e) => e.kind, 'kind', kind));

void main() {
  late McpReaderHarness harness;
  late FakeMcpRemote remote;
  late McpRepositoryImpl repository;
  var now = DateTime.utc(2026, 12, 17);

  McpRepositoryImpl create() => McpRepositoryImpl(
    editing: mcpEditing(harness, remote),
    rotation: MockRotation(),
    revoked: MemoryRevisionFloors(),
    crypto: hostMcpCrypto,
    remote: remote,
    reader: harness.reader,
    grants: mcpGrantService(harness, remote),
    canRepairGrants: () async => true,
    now: () => now,
  );

  setUp(() {
    now = DateTime.utc(2026, 12, 17);
    harness = McpReaderHarness();
    remote = FakeMcpRemote();
    repository = create();
  });

  Future<McpServer> load() => repository.server(mcpVaultId, mcpEntryId);

  test(
    'attention reads every page; Reconnect wins over a catalog change',
    () async {
      Map<String, dynamic> row(
        String entryId, {
        String state = 'connected',
        bool change = false,
      }) => {
        'vaultId': 'vault',
        'entryId': entryId,
        'connectionState': state,
        'pendingCatalogChange': change,
        'stateKeyRotationRequired': false,
      };
      remote.serverPages
        ..add([row('a'), row('b', change: true)])
        ..add([row('c', state: 'reconnectRequired', change: true)]);

      expect(await repository.attention(), {
        'b': McpServerAttention.catalogChange,
        'c': McpServerAttention.reconnectRequired,
      });
      expect(remote.serverCursors, [null, (vaultId: 'vault', entryId: 'b')]);
    },
  );

  group('tool names of audit rows', () {
    test('every catalog tool by its keyed reference', () async {
      final names = await repository.toolNames(mcpVaultId, mcpEntryId);
      final material = mcpMaterial('oauth');
      try {
        final ref = core.mcpToolRef(
          catalogKey: material.catalogKey,
          scopeJson: jsonEncode(mcpScope),
          name: 'query-run',
        );
        expect(names[ref], 'query-run');
        expect(names.values, containsAll(['delete_all', 'rows_delete']));
      } finally {
        material.dispose();
      }
    });

    test('a server this device cannot open has none', () async {
      expect(await repository.toolNames(mcpVaultId, 'unknown'), isEmpty);
      remote.body = {...remote.body, 'catalog': <String, dynamic>{}};
      expect(await create().toolNames(mcpVaultId, mcpEntryId), isEmpty);
    });
  });

  group('server', () {
    test('opens an OAuth server and wipes its secret', () async {
      final server = await load();
      expect(server.entry.urlDomain, 'mcp.example.com');
      expect(server.address, 'https://mcp.example.com/mcp?tenant=…');
      expect(server.signInHost, 'auth.example.com');
      expect(server.extraHeaderNames, ['X-Region']);
      expect(server.authKind, McpAuthKind.oauth);
      expect(server.status, McpConnectionStatus.connected);
      expect(server.autoRefresh, isTrue);
      expect(server.autoApproveToolChanges, isTrue);
      expect(server.keyEntry, isNull);
      // The sign-in Credential is not in this member's index.
      expect(server.signInEntry!.entryId, mcpIds['signInEntryId']);
      expect(server.signInEntry!.entry, isNull);
      expect(server.skippedToolCount, 2);
      expect(
        [for (final tool in server.tools!) (tool.name, tool.access.name)],
        [
          ('delete_all', 'unknown'),
          ('numbers', 'unknown'),
          ('query-list', 'read'),
          ('query-run', 'read'),
          ('rows_delete', 'destructive'),
        ],
      );
      expect(harness.opened.single.every((byte) => byte == 0), isTrue);
    });

    test(
      'a connection state this release does not know is not shown',
      () async {
        remote.body['connectionState'] = 'pausedByProvider';
        final server = await load();
        expect(server.status, isNull);
        expect(server.tools, isNotEmpty);
      },
    );

    test('links the Key Entry of a server with an API key', () async {
      harness = McpReaderHarness(server: 'header');
      remote.body['tokenState'] = null;
      remote.body['stateRevision'] = null;
      final server = await create().server(mcpVaultId, mcpEntryId);
      expect(server.authKind, McpAuthKind.apiKey);
      expect(server.signInHost, isNull);
      expect(server.autoRefresh, isNull);
      expect(server.keyEntry!.entry!.currentRevision, '5');
    });

    test('accepts the nulls the backend writes into a descriptor', () async {
      final policy = Map<String, dynamic>.of(mcpEnvelope('policy-automatic'));
      final descriptor = policy['descriptor'] as Map;
      remote.body['policy'] = {
        ...policy,
        'descriptor': {
          ...descriptor,
          'memberKeyGeneration': null,
          'scope': {
            ...descriptor['scope'] as Map,
            'grantOrRequestId': null,
            'agentId': null,
            'memberId': null,
          },
        },
      };
      expect((await load()).tools, hasLength(5));
    });

    test('marks tools changed in the last seven days', () async {
      now = DateTime.utc(2026, 12, 23, 10, 59);
      expect(
        (await load()).tools!.first.recentChange,
        McpToolRecentChange.added,
      );
      now = DateTime.utc(2026, 12, 23, 11);
      expect((await load()).tools!.first.recentChange, isNull);
    });

    test('shows tools only of the catalog a member approved', () async {
      remote.requireApproval();
      final server = await load();
      expect(server.autoApproveToolChanges, isFalse);
      expect(server.tools, hasLength(5));
      expect(server.tools!.first.classified, isTrue);
      expect(server.tools!.first.access, McpToolAccess.destructive);
      expect(server.tools!.first.serverAccess, McpToolAccess.unknown);

      // A new session, so the older catalog is not refused as a rollback.
      harness.unlock();
      remote.body['catalogRevision'] = '1';
      remote.body['catalog'] = mcpEnvelope('empty-catalog');
      expect((await load()).tools, isNull);
    });

    test('the server cannot switch the approval check off', () async {
      remote.requireApproval();
      remote.body['autoApproveToolChanges'] = true;
      remote.body['catalogRevision'] = '1';
      remote.body['catalog'] = mcpEnvelope('empty-catalog');
      final server = await load();
      expect(server.autoApproveToolChanges, isFalse);
      expect(server.tools, isNull);
    });

    test(
      'refuses a proposal served as the catalog and a wrong revision',
      () async {
        remote.body['catalogRevision'] = '5';
        remote.body['catalog'] = mcpEnvelope('proposal');
        expect((await load()).tools, isNull);

        remote.body['policyRevision'] = '9';
        await expectLater(load(), failsWith(McpErrorKind.unverified));
      },
    );

    test('refuses a token state older than one seen in this session', () async {
      await load();
      remote.body['stateRevision'] = '6';
      await expectLater(load(), failsWith(McpErrorKind.unverified));
      harness.unlock();
      // The next session starts without a floor; the state does not open.
      expect((await load()).autoRefresh, isNull);
    });

    test(
      'refuses a policy or catalog older than one seen in this session',
      () async {
        await load();
        for (final field in ['policyRevision', 'catalogRevision']) {
          final seen = remote.body[field] as String;
          remote.body[field] = '${BigInt.parse(seen) - BigInt.one}';
          await expectLater(load(), failsWith(McpErrorKind.unverified));
          remote.body[field] = seen;
        }
      },
    );

    group('an older server or Key than this device has opened', () {
      Future<void> expectBlocked(McpRepositoryImpl repository) async {
        final server = await repository.server(mcpVaultId, mcpEntryId);
        expect(server.behind, isTrue);
        await expectLater(
          repository.setAgentsCanReconnect(server, enabled: false),
          failsWith(McpErrorKind.behind),
        );
        await expectLater(
          repository.classifyTool(server, server.tools!.first, null),
          failsWith(McpErrorKind.behind),
        );
        expect(remote.policies, isEmpty);
      }

      test('is shown but not changed, also after a lock', () async {
        await load();
        harness.index.put(mcpEntryId, EntryType.mcp, '2');
        await expectBlocked(repository);
        harness.unlock();
        await expectBlocked(repository);
        harness.index.put(mcpEntryId, EntryType.mcp, '3');
        expect((await load()).behind, isFalse);
      });

      test('without an account id nothing is changed', () async {
        final server = await load();
        harness.floors.accountUnknown = true;
        await expectLater(
          repository.setAgentsCanReconnect(server, enabled: false),
          failsWith(McpErrorKind.unverified),
        );
        expect(remote.policies, isEmpty);
      });

      test('stays blocked after a restart of the app', () async {
        harness.index.put(mcpEntryId, EntryType.mcp, '4');
        await load();
        harness = McpReaderHarness(floors: harness.floors);
        harness.index.put(mcpEntryId, EntryType.mcp, '3');
        await expectBlocked(create());
      });

      test('blocks a server whose Key is older', () async {
        harness = McpReaderHarness(server: 'header');
        remote.body['tokenState'] = null;
        remote.body['stateRevision'] = null;
        remote.body['policy'] = sealMcpPolicyFor('header');
        harness.index.put(mcpKeyEntryId, EntryType.key, '6');
        harness.index.put(mcpKeyEntryId, EntryType.key, '5');
        expect((await create().server(mcpVaultId, mcpEntryId)).behind, isTrue);
      });
    });

    group('the catalog opened on the core thread', () {
      Future<Object?> openAfter(void Function() interruption) async {
        final model = await remote.server(mcpVaultId, mcpEntryId);
        final session = harness.reader.session();
        final pending = hostMcpCrypto.openDocuments(
          session,
          mcpMaterial(),
          model,
        );
        interruption();
        try {
          return await pending;
        } on McpException catch (error) {
          return error.kind;
        }
      }

      test('is opened while the session lasts', () async {
        final opened = await openAfter(() {});
        expect((opened! as McpOpenedTexts).catalog, isNotNull);
      });

      test('is dropped when a lock comes first', () async {
        expect(await openAfter(harness.sessions.clear), McpErrorKind.locked);
      });

      test('is dropped after an account switch', () async {
        expect(
          await openAfter(() {
            harness.sessions.clear();
            harness.unlock();
          }),
          McpErrorKind.locked,
        );
      });

      test('is never started without a session', () async {
        final model = await remote.server(mcpVaultId, mcpEntryId);
        final session = harness.reader.session();
        harness.sessions.clear();
        expect(
          () => hostMcpCrypto.openDocuments(session, mcpMaterial(), model),
          throwsA(isA<McpException>()),
        );
      });
    });

    test('drops a server opened before a lock', () async {
      final pending = load();
      harness.sessions.clear();
      await expectLater(pending, failsWith(McpErrorKind.locked));
      await expectLater(load(), failsWith(McpErrorKind.locked));
    });

    test('an Entry of another type is not opened', () async {
      await expectLater(
        repository.server(mcpVaultId, mcpKeyEntryId),
        failsWith(McpErrorKind.notFound),
      );
    });
  });

  group('policy', () {
    test('a setting is sealed as the next revision of what is shown', () async {
      await repository.setAgentsCanReconnect(await load(), enabled: false);
      final update = remote.policies.single;
      expect(update['expectedPolicyRevision'], '1');
      expect(update['agentsCanReconnect'], isFalse);
      expect(update['autoApproveToolChanges'], isTrue);
      expect(update, isNot(contains('expectedCatalogRevision')));
      final policy = openMcpDocument('mcpToolPolicy', update['policy'], {
        'policyRevision': '2',
        'stateKeyVersion': 1,
      });
      expect(policy['agentsCanReconnect'], isFalse);
      expect(policy['classifications'], isEmpty);
    });

    test('approval approves exactly the tools on the screen', () async {
      final shown = await load();
      // A newer catalog that the member has not seen.
      remote.body['catalogRevision'] = '5';
      await repository.setAutoApproveToolChanges(shown, enabled: false);
      final update = remote.policies.single;
      expect(update['expectedCatalogRevision'], '4');
      final policy = openMcpDocument('mcpToolPolicy', update['policy'], {
        'policyRevision': '2',
        'stateKeyVersion': 1,
      });
      final approved = mcpObject('approved-catalog')['approved'] as Map;
      expect(policy['autoApproveToolChanges'], isFalse);
      expect(policy['approvedCatalogRef'], approved['catalogRef']);
      expect(policy['approvedToolsDigest'], approved['toolsDigest']);
    });

    test('a catalog that did not open cannot be approved', () async {
      remote.body['catalogRevision'] = '9';
      await expectLater(
        repository.setAutoApproveToolChanges(await load(), enabled: false),
        failsWith(McpErrorKind.unverified),
      );
      expect(remote.policies, isEmpty);
    });

    test('automatic approval publishes the waiting change unchanged', () async {
      remote.requireApproval();
      remote.body['catalogRevision'] = '4';
      remote.body['catalog'] = mcpEnvelope('catalog');
      remote.body['proposal'] = {
        'changeId': mcpIds['otherId'],
        'baseCatalogRevision': '4',
        'proposal': mcpEnvelope('proposal'),
      };
      await repository.setAutoApproveToolChanges(await load(), enabled: true);
      final update = remote.policies.single;
      expect(update['autoApproveToolChanges'], isTrue);
      expect(update, isNot(contains('expectedCatalogRevision')));
      final publication = remote.catalogs.single;
      final proposal = mcpObject('proposal')['document'] as Map;
      expect(publication['expectedCatalogRevision'], '4');
      expect(publication['catalogRef'], proposal['catalogRef']);
      expect(
        openMcpDocument('mcpCatalog', publication['catalog'], {
          'catalogRevision': '5',
        }),
        proposal,
      );
      final changes = publication['changes'] as Map;
      expect(changes['added'], isEmpty);
      expect(changes['changed'], isEmpty);
      expect(changes['removed'], hasLength(4));
    });

    test('a change made for another catalog is left to the Agent', () async {
      remote.requireApproval();
      remote.body['proposal'] = {
        'changeId': mcpIds['otherId'],
        'baseCatalogRevision': '4',
        'proposal': mcpEnvelope('proposal'),
      };
      await repository.setAutoApproveToolChanges(await load(), enabled: true);
      expect(remote.policies, hasLength(1));
      expect(remote.catalogs, isEmpty);
    });

    test('a classification names its tool only by reference', () async {
      final server = await load();
      await repository.classifyTool(
        server,
        server.tools!.first,
        McpToolClassification.write,
      );
      final update = remote.policies.single;
      final material = mcpMaterial();
      expect(update['classificationChange'], {
        'toolRef': const McpCryptoService().toolRef(material, 'delete_all'),
        'from': 'unknown',
        'to': 'write',
      });
      expect(update.toString(), isNot(contains('delete_all')));
      final policy = openMcpDocument('mcpToolPolicy', update['policy'], {
        'policyRevision': '2',
        'stateKeyVersion': 1,
      });
      expect(policy['classifications'], [
        {'tool': 'delete_all', 'access': 'write'},
      ]);
    });

    test('a tool returns to the label of the server', () async {
      remote.requireApproval();
      final server = await load();
      await repository.classifyTool(
        server,
        server.tools!.firstWhere((tool) => tool.name == 'query-run'),
        null,
      );
      final update = remote.policies.single;
      // The server says read too, so the audit log has nothing to compare.
      expect(update, isNot(contains('classificationChange')));
      final policy = openMcpDocument('mcpToolPolicy', update['policy'], {
        'policyRevision': '3',
        'stateKeyVersion': 1,
      });
      expect(policy['classifications'], [
        {'tool': 'delete_all', 'access': 'destructive'},
      ]);
    });

    test('nothing is sent for a server that changed or after a lock', () async {
      final server = await load();
      harness.index.put(mcpEntryId, EntryType.mcp, '4');
      await expectLater(
        repository.setAgentsCanReconnect(server, enabled: false),
        failsWith(McpErrorKind.changed),
      );
      final current = await load();
      final pending = repository.setAgentsCanReconnect(current, enabled: false);
      harness.sessions.clear();
      await expectLater(pending, failsWith(McpErrorKind.locked));
      expect(remote.policies, isEmpty);
    });

    for (final (status, kind) in [
      (409, McpErrorKind.changed),
      (403, McpErrorKind.forbidden),
      (500, McpErrorKind.unknown),
      (null, McpErrorKind.networkError),
    ]) {
      test('status $status is $kind', () async {
        final options = RequestOptions(path: '/policy');
        remote.failure = DioException(
          requestOptions: options,
          response: status == null
              ? null
              : Response<void>(requestOptions: options, statusCode: status),
        );
        await expectLater(
          repository.setAgentsCanReconnect(await load(), enabled: false),
          failsWith(kind),
        );
      });
    }
  });

  group('catalog change', () {
    setUp(() {
      remote.requireApproval();
      remote.proposeChange();
    });

    test('shows only the tools the change touches', () async {
      final change = (await load()).catalogChange!;
      expect(change.changeId, mcpIds['otherId']);
      expect([
        for (final item in change.tools) (item.kind.name, item.tool.name),
      ], contains(('removed', 'delete_all')));
      expect(
        change.tools.where((item) => item.kind == McpCatalogChangeKind.changed),
        everyElement(
          isA<McpToolChange>().having(
            (item) => item.before,
            'before',
            isNotNull,
          ),
        ),
      );
    });

    test(
      'a change for another catalog or in automatic mode is not offered',
      () async {
        remote.proposeChange(baseCatalogRevision: '4');
        expect((await load()).catalogChange, isNull);
        remote
          ..body['autoApproveToolChanges'] = true
          ..body['policy'] = mcpEnvelope('policy-automatic')
          ..body['policyRevision'] = '1';
        harness.unlock();
        remote.proposeChange();
        expect((await load()).catalogChange, isNull);
      },
    );

    test('approval seals exactly the shown proposal and approves it', () async {
      final server = await load();
      await repository.decideCatalogChange(server, approve: true);
      final (changeId, decision) = remote.decisions.single;
      expect(changeId, mcpIds['otherId']);
      expect(decision!['expectedCatalogRevision'], '5');
      expect(decision['expectedPolicyRevision'], '2');
      final proposal = mcpObject('proposal')['document'] as Map;
      expect(
        openMcpDocument('mcpCatalog', decision['catalog'], {
          'catalogRevision': '6',
        }),
        proposal,
      );
      final policy = openMcpDocument('mcpToolPolicy', decision['policy'], {
        'policyRevision': '3',
        'stateKeyVersion': 1,
      });
      expect(policy['approvedCatalogRef'], proposal['catalogRef']);
      expect(decision['catalogRef'], proposal['catalogRef']);
    });

    test('rejecting sends nothing sealed', () async {
      await repository.decideCatalogChange(await load(), approve: false);
      expect(remote.decisions.single, (mcpIds['otherId'], null));
    });

    test('a change decided meanwhile shows the newer one', () async {
      final server = await load();
      remote.failure = DioException(
        requestOptions: RequestOptions(),
        response: Response<void>(
          requestOptions: RequestOptions(),
          statusCode: 409,
        ),
      );
      await expectLater(
        repository.decideCatalogChange(server, approve: true),
        failsWith(McpErrorKind.changed),
      );
    });
  });
}
