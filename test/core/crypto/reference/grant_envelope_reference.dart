import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:mobile_palladin/core/crypto/envelope/envelope_contract.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_suite.dart';
import 'package:mobile_palladin/core/crypto/key_wrapper/key_wrapper.dart';
import 'package:mobile_palladin/core/crypto/recipient_key_wrapper.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_plaintext_codec.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

final _random = Random.secure();

/// Pre-CVT-690 Dart grant producer, kept only for the differential gate.
/// Also returns the independently built descriptor and wrapper contexts the
/// Agent-side opener authenticates against.
Future<
  ({
    Map<String, Object?> envelope,
    EnvelopeDescriptor descriptor,
    WrapperContext wrapper,
  })
>
referenceSealGrant({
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
  final dek = core.SecretKeyHandle.generate(kindName: 'entry-key');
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
    final payload = await const XChaChaVaultEnvelopeSuite().seal(
      descriptor: descriptor,
      rootKey: dek,
      plaintext: plaintext,
    );
    final envelope = {
      'descriptor': _descriptorJson(descriptor),
      'encodedSuitePayload': payload.toBase64Url(),
    };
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
    // The production wrapper no longer seals entry-key handles; the vector
    // path keeps the original byte-identical wrapping for comparison.
    final encoded = await const KeyWrapper().sealDerandomized(
      descriptor: wrapper.toDescriptor(),
      key: dek,
      recipient: RecipientPublicKey(
        suite: wrapper.suiteId,
        keyKind: RecipientKeyKind.agentEncryption,
        keyVersion: recipientKeyVersion,
        publicKey: agentPublicKey,
      ),
      encapsulationRandomness: Uint8List.fromList(
        List<int>.generate(64, (_) => _random.nextInt(256)),
      ),
    );
    final sealed = base64Url.decode(base64Url.normalize(encoded));
    return (
      envelope: <String, Object?>{
        ...envelope,
        'wrappedGrantDek': wrapper.wrappedKeyJson(sealed),
        'fieldIds': [...fieldIds]..sort(),
      },
      descriptor: descriptor,
      wrapper: wrapper,
    );
  } finally {
    dek.dispose();
    plaintext.fillRange(0, plaintext.length, 0);
  }
}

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
