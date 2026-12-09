import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../core/crypto/envelope/envelope_contract.dart';
import '../../../../core/crypto/envelope/envelope_suite.dart';
import '../../../../core/crypto/recipient_key_wrapper.dart';
import '../../domain/entities/vault_plaintext.dart';
import '../models/entry_v2_contracts.dart';
import 'vault_plaintext_codec.dart';
import 'vault_protocol/vault_signing_key.dart';

/// Canonical protocol-v2 crypto pipeline for Entry projections and secrets.
class EntryV2CryptoService {
  /// [randomBytes] is a test seam for observing that fresh DEKs are wiped.
  const EntryV2CryptoService({this.randomBytes = _coreRandomBytes});

  final Uint8List Function(int length) randomBytes;

  static Uint8List _coreRandomBytes(int length) =>
      core.randomBytes(length: length);

  /// Seals the current 32-byte Vault key to one authoritative Agent identity.
  /// The returned package is grant/Agent/access-epoch/VK-version bound and is
  /// the only extra ciphertext stored for a FULL grant; [signer] is the
  /// Vault's current signing key and selects the producer format.
  Future<Map<String, Object?>> sealAgentVaultKey({
    required Uint8List vaultKey,
    required String organizationId,
    required String vaultId,
    required String grantId,
    required String agentId,
    required int agentAccessEpoch,
    required int vaultKeyVersion,
    required Uint8List agentPublicKey,
    required WrapperSuite agentKeySuite,
    required int recipientKeyVersion,
    required VaultSigner signer,
  }) => buildAgentWrappedVaultKeyContract(
    vaultKey: vaultKey,
    organizationId: organizationId,
    vaultId: vaultId,
    grantId: grantId,
    agentId: agentId,
    agentAccessEpoch: agentAccessEpoch,
    vaultKeyVersion: vaultKeyVersion,
    agentPublicKey: agentPublicKey,
    agentKeySuite: agentKeySuite,
    recipientKeyVersion: recipientKeyVersion,
    vaultSigningKeyVersion: signer.keyVersion,
    vaultSigningKeyFingerprint: signer.fingerprint,
    signatureSuiteId: signer.producerSignatureSuiteId,
    signProducer: (unsigned) => signer.signProducer(
      VaultSignatureContexts.agentWrappedVaultKey,
      unsigned,
    ),
  );

  /// Seals one canonical Grant payload and its DEK to an Agent recipient.
  Future<Map<String, Object?>> sealGrant({
    required String organizationId,
    required String vaultId,
    required String entryId,
    required String grantId,
    required String agentId,
    required int entryRevision,
    required int memberKeyGeneration,
    required Uint8List agentPublicKey,
    required WrapperSuite agentKeySuite,
    required int recipientKeyVersion,
    required int approvedMethods,
    required int deliveryPolicy,
    required List<String> fieldIds,
    required Map<String, Object?> grantPayload,
    int grantEnvelopeRevision = 1,
    int grantKeyVersion = 1,
    DateTime? expiresAt,
    int? remainingUses,
  }) async {
    if (!agentKeySuite.canSeal) throw const KeyMigrationPendingException();
    final Uint8List fingerprint;
    try {
      fingerprint = recipientFingerprint(
        agentKeySuite,
        RecipientKeyKind.agentEncryption.id,
        agentPublicKey,
      );
    } on KeyWrapperException {
      throw const FormatException('Invalid Agent recipient key');
    }
    final dek = randomBytes(32);
    final commitment = computeFieldSetCommitment(fieldIds);
    final scope = EnvelopeScope(
      organizationId: EnvelopeId.parse(organizationId),
      vaultId: EnvelopeId.parse(vaultId),
      entryId: EnvelopeId.parse(entryId),
      grantOrRequestId: EnvelopeId.parse(grantId),
      agentId: EnvelopeId.parse(agentId),
    );
    final instant = expiresAt?.toUtc();
    final instantMicros = instant?.microsecondsSinceEpoch;
    final descriptor = EnvelopeDescriptor(
      purpose: EnvelopePurpose.grant,
      scope: scope,
      resourceRevision: grantEnvelopeRevision,
      keyVersion: grantKeyVersion,
      memberKeyGeneration: memberKeyGeneration,
      purposeData: GrantPurposeData(
        entryRevision: entryRevision,
        wrapperSuite: agentKeySuite,
        recipientKeyVersion: recipientKeyVersion,
        recipientFingerprint: fingerprint,
        methods: approvedMethods,
        deliveryPolicy: deliveryPolicy,
        fieldSetCommitment: commitment,
        expiresAtSeconds: instantMicros == null
            ? null
            : instantMicros ~/ Duration.microsecondsPerSecond,
        expiresAtNanoseconds: instantMicros == null
            ? null
            : (instantMicros % Duration.microsecondsPerSecond) * 1000,
        remainingUses: remainingUses,
      ),
    );
    final plaintext = VaultPlaintextCodec.encodeGrantPayload(grantPayload);
    try {
      final envelope = await _sealEnvelope(
        XChaChaVaultEnvelopeSuite(),
        descriptor,
        dek,
        plaintext,
      );
      final parentHash = WrapperContext.hashParent(descriptor);
      final wrapper = WrapperContext(
        suiteId: agentKeySuite,
        purpose: WrapperPurpose.grantDek,
        scope: scope,
        resourceRevision: grantEnvelopeRevision,
        wrappedKeyVersion: grantKeyVersion,
        memberKeyGeneration: memberKeyGeneration,
        recipientKeyVersion: recipientKeyVersion,
        recipientFingerprint: fingerprint,
        parentDescriptorHash: parentHash,
      );
      final sealed = await RecipientKeyWrapper().seal(
        key: dek,
        context: wrapper,
        recipient: RecipientPublicKey(
          suite: wrapper.suiteId,
          keyKind: RecipientKeyKind.agentEncryption,
          keyVersion: recipientKeyVersion,
          publicKey: agentPublicKey,
        ),
      );
      return {
        ...envelope,
        'wrappedGrantDek': wrapper.wrappedKeyJson(sealed),
        'fieldIds': [...fieldIds]..sort(),
      };
    } finally {
      dek.fillRange(0, dek.length, 0);
      fingerprint.fillRange(0, fingerprint.length, 0);
      commitment.fillRange(0, commitment.length, 0);
      plaintext.fillRange(0, plaintext.length, 0);
    }
  }

  Future<EntryEnvelopeBundleModel> seal({
    required String organizationId,
    required String vaultId,
    required String entryId,
    required int revision,
    int? entryKeyRevision,
    int? memberIndexRevision,
    int? agentDiscoveryRevision,
    int entryKeyVersion = 1,
    required int vaultKeyVersion,
    required int vdkVersion,
    required int memberKeyGeneration,
    required int operation,
    required MemberSecret secret,
    required Uint8List vaultKey,
    required Uint8List vaultDiscoveryKey,
    Uint8List? existingEntryDek,
  }) async {
    final entryDek = existingEntryDek == null
        ? randomBytes(32)
        : Uint8List.fromList(existingEntryDek);
    Uint8List? secretBytes, indexBytes, discoveryBytes;
    try {
      final suite = XChaChaVaultEnvelopeSuite();
      final scope = EnvelopeScope(
        organizationId: EnvelopeId.parse(organizationId),
        vaultId: EnvelopeId.parse(vaultId),
        entryId: EnvelopeId.parse(entryId),
      );
      final entryKeyDescriptor = EnvelopeDescriptor(
        purpose: EnvelopePurpose.entryDekByVk,
        scope: scope,
        resourceRevision: entryKeyRevision ?? revision,
        keyVersion: entryKeyVersion,
        memberKeyGeneration: memberKeyGeneration,
        purposeData: WrappingPurposeData(
          wrappingVaultKeyVersion: vaultKeyVersion,
        ),
      );
      final indexDescriptor = EnvelopeDescriptor(
        purpose: EnvelopePurpose.memberIndex,
        scope: scope,
        resourceRevision: memberIndexRevision ?? revision,
        keyVersion: entryKeyVersion,
        memberKeyGeneration: memberKeyGeneration,
      );
      final secretDescriptor = EnvelopeDescriptor(
        purpose: EnvelopePurpose.memberSecret,
        scope: scope,
        resourceRevision: revision,
        keyVersion: entryKeyVersion,
        memberKeyGeneration: memberKeyGeneration,
        purposeData: MemberSecretPurposeData(operation: operation),
      );
      final discoveryDescriptor = EnvelopeDescriptor(
        purpose: EnvelopePurpose.agentDiscovery,
        scope: scope,
        resourceRevision: agentDiscoveryRevision ?? revision,
        keyVersion: vdkVersion,
        memberKeyGeneration: memberKeyGeneration,
      );
      secretBytes = VaultPlaintextCodec.encode(
        VaultPlaintextKind.memberSecret,
        secret.toJson(),
      );
      indexBytes = VaultPlaintextCodec.encode(
        VaultPlaintextKind.memberIndex,
        VaultPlaintextCodec.memberIndex(secret),
      );
      final discovery = VaultPlaintextCodec.agentDiscovery(secret);
      discoveryBytes = discovery == null
          ? null
          : VaultPlaintextCodec.encode(
              VaultPlaintextKind.agentDiscovery,
              discovery,
            );
      return EntryEnvelopeBundleModel(
        entryKey: await _sealEnvelope(
          suite,
          entryKeyDescriptor,
          vaultKey,
          entryDek,
        ),
        memberIndex: await _sealEnvelope(
          suite,
          indexDescriptor,
          entryDek,
          indexBytes,
        ),
        memberSecret: await _sealEnvelope(
          suite,
          secretDescriptor,
          entryDek,
          secretBytes,
        ),
        agentDiscovery: discoveryBytes == null
            ? null
            : await _sealEnvelope(
                suite,
                discoveryDescriptor,
                vaultDiscoveryKey,
                discoveryBytes,
              ),
      );
    } finally {
      entryDek.fillRange(0, entryDek.length, 0);
      secretBytes?.fillRange(0, secretBytes.length, 0);
      indexBytes?.fillRange(0, indexBytes.length, 0);
      discoveryBytes?.fillRange(0, discoveryBytes.length, 0);
    }
  }

  Future<Map<String, dynamic>> openMemberIndex({
    required Map<String, dynamic> envelope,
    required Uint8List vaultKey,
  }) => _openJson(envelope, vaultKey, EnvelopePurpose.memberIndex);

  Future<Map<String, dynamic>> openMemberSecret({
    required Map<String, dynamic> entryKey,
    required Map<String, dynamic> memberSecret,
    required Uint8List vaultKey,
  }) async {
    final dek = await _open(entryKey, vaultKey, EnvelopePurpose.entryDekByVk);
    try {
      return await _openJson(memberSecret, dek, EnvelopePurpose.memberSecret);
    } finally {
      dek.fillRange(0, dek.length, 0);
    }
  }

  /// Opens authenticated MemberSecret bytes without decoding the complete
  /// secret object. Callers own and must wipe the returned buffer.
  Future<Uint8List> openMemberSecretBytes({
    required Map<String, dynamic> entryKey,
    required Map<String, dynamic> memberSecret,
    required Uint8List vaultKey,
  }) async {
    final dek = await _open(entryKey, vaultKey, EnvelopePurpose.entryDekByVk);
    try {
      return await _open(memberSecret, dek, EnvelopePurpose.memberSecret);
    } finally {
      dek.fillRange(0, dek.length, 0);
    }
  }

  Future<Uint8List> openEntryDek({
    required Map<String, dynamic> entryKey,
    required Uint8List vaultKey,
  }) => _open(entryKey, vaultKey, EnvelopePurpose.entryDekByVk);

  Future<Map<String, Object?>> _sealEnvelope(
    ClientEnvelopeSuite suite,
    EnvelopeDescriptor descriptor,
    Uint8List rootKey,
    Uint8List plaintext,
  ) async {
    final payload = await suite.seal(
      descriptor: descriptor,
      rootKey: rootKey,
      plaintext: plaintext,
    );
    return {
      'descriptor': _descriptorJson(descriptor),
      'encodedSuitePayload': payload.toBase64Url(),
    };
  }

  Future<Map<String, dynamic>> _openJson(
    Map<String, dynamic> envelope,
    Uint8List key,
    EnvelopePurpose purpose,
  ) async {
    final plaintext = await _open(envelope, key, purpose);
    try {
      final value = jsonDecode(utf8.decode(plaintext));
      if (value is! Map<String, dynamic>) {
        throw const VaultPlaintextFormatException(
          'Plaintext is not an object.',
        );
      }
      return value;
    } finally {
      plaintext.fillRange(0, plaintext.length, 0);
    }
  }

  Future<Uint8List> _open(
    Map<String, dynamic> envelope,
    Uint8List key,
    EnvelopePurpose purpose,
  ) async {
    final descriptorJson = envelope['descriptor'] as Map<String, dynamic>;
    final descriptor = entryEnvelopeDescriptorFromJson(descriptorJson, purpose);
    final suiteId = descriptorJson['cryptoSuiteId'];
    if (suiteId != CryptoSuiteId.palladinVaultXChaChaV1.wireValue) {
      throw const EnvelopeException(EnvelopeErrorKind.unsupportedSuite);
    }
    return XChaChaVaultEnvelopeSuite().open(
      descriptor: descriptor,
      rootKey: key,
      payload: EncodedSuitePayload.fromBase64Url(
        envelope['encodedSuitePayload'] as String,
      ),
    );
  }
}

@visibleForTesting
EnvelopeDescriptor entryEnvelopeDescriptorFromJson(
  Map<String, dynamic> json,
  EnvelopePurpose expected,
) {
  if (EnvelopePurpose.parseWire(json['purpose']) != expected) {
    throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
  }
  final scope = json['scope'] as Map<String, dynamic>;
  final binding = json['binding'] as Map<String, dynamic>;
  final purposeData = switch (expected) {
    EnvelopePurpose.entryDekByVk => WrappingPurposeData(
      wrappingVaultKeyVersion: binding['wrappingVaultKeyVersion'] as int,
    ),
    EnvelopePurpose.memberSecret => MemberSecretPurposeData(
      operation: _entryOperationFromJson(binding['operation']),
    ),
    _ => const NoPurposeData(),
  };
  return EnvelopeDescriptor(
    protocolVersion: json['protocolVersion'] as int,
    purpose: expected,
    scope: EnvelopeScope(
      organizationId: EnvelopeId.parse(scope['organizationId'] as String),
      vaultId: EnvelopeId.parse(scope['vaultId'] as String),
      entryId: EnvelopeId.parse(scope['entryId'] as String),
    ),
    resourceRevision: int.parse(json['resourceRevision'] as String),
    keyVersion: json['keyVersion'] as int,
    memberKeyGeneration: json['memberKeyGeneration'] as int?,
    purposeData: purposeData,
  );
}

int _entryOperationFromJson(Object? value) => switch (value) {
  'created' || 1 => 1,
  'updated' || 2 => 2,
  'archived' || 3 => 3,
  'restored' || 4 => 4,
  'deleted' || 5 => 5,
  _ => throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor),
};

Map<String, Object?> _descriptorJson(EnvelopeDescriptor value) => {
  'protocolVersion': value.protocolVersion,
  'cryptoSuiteId': value.cryptoSuiteId.wireValue,
  'purpose': value.purpose.id,
  'scope': {
    'organizationId': _id(value.scope.organizationId),
    'vaultId': _id(value.scope.vaultId),
    'entryId': value.scope.entryId == null ? null : _id(value.scope.entryId!),
    'grantOrRequestId': value.scope.grantOrRequestId == null
        ? null
        : _id(value.scope.grantOrRequestId!),
    'agentId': value.scope.agentId == null ? null : _id(value.scope.agentId!),
    'memberId': value.scope.memberId == null
        ? null
        : _id(value.scope.memberId!),
  },
  'resourceRevision': value.resourceRevision.toString(),
  'keyVersion': value.keyVersion,
  'memberKeyGeneration': value.memberKeyGeneration,
  'binding': switch (value.purposeData) {
    WrappingPurposeData(:final wrappingVaultKeyVersion) => {
      'wrappingVaultKeyVersion': wrappingVaultKeyVersion,
    },
    MemberSecretPurposeData(:final operation) => {'operation': operation},
    GrantPurposeData(
      :final entryRevision,
      :final wrapperSuite,
      :final recipientKeyVersion,
      :final recipientFingerprint,
      :final methods,
      :final deliveryPolicy,
      :final fieldSetCommitment,
      :final expiresAtSeconds,
      :final expiresAtNanoseconds,
      :final remainingUses,
    ) =>
      {
        'entryRevision': entryRevision.toString(),
        'wrapperSuiteId': wrapperSuite.wireValue,
        'recipientKeyVersion': recipientKeyVersion,
        'recipientKeyFingerprint': _b64(recipientFingerprint),
        'approvedMethods': methods,
        'deliveryPolicy': deliveryPolicy,
        'fieldSetCommitment': _b64(fieldSetCommitment),
        'expiresAt': expiresAtSeconds == null
            ? null
            : DateTime.fromMicrosecondsSinceEpoch(
                expiresAtSeconds * Duration.microsecondsPerSecond +
                    (expiresAtNanoseconds ?? 0) ~/ 1000,
                isUtc: true,
              ).toIso8601String(),
        'remainingUses': remainingUses,
      },
    _ => <String, Object>{},
  },
};

String _id(EnvelopeId value) {
  final hex = value.bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

String _b64(List<int> value) => base64UrlEncode(value).replaceAll('=', '');
