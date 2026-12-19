import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/mcp/data/repositories/mcp_add_repository_impl.dart';
import 'package:mobile_palladin/features/mcp/data/services/mcp_new_server_sealer.dart';
import 'package:mobile_palladin/features/mcp/data/upstream/mcp_oauth_callbacks.dart';
import 'package:mobile_palladin/features/mcp/data/upstream/mcp_oauth_client.dart';
import 'package:mobile_palladin/features/mcp/domain/entities/mcp_add.dart';
import 'package:mobile_palladin/features/mcp/domain/entities/mcp_server.dart';
import 'package:mobile_palladin/features/vault/data/datasources/entry_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/core/crypto/vault_session_store.dart';
import 'package:mobile_palladin/features/vault/data/models/vault_v2_contracts.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_plaintext.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_v2_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_crypto_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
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
  final redirect = Uri.parse(
    'https://panel.example.invalid/oauth/mcp/callback',
  );
  final callbacks = McpOAuthCallbacks(redirectUri: redirect);
  final launched = <Uri>[];
  late MockRevoker revoker;
  final revokedAt = <String>[];
  late Uri Function(Uri url) browser;

  setUp(() {
    created.clear();
    launched.clear();
    browser = (url) => redirect.replace(
      queryParameters: {
        'code': 'synthetic-code',
        'state': url.queryParameters['state'],
        'iss': 'https://auth.example.com',
      },
    );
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
    revoker = MockRevoker();
    revokedAt.clear();
    when(
      () => revoker.revoke(
        issuer: any(named: 'issuer'),
        tokens: any(named: 'tokens'),
        client: any(named: 'client'),
      ),
    ).thenAnswer((invocation) async {
      revokedAt.add(invocation.namedArguments[#issuer] as String);
      return true;
    });
    repository = McpAddRepositoryImpl(
      revoker: revoker,
      remote: remote,
      reader: harness.reader,
      vaults: vaults,
      entries: entries,
      vaultCrypto: vaultCrypto,
      sealer: McpNewServerSealer(
        entryCrypto: const EntryV2CryptoService(),
        grants: mcpGrantService(harness, remote),
      ),
      oauth: McpOAuthClient(
        upstream: provider.upstream(),
        callbacks: callbacks,
        launch: (url) async {
          launched.add(url);
          // The provider answers in the browser; the app gets the link.
          scheduleMicrotask(() => callbacks.accept(browser(url)));
          return true;
        },
        clientName: 'Palladin',
        now: () => DateTime.utc(2026, 12, 18, 12),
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

  test('an existing Key that changed after the test is not saved', () async {
    provider.apiKey = null;
    repository.read(fakeMcpUrl);
    await repository.connectWithKey(
      headerName: 'X-Api-Key',
      keyEntry: harness.reader.find(mcpVaultId, mcpKeyEntryId)!,
    );
    harness.index.put(mcpKeyEntryId, EntryType.key, '6');
    expect(
      await failure(
        () => repository.save(vaultId: mcpVaultId, name: 'Docs', keyLabel: ''),
      ),
      McpAddErrorKind.unknown,
    );
    expect(created, isEmpty);
  });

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

  group('sign-in', () {
    void serveProvider({bool iss = true}) {
      provider
        ..apiKey = (
          name: 'Authorization',
          value: 'Bearer synthetic-access-token',
        )
        ..documents.addAll({
          'https://mcp.example.com/.well-known/oauth-protected-resource/mcp':
              FakeAnswer.json({
                'resource': fakeMcpUrl,
                'authorization_servers': ['https://auth.example.com'],
                'scopes_supported': ['mcp'],
              }),
          'https://auth.example.com/.well-known/oauth-authorization-server':
              FakeAnswer.json({
                'issuer': 'https://auth.example.com',
                'authorization_endpoint': 'https://auth.example.com/authorize',
                'token_endpoint': 'https://auth.example.com/token',
                'registration_endpoint': 'https://auth.example.com/register',
                'code_challenge_methods_supported': ['S256'],
                'authorization_response_iss_parameter_supported': iss,
                'scopes_supported': ['mcp', 'offline_access'],
              }),
          'https://auth.example.com/register': FakeAnswer.json({
            'client_id': 'synthetic-client',
            'token_endpoint_auth_method': 'none',
          }, status: 201),
          'https://auth.example.com/token': FakeAnswer.json({
            'access_token': 'synthetic-access-token',
            'token_type': 'Bearer',
            'expires_in': 3600,
            'refresh_token': 'synthetic-refresh-token',
            'scope': 'mcp offline_access',
          }),
        });
    }

    test(
      'signs in, lists with the token and saves the tokens sealed',
      () async {
        serveProvider();
        repository.read(fakeMcpUrl);
        final detection = await repository.detect();
        expect(detection.authKind, McpAuthKind.oauth);
        expect(detection.signInHost, 'auth.example.com');
        final tools = await repository.signIn();
        expect(tools.tools.single.name, 'query-run');
        expect(tools.automaticRefresh, isTrue);
        // PKCE, a fresh state and the resource in the browser request.
        final url = launched.single;
        expect(url.queryParameters['code_challenge_method'], 'S256');
        expect(url.queryParameters['resource'], fakeMcpUrl);
        expect(url.queryParameters['redirect_uri'], redirect.toString());
        final token = provider.requests.firstWhere(
          (request) => request.uri.path == '/token',
        );
        final form = Uri.splitQueryString(token.body);
        expect(form['code'], 'synthetic-code');
        expect(form['code_verifier'], hasLength(43));
        expect(form['client_id'], 'synthetic-client');

        await repository.save(vaultId: mcpVaultId, name: 'Docs', keyLabel: '');
        final body = created.single;
        expect(body.containsKey('keyEntry'), isFalse);
        expect(body['tokenState'], isA<Map>());
        final secret = await const EntryV2CryptoService().openMemberSecret(
          entryKey: (body['entry']! as Map)['entryKey'] as Map<String, dynamic>,
          memberSecret:
              (body['entry']! as Map)['memberSecret'] as Map<String, dynamic>,
          vaultKey: vaultKey,
          organizationId: mcpScope['organizationId']!,
          vaultId: mcpVaultId,
          entryId: serverId,
        );
        final auth = (secret['content'] as Map)['auth'] as Map;
        expect(auth['kind'], 'oauth');
        expect(auth['issuer'], 'https://auth.example.com');
        expect(auth['resource'], fakeMcpUrl);
        expect(auth['scopes'], ['mcp', 'offline_access']);
      },
    );

    test(
      'an answer from another issuer is refused before the code is sent',
      () async {
        serveProvider();
        browser = (url) => redirect.replace(
          queryParameters: {
            'code': 'synthetic-code',
            'state': url.queryParameters['state'],
            'iss': 'https://evil.example.com',
          },
        );
        repository.read(fakeMcpUrl);
        await repository.detect();
        expect(await failure(repository.signIn), McpAddErrorKind.oauthRefused);
        expect(
          provider.requests.where((request) => request.uri.path == '/token'),
          isEmpty,
        );
      },
    );

    test('a sign-in the add drops ends at the provider', () async {
      serveProvider();
      repository.read(fakeMcpUrl);
      await repository.detect();
      await repository.signIn();
      repository.clear();
      await pumpEventQueue();
      expect(revokedAt, ['https://auth.example.com']);
    });

    test('a saved sign-in is never revoked', () async {
      serveProvider();
      repository.read(fakeMcpUrl);
      await repository.detect();
      await repository.signIn();
      await repository.save(vaultId: mcpVaultId, name: 'Docs', keyLabel: '');
      repository.clear();
      await pumpEventQueue();
      expect(revokedAt, isEmpty);
    });

    test('a refused sign-in saves nothing and can be repeated', () async {
      serveProvider();
      browser = (url) => redirect.replace(
        queryParameters: {
          'error': 'access_denied',
          'state': url.queryParameters['state'],
          'iss': 'https://auth.example.com',
        },
      );
      repository.read(fakeMcpUrl);
      await repository.detect();
      expect(
        await failure(repository.signIn),
        McpAddErrorKind.signInNotCompleted,
      );
      expect(
        await failure(
          () =>
              repository.save(vaultId: mcpVaultId, name: 'Docs', keyLabel: ''),
        ),
        McpAddErrorKind.invalidInput,
      );
    });
  });
}
