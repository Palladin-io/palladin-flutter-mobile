import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:palladin_crypto/test_vectors.dart' as vectors;

/// Build-time copy of palladin-protocol `contracts/key-wrapper/v1`.
///
/// There is no runtime registration or negotiation: a suite is usable only
/// when it is listed here, and its lifecycle decides whether it may seal.
enum WrapperSuite {
  xwingV1('palladin-xwing-v1', WrapperSuiteStatus.active, 1216, 1168),
  x25519SealedBoxV1(
    'palladin-x25519-sealed-box-v1',
    WrapperSuiteStatus.readOnly,
    32,
    120,
  );

  const WrapperSuite(
    this.wireValue,
    this.status,
    this.publicKeyBytes,
    this.packageBytes,
  );

  final String wireValue;
  final WrapperSuiteStatus status;
  final int publicKeyBytes;
  final int packageBytes;

  /// Suite of every member key at Identity security version 2
  /// (`identity-kdf/v3` `accountKeys.memberEncryptionKeySuite`).
  static const memberKeySuite = WrapperSuite.xwingV1;

  /// The only suite new recipient keys are created on and sealed with.
  static const active = WrapperSuite.xwingV1;

  bool get canSeal => status == WrapperSuiteStatus.active;

  static WrapperSuite? tryParse(Object? value) {
    for (final suite in values) {
      if (suite.wireValue == value) return suite;
    }
    return null;
  }

  static WrapperSuite parse(Object? value) =>
      tryParse(value) ??
      (throw const KeyWrapperException(KeyWrapperError.unsupportedSuite));
}

enum WrapperSuiteStatus { active, readOnly }

/// Registered recipient key kinds; signing kinds are never recipients.
enum RecipientKeyKind {
  agentEncryption(1),
  vaultAgentMessage(4),
  memberEncryption(5),
  organizationApproverMessage(6);

  const RecipientKeyKind(this.id);
  final int id;

  static RecipientKeyKind? tryParse(Object? value) {
    for (final kind in values) {
      if (kind.id == value || kind.name == value) return kind;
    }
    return null;
  }
}

/// Registry error codes; tests assert them against the shared vectors.
enum KeyWrapperError {
  unsupportedSuite('unsupported-suite'),
  suiteNotAllowedForPurpose('suite-not-allowed-for-purpose'),
  suiteNotWritable('suite-not-writable'),
  unsupportedPurpose('unsupported-purpose'),
  malformedDescriptor('malformed-descriptor'),
  malformedPackage('malformed-package'),
  recipientMismatch('recipient-mismatch'),
  openFailed('open-failed');

  const KeyWrapperError(this.code);
  final String code;
}

class KeyWrapperException implements Exception {
  const KeyWrapperException(this.error);
  final KeyWrapperError error;

  @override
  String toString() => 'KeyWrapperException(${error.code})';
}

/// The recipient's published key is on a read-only suite, so nothing new may
/// be sealed to it until its owner rotates (`key-migration-pending`).
class KeyMigrationPendingException implements Exception {
  const KeyMigrationPendingException();

  @override
  String toString() => 'KeyMigrationPendingException(key-migration-pending)';
}

/// Recipient key taken from an authenticated key directory, never from the
/// envelope being opened.
final class RecipientPublicKey {
  RecipientPublicKey({
    required this.suite,
    required this.keyKind,
    required this.keyVersion,
    required List<int> publicKey,
  }) : _publicKey = Uint8List.fromList(publicKey);

  final WrapperSuite suite;
  final RecipientKeyKind keyKind;
  final int keyVersion;
  final Uint8List _publicKey;
  Uint8List get publicKey => Uint8List.fromList(_publicKey);

  /// Suite fingerprint of this key as bound into wrapper descriptors.
  Uint8List fingerprint() =>
      recipientFingerprint(suite, keyKind.id, _publicKey);

  String get _publicationJson => jsonEncode({
    'keySuiteId': suite.wireValue,
    'keyKind': keyKind.id,
    'keyVersion': keyVersion,
  });
}

/// Computes the registered suite fingerprint over an authenticated key.
Uint8List recipientFingerprint(
  WrapperSuite suite,
  int keyKind,
  List<int> publicKey,
) => _guard(
  () => core.keyWrapperFingerprint(
    suiteId: suite.wireValue,
    keyKind: keyKind.toDouble(),
    publicKey: publicKey,
  ),
);

/// Exact `key-wrapper/v1` descriptor, validated against its purpose.
final class KeyWrapperDescriptor {
  const KeyWrapperDescriptor({
    this.protocolVersion = 2,
    required this.wrapperSuiteId,
    required this.purpose,
    required this.scope,
    required this.resourceRevision,
    required this.wrappedKeyVersion,
    this.memberKeyGeneration,
    required this.recipientKeyKind,
    required this.recipientKeyVersion,
    required this.recipientFingerprint,
    this.parentDescriptorHash,
    this.hasUnknownFields = false,
    this.hasNullFields = false,
    this._raw,
  });

  final Object? protocolVersion;
  final Object? wrapperSuiteId;
  final Object? purpose;
  final Object? scope;
  final Object? resourceRevision;
  final Object? wrappedKeyVersion;
  final Object? memberKeyGeneration;
  final Object? recipientKeyKind;
  final Object? recipientKeyVersion;
  final Object? recipientFingerprint;
  final Object? parentDescriptorHash;
  final bool hasUnknownFields;

  /// A field present with an explicit null; absent fields are omitted.
  final bool hasNullFields;

  /// The parsed JSON exactly as received, so the core sees unknown and null
  /// fields itself.
  final Map<String, dynamic>? _raw;

  static const _fields = {
    'protocolVersion',
    'wrapperSuiteId',
    'purpose',
    'scope',
    'resourceRevision',
    'wrappedKeyVersion',
    'memberKeyGeneration',
    'recipientKeyKind',
    'recipientKeyVersion',
    'recipientFingerprint',
    'parentDescriptorHash',
  };

  factory KeyWrapperDescriptor.fromJson(Map<String, dynamic> json) =>
      KeyWrapperDescriptor(
        protocolVersion: json['protocolVersion'],
        wrapperSuiteId: json['wrapperSuiteId'],
        purpose: json['purpose'],
        scope: json['scope'],
        resourceRevision: json['resourceRevision'],
        wrappedKeyVersion: json['wrappedKeyVersion'],
        memberKeyGeneration: json['memberKeyGeneration'],
        recipientKeyKind: json['recipientKeyKind'],
        recipientKeyVersion: json['recipientKeyVersion'],
        recipientFingerprint: json['recipientFingerprint'],
        parentDescriptorHash: json['parentDescriptorHash'],
        hasUnknownFields: json.keys.any((key) => !_fields.contains(key)),
        hasNullFields: json.values.any((value) => value == null),
        raw: json,
      );

  Map<String, Object?> toJson() =>
      _raw ??
      {
        'protocolVersion': protocolVersion,
        'wrapperSuiteId': wrapperSuiteId,
        'purpose': purpose,
        'scope': scope,
        'resourceRevision': resourceRevision,
        'wrappedKeyVersion': wrappedKeyVersion,
        if (memberKeyGeneration != null)
          'memberKeyGeneration': memberKeyGeneration,
        'recipientKeyKind': recipientKeyKind,
        'recipientKeyVersion': recipientKeyVersion,
        'recipientFingerprint': recipientFingerprint,
        if (parentDescriptorHash != null)
          'parentDescriptorHash': parentDescriptorHash,
      };
}

/// Algorithm-neutral seal/open of a 32-byte key for a recipient public key,
/// implemented by the Rust core against the key-wrapper v1 registry.
class KeyWrapper {
  const KeyWrapper();

  /// Seals the borrowed [key] and returns the unpadded base64url package.
  Future<String> seal({
    required KeyWrapperDescriptor descriptor,
    required core.SecretKeyHandle key,
    required RecipientPublicKey recipient,
  }) async => _guard(
    () => core.keyWrapperSeal(
      descriptorJson: jsonEncode(descriptor.toJson()),
      wrappedKey: key,
      recipientJson: recipient._publicationJson,
      publicKey: recipient._publicKey,
    ),
  );

  @visibleForTesting
  Future<String> sealDerandomized({
    required KeyWrapperDescriptor descriptor,
    required core.SecretKeyHandle key,
    required RecipientPublicKey recipient,
    required Uint8List encapsulationRandomness,
  }) async {
    final bytes = vectors.exportKeyBytes(key: key);
    try {
      return _guard<String>(
        () => vectors.keyWrapperSealForVectors(
          descriptorJson: jsonEncode(descriptor.toJson()),
          wrappedKey: bytes,
          recipientJson: recipient._publicationJson,
          publicKey: recipient._publicKey,
          randomness: encapsulationRandomness,
        ),
      );
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  /// Opens a package of any registered purpose to raw key bytes with a raw
  /// recipient private key, for protocol vectors and Agent-side tests; the
  /// production [open] only yields Member-held roles as handles.
  @visibleForTesting
  Uint8List openForVectors({
    required KeyWrapperDescriptor descriptor,
    required String encodedPackage,
    required RecipientPublicKey recipient,
    required Uint8List recipientPrivateKey,
  }) => _guard(
    () => vectors.keyWrapperOpenForVectors(
      descriptorJson: jsonEncode(descriptor.toJson()),
      encodedPackage: encodedPackage,
      recipientJson: recipient._publicationJson,
      publicKey: recipient._publicKey,
      privateKey: recipientPrivateKey,
    ),
  );

  /// Opens a package; [descriptor] and [recipient] must come from
  /// authenticated state, never from the package being opened.
  /// [kind] names the opened key: `vault-key`, `vault-discovery-key` or
  /// `entry-key`. The caller owns the returned handle.
  Future<core.SecretKeyHandle> open({
    required KeyWrapperDescriptor descriptor,
    required String encodedPackage,
    required RecipientPublicKey recipient,
    required core.SecretKeyHandle recipientPrivateKey,
    required String kind,
  }) async => _guard(
    () => core.keyWrapperOpen(
      descriptorJson: jsonEncode(descriptor.toJson()),
      encodedPackage: encodedPackage,
      recipientJson: recipient._publicationJson,
      publicKey: recipient._publicKey,
      privateKey: recipientPrivateKey,
      kind: kind,
    ),
  );

  /// Canonical `PLDNX2W1` context bytes, exposed for contract vectors.
  Uint8List encodeContext(KeyWrapperDescriptor descriptor) => _guard(
    () => core.keyWrapperEncodeContext(
      descriptorJson: jsonEncode(descriptor.toJson()),
    ),
  );
}

/// Maps the core's contract codes onto [KeyWrapperError].
T _guard<T>(T Function() call) {
  try {
    return call();
  } on core.PalladinCryptoException catch (error) {
    if (error.kind != 'KeyWrapperError') rethrow;
    if (error.message == 'key-migration-pending') {
      throw const KeyMigrationPendingException();
    }
    for (final code in KeyWrapperError.values) {
      if (code.code == error.message) throw KeyWrapperException(code);
    }
    rethrow;
  }
}

/// Public key of a borrowed recipient private key handle (the Member key or
/// a Vault Agent message key) under [suite], derived locally so no envelope or
/// response can choose it.
Uint8List memberPublicKeyFromPrivate(
  core.SecretKeyHandle privateKey, {
  WrapperSuite suite = WrapperSuite.memberKeySuite,
}) => _guard(
  () => core.keyWrapperPublicKey(
    suiteId: suite.wireValue,
    privateKey: privateKey,
  ),
);
