import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/mcp/data/repositories/mcp_repository_impl.dart';
import 'package:mobile_palladin/features/mcp/data/services/mcp_crypto_service.dart';
import 'package:mobile_palladin/features/mcp/data/services/mcp_server_material.dart';
import 'package:mobile_palladin/features/mcp/data/upstream/mcp_oauth_client.dart';
import 'package:mobile_palladin/features/mcp/domain/entities/mcp_server.dart';
import 'package:mobile_palladin/features/mcp/domain/exceptions/mcp_exceptions.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mocktail/mocktail.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../support/mcp_fixture.dart';

void main() {
  late McpReaderHarness harness;
  late FakeMcpRemote remote;
  late MemoryRevisionFloors revoked;
  late MockCanonical canonical;
  late MockRevoker revoker;
  late MockEditSignIn signIn;
  late McpRepositoryImpl repository;
  Uint8List? edited;
  ({String issuer, Map<dynamic, dynamic> tokens})? revokedWith;
  final otherGrant = mcpIds['otherId']!;

  setUpAll(() {
    registerFallbackValue(McpReaderHarness.entry(EntryType.mcp, '3'));
    registerFallbackValue(signedIn());
  });

  setUp(() {
    edited = null;
    harness = McpReaderHarness();
    remote = FakeMcpRemote();
    revoked = MemoryRevisionFloors();
    canonical = MockCanonical();
    revoker = MockRevoker();
    signIn = MockEditSignIn();
    when(() => signIn.discard(any())).thenAnswer((invocation) async {
      remote.events.add('discard');
      (invocation.positionalArguments.single as McpSignedIn).tokenState.clear();
    });
    when(
      () => canonical.prepareMcpUpdate(
        expected: any(named: 'expected'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
        next: any(named: 'next'),
      ),
    ).thenAnswer((invocation) async {
      final next =
          invocation.namedArguments[#next] as Uint8List Function(Uint8List);
      final current = mcpSecretBytes('oauth');
      final bytes = next(current);
      // As the Entry service does before every MCP write.
      core.mcpCheckMemberSecretSuccessor(previous: current, next: bytes);
      edited = Uint8List.fromList(bytes);
      return (
        body: <String, dynamic>{'baseRevision': '3'},
        secret: bytes,
        revision: '4',
      );
    });
    when(
      () => revoker.revoke(
        issuer: any(named: 'issuer'),
        tokens: any(named: 'tokens'),
        client: any(named: 'client'),
      ),
    ).thenAnswer((invocation) async {
      remote.events.add('revoke');
      revokedWith = (
        issuer: invocation.namedArguments[#issuer] as String,
        tokens: {...invocation.namedArguments[#tokens] as Map},
      );
      return true;
    });
    final grants = mcpGrantService(harness, remote, revoked: revoked);
    repository = McpRepositoryImpl(
      editing: mcpEditing(
        harness,
        remote,
        canonical: canonical,
        revoker: revoker,
        revoked: revoked,
        signIn: signIn,
      ),
      crypto: hostMcpCrypto,
      remote: remote,
      reader: harness.reader,
      grants: grants,
      canRepairGrants: () async => true,
      revoked: revoked,
      rotation: MockRotation(),
    );
    remote.dependents = [
      mcpDependentJson(mcpGrantJson()),
      mcpDependentJson(mcpGrantJson(id: otherGrant)),
    ];
  });

  Map<String, dynamic> content() =>
      (jsonDecode(utf8.decode(edited!)) as Map<String, dynamic>)['content']
          as Map<String, dynamic>;

  Future<McpPreviousSession> save(McpServerEdit edit) async => repository
      .updateServer(await repository.server(mcpVaultId, mcpEntryId), edit);

  McpServerEdit keyEdit(String url, {McpExtraHeadersChoice? headers}) =>
      McpServerEdit(
        name: 'Analytics',
        description: '',
        keyConnection: McpKeyConnection(
          url: url,
          headerName: 'X-Api-Key',
          keyEntry: harness.reader.find(mcpVaultId, mcpKeyEntryId)!,
        ),
        extraHeaders: headers,
      );

  test('a new name keeps the connection and every grant', () async {
    expect(
      await save(const McpServerEdit(name: ' Analytics ', description: '')),
      McpPreviousSession.none,
    );
    final update = remote.updates.single;
    expect(update['resetConnection'], isFalse);
    expect(update.containsKey('keyEntryId'), isFalse);
    final packages = (update['update'] as Map)['mcpGrantPackages'] as List;
    expect(packages, hasLength(2));
    expect(remote.leases, isEmpty);
    verifyNever(
      () => revoker.revoke(
        issuer: any(named: 'issuer'),
        tokens: any(named: 'tokens'),
        client: any(named: 'client'),
      ),
    );
    expect(
      await harness.floors.floorOf(mcpVaultId, mcpEntryId),
      BigInt.from(4),
    );
  });

  test('a grant revoked here gets no package', () async {
    await revoked.addRevoked(mcpVaultId, mcpEntryId, mcpIds['grantId']!);
    await save(const McpServerEdit(name: 'Analytics', description: ''));
    final packages =
        (remote.updates.single['update'] as Map)['mcpGrantPackages'] as List;
    expect((packages.single as Map)['package']['grantId'], otherGrant);
  });

  group('extra headers on another origin', () {
    test('nothing is saved until the member decides', () async {
      await expectLater(
        save(keyEdit('https://other.example.com/mcp')),
        throwsA(
          isA<McpException>().having(
            (error) => error.kind,
            'kind',
            McpErrorKind.extraHeadersUndecided,
          ),
        ),
      );
      expect(remote.updates, isEmpty);
      expect(remote.leases, isEmpty);
    });

    test('kept headers move with the server', () async {
      await save(
        keyEdit(
          'https://other.example.com/mcp',
          headers: McpExtraHeadersChoice.keep,
        ),
      );
      expect(content()['extraHeaders'], [
        {'name': 'X-Region', 'value': 'eu'},
      ]);
      expect(content()['server'], {
        'url': 'https://other.example.com/mcp',
        'host': 'other.example.com',
      });
    });

    test('removed headers never reach the new host', () async {
      await save(
        keyEdit(
          'https://other.example.com/mcp',
          headers: McpExtraHeadersChoice.remove,
        ),
      );
      expect(content()['extraHeaders'], isEmpty);
    });

    test('the same origin keeps them without a question', () async {
      await save(keyEdit('https://mcp.example.com/v2/mcp'));
      expect(content()['extraHeaders'], hasLength(1));
    });
  });

  test('leaving OAuth saves first, then ends the old session', () async {
    final result = await save(keyEdit('https://mcp.example.com/mcp?tenant=1'));
    expect(result, McpPreviousSession.revoked);
    expect(remote.leases, [true]);
    expect(remote.events, ['update', 'revoke']);
    final update = remote.updates.single;
    expect(update['resetConnection'], isTrue);
    expect(update['keyEntryId'], mcpKeyEntryId);
    final auth = content()['auth'] as Map;
    expect(auth['kind'], 'header');
    expect(auth['keyEntryId'], mcpKeyEntryId);
    // Only the old issuer gets the old tokens, which leave memory after.
    expect(revokedWith!.issuer, 'https://auth.example.com');
    expect(revokedWith!.tokens['refreshToken'], isNotNull);
  });

  test('a failure after the save still ends the old session', () async {
    harness.floors.failRaiseTo = '4';
    expect(
      await save(keyEdit('https://mcp.example.com/mcp?tenant=1')),
      McpPreviousSession.revoked,
    );
    expect(remote.events, ['update', 'revoke']);
  });

  test('a Key that changed after the member chose it is not sealed', () async {
    final edit = keyEdit('https://mcp.example.com/mcp?tenant=1');
    harness.index.put(mcpKeyEntryId, EntryType.key, '6');
    await expectLater(
      save(edit),
      throwsA(
        isA<McpException>().having(
          (error) => error.kind,
          'kind',
          McpErrorKind.changed,
        ),
      ),
    );
    expect(remote.events, isEmpty);
  });

  test('tokens taken without the lease leave a warning', () async {
    remote.leaseFailure = conflict('mcp-lease-held');
    expect(
      await save(keyEdit('https://mcp.example.com/mcp?tenant=1')),
      McpPreviousSession.mayRemain,
    );
    expect(remote.events, ['update', 'revoke']);
  });

  test('a refused save never ends the old session', () async {
    remote.updateFailure = conflict('stale-revision');
    await expectLater(
      save(keyEdit('https://mcp.example.com/mcp?tenant=1')),
      throwsA(
        isA<McpException>().having(
          (error) => error.kind,
          'kind',
          McpErrorKind.changed,
        ),
      ),
    );
    expect(remote.events, isEmpty);
    expect(await harness.floors.floorOf(mcpVaultId, mcpEntryId), isNot(4));
  });

  test('an older revision than this device has seen is not edited', () async {
    final server = await repository.server(mcpVaultId, mcpEntryId);
    await harness.floors.raise(mcpVaultId, {mcpEntryId: '9'});
    await expectLater(
      repository.updateServer(
        server,
        const McpServerEdit(name: 'Analytics', description: ''),
      ),
      throwsA(
        isA<McpException>().having(
          (error) => error.kind,
          'kind',
          McpErrorKind.behind,
        ),
      ),
    );
    expect(remote.updates, isEmpty);
  });

  test('the edit form reads the saved address and sign-in', () async {
    final connection = await repository.connection(
      McpReaderHarness.entry(EntryType.mcp, '3'),
    );
    expect(connection.url, 'https://mcp.example.com/mcp?tenant=1');
    expect(connection.authKind, McpAuthKind.oauth);
    expect(connection.extraHeaderNames, ['X-Region']);
  });

  test('a failure before the save takes no lease', () async {
    when(
      () => canonical.prepareMcpUpdate(
        expected: any(named: 'expected'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
        next: any(named: 'next'),
      ),
    ).thenThrow(const FormatException('unreadable'));
    await expectLater(
      save(keyEdit('https://mcp.example.com/mcp?tenant=1')),
      throwsA(isA<McpException>()),
    );
    expect(remote.leases, isEmpty);
    expect(remote.events, isEmpty);
  });

  group('a new OAuth sign-in', () {
    const url = 'https://other.example.com/mcp';
    late McpSignedIn pending;
    setUp(() {
      pending = signedIn();
      when(() => signIn.take(mcpEntryId, url)).thenReturn(pending);
    });
    const edit = McpServerEdit(
      name: 'Analytics',
      description: '',
      oauthUrl: url,
      extraHeaders: McpExtraHeadersChoice.remove,
    );

    test(
      'saves the new address, then its tokens, then ends the old session',
      () async {
        expect(await save(edit), McpPreviousSession.revoked);
        expect(remote.events, ['update', 'reconnection', 'revoke']);
        expect(remote.leases, [true, true]);
        expect(remote.updates.single['resetConnection'], isTrue);
        expect(content()['auth'], {
          'kind': 'oauth',
          'issuer': 'https://auth.other.example.com',
          'resource': url,
          'scopes': ['mcp'],
          'preRegisteredClient': null,
          'subject': 'synthetic-subject',
          'accountLabel': 'synthetic@example.invalid',
        });
        // The tokens open only for the new issuer and the new server.
        final stored = remote.reconnections.single;
        final material = McpServerMaterial.open(
          edited!,
          scope: {...mcpScope, 'entryId': mcpEntryId},
        );
        final revision = stored['expectedStateRevision'] as String?;
        final tokens = hostMcpCrypto.openTokenState(
          material,
          stateRevision: McpCryptoService.nextRevision(revision ?? '0'),
          tokenState: stored['tokenState'] as Map<String, dynamic>,
        );
        expect(tokens['accessToken'], 'synthetic-new-access');
        material.dispose();
        // The old tokens go only to the old issuer.
        expect(revokedWith!.issuer, 'https://auth.example.com');
        expect(
          revokedWith!.tokens['accessToken'],
          isNot('synthetic-new-access'),
        );
        expect(pending.tokenState, isEmpty);
      },
    );

    test(
      'a refused save ends the new tokens and keeps the old session',
      () async {
        remote.updateFailure = conflict('stale-revision');
        await expectLater(save(edit), throwsA(isA<McpException>()));
        expect(remote.events, ['discard']);
        expect(remote.reconnections, isEmpty);
      },
    );

    test(
      'tokens that cannot be stored end, and the old session still ends',
      () async {
        remote.reconnectionFailure = conflict('mcp-lease-held');
        expect(await save(edit), McpPreviousSession.revoked);
        expect(remote.events, ['update', 'discard', 'revoke']);
      },
    );

    test('a save without the sign-in it names sends nothing', () async {
      when(
        () => signIn.take(mcpEntryId, url),
      ).thenThrow(const McpException(McpErrorKind.signInNotCompleted));
      await expectLater(save(edit), throwsA(isA<McpException>()));
      expect(remote.events, isEmpty);
    });
  });
}

DioException conflict(String code) => DioException(
  requestOptions: RequestOptions(),
  response: Response(
    requestOptions: RequestOptions(),
    statusCode: 409,
    data: {'code': code},
  ),
);

McpSignedIn signedIn() => McpSignedIn(
  issuer: 'https://auth.other.example.com',
  resource: 'https://other.example.com/mcp',
  accountLabel: 'synthetic@example.invalid',
  tokenState: {
    'schema': 'palladin.mcp-token-state.v1',
    'issuer': 'https://auth.other.example.com',
    'serverOrigin': 'https://other.example.com',
    'clientId': 'synthetic-client',
    'clientSecret': null,
    'accessToken': 'synthetic-new-access',
    'accessTokenExpiresAt': '2026-12-18T13:00:00Z',
    'refreshToken': 'synthetic-new-refresh',
    'refreshTokenExpiresAt': null,
    'obtainedAt': '2026-12-18T12:00:00Z',
    'scopes': ['mcp'],
    'subject': 'synthetic-subject',
  },
);
