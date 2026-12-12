import 'dart:convert';
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../key_wrapper/key_wrapper.dart' show WrapperSuite;

/// Protocol-level failures are deliberately non-sensitive and fail closed.
class EnvelopeException implements Exception {
  const EnvelopeException(this.kind);

  final EnvelopeErrorKind kind;
}

/// Stable error categories for canonical envelope processing.
enum EnvelopeErrorKind {
  invalidDescriptor,
  unsupportedProtocol,
  unsupportedSuite,
  invalidPayload,
  authenticationFailed,
}

/// Registered envelope purposes. Numeric IDs are part of protocol v2.
enum EnvelopePurpose {
  memberVaultMetadata(1),
  vaultDiscoveryKeyByVk(2),
  agentMessagePrivateByVk(3),
  manifestPrivateByVk(4),
  memberIndex(5),
  memberSecret(6),
  agentDiscovery(7),
  entryDekByVk(8),
  reason(9),
  grant(10);

  const EnvelopePurpose(this.id);
  final int id;

  static EnvelopePurpose parseWire(Object? value) {
    const names = <String, EnvelopePurpose>{
      'memberVaultMetadata': EnvelopePurpose.memberVaultMetadata,
      'vaultDiscoveryKey': EnvelopePurpose.vaultDiscoveryKeyByVk,
      'vaultAgentMessagePrivateKey': EnvelopePurpose.agentMessagePrivateByVk,
      'vaultManifestSigningPrivateKey': EnvelopePurpose.manifestPrivateByVk,
      'memberIndex': EnvelopePurpose.memberIndex,
      'memberSecret': EnvelopePurpose.memberSecret,
      'agentDiscovery': EnvelopePurpose.agentDiscovery,
      'entryDekByVaultKey': EnvelopePurpose.entryDekByVk,
      'encryptedReason': EnvelopePurpose.reason,
      'grantPayload': EnvelopePurpose.grant,
    };
    if (value is String) {
      final purpose = names[value];
      if (purpose != null) return purpose;
    }
    if (value is int) {
      for (final purpose in EnvelopePurpose.values) {
        if (purpose.id == value) return purpose;
      }
    }
    throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
  }
}

/// JSON of a descriptor envelope for the core, which binds the numeric
/// purpose id; the API names purposes, which [EnvelopePurpose.parseWire]
/// maps one to one.
String coreEnvelopeJson(Map<Object?, Object?> envelope) {
  final descriptor = envelope['descriptor'];
  if (descriptor is! Map) {
    throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
  }
  return jsonEncode({
    ...envelope,
    'descriptor': {
      ...descriptor,
      'purpose': EnvelopePurpose.parseWire(descriptor['purpose']).id,
    },
  });
}

/// The one allowlisted Vault suite at the protocol-v2 cutover.
enum CryptoSuiteId {
  palladinVaultXChaChaV1('palladin-vault-xchacha-v1');

  const CryptoSuiteId(this.wireValue);
  final String wireValue;
}

/// RFC 4122 UUID bytes in network order.
final class EnvelopeId {
  EnvelopeId._(this._bytes);

  final Uint8List _bytes;
  Uint8List get bytes => Uint8List.fromList(_bytes);

  factory EnvelopeId.parse(String value) {
    final compact = value.replaceAll('-', '');
    if (!RegExp(r'^[0-9a-fA-F]{32}$').hasMatch(compact)) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }
    final bytes = Uint8List.fromList([
      for (var i = 0; i < compact.length; i += 2)
        int.parse(compact.substring(i, i + 2), radix: 16),
    ]);
    if (bytes.every((byte) => byte == 0)) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }
    return EnvelopeId._(bytes);
  }

  /// Lower-case hyphenated text of the parsed bytes.
  String get canonical {
    final hex = _bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}

/// Stable tenant/resource coordinates authenticated by every envelope.
final class EnvelopeScope {
  const EnvelopeScope({
    required this.organizationId,
    required this.vaultId,
    this.entryId,
    this.grantOrRequestId,
    this.agentId,
    this.memberId,
  });

  final EnvelopeId organizationId;
  final EnvelopeId vaultId;
  final EnvelopeId? entryId;
  final EnvelopeId? grantOrRequestId;
  final EnvelopeId? agentId;
  final EnvelopeId? memberId;
}

/// Extra authenticated fields whose shape is fixed by [EnvelopePurpose].
sealed class EnvelopePurposeData {
  const EnvelopePurposeData();
}

final class NoPurposeData extends EnvelopePurposeData {
  const NoPurposeData();
}

final class MemberSecretPurposeData extends EnvelopePurposeData {
  const MemberSecretPurposeData({required this.operation});
  final int operation;
}

final class WrappingPurposeData extends EnvelopePurposeData {
  const WrappingPurposeData({required this.wrappingVaultKeyVersion});
  final int wrappingVaultKeyVersion;
}

final class ReasonPurposeData extends EnvelopePurposeData {
  ReasonPurposeData({
    required this.wrapperSuite,
    required this.agentMessageKeyVersion,
    required Uint8List recipientFingerprint,
    required this.methods,
  }) : _recipientFingerprint = Uint8List.fromList(recipientFingerprint);

  /// Suite of the Vault Agent message key the reason DEK is sealed to.
  final WrapperSuite wrapperSuite;
  final int agentMessageKeyVersion;
  final Uint8List _recipientFingerprint;
  Uint8List get recipientFingerprint =>
      Uint8List.fromList(_recipientFingerprint);
  final int methods;
}

final class GrantPurposeData extends EnvelopePurposeData {
  GrantPurposeData({
    required this.entryRevision,
    required this.wrapperSuite,
    required this.recipientKeyVersion,
    required Uint8List recipientFingerprint,
    required this.methods,
    required this.deliveryPolicy,
    required Uint8List fieldSetCommitment,
    this.expiresAtSeconds,
    this.expiresAtNanoseconds,
    this.remainingUses,
  }) : _recipientFingerprint = Uint8List.fromList(recipientFingerprint),
       _fieldSetCommitment = Uint8List.fromList(fieldSetCommitment);

  final int entryRevision;

  /// Suite of the Agent encryption key the grant DEK is sealed to.
  final WrapperSuite wrapperSuite;
  final int recipientKeyVersion;
  final Uint8List _recipientFingerprint;
  Uint8List get recipientFingerprint =>
      Uint8List.fromList(_recipientFingerprint);
  final int methods;
  final int deliveryPolicy;
  final Uint8List _fieldSetCommitment;
  Uint8List get fieldSetCommitment => Uint8List.fromList(_fieldSetCommitment);
  final int? expiresAtSeconds;
  final int? expiresAtNanoseconds;
  final int? remainingUses;
}

/// Algorithm-independent authenticated envelope descriptor.
final class EnvelopeDescriptor {
  EnvelopeDescriptor({
    this.protocolVersion = 2,
    this.cryptoSuiteId = CryptoSuiteId.palladinVaultXChaChaV1,
    required this.purpose,
    required this.scope,
    required this.resourceRevision,
    required this.keyVersion,
    this.memberKeyGeneration,
    this.purposeData = const NoPurposeData(),
  }) {
    _validate();
  }

  final int protocolVersion;
  final CryptoSuiteId cryptoSuiteId;
  final EnvelopePurpose purpose;
  final EnvelopeScope scope;
  final int resourceRevision;
  final int keyVersion;
  final int? memberKeyGeneration;
  final EnvelopePurposeData purposeData;

  static const int _maxUint16 = 0xffff;
  static const int _maxUint32 = 0xffffffff;

  void _validate() {
    if (protocolVersion != 2) {
      throw const EnvelopeException(EnvelopeErrorKind.unsupportedProtocol);
    }
    if (resourceRevision <= 0 || keyVersion <= 0 || keyVersion > _maxUint32) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }
    final generation = memberKeyGeneration;
    if (generation != null && (generation <= 0 || generation > _maxUint32)) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }
    _validateScopeAndPurposeData();
  }

  void _validateScopeAndPurposeData() {
    final hasEntry = scope.entryId != null;
    final hasGrant = scope.grantOrRequestId != null;
    final hasAgent = scope.agentId != null;
    final hasMember = scope.memberId != null;
    final valid = switch (purpose) {
      EnvelopePurpose.memberVaultMetadata =>
        !hasEntry &&
            !hasGrant &&
            !hasAgent &&
            !hasMember &&
            purposeData is NoPurposeData,
      EnvelopePurpose.vaultDiscoveryKeyByVk =>
        !hasEntry && !hasGrant && !hasAgent && !hasMember,
      EnvelopePurpose.memberIndex || EnvelopePurpose.memberSecret =>
        hasEntry && !hasGrant && !hasAgent && !hasMember,
      EnvelopePurpose.agentDiscovery =>
        hasEntry &&
            !hasGrant &&
            !hasAgent &&
            !hasMember &&
            purposeData is NoPurposeData,
      EnvelopePurpose.entryDekByVk =>
        hasEntry && !hasGrant && !hasAgent && !hasMember,
      EnvelopePurpose.agentMessagePrivateByVk ||
      EnvelopePurpose.manifestPrivateByVk =>
        !hasEntry && !hasGrant && !hasAgent && !hasMember,
      EnvelopePurpose.reason ||
      EnvelopePurpose.grant => hasEntry && hasGrant && hasAgent && !hasMember,
    };
    if (!valid) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }
    switch (purpose) {
      case EnvelopePurpose.memberSecret:
        final data = purposeData;
        if (data is! MemberSecretPurposeData ||
            data.operation <= 0 ||
            data.operation > _maxUint16) {
          throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
        }
      case EnvelopePurpose.entryDekByVk ||
          EnvelopePurpose.vaultDiscoveryKeyByVk ||
          EnvelopePurpose.agentMessagePrivateByVk ||
          EnvelopePurpose.manifestPrivateByVk:
        final data = purposeData;
        if (data is! WrappingPurposeData ||
            data.wrappingVaultKeyVersion <= 0 ||
            data.wrappingVaultKeyVersion > _maxUint32) {
          throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
        }
      case EnvelopePurpose.reason:
        final data = purposeData;
        if (data is! ReasonPurposeData ||
            data.agentMessageKeyVersion <= 0 ||
            data.agentMessageKeyVersion > _maxUint32 ||
            data.recipientFingerprint.length != 32 ||
            data.recipientFingerprint.every((byte) => byte == 0) ||
            data.methods <= 0 ||
            data.methods > _maxUint16) {
          throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
        }
      case EnvelopePurpose.grant:
        final data = purposeData;
        if (data is! GrantPurposeData ||
            data.entryRevision <= 0 ||
            data.recipientKeyVersion <= 0 ||
            data.recipientKeyVersion > _maxUint32 ||
            data.recipientFingerprint.length != 32 ||
            data.recipientFingerprint.every((byte) => byte == 0) ||
            data.methods <= 0 ||
            data.methods > _maxUint16 ||
            (data.deliveryPolicy != 0 &&
                data.deliveryPolicy != 1 &&
                data.deliveryPolicy != 2) ||
            data.fieldSetCommitment.length != 32 ||
            (data.expiresAtSeconds == null) !=
                (data.expiresAtNanoseconds == null) ||
            (data.expiresAtNanoseconds != null &&
                (data.expiresAtNanoseconds! < 0 ||
                    data.expiresAtNanoseconds! >= 1000000000)) ||
            (data.remainingUses != null &&
                (data.remainingUses! <= 0 ||
                    data.remainingUses! > _maxUint32))) {
          throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
        }
      case EnvelopePurpose.memberVaultMetadata ||
          EnvelopePurpose.vaultDiscoveryKeyByVk ||
          EnvelopePurpose.memberIndex ||
          EnvelopePurpose.agentDiscovery:
        if (purposeData is! NoPurposeData) {
          throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
        }
    }
  }

  /// Canonical protocol-v2 AAD bytes, encoded by the Rust core. A Grant
  /// binds its delivery policy (the deployed canonical API).
  Uint8List encodeAad() {
    final extension = _coreExtension();
    return _guard(
      () => purpose == EnvelopePurpose.grant
          ? core.encodeDeliveryBoundGrantAad(
              descriptorJson: jsonEncode(_coreModel()),
              extensionJson: jsonEncode(extension),
            )
          : core.encodeEnvelopeAad(
              descriptorJson: jsonEncode(_coreModel()),
              extensionJson: extension == null ? null : jsonEncode(extension),
            ),
    );
  }

  /// The core's descriptor model as JSON; with [coreExtensionJson] it is the
  /// whole input of the core's descriptor-envelope pair, which derives the
  /// subkey and AAD itself.
  String get coreModelJson => jsonEncode(_coreModel());

  String? get coreExtensionJson => switch (_coreExtension()) {
    final extension? => jsonEncode(extension),
    null => null,
  };

  /// The core's descriptor model; 64-bit values travel as decimal BigInts.
  Map<String, Object?> _coreModel() => {
    'protocolVersion': protocolVersion,
    'cryptoSuiteId': cryptoSuiteId.wireValue,
    'purpose': purpose.id,
    'organizationId': scope.organizationId.canonical,
    'vaultId': scope.vaultId.canonical,
    if (scope.entryId case final id?) 'entryId': id.canonical,
    if (scope.grantOrRequestId case final id?) 'grantOrRequestId': id.canonical,
    if (scope.agentId case final id?) 'agentId': id.canonical,
    if (scope.memberId case final id?) 'memberId': id.canonical,
    'resourceRevision': _bigInt(resourceRevision),
    'keyVersion': keyVersion,
    'memberKeyGeneration': ?memberKeyGeneration,
  };

  Map<String, Object?>? _coreExtension() => switch (purposeData) {
    NoPurposeData() => null,
    MemberSecretPurposeData(:final operation) => {'operation': operation},
    WrappingPurposeData(:final wrappingVaultKeyVersion) => {
      'wrappingVkVersion': wrappingVaultKeyVersion,
    },
    ReasonPurposeData(
      :final wrapperSuite,
      :final agentMessageKeyVersion,
      :final recipientFingerprint,
      :final methods,
    ) =>
      {
        'wrapperSuiteId': wrapperSuite.wireValue,
        'recipientKeyVersion': agentMessageKeyVersion,
        'recipientKeyFingerprint': recipientFingerprint,
        'methods': methods,
      },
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
        'entryRevision': _bigInt(entryRevision),
        'wrapperSuiteId': wrapperSuite.wireValue,
        'recipientKeyVersion': recipientKeyVersion,
        'recipientKeyFingerprint': recipientFingerprint,
        'methods': methods,
        'deliveryPolicy': deliveryPolicy,
        'fieldSetCommitment': fieldSetCommitment,
        if (expiresAtSeconds != null)
          'expiresAt': {
            'seconds': _bigInt(expiresAtSeconds),
            'nanoseconds': expiresAtNanoseconds,
          },
        'remainingUses': ?remainingUses,
      },
  };
}

Map<String, String> _bigInt(int value) => {'__palladinBigInt': '$value'};

/// The core rejects only what the typed descriptor already rules out.
T _guard<T>(T Function() call) {
  try {
    return call();
  } on core.PalladinCryptoException {
    throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
  }
}

/// Canonical typed-scope encoding shared by envelopes and key wrappers.
Uint8List encodeEnvelopeScope(EnvelopeScope scope) {
  var bitmap = 3;
  if (scope.entryId != null) bitmap |= 4;
  if (scope.grantOrRequestId != null) bitmap |= 8;
  if (scope.agentId != null) bitmap |= 16;
  if (scope.memberId != null) bitmap |= 32;
  final writer = _CanonicalWriter()
    ..u16(bitmap)
    ..bytes(scope.organizationId.bytes)
    ..bytes(scope.vaultId.bytes);
  for (final id in [
    scope.entryId,
    scope.grantOrRequestId,
    scope.agentId,
    scope.memberId,
  ]) {
    if (id != null) writer.bytes(id.bytes);
  }
  return writer.takeBytes();
}

/// Computes the canonical commitment for a grant's exact field set.
Uint8List computeFieldSetCommitment(Iterable<String> fieldIds) {
  final fields = fieldIds.toList();
  if (fields.toSet().length != fields.length) {
    throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
  }
  return _guard(() => core.computeFieldSetCommitment(fieldIds: fields));
}

final class _CanonicalWriter {
  final BytesBuilder _bytes = BytesBuilder(copy: false);

  void ascii(String value) =>
      bytes(Uint8List.fromList(const AsciiEncoder().convert(value)));
  void asciiWithU16Length(String value) {
    final encoded = const AsciiEncoder().convert(value);
    u16(encoded.length);
    bytes(encoded);
  }

  void bytes(List<int> value) => _bytes.add(value);
  void u8(int value) => _bytes.addByte(value);
  void u16(int value) => _integer(value, 2);
  void u32(int value) => _integer(value, 4);
  void u64(int value) => _integer(value, 8);
  void i64(int value) => _integer(value, 8, signed: true);

  void _integer(int value, int width, {bool signed = false}) {
    final data = ByteData(width);
    switch (width) {
      case 2:
        data.setUint16(0, value, Endian.big);
      case 4:
        data.setUint32(0, value, Endian.big);
      case 8:
        signed
            ? data.setInt64(0, value, Endian.big)
            : data.setUint64(0, value, Endian.big);
    }
    _bytes.add(data.buffer.asUint8List());
  }

  Uint8List takeBytes() => _bytes.takeBytes();
}
