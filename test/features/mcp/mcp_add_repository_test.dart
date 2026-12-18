import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/mcp/data/repositories/mcp_add_repository_impl.dart';
import 'package:mobile_palladin/features/mcp/data/services/mcp_new_server_sealer.dart';
import 'package:mobile_palladin/features/mcp/domain/entities/mcp_add.dart';
import 'package:mobile_palladin/features/mcp/domain/entities/mcp_server.dart';
import 'package:mobile_palladin/features/vault/data/datasources/entry_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/core/crypto/vault_session_store.dart';
import 'package:mobile_palladin/features/vault/data/models/vault_v2_contracts.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_plaintext.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_v2_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_crypto_service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../support/fake_mcp_provider.dart';
import '../../support/mcp_fixture.dart';
import '../../support/vector_helpers.dart';

class _Vaults extends Mock implements VaultRemoteDatasource {}

class _Entries extends Mock implements EntryRemoteDatasource {}

class _VaultCrypto extends Mock implements VaultCryptoService {}

void main() {
  late McpReaderHarness harness;
  late FakeMcpRemote remote;
  late FakeMcpProvider provider;
  late McpAddRepositoryImpl repository;
  final serverId = mcpIds['entryId']!;
  final keyId = mcpKeyEntryId;
  final created = <Map<String, Object?>>[];
  final vaultKey = testVaultKey(4);

  setUp(() {
    created.clear();
    harness = McpReaderHarness();
    remote = FakeMcpRemote()..created = created;
    provider = FakeMcpProvider()
      ..tools = [
        {
          'name': 'query-run',
          'description': 'Runs a query.',
          'annotations': {'readOnlyHint': true},
        },
      ];
    final vaults = _Vaults();
    when(
      () => vaults.getEncryptedVault(mcpVaultId),
    ).thenAnswer((_) async => {});
    final entries = _Entries();
    when(
      () => entries.issueCreationChallenges(
        mcpVaultId,
        count: any(named: 'count'),
      ),
    ).thenAnswer(
      (invocation) async => [
        serverId,
        keyId,
      ].sublist(0, invocation.namedArguments[#count] as int),
    );
    final vaultCrypto = _VaultCrypto();
    when(
      () => vaultCrypto.openVaultProjection(
        json: any(named: 'json'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
        memberKeyVersion: any(named: 'memberKeyVersion'),
        organizationId: any(named: 'organizationId'),
        vaultId: any(named: 'vaultId'),
      ),
    ).thenAnswer(
      (_) async => OpenedVaultProjection(
        organizationId: mcpScope['organizationId']!,
        vaultId: mcpVaultId,
        vaultKey: testVaultKey(4),
        vaultDiscoveryKey: testVaultDiscoveryKey(5),
        metadata: const MemberVaultMetadata(
          name: 'Vault',
          description: null,
          icon: null,
          color: null,
          grantMode: 'full',
        ),
        epoch: const VaultKeyEpochModel(
          vaultKeyVersion: 4,
          vdkVersion: 5,
          agentMessageKeyVersion: 1,
          manifestSigningKeyVersion: 1,
        ),
        memberKeyGeneration: 3,
        wrapper: const MemberVaultKeyWrapperMetadata(
          wrapperSuiteId: 'x',
          wrappedKeyVersion: 4,
          memberKeyGeneration: 3,
          recipientKeyVersion: 1,
          recipientFingerprint: 'fp',
        ),
      ),
    );
    repository = McpAddRepositoryImpl(
      remote: remote,
      reader: harness.reader,
      vaults: vaults,
      entries: entries,
      vaultCrypto: vaultCrypto,
      sealer: McpNewServerSealer(
        entryCrypto: const EntryV2CryptoService(),
        grants: mcpGrantService(harness, remote),
      ),
      upstream: provider.upstream(),
      crypto: hostMcpCrypto,
    );
  });

  Future<McpAddErrorKind?> failure(Future<Object?> Function() run) async {
    try {
      await run();
      return null;
    } on McpAddException catch (error) {
      return error.kind;
    }
  }

  test('a local address and a local tool have their own errors', () async {
    expect(
      await failure(() async => repository.read('https://printer.local/mcp')),
      McpAddErrorKind.localAddress,
    );
    expect(
      await failure(
        () async => repository.read('{"mcpServers":{"x":{"command":"npx"}}}'),
      ),
      McpAddErrorKind.noRemoteServer,
    );
    expect(
      await failure(() async => repository.read('mcp')),
      McpAddErrorKind.invalidInput,
    );
  });

  test('a pasted key needs no question to the server', () async {
    final source = repository.read(
      '{"mcpServers":{"m":{"url":"$fakeMcpUrl","headers":{"X-Api-Key":"synthetic-api-key"}}}}',
    );
    expect(source.keyHeaderName, 'X-Api-Key');
    expect(source.hasPastedKey, isTrue);
    expect((await repository.detect()).authKind, McpAuthKind.apiKey);
    expect(provider.requests, isEmpty);
  });

  test('a server that needs no sign-in is not saved', () async {
    provider.apiKey = null;
    repository.read(fakeMcpUrl);
    expect(await failure(repository.detect), McpAddErrorKind.authNotRequired);
  });

  test('a refused key keeps nothing and allows a retry', () async {
    repository.read(fakeMcpUrl);
    expect(
      await failure(
        () =>
            repository.connectWithKey(headerName: 'X-Api-Key', value: 'wrong'),
      ),
      McpAddErrorKind.rejected,
    );
    expect(
      await failure(
        () =>
            repository.save(vaultId: mcpVaultId, name: 'Docs', keyLabel: 'Key'),
      ),
      McpAddErrorKind.invalidInput,
    );
    final tools = await repository.connectWithKey(
      headerName: 'X-Api-Key',
      value: 'synthetic-api-key',
    );
    expect(tools.tools.single.name, 'query-run');
  });

  test(
    'saving creates the server, its new Key Entry and the catalog',
    () async {
      repository.read(fakeMcpUrl);
      await repository.connectWithKey(
        headerName: 'X-Api-Key',
        value: 'synthetic-api-key',
      );
      expect(
        await repository.save(
          vaultId: mcpVaultId,
          name: 'Docs',
          keyLabel: 'Docs API key',
        ),
        serverId,
      );
      final body = created.single;
      final entry = body['entry']! as Map<String, dynamic>;
      final keyEntry = body['keyEntry']! as Map<String, dynamic>;
      expect(entry['deliveryPolicy'], 'callOnly');
      expect(keyEntry['entryId'], keyId);
      const crypto = EntryV2CryptoService();
      Future<Map<String, dynamic>> open(
        Map<String, dynamic> created,
        String id,
      ) => crypto.openMemberSecret(
        entryKey: created['entryKey'] as Map<String, dynamic>,
        memberSecret: created['memberSecret'] as Map<String, dynamic>,
        vaultKey: vaultKey,
        organizationId: mcpScope['organizationId']!,
        vaultId: mcpVaultId,
        entryId: id,
      );
      final secret = await open(entry, serverId);
      final auth = (secret['content'] as Map)['auth'] as Map;
      expect(auth['keyEntryId'], keyId);
      expect(auth['headerName'], 'X-Api-Key');
      final key = await open(keyEntry, keyId);
      expect((key['content'] as Map)['value'], 'synthetic-api-key');
      expect(key['discoverable'], isFalse);
      final catalogKey = core.mcpKeyFromValue(
        kind: 'mcp-catalog-key',
        value:
            ((secret['content'] as Map)['catalogKey'] as Map)['value']
                as String,
      );
      final catalog =
          jsonDecode(
                core.mcpOpenObject(
                  kind: 'mcpCatalog',
                  key: catalogKey,
                  contextJson: jsonEncode({
                    'organizationId': mcpScope['organizationId'],
                    'vaultId': mcpVaultId,
                    'entryId': serverId,
                    'catalogRevision': '1',
                  }),
                  envelopeJson: jsonEncode(body['catalog']),
                ),
              )
              as Map;
      expect((catalog['tools'] as List).single['name'], 'query-run');
      // The key went to the server alone.
      expect(
        provider.requests.every(
          (request) => request.uri.toString() == fakeMcpUrl,
        ),
        isTrue,
      );
    },
  );

  test('a lock ends the add', () async {
    repository.read(fakeMcpUrl);
    harness.sessions.clear();
    expect(
      await failure(
        () => repository.connectWithKey(headerName: 'X-Api-Key', value: 'x'),
      ),
      McpAddErrorKind.locked,
    );
  });
}
