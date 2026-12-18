import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/mcp/data/repositories/mcp_repository_impl.dart';
import 'package:mobile_palladin/features/mcp/data/services/mcp_crypto_service.dart';
import 'package:mobile_palladin/features/mcp/data/services/mcp_server_material.dart';
import 'package:mobile_palladin/features/mcp/data/services/mcp_state_key_rotation.dart';
import 'package:mobile_palladin/features/mcp/domain/exceptions/mcp_exceptions.dart';
import 'package:mobile_palladin/features/vault/data/services/canonical_entry_detail_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mocktail/mocktail.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:palladin_crypto/test_vectors.dart' as vectors;

import '../../support/mcp_fixture.dart';
import '../../support/vector_helpers.dart';

class _Canonical extends Mock implements CanonicalEntryDetailService {}

Matcher failsWith(McpErrorKind kind) =>
    throwsA(isA<McpException>().having((e) => e.kind, 'kind', kind));

DioException conflict(String code) => DioException(
  requestOptions: RequestOptions(),
  response: Response<Map<String, dynamic>>(
    requestOptions: RequestOptions(),
    statusCode: 409,
    data: {'code': code},
  ),
);

void main() {
  late McpReaderHarness harness;
  late FakeMcpRemote remote;
  late MemoryRevisionFloors revoked;
  late _Canonical canonical;
  late McpRepositoryImpl repository;
  late Uint8List rotated;
  var mayRotate = true;
  final otherGrant = mcpIds['otherId']!;

  setUpAll(
    () => registerFallbackValue(McpReaderHarness.entry(EntryType.mcp, '3')),
  );

  setUp(() {
    mayRotate = true;
    harness = McpReaderHarness();
    remote = FakeMcpRemote();
    revoked = MemoryRevisionFloors();
    canonical = _Canonical();
    when(
      () => canonical.prepareMcpUpdate(
        expected: any(named: 'expected'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
        next: any(named: 'next'),
      ),
    ).thenAnswer((invocation) async {
      final next =
          invocation.namedArguments[#next] as Uint8List Function(Uint8List);
      rotated = next(mcpSecretBytes('oauth'));
      return (
        body: <String, dynamic>{'baseRevision': '3'},
        secret: Uint8List.fromList(rotated),
        revision: '4',
      );
    });
    final grants = mcpGrantService(harness, remote, revoked: revoked);
    repository = McpRepositoryImpl(
      editing: mcpEditing(harness, remote),
      crypto: hostMcpCrypto,
      remote: remote,
      reader: harness.reader,
      grants: grants,
      canRepairGrants: () async => mayRotate,
      revoked: revoked,
      rotation: McpStateKeyRotation(
        remote: remote,
        reader: harness.reader,
        grants: grants,
        canonical: canonical,
        floors: harness.floors,
        revoked: revoked,
      ),
    );
    remote.dependents = [
      mcpDependentJson(mcpGrantJson()),
      mcpDependentJson(mcpGrantJson(id: otherGrant)),
    ];
  });

  McpServerMaterial next() =>
      McpServerMaterial.open(Uint8List.fromList(rotated), scope: mcpScope);

  Map<String, dynamic> openWith(
    String kind,
    core.SecretKeyHandle key,
    Map<String, Object?> context,
    Object? envelope,
  ) =>
      jsonDecode(
            core.mcpOpenObject(
              kind: kind,
              key: key,
              contextJson: jsonEncode({...mcpScope, ...context}),
              envelopeJson: jsonEncode(envelope),
            ),
          )
          as Map<String, dynamic>;

  test(
    'a revoke ends with new keys and packages for the others only',
    () async {
      await revoked.addRevoked(mcpVaultId, mcpEntryId, mcpIds['grantId']!);
      await repository.rotateStateKey(mcpVaultId, mcpEntryId);

      final rotation = remote.rotations.single;
      final keys = next();
      expect(keys.stateKeyVersion, 2);
      expect(rotation['newStateKeyVersion'], 2);
      expect(rotation['expectedPolicyRevision'], '1');
      expect(rotation['leaseToken'], 'lease');
      expect(rotation['expectedStateRevision'], '7');
      // The same policy and tokens, readable only with the new keys.
      expect(
        openWith('mcpToolPolicy', keys.policyKey, {
          'policyRevision': '2',
          'stateKeyVersion': 2,
        }, rotation['policy']),
        mcpObject('policy-automatic')['document'],
      );
      final tokens = openWith('mcpTokenState', keys.stateKey, {
        'stateRevision': '8',
        'stateKeyVersion': 2,
        'issuer': keys.issuer,
        'serverOrigin': core.mcpServerOrigin(url: keys.serverUrl),
      }, rotation['tokenState']);
      expect(tokens['refreshToken'], isNotNull);
      final packages = (rotation['update'] as Map)['mcpGrantPackages'] as List;
      expect(packages, hasLength(1));
      expect((packages.single as Map)['package']['grantId'], otherGrant);
      expect((packages.single as Map)['package']['mcpRevision'], '4');
      // The remaining copy keeps its Agent and moves to the new state key.
      final copy = openWith('mcpGrantScope', mcpVaultKey(), {
        'grantId': otherGrant,
        'packageRevision': '2',
        'vaultKeyVersion': mcpVaultKeyVersion,
        'stateKeyVersion': 2,
      }, (packages.single as Map)['memberScope']);
      expect((copy['recipient'] as Map)['agentKeyVersion'], 2);
      // The remaining Agent opens the new keys; nothing names the revoked one.
      final vectorKeys = (mcpVectors['keys'] as Map);
      final payload = vectors.mcpOpenAccessPackage(
        packageJson: jsonEncode((packages.single as Map)['package']),
        agentPrivateKey: hexBytes(
          (vectorKeys['agentEncryption'] as Map)['privateKeyHex'] as String,
        ),
        expectedJson: jsonEncode({
          ...mcpScope,
          'mcpEntryId': mcpEntryId,
          'grantId': otherGrant,
          'agentId': mcpIds['agentId'],
          'agentAccessEpoch': 2,
          'mcpRevision': '4',
          'packageRevision': '2',
          'recipientAgentKeyVersion': 2,
          'vaultSigningPublication':
              ((vectorKeys['vaultSigning'] as Map)['current']
                  as Map)['publication'],
        }),
      );
      final rotatedKeys =
          (jsonDecode(utf8.decode(rotated)) as Map)['content'] as Map;
      final previousKeys =
          (jsonDecode(utf8.decode(mcpSecretBytes('oauth'))) as Map)['content']
              as Map;
      expect(payload, contains((rotatedKeys['stateKey'] as Map)['value']));
      expect(
        payload,
        isNot(contains((previousKeys['stateKey'] as Map)['value'])),
      );
      // Only this device's own commit ends the record, and raises the floor.
      expect(await revoked.revokedOn(mcpVaultId, mcpEntryId), isEmpty);
      expect(
        await harness.floors.floorOf(mcpVaultId, mcpEntryId),
        BigInt.from(4),
      );
      keys.dispose();
    },
  );

  test('a lost race is retried until this rotation commits', () async {
    await revoked.addRevoked(mcpVaultId, mcpEntryId, mcpIds['grantId']!);
    remote.rotationFailures.add(conflict('mcp-policy-stale'));
    await repository.rotateStateKey(mcpVaultId, mcpEntryId);
    expect(remote.rotations, hasLength(1));
    expect(await revoked.revokedOn(mcpVaultId, mcpEntryId), isEmpty);
  });

  test('a server that still wants the revoked grant is not ended', () async {
    await revoked.addRevoked(mcpVaultId, mcpEntryId, mcpIds['grantId']!);
    remote.rotationFailures.add(conflict('mcp-grant-refresh-incomplete'));
    await expectLater(
      repository.rotateStateKey(mcpVaultId, mcpEntryId),
      failsWith(McpErrorKind.accessNotEnded),
    );
    expect(await revoked.revokedOn(mcpVaultId, mcpEntryId), {
      mcpIds['grantId'],
    });
  });

  test('a member without both permissions leaves it to the next', () async {
    mayRotate = false;
    await repository.rotateStateKey(mcpVaultId, mcpEntryId);
    expect(remote.rotations, isEmpty);
  });

  test('an unlock continues every unfinished rotation', () async {
    await revoked.addRevoked(mcpVaultId, mcpEntryId, mcpIds['grantId']!);
    await repository.resumeRotations();
    expect(remote.rotations, hasLength(1));
  });

  test('a refused key change sends nothing and keeps the record', () async {
    await revoked.addRevoked(mcpVaultId, mcpEntryId, mcpIds['grantId']!);
    when(
      () => canonical.prepareMcpUpdate(
        expected: any(named: 'expected'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
        next: any(named: 'next'),
      ),
    ).thenThrow(
      const core.PalladinCryptoException(
        kind: 'Error',
        message: 'mcp-keys-changed',
      ),
    );
    await expectLater(
      repository.rotateStateKey(mcpVaultId, mcpEntryId),
      failsWith(McpErrorKind.accessNotEnded),
    );
    expect(remote.rotations, isEmpty);
    expect(await revoked.revokedOn(mcpVaultId, mcpEntryId), {
      mcpIds['grantId'],
    });
  });

  test(
    'the core seals nothing for keys that are not the next rotation',
    () async {
      await revoked.addRevoked(mcpVaultId, mcpEntryId, mcpIds['grantId']!);
      when(
        () => canonical.prepareMcpUpdate(
          expected: any(named: 'expected'),
          memberPrivateKey: any(named: 'memberPrivateKey'),
          next: any(named: 'next'),
        ),
      ).thenAnswer((_) async {
        // One version higher, but the policy key is the old one.
        final current =
            jsonDecode(utf8.decode(mcpSecretBytes('oauth')))
                as Map<String, dynamic>;
        final next =
            jsonDecode(
                  utf8.decode(
                    McpCryptoService.rotatedMemberSecret(
                      mcpSecretBytes('oauth'),
                    ),
                  ),
                )
                as Map<String, dynamic>;
        (next['content'] as Map)['policyKey'] =
            (current['content'] as Map)['policyKey'];
        return (
          body: <String, dynamic>{'baseRevision': '3'},
          secret: canonicalVaultJson(next),
          revision: '4',
        );
      });
      await expectLater(
        repository.rotateStateKey(mcpVaultId, mcpEntryId),
        failsWith(McpErrorKind.accessNotEnded),
      );
      expect(remote.rotations, isEmpty);
      expect(await revoked.revokedOn(mcpVaultId, mcpEntryId), {
        mcpIds['grantId'],
      });
    },
  );
}
