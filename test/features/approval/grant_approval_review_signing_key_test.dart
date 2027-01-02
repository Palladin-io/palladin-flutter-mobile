import 'dart:convert';
import 'dart:typed_data';

import '../../support/vector_helpers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:mobile_palladin/features/vault/domain/entities/member_index_entry.dart';
import 'package:mobile_palladin/features/vault/data/services/member_sync_service.dart';
import 'package:mobile_palladin/core/crypto/recipient_key_wrapper.dart';
import 'package:mobile_palladin/core/crypto/signature/signature_suite.dart';
import 'package:mobile_palladin/features/approval/data/datasources/approval_remote_datasource.dart';
import 'package:mobile_palladin/features/approval/data/models/pending_grant_model.dart';
import 'package:mobile_palladin/features/approval/data/services/agent_structure_signature_verifier.dart';
import 'package:mobile_palladin/features/approval/data/services/encrypted_reason_crypto_service.dart';
import 'package:mobile_palladin/features/approval/data/services/grant_approval_review_service.dart';
import 'package:mobile_palladin/features/approval/domain/entities/encrypted_reason.dart';
import 'package:mobile_palladin/features/approval/domain/exceptions/approval_exceptions.dart';
import 'package:mobile_palladin/features/vault/data/datasources/agent_discovery_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/models/agent_discovery_provisioning.dart';
import 'package:mobile_palladin/features/vault/data/services/canonical_entry_detail_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_envelope_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_signature_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';
import 'package:mocktail/mocktail.dart';

class _TypedIndex extends Fake implements MemberIndexReader {
  _TypedIndex(this.entryId, this.type);
  final String entryId;
  final int type;

  @override
  List<MemberIndexEntry> entries(String vaultId) => [
    MemberIndexEntry(
      entryId: entryId,
      entryType: type,
      memberLabel: 'VPN',
      searchFields: const [],
      revision: '1',
      state: MemberEntryState.active,
    ),
  ];
}

class _Approval extends Mock implements ApprovalRemoteDatasource {}

class _Vaults extends Mock implements VaultRemoteDatasource {}

class _Discovery extends Mock implements AgentDiscoveryRemote {}

class _Keys extends Mock implements VaultRotationCryptoService {}

class _Entries extends Mock implements CanonicalEntryDetailService {}

/// Records the key the review verified with, then either rejects like the
/// verifier or stops the review before any decryption.
final class _ReasonCrypto implements EncryptedReasonCrypto {
  _ReasonCrypto(this.rejection);

  final AgentStructureSignatureErrorCode? rejection;
  SigningKeyPublication? usedKey;

  @override
  Future<core.SecretKeyHandle> verifyAndOpenKey({
    required EncryptedReason reason,
    required WrapperSuite messageKeySuite,
    required SigningKeyPublication agentSigningKey,
    required core.SecretKeyHandle recipientPrivateKey,
  }) async {
    usedKey = agentSigningKey;
    final code = rejection;
    if (code != null) throw AgentStructureSignatureException(code);
    throw const _Verified();
  }

  @override
  Future<Uint8List> decrypt({
    required EncryptedReason reason,
    required WrapperSuite messageKeySuite,
    required core.SecretKeyHandle reasonKey,
  }) => throw UnimplementedError();
}

final class _Verified implements Exception {
  const _Verified();
}

const _organizationId = '00000000-0000-4000-8000-000000000001';

const _ed25519Key = {
  'signatureSuiteId': SignatureSuiteIds.ed25519,
  'keyKind': 2,
  'keyVersion': 1,
  'publicKey': 'CQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQkJCQk',
};

const _hybridKey = {
  'signatureSuiteId': SignatureSuiteIds.ed25519MlDsa65,
  'keyKind': 2,
  'keyVersion': 2,
  'publicKey': 'hybrid-public-key',
};

void main() {
  final messagePrivateBytes = List<int>.generate(32, (index) => index + 1);
  core.SecretKeyHandle messagePrivateKey() =>
      testKeyFrom('vault-agent-message-private-key', messagePrivateBytes);
  late String messageKeyFingerprint;

  setUpAll(() async {
    registerFallbackValue(<String, dynamic>{});
    registerFallbackValue(Uint8List(0));
    final key = messagePrivateKey();
    final publicKey = VaultRotationCryptoService.agentMessagePublicKey(key);
    key.dispose();
    messageKeyFingerprint = base64UrlEncode(
      recipientFingerprint(
        WrapperSuite.active,
        RecipientKeyKind.vaultAgentMessage.id,
        publicKey,
      ),
    ).replaceAll('=', '');
  });

  Map<String, dynamic> grantWire({
    Map<String, Object>? agentSigningKey,
    bool hybridReason = false,
  }) => {
    'grantId': 'g-1',
    'vaultId': 'v-1',
    'agentId': 'a-1',
    'entryId': 'e-1',
    'agentPublicKey': 'public',
    'methods': 1,
    'createdAt': '2026-12-08T12:00:00Z',
    'agentSigningKey': ?agentSigningKey,
    'encryptedReason': {
      'descriptor': {
        'protocolVersion': 2,
        'cryptoSuiteId': 'palladin-vault-xchacha-v1',
        'purpose': 'encryptedReason',
        'scope': {
          'organizationId': _organizationId,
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
          'wrapperSuiteId': WrapperSuite.active.wireValue,
          'recipientKeyVersion': 1,
          'recipientKeyFingerprint': messageKeyFingerprint,
          'requestedMethods': 1,
        },
      },
      'encodedSuitePayload': 'payload',
      'wrappedReasonDek': {'descriptor': <String, dynamic>{}},
      'agentSignature': 'signature',
      if (hybridReason) ...{
        'signatureSuiteId': SignatureSuiteIds.ed25519MlDsa65,
        'agentSigningKeyVersion': 2,
      },
    },
  };

  Future<({Object error, _ReasonCrypto crypto, _Keys keys, _Entries entries})>
  review({
    Map<String, Object>? agentSigningKey,
    bool hybridReason = false,
    AgentStructureSignatureErrorCode? rejection,
    MemberIndexReader? memberIndex,
  }) async {
    final wire = grantWire(
      agentSigningKey: agentSigningKey,
      hybridReason: hybridReason,
    );
    final approval = _Approval();
    final vaults = _Vaults();
    final discovery = _Discovery();
    final keys = _Keys();
    final entries = _Entries();
    final crypto = _ReasonCrypto(rejection);
    when(
      () => approval.getGrant('v-1', 'g-1'),
    ).thenAnswer((_) async => PendingGrantModel.fromJson(wire));
    when(() => vaults.getEncryptedVault('v-1')).thenAnswer(
      (_) async => {
        'organizationId': _organizationId,
        'memberKeyGeneration': 1,
        'memberVaultKey': <String, dynamic>{},
        'vaultPrivateKeys': [
          {
            'descriptor': {
              'purpose': 'vaultAgentMessagePrivateKey',
              'keyVersion': 1,
            },
          },
        ],
      },
    );
    when(() => discovery.list('v-1')).thenAnswer(
      (_) async => [
        AgentDiscoveryProvisioning(
          agentId: 'a-1',
          recipientKeyVersion: 1,
          status: 'current',
          keySuiteId: WrapperSuite.active.wireValue,
          publicKey: 'unused',
          // Discovery's Ed25519 key is never the reason authority.
          ed25519PublicKey: base64Encode(List<int>.filled(32, 3)),
        ),
      ],
    );
    when(
      () => keys.openMemberVaultKey(
        any(),
        any(),
        expectedOrganizationId: any(named: 'expectedOrganizationId'),
        expectedVaultId: any(named: 'expectedVaultId'),
        memberKeyVersion: any(named: 'memberKeyVersion'),
      ),
    ).thenAnswer((_) async => testVaultKey());
    when(
      () => keys.openCanonicalAgentMessagePrivateKey(
        any(),
        any(),
        organizationId: any(named: 'organizationId'),
        vaultId: any(named: 'vaultId'),
        expectedKeyVersion: 1,
      ),
    ).thenAnswer((_) async => messagePrivateKey());
    final service = GrantApprovalReviewService(
      vaults: vaults,
      entries: entries,
      keys: keys,
      envelopes: VaultProtocolEnvelopeService(),
      signatures: VaultProtocolSignatureService(),
      discovery: discovery,
      approval: approval,
      memberIndex: memberIndex,
      reasonCrypto: crypto,
    );
    final grant = PendingGrantModel.fromJson(wire).toEntity();
    try {
      await service.open(
        grant: grant,
        memberPrivateKey: testSessionMemberKeyFrom(
          Uint8List(32),
          organizationId: '00000000-0000-4000-8000-000000000001',
        ),
      );
    } catch (error) {
      return (error: error, crypto: crypto, keys: keys, entries: entries);
    }
    fail('review must not complete with a stub reason');
  }

  Matcher refused() => isA<ApprovalException>().having(
    (error) => error.kind,
    'kind',
    ApprovalErrorKind.agentSignatureUnverified,
  );

  test('an Ed25519 publication verifies the reason', () async {
    final result = await review(agentSigningKey: _ed25519Key);
    expect(result.error, isA<_Verified>());
    expect(result.crypto.usedKey?.toJson(), _ed25519Key);
  });

  test('a hybrid publication verifies the hybrid reason', () async {
    final result = await review(
      agentSigningKey: _hybridKey,
      hybridReason: true,
    );
    expect(result.error, isA<_Verified>());
    expect(result.crypto.usedKey?.toJson(), _hybridKey);
  });

  for (final (type, kind) in [
    (-1, ApprovalErrorKind.unsupportedEntryType),
    (4, ApprovalErrorKind.passkeyEntry),
    (7, ApprovalErrorKind.bankAccountEntry),
  ]) {
    test(
      'an Entry of type $type is refused before any key is opened',
      () async {
        final result = await review(
          agentSigningKey: _hybridKey,
          memberIndex: _TypedIndex(
            PendingGrantModel.fromJson(grantWire()).toEntity().entryId,
            type,
          ),
        );
        expect(
          result.error,
          isA<ApprovalException>().having((error) => error.kind, 'kind', kind),
        );
        verifyZeroInteractions(result.keys);
        verifyZeroInteractions(result.entries);
      },
    );
  }

  test('no publication refuses before any key is opened', () async {
    final result = await review();
    expect(result.error, refused());
    expect(result.crypto.usedKey, isNull);
    verifyZeroInteractions(result.keys);
    verifyZeroInteractions(result.entries);
  });

  test(
    'a frozen reason after rotation is refused and nothing is revealed',
    () async {
      final result = await review(
        agentSigningKey: _hybridKey,
        rejection: AgentStructureSignatureErrorCode.legacyFormatRejected,
      );
      expect(result.error, refused());
      expect(result.crypto.usedKey?.toJson(), _hybridKey);
      verifyZeroInteractions(result.entries);
    },
  );
}
