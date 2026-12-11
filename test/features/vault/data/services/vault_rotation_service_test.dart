import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/recipient_key_wrapper.dart'
    show WrapperSuite;
import 'package:mobile_palladin/core/crypto/signature/signature_suite.dart';
import 'package:mocktail/mocktail.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:palladin_crypto/test_vectors.dart' as vectors;
import 'package:mobile_palladin/features/vault/data/datasources/vault_rotation_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/models/vault_rotation_models.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_aad.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_bytes.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_signing_key.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_service.dart';

import '../../../../support/vector_helpers.dart';

class _Remote extends Mock implements VaultRotationRemoteDatasource {}

class _Crypto extends Mock implements VaultRotationCryptoService {}

void main() {
  late _Remote remote;
  late _Crypto crypto;
  late VaultRotationService service;
  late VaultRotationModel rotation;
  late VaultRotationClaimModel claim;
  late SignatureSuiteService suites;
  late VaultRotationCryptoService realCrypto;
  // The current Vault signing key: the Ed25519 seed the claim's current
  // private-key projection opens to.
  final currentSeed = Uint8List.fromList(List.filled(32, 5));
  late Map<String, Object> currentAnchor;

  setUpAll(() async {
    suites = SignatureSuiteService();
    realCrypto = VaultRotationCryptoService();
    final seed = testSigningKey(currentSeed);
    final publicKey = suites.derivePublicKey(SignatureSuiteIds.ed25519, seed);
    seed.dispose();
    final publication = SigningKeyPublication(
      signatureSuiteId: SignatureSuiteIds.ed25519,
      keyKind: SigningKeyKinds.vaultSigning,
      keyVersion: 1,
      publicKey: VaultProtocolBytes.base64UrlEncode(publicKey),
    );
    currentAnchor = {
      'protocolVersion': 2,
      'schemeId': SignatureSuiteIds.ed25519,
      'keyKind': 'manifestSigning',
      'keyVersion': 1,
      'encodedPublicKey': publication.publicKey,
      'fingerprint': VaultProtocolBytes.base64UrlEncode(
        suites.fingerprint(publication),
      ),
    };
    registerFallbackValue(CancelToken());
    registerFallbackValue(Uint8List(0));
    registerFallbackValue(VaultAadProfile.vaultDiscoveryKey);
    registerFallbackValue(WrapperSuite.xwingV1);
    registerFallbackValue(VaultSigner.generate(suites: suites, keyVersion: 1));
    registerFallbackValue(
      const VaultKeyEpochModel(
        vaultKeyVersion: 1,
        vdkVersion: 1,
        agentMessageKeyVersion: 1,
        manifestSigningKeyVersion: 1,
      ),
    );
  });

  setUp(() {
    remote = _Remote();
    crypto = _Crypto();
    service = VaultRotationService(remote: remote, crypto: crypto);
    rotation = _rotation();
    claim = _claim(rotation);
    when(() => remote.listPending(any())).thenAnswer((_) async => [rotation]);
    when(
      () => remote.claim(rotation.vaultId, rotation.id, any()),
    ).thenAnswer((_) async => claim);
    when(
      () => remote.currentManifestSigningPublicKey(
        rotation.vaultId,
        rotation.id,
        any(),
        any(),
      ),
    ).thenAnswer((_) async => Map<String, dynamic>.of(currentAnchor));
    when(() => crypto.signatureSuites()).thenAnswer((_) async => suites);
    when(
      () => crypto.openRotationTargetSigner(
        any(),
        keyVersion: any(named: 'keyVersion'),
      ),
    ).thenAnswer(
      (invocation) => realCrypto.openRotationTargetSigner(
        invocation.positionalArguments.first as core.SecretKeyHandle,
        keyVersion: invocation.namedArguments[#keyVersion] as int,
      ),
    );
    when(
      () => crypto.openMemberVaultKey(
        any(),
        any(),
        expectedOrganizationId: any(named: 'expectedOrganizationId'),
        expectedVaultId: any(named: 'expectedVaultId'),
        expectedVaultKeyVersion: any(named: 'expectedVaultKeyVersion'),
        expectedMemberKeyGeneration: any(named: 'expectedMemberKeyGeneration'),
        memberKeyVersion: any(named: 'memberKeyVersion'),
      ),
    ).thenAnswer((_) async => testVaultKey());
    when(() => crypto.generateKeys()).thenAnswer(
      (_) async => VaultRotationKeys(
        vaultKey: testVaultKey(),
        vdk: testVaultDiscoveryKey(7),
        agentMessagePrivateKey: testKeyFrom(
          'vault-agent-message-private-key',
          List.filled(32, 8),
        ),
        manifestSigningPrivateKey: core
            .generateVaultSigningKey(keyVersion: 2)
            .takePrivateKey(),
      ),
    );
    when(
      () => crypto.openDiscoveryKey(any(), any()),
    ).thenAnswer((_) async => testVaultDiscoveryKey(3));
    when(() => crypto.openPrivateKey(any(), any())).thenAnswer((
      invocation,
    ) async {
      final envelope = invocation.positionalArguments.first as Map;
      return envelope['privateKeyKind'] == 1
          ? testKeyFrom('vault-agent-message-private-key', List.filled(32, 4))
          : testSigningKey(currentSeed);
    });
    when(
      () => crypto.encryptKeyMaterial(
        source: any(named: 'source'),
        profile: any(named: 'profile'),
        wrappedKey: any(named: 'wrappedKey'),
        targetVaultKey: any(named: 'targetVaultKey'),
        targetVersion: any(named: 'targetVersion'),
        targetGeneration: any(named: 'targetGeneration'),
        targetVaultKeyVersion: any(named: 'targetVaultKeyVersion'),
      ),
    ).thenAnswer((_) async => {'ciphertext': 'opaque'});
    when(
      () => remote.prepare(rotation.vaultId, rotation.id, any(), any(), any()),
    ).thenAnswer((_) async {});
    when(
      () => remote.discoveries(
        rotation.vaultId,
        rotation.id,
        any(),
        any(),
        any(),
      ),
    ).thenAnswer((_) async => const RotationPage(items: []));
    when(
      () =>
          remote.fullGrants(rotation.vaultId, rotation.id, any(), any(), any()),
    ).thenAnswer((_) async => const RotationPage(items: []));
    when(
      () => remote.agents(rotation.vaultId, any(), any()),
    ).thenAnswer((_) async => const RotationPage(items: []));
    when(
      () => remote.commit(rotation.vaultId, rotation.id, any(), any()),
    ).thenAnswer((_) async => const RotationCommitResult(committed: true));
  });

  test('claims, seeds, processes bounded pages and commits', () async {
    await service.resumeAfterUnlock(
      memberId: '44444444-4444-4444-8444-444444444444',
      memberPrivateKey: testSessionMemberKeyFrom(
        Uint8List(32),
        organizationId: '11111111-1111-4111-8111-111111111111',
      ),
    );

    verify(() => remote.claim(rotation.vaultId, rotation.id, any())).called(1);
    verify(
      () => remote.prepare(
        rotation.vaultId,
        rotation.id,
        '33333333-3333-4333-8333-333333333333',
        any(),
        any(),
      ),
    ).called(1);
    verify(
      () => remote.commit(
        rotation.vaultId,
        rotation.id,
        '33333333-3333-4333-8333-333333333333',
        any(),
      ),
    ).called(1);
    verify(
      () => crypto.openMemberVaultKey(
        claim.currentMemberVaultKey,
        any(),
        expectedOrganizationId: '11111111-1111-4111-8111-111111111111',
        expectedVaultId: rotation.vaultId,
        expectedVaultKeyVersion: rotation.baseKeyEpoch.vaultKeyVersion,
        expectedMemberKeyGeneration: rotation.baseMemberKeyGeneration,
        memberKeyVersion: any(named: 'memberKeyVersion'),
      ),
    ).called(1);
  });

  test(
    'binds a resumed pending Vault key to the target rotation epoch',
    () async {
      rotation = _rotation(scope: const []);
      final pending = _memberVaultKeyEnvelope();
      claim = _claim(rotation, pendingMemberVaultKey: pending);
      when(() => remote.listPending(any())).thenAnswer((_) async => [rotation]);
      when(
        () => remote.claim(rotation.vaultId, rotation.id, any()),
      ).thenAnswer((_) async => claim);

      await service.resumeAfterUnlock(
        memberId: '44444444-4444-4444-8444-444444444444',
        memberPrivateKey: testSessionMemberKeyFrom(
          Uint8List(32),
          organizationId: '11111111-1111-4111-8111-111111111111',
        ),
      );

      verify(
        () => crypto.openMemberVaultKey(
          pending,
          any(),
          expectedOrganizationId: '11111111-1111-4111-8111-111111111111',
          expectedVaultId: rotation.vaultId,
          expectedVaultKeyVersion: rotation.targetKeyEpoch.vaultKeyVersion,
          expectedMemberKeyGeneration: rotation.targetMemberKeyGeneration,
          memberKeyVersion: any(named: 'memberKeyVersion'),
        ),
      ).called(1);
    },
  );

  test(
    'binds the current Vault key to the authoritative claim organization',
    () async {
      final wrongEnvelope = _memberVaultKeyEnvelope(
        organizationId: '99999999-9999-4999-8999-999999999999',
      );
      claim = _claim(rotation, currentMemberVaultKey: wrongEnvelope);
      when(
        () => remote.claim(rotation.vaultId, rotation.id, any()),
      ).thenAnswer((_) async => claim);
      when(
        () => crypto.openMemberVaultKey(
          wrongEnvelope,
          any(),
          expectedOrganizationId: '11111111-1111-4111-8111-111111111111',
          expectedVaultId: rotation.vaultId,
          expectedVaultKeyVersion: rotation.baseKeyEpoch.vaultKeyVersion,
          expectedMemberKeyGeneration: rotation.baseMemberKeyGeneration,
          memberKeyVersion: any(named: 'memberKeyVersion'),
        ),
      ).thenThrow(const FormatException('organization mismatch'));

      await expectLater(
        service.resumeAfterUnlock(
          memberId: '44444444-4444-4444-8444-444444444444',
          memberPrivateKey: testSessionMemberKeyFrom(
            Uint8List(32),
            organizationId: '11111111-1111-4111-8111-111111111111',
          ),
        ),
        throwsFormatException,
      );

      verifyNever(() => crypto.generateKeys());
      verifyNever(() => remote.prepare(any(), any(), any(), any(), any()));
    },
  );

  test('fails closed when claim changes the listed plan', () async {
    final changed = _rotation(targetGeneration: 9);
    when(
      () => remote.claim(rotation.vaultId, rotation.id, any()),
    ).thenAnswer((_) async => _claim(changed));

    await expectLater(
      service.resumeAfterUnlock(
        memberId: '44444444-4444-4444-8444-444444444444',
        memberPrivateKey: testSessionMemberKeyFrom(
          Uint8List(32),
          organizationId: '11111111-1111-4111-8111-111111111111',
        ),
      ),
      throwsA(
        isA<VaultRotationException>().having(
          (error) => error.code,
          'code',
          'rotation-plan-changed',
        ),
      ),
    );
    verifyNever(() => crypto.generateKeys());
    verifyNever(() => remote.commit(any(), any(), any(), any()));
  });

  test('a rotation without Manifest signing keeps the current key', () async {
    await service.resumeAfterUnlock(
      memberId: '44444444-4444-4444-8444-444444444444',
      memberPrivateKey: testSessionMemberKeyFrom(
        Uint8List(32),
        organizationId: '11111111-1111-4111-8111-111111111111',
      ),
    );

    verifyNever(
      () => crypto.openRotationTargetSigner(
        any(),
        keyVersion: any(named: 'keyVersion'),
      ),
    );
    final batches = verify(
      () => remote.prepare(
        rotation.vaultId,
        rotation.id,
        any(),
        captureAny(),
        any(),
      ),
    ).captured.cast<Map<String, dynamic>>();
    expect(
      batches.any(
        (batch) => batch.containsKey('vaultManifestSigningPublicKey'),
      ),
      isFalse,
    );
  });

  group('rotation without Manifest signing on a hybrid Vault', () {
    late VaultSigner hybrid;

    setUp(() {
      hybrid = VaultSigner.generate(suites: suites, keyVersion: 1);
      final hybridBytes = vectors.exportKeyBytes(key: hybrid.privateKey);
      when(() => crypto.openPrivateKey(any(), any())).thenAnswer((
        invocation,
      ) async {
        final envelope = invocation.positionalArguments.first as Map;
        return envelope['privateKeyKind'] == 1
            ? testKeyFrom('vault-agent-message-private-key', List.filled(32, 4))
            : testSigningKey(hybridBytes);
      });
      when(
        () => remote.currentManifestSigningPublicKey(
          rotation.vaultId,
          rotation.id,
          any(),
          any(),
        ),
      ).thenAnswer(
        (_) async => Map<String, dynamic>.of(hybrid.publicKeyContract()),
      );
    });
    tearDown(() => hybrid.dispose());

    test(
      'signs Discovery with the hybrid key in the successor format',
      () async {
        const agent = RotationAgentRecipient(
          agentId: '66666666-6666-4666-8666-666666666666',
          publicKey: 'public-key',
          keySuite: WrapperSuite.xwingV1,
          ed25519PublicKey: 'ed25519',
          recipientKeyVersion: 1,
        );
        when(
          () => remote.agents(rotation.vaultId, any(), any()),
        ).thenAnswer((_) async => const RotationPage(items: [agent]));
        when(
          () => crypto.createAgentMaterial(
            agent: agent,
            organizationId: any(named: 'organizationId'),
            vaultId: any(named: 'vaultId'),
            epoch: any(named: 'epoch'),
            vdk: any(named: 'vdk'),
            messagePrivateKey: any(named: 'messagePrivateKey'),
            signer: any(named: 'signer'),
          ),
        ).thenAnswer((_) async => {'agentId': agent.agentId});

        await service.resumeAfterUnlock(
          memberId: '44444444-4444-4444-8444-444444444444',
          memberPrivateKey: testSessionMemberKeyFrom(
            Uint8List(32),
            organizationId: '11111111-1111-4111-8111-111111111111',
          ),
        );

        final signer =
            verify(
                  () => crypto.createAgentMaterial(
                    agent: agent,
                    organizationId: any(named: 'organizationId'),
                    vaultId: any(named: 'vaultId'),
                    epoch: any(named: 'epoch'),
                    vdk: any(named: 'vdk'),
                    messagePrivateKey: any(named: 'messagePrivateKey'),
                    signer: captureAny(named: 'signer'),
                  ),
                ).captured.single
                as VaultSigner;
        expect(signer.isHybrid, isTrue);
        expect(signer.publication.publicKey, hybrid.publication.publicKey);
        expect(
          signer.producerSignatureSuiteId,
          SignatureSuiteIds.ed25519MlDsa65,
        );
      },
    );

    test('an Ed25519 plan after the Vault migrated never signs', () async {
      // The plan was created against Ed25519 keyVersion 1; the Vault now
      // publishes the migrated hybrid keyVersion 2.
      final migrated = VaultSigner.generate(suites: suites, keyVersion: 2);
      addTearDown(migrated.dispose);
      when(
        () => remote.currentManifestSigningPublicKey(
          rotation.vaultId,
          rotation.id,
          any(),
          any(),
        ),
      ).thenAnswer(
        (_) async => Map<String, dynamic>.of(migrated.publicKeyContract()),
      );

      await expectLater(
        service.resumeAfterUnlock(
          memberId: '44444444-4444-4444-8444-444444444444',
          memberPrivateKey: testSessionMemberKeyFrom(
            Uint8List(32),
            organizationId: '11111111-1111-4111-8111-111111111111',
          ),
        ),
        throwsA(
          isA<VaultRotationException>().having(
            (error) => error.code,
            'code',
            'signing-key-anchor-changed',
          ),
        ),
      );
      verifyNever(() => remote.prepare(any(), any(), any(), any(), any()));
    });
  });

  test('a stale current signing anchor stops the rotation', () async {
    when(
      () => remote.currentManifestSigningPublicKey(
        rotation.vaultId,
        rotation.id,
        any(),
        any(),
      ),
    ).thenAnswer(
      (_) async => {
        ...currentAnchor,
        'encodedPublicKey': VaultProtocolBytes.base64UrlEncode(Uint8List(32)),
      },
    );

    await expectLater(
      service.resumeAfterUnlock(
        memberId: '44444444-4444-4444-8444-444444444444',
        memberPrivateKey: testSessionMemberKeyFrom(
          Uint8List(32),
          organizationId: '11111111-1111-4111-8111-111111111111',
        ),
      ),
      throwsA(isA<ClientSigningKeyException>()),
    );
    verifyNever(() => remote.prepare(any(), any(), any(), any(), any()));
  });

  test('signing-only rotation re-signs every active FULL wrapper', () async {
    rotation = _manifestSigningRotation();
    claim = _claim(rotation);
    when(() => remote.listPending(any())).thenAnswer((_) async => [rotation]);
    when(
      () => remote.claim(rotation.vaultId, rotation.id, any()),
    ).thenAnswer((_) async => claim);
    when(
      () => crypto.createPublicTrustAnchors(
        agentMessagePrivateKey: any(named: 'agentMessagePrivateKey'),
        manifestSigner: any(named: 'manifestSigner'),
        agentMessageKeyVersion: any(named: 'agentMessageKeyVersion'),
      ),
    ).thenAnswer(
      (invocation) async => {
        'agentMessage': <String, Object>{'keyVersion': 1},
        'manifestSigning':
            (invocation.namedArguments[#manifestSigner] as VaultSigner)
                .publicKeyContract(),
      },
    );
    const recipient = RotationFullGrantRecipient(
      grantId: '55555555-5555-4555-8555-555555555555',
      agentId: '66666666-6666-4666-8666-666666666666',
      agentAccessEpoch: 3,
      recipientKeyVersion: 4,
      recipientKeyFingerprint: 'fingerprint',
      publicKey: 'public-key',
      keySuite: WrapperSuite.xwingV1,
    );
    when(
      () =>
          remote.fullGrants(rotation.vaultId, rotation.id, any(), any(), any()),
    ).thenAnswer((_) async => const RotationPage(items: [recipient]));
    when(
      () => crypto.sealAgentVaultKey(
        recipient: recipient,
        organizationId: any(named: 'organizationId'),
        vaultId: rotation.vaultId,
        vaultKeyVersion: 1,
        vaultKey: any(named: 'vaultKey'),
        signer: any(named: 'signer'),
      ),
    ).thenAnswer((_) async => <String, Object?>{'grantId': recipient.grantId});

    await service.resumeAfterUnlock(
      memberId: '44444444-4444-4444-8444-444444444444',
      memberPrivateKey: testSessionMemberKeyFrom(
        Uint8List(32),
        organizationId: '11111111-1111-4111-8111-111111111111',
      ),
    );

    final signer =
        verify(
              () => crypto.sealAgentVaultKey(
                recipient: recipient,
                organizationId: '11111111-1111-4111-8111-111111111111',
                vaultId: rotation.vaultId,
                vaultKeyVersion: 1,
                vaultKey: any(named: 'vaultKey'),
                signer: captureAny(named: 'signer'),
              ),
            ).captured.single
            as VaultSigner;
    expect(signer.signatureSuiteId, SignatureSuiteIds.ed25519MlDsa65);
    expect(signer.keyVersion, 2);
    verify(
      () => crypto.createPublicTrustAnchors(
        agentMessagePrivateKey: any(named: 'agentMessagePrivateKey'),
        manifestSigner: any(named: 'manifestSigner'),
        agentMessageKeyVersion: any(named: 'agentMessageKeyVersion'),
      ),
    ).called(1);
    final prepared = verify(
      () => remote.prepare(
        rotation.vaultId,
        rotation.id,
        any(),
        captureAny(),
        any(),
      ),
    ).captured.cast<Map<String, dynamic>>();
    expect(
      prepared,
      contains(
        predicate<Map<String, dynamic>>(
          (value) => value['agentWrappedVaultKeys'] is List,
        ),
      ),
    );
    final anchorBatch = prepared.singleWhere(
      (batch) => batch.containsKey('vaultManifestSigningPublicKey'),
    );
    final next = vaultSigningPublication(
      anchorBatch['vaultManifestSigningPublicKey'],
      suites,
    );
    expect(next.signatureSuiteId, SignatureSuiteIds.ed25519MlDsa65);
    expect(next.keyVersion, 2);
    // The continuity proof is the current Ed25519 key's signature over the
    // client-signing-keys transcript naming the hybrid successor.
    final current = vaultSigningPublication(currentAnchor, suites);
    suites.verify(
      pinned: PinnedSigningKey(
        signatureSuiteId: current.signatureSuiteId,
        keyKind: current.keyKind,
        keyVersion: current.keyVersion,
        fingerprint: currentAnchor['fingerprint']! as String,
      ),
      publication: current,
      envelope: SignatureEnvelope(
        signatureSuiteId: SignatureSuiteIds.ed25519,
        signature:
            anchorBatch['vaultManifestSigningKeyContinuitySignature'] as String,
      ),
      context: VaultSignatureContexts.continuity,
      message: vaultSigningKeyContinuityTranscript(
        suites: suites,
        organizationId: '11111111-1111-4111-8111-111111111111',
        vaultId: rotation.vaultId,
        previous: current,
        next: next,
      ),
    );
  });

  test(
    'pause cancels in-flight network work without persisting progress',
    () async {
      when(() => remote.listPending(any())).thenAnswer((invocation) async {
        final token = invocation.positionalArguments.single as CancelToken;
        await token.whenCancel;
        throw token.cancelError!;
      });

      final run = service.resumeAfterUnlock(
        memberId: '44444444-4444-4444-8444-444444444444',
        memberPrivateKey: testSessionMemberKeyFrom(
          Uint8List(32),
          organizationId: '11111111-1111-4111-8111-111111111111',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      service.pause();

      await expectLater(
        run,
        throwsA(
          isA<DioException>().having(CancelToken.isCancel, 'cancel', true),
        ),
      );
      verifyNever(() => remote.prepare(any(), any(), any(), any(), any()));
    },
  );
}

VaultRotationModel _rotation({
  int targetGeneration = 2,
  List<String> scope = const ['Vdk'],
}) => VaultRotationModel(
  id: '22222222-2222-4222-8222-222222222221',
  vaultId: '22222222-2222-4222-8222-222222222222',
  status: 'Pending',
  scope: scope,
  baseMemberKeyGeneration: 1,
  targetMemberKeyGeneration: targetGeneration,
  baseKeyEpoch: const VaultKeyEpochModel(
    vaultKeyVersion: 1,
    vdkVersion: 1,
    agentMessageKeyVersion: 1,
    manifestSigningKeyVersion: 1,
  ),
  targetKeyEpoch: const VaultKeyEpochModel(
    vaultKeyVersion: 1,
    vdkVersion: 2,
    agentMessageKeyVersion: 1,
    manifestSigningKeyVersion: 1,
  ),
);

VaultRotationModel _manifestSigningRotation() => VaultRotationModel(
  id: '22222222-2222-4222-8222-222222222221',
  vaultId: '22222222-2222-4222-8222-222222222222',
  status: 'Pending',
  scope: const ['ManifestSigning'],
  baseMemberKeyGeneration: 1,
  targetMemberKeyGeneration: 1,
  baseKeyEpoch: const VaultKeyEpochModel(
    vaultKeyVersion: 1,
    vdkVersion: 1,
    agentMessageKeyVersion: 1,
    manifestSigningKeyVersion: 1,
  ),
  targetKeyEpoch: const VaultKeyEpochModel(
    vaultKeyVersion: 1,
    vdkVersion: 1,
    agentMessageKeyVersion: 1,
    manifestSigningKeyVersion: 2,
  ),
);

VaultRotationClaimModel _claim(
  VaultRotationModel rotation, {
  Map<String, dynamic>? currentMemberVaultKey,
  Map<String, dynamic>? pendingMemberVaultKey,
}) => VaultRotationClaimModel(
  organizationId: '11111111-1111-4111-8111-111111111111',
  rotation: rotation,
  fencingToken: '33333333-3333-4333-8333-333333333333',
  currentMemberVaultKey: currentMemberVaultKey ?? _memberVaultKeyEnvelope(),
  currentDiscoveryKey: const {'ciphertext': 'current'},
  currentVaultPrivateKeys: const [
    {'privateKeyKind': 1},
    {'privateKeyKind': 2},
  ],
  pendingVaultPrivateKeys: const [],
  pendingMemberVaultKey: pendingMemberVaultKey,
  preparedMaterialReset: false,
);

Map<String, dynamic> _memberVaultKeyEnvelope({
  String organizationId = '11111111-1111-4111-8111-111111111111',
}) => {
  'wrappedVaultKey': {
    'descriptor': {
      'scope': {'organizationId': organizationId},
    },
  },
};
