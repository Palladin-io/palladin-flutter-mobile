import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/recipient_key_wrapper.dart'
    show WrapperSuite;
import 'package:mobile_palladin/core/crypto/signature/signature_suite.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mobile_palladin/features/approval/data/services/encrypted_reason_crypto_service.dart';
import 'package:mobile_palladin/features/approval/data/services/grant_history_reason_resolver.dart';
import 'package:mobile_palladin/features/approval/domain/entities/encrypted_reason.dart';
import 'package:mobile_palladin/features/grants/data/models/grant_model.dart';
import 'package:mobile_palladin/features/grants/domain/entities/grant.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';

import '../../support/vector_helpers.dart';

class _Vaults extends Mock implements VaultRemoteDatasource {}

class _Keys extends Mock implements VaultRotationCryptoService {}

class _ReasonCrypto extends Mock implements EncryptedReasonCrypto {}

const _ed25519Key = SigningKeyPublication(
  signatureSuiteId: SignatureSuiteIds.ed25519,
  keyKind: SigningKeyKinds.agentSigning,
  keyVersion: 1,
  publicKey: 'CQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQk',
);

const _hybridKey = SigningKeyPublication(
  signatureSuiteId: SignatureSuiteIds.ed25519MlDsa65,
  keyKind: SigningKeyKinds.agentSigning,
  keyVersion: 2,
  publicKey: 'hybrid-public-key',
);

void main() {
  setUpAll(() {
    registerFallbackValue(Uint8List(0));
    registerFallbackValue(testVaultKey());
    registerFallbackValue(_ed25519Key);
  });

  /// Returns the key the resolver verified with, or null when it refused
  /// before verification.
  Future<SigningKeyPublication?> resolveReason({
    int currentMessageKeyVersion = 1,
    SigningKeyPublication? agentSigningKey = _ed25519Key,
    String? agentSigningPublicKey,
    String? reasonSignatureSuiteId,
    int? reasonSigningKeyVersion,
  }) async {
    final messagePrivateKey = testKeyFrom(
      'vault-agent-message-private-key',
      List<int>.generate(32, (index) => index + 1),
    );
    const fingerprint = 'authenticated-message-key-fingerprint';

    final reason = EncryptedReason(
      descriptor: {
        'protocolVersion': 2,
        'purpose': 'encryptedReason',
        'scope': {
          'organizationId': 'org-1',
          'vaultId': 'v-1',
          'entryId': 'e-1',
          'grantOrRequestId': 'g-1',
          'agentId': 'a-1',
          'memberId': null,
        },
        'resourceRevision': '1',
        'keyVersion': 1,
        'memberKeyGeneration': 1,
        'binding': {
          'recipientKeyVersion': 1,
          'recipientKeyFingerprint': fingerprint,
          'requestedMethods': 1,
        },
      },
      encodedSuitePayload: 'payload',
      wrappedReasonDek: const {},
      agentSignature: 'signature',
    );
    final encryptedReason = <String, dynamic>{
      'descriptor': reason.descriptor,
      'encodedSuitePayload': reason.encodedSuitePayload,
      'wrappedReasonDek': reason.wrappedReasonDek,
      'agentSignature': reason.agentSignature,
      'signatureSuiteId': ?reasonSignatureSuiteId,
      'agentSigningKeyVersion': ?reasonSigningKeyVersion,
    };
    registerFallbackValue(reason);
    final grant = GrantModel(
      id: 'g-1',
      vaultId: 'v-1',
      agentId: 'a-1',
      status: 'active',
      type: GrantScope.granular,
      createdAt: '2026-08-07T10:00:00Z',
      entryId: 'e-1',
      methods: 'get',
      encryptedReason: encryptedReason,
      agentSigningKey: agentSigningKey,
      agentSigningPublicKey: agentSigningPublicKey,
      agentSigningKeyVersion: agentSigningPublicKey == null ? null : 1,
    );
    SigningKeyPublication? usedKey;
    final vaults = _Vaults();
    final keys = _Keys();
    final reasonCrypto = _ReasonCrypto();
    final vaultKey = testVaultKey(7);
    final reasonKey = testKeyFrom('reason-key', List<int>.filled(32, 8));
    final plaintext = Uint8List.fromList(
      utf8.encode('{"reason":"Deploy release"}'),
    );

    when(() => vaults.getEncryptedVault('v-1')).thenAnswer(
      (_) async => <String, dynamic>{
        'organizationId': 'org-1',
        'memberVaultKey': <String, dynamic>{'wrappedVaultKey': const {}},
        'vaultAgentMessagePublicKey': {'keyVersion': currentMessageKeyVersion},
        'vaultAgentMessageKeySuiteId': 'palladin-xwing-v1',
        'vaultPrivateKeys': <Map<String, dynamic>>[
          {
            'descriptor': {
              'purpose': 'vaultAgentMessagePrivateKey',
              'keyVersion': 1,
            },
          },
        ],
      },
    );
    when(
      () => keys.openMemberVaultKey(
        any(),
        any(),
        expectedOrganizationId: any(named: 'expectedOrganizationId'),
        expectedVaultId: any(named: 'expectedVaultId'),
        memberKeyVersion: any(named: 'memberKeyVersion'),
      ),
    ).thenAnswer((_) async => vaultKey);
    when(
      () => keys.openCanonicalAgentMessagePrivateKey(
        any(),
        any(),
        organizationId: any(named: 'organizationId'),
        vaultId: any(named: 'vaultId'),
        expectedKeyVersion: 1,
      ),
    ).thenAnswer((_) async => messagePrivateKey);
    when(
      () => reasonCrypto.verifyAndOpenKey(
        reason: any(named: 'reason'),
        messageKeySuite: WrapperSuite.xwingV1,
        agentSigningKey: any(named: 'agentSigningKey'),
        recipientPrivateKey: any(named: 'recipientPrivateKey'),
      ),
    ).thenAnswer((invocation) async {
      usedKey =
          invocation.namedArguments[#agentSigningKey] as SigningKeyPublication;
      return reasonKey;
    });
    when(
      () => reasonCrypto.decrypt(
        reason: any(named: 'reason'),
        messageKeySuite: WrapperSuite.xwingV1,
        reasonKey: reasonKey,
      ),
    ).thenAnswer((_) async => plaintext);

    final result =
        await LocalGrantReasonResolver(
          vaults: vaults,
          keys: keys,
          reasonCrypto: reasonCrypto,
          messageKeyFingerprint: (_, suite) async =>
              suite == WrapperSuite.xwingV1 ? fingerprint : 'other-suite',
        ).resolve(
          grants: [grant],
          memberPrivateKey: testSessionMemberKeyFrom(
            Uint8List.fromList(List<int>.filled(32, 5)),
            organizationId: 'org-1',
          ),
        );

    if (usedKey == null) {
      expect(result, isEmpty);
      expect(plaintext, isNot(everyElement(0)), reason: 'nothing decrypted');
      return null;
    }
    expect(result, {'g-1': 'Deploy release'});
    expect(vaultKey.isDisposed, isTrue);
    expect(messagePrivateKey.isDisposed, isTrue);
    expect(reasonKey.isDisposed, isTrue);
    expect(plaintext, everyElement(0));
    return usedKey;
  }

  test('decrypts history reason locally and wipes temporary buffers', () async {
    expect(await resolveReason(), same(_ed25519Key));
  });

  test(
    'a reason for an earlier X-Wing message key opens under its own suite',
    () async {
      expect(
        await resolveReason(currentMessageKeyVersion: 2),
        same(_ed25519Key),
      );
    },
  );

  test('a hybrid reason verifies with the grant publication', () async {
    expect(
      await resolveReason(
        agentSigningKey: _hybridKey,
        reasonSignatureSuiteId: SignatureSuiteIds.ed25519MlDsa65,
        reasonSigningKeyVersion: 2,
      ),
      same(_hybridKey),
    );
  });

  test('no publication refuses; never a default Ed25519 key', () async {
    expect(
      await resolveReason(
        agentSigningKey: null,
        agentSigningPublicKey: base64Encode(List<int>.filled(32, 9)),
      ),
      isNull,
    );
  });

  test(
    'a frozen reason after rotation is shown only with the Ed25519 key',
    () async {
      expect(
        await resolveReason(
          agentSigningKey: _hybridKey,
          agentSigningPublicKey: base64Encode(List<int>.filled(32, 9)),
        ),
        isA<SigningKeyPublication>()
            .having(
              (key) => key.signatureSuiteId,
              'suite',
              'palladin-ed25519-v1',
            )
            .having((key) => key.publicKey, 'publicKey', _ed25519Key.publicKey),
      );
      expect(await resolveReason(agentSigningKey: _hybridKey), isNull);
    },
  );
}
