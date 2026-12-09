import 'dart:convert';
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import 'envelope/envelope_contract.dart';
import 'key_wrapper/key_wrapper.dart';

export 'key_wrapper/key_wrapper.dart'
    show
        KeyMigrationPendingException,
        KeyWrapperException,
        RecipientKeyKind,
        RecipientPublicKey,
        WrapperSuite,
        recipientFingerprint;

/// Wrapper contexts are closed and have purpose-specific scope requirements.
enum WrapperPurpose {
  memberVaultKey(1),
  agentVdk(2),
  reasonDek(3),
  grantDek(4),
  agentVaultKey(5),
  scriptExecutionDek(6);

  const WrapperPurpose(this.id);
  final int id;

  static WrapperPurpose parseWire(Object? value) {
    const names = <String, WrapperPurpose>{
      'memberVaultKey': WrapperPurpose.memberVaultKey,
      'agentVaultDiscoveryKey': WrapperPurpose.agentVdk,
      'reasonDek': WrapperPurpose.reasonDek,
      'grantDek': WrapperPurpose.grantDek,
      'agentVaultKey': WrapperPurpose.agentVaultKey,
      'scriptExecutionDek': WrapperPurpose.scriptExecutionDek,
    };
    if (value is String) {
      final purpose = names[value];
      if (purpose != null) return purpose;
    }
    if (value is int) {
      for (final purpose in WrapperPurpose.values) {
        if (purpose.id == value) return purpose;
      }
    }
    throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
  }
}

/// Immutable authenticated context for one wrapped 32-byte key.
final class WrapperContext {
  WrapperContext({
    this.protocolVersion = 2,
    required this.suiteId,
    required this.purpose,
    required this.scope,
    required this.resourceRevision,
    required this.wrappedKeyVersion,
    this.memberKeyGeneration,
    this.recipientKeyKind = 1,
    required this.recipientKeyVersion,
    required Uint8List recipientFingerprint,
    Uint8List? parentDescriptorHash,
  }) : _recipientFingerprint = Uint8List.fromList(recipientFingerprint),
       _parentDescriptorHash = parentDescriptorHash == null
           ? null
           : Uint8List.fromList(parentDescriptorHash) {
    _validate();
  }

  final int protocolVersion;
  final WrapperSuite suiteId;
  final WrapperPurpose purpose;
  final EnvelopeScope scope;
  final int resourceRevision;
  final int wrappedKeyVersion;
  final int? memberKeyGeneration;
  final int recipientKeyKind;
  final int recipientKeyVersion;
  final Uint8List _recipientFingerprint;
  final Uint8List? _parentDescriptorHash;
  Uint8List get recipientFingerprint =>
      Uint8List.fromList(_recipientFingerprint);
  Uint8List? get parentDescriptorHash => _parentDescriptorHash == null
      ? null
      : Uint8List.fromList(_parentDescriptorHash);

  void _validate() {
    final hasEntry = scope.entryId != null;
    final hasGrant = scope.grantOrRequestId != null;
    final hasAgent = scope.agentId != null;
    final hasMember = scope.memberId != null;
    final scopeValid = switch (purpose) {
      WrapperPurpose.memberVaultKey =>
        !hasEntry && !hasGrant && !hasAgent && hasMember,
      WrapperPurpose.agentVdk =>
        !hasEntry && !hasGrant && hasAgent && !hasMember,
      WrapperPurpose.reasonDek ||
      WrapperPurpose.grantDek ||
      WrapperPurpose.scriptExecutionDek =>
        hasEntry && hasGrant && hasAgent && !hasMember,
      WrapperPurpose.agentVaultKey =>
        !hasEntry && hasGrant && hasAgent && !hasMember,
    };
    final needsParent =
        purpose == WrapperPurpose.reasonDek ||
        purpose == WrapperPurpose.grantDek ||
        purpose == WrapperPurpose.scriptExecutionDek;
    final expectedRecipientKeyKind = switch (purpose) {
      WrapperPurpose.memberVaultKey => 5,
      WrapperPurpose.agentVdk ||
      WrapperPurpose.grantDek ||
      WrapperPurpose.scriptExecutionDek => 1,
      WrapperPurpose.reasonDek => 4,
      WrapperPurpose.agentVaultKey => 1,
    };
    final needsGeneration = switch (purpose) {
      WrapperPurpose.memberVaultKey ||
      WrapperPurpose.reasonDek ||
      WrapperPurpose.grantDek => true,
      WrapperPurpose.agentVdk ||
      WrapperPurpose.agentVaultKey ||
      WrapperPurpose.scriptExecutionDek => false,
    };
    if (protocolVersion != 2 ||
        !scopeValid ||
        resourceRevision <= 0 ||
        wrappedKeyVersion <= 0 ||
        recipientKeyKind != expectedRecipientKeyKind ||
        recipientKeyVersion <= 0 ||
        recipientFingerprint.length != 32 ||
        recipientFingerprint.every((byte) => byte == 0) ||
        (memberKeyGeneration != null && memberKeyGeneration! <= 0) ||
        needsGeneration != (memberKeyGeneration != null) ||
        (parentDescriptorHash != null && parentDescriptorHash!.length != 32) ||
        needsParent != (parentDescriptorHash != null)) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }
  }

  static Uint8List hashParent(EnvelopeDescriptor descriptor) =>
      core.sha256(input: descriptor.encodeAad());

  /// Wire `WrappedKeyContract`. key-wrapper/v1 omits absent descriptor fields;
  /// an explicit null is malformed.
  Map<String, Object?> wrappedKeyJson(List<int> sealedPackage) => {
    'descriptor': toDescriptor().toJson(),
    'encodedSealedKeyPackage': _b64(sealedPackage),
  };

  /// The same context as a `key-wrapper/v1` descriptor.
  KeyWrapperDescriptor toDescriptor() => KeyWrapperDescriptor(
    protocolVersion: protocolVersion,
    wrapperSuiteId: suiteId.wireValue,
    purpose: purpose.id,
    scope: {
      'organizationId': _uuid(scope.organizationId),
      'vaultId': _uuid(scope.vaultId),
      if (scope.entryId case final id?) 'entryId': _uuid(id),
      if (scope.grantOrRequestId case final id?) 'grantOrRequestId': _uuid(id),
      if (scope.agentId case final id?) 'agentId': _uuid(id),
      if (scope.memberId case final id?) 'memberId': _uuid(id),
    },
    resourceRevision: resourceRevision.toString(),
    wrappedKeyVersion: wrappedKeyVersion,
    memberKeyGeneration: memberKeyGeneration,
    recipientKeyKind: recipientKeyKind,
    recipientKeyVersion: recipientKeyVersion,
    recipientFingerprint: _b64(recipientFingerprint),
    parentDescriptorHash: switch (parentDescriptorHash) {
      final hash? => _b64(hash),
      null => null,
    },
  );
}

String _uuid(EnvelopeId id) {
  final hex = id.bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

String _b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

/// Seals or opens one 32-byte key for the recipient named by a
/// [WrapperContext]; the context's suite selects the algorithm.
///
/// Sealing goes through the registry-checked [KeyWrapper]. The legacy sealed
/// box is open-only, for envelopes written before the recipient migrated.
final class RecipientKeyWrapper {
  const RecipientKeyWrapper();

  static const int legacyEncodedBytes = 120;
  static const int maximumEncodedBytes = 1168;
  static const int _keyBytes = 32;

  /// Seals only with an active suite: a recipient whose published key is
  /// still on a read-only suite fails with [KeyMigrationPendingException].
  Future<Uint8List> seal({
    required Uint8List key,
    required WrapperContext context,
    required RecipientPublicKey recipient,
  }) async {
    if (key.length != _keyBytes) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }
    if (recipient.suite != context.suiteId) {
      throw const EnvelopeException(EnvelopeErrorKind.authenticationFailed);
    }
    if (!recipient.suite.canSeal) throw const KeyMigrationPendingException();
    final encoded = await _keyWrapper(
      () => KeyWrapper().seal(
        descriptor: context.toDescriptor(),
        key: key,
        recipient: recipient,
      ),
    );
    return Uint8List.fromList(base64Url.decode(base64Url.normalize(encoded)));
  }

  /// Opens with the borrowed recipient private key handle; its public key is
  /// derived locally, so the envelope never chooses the recipient. [kind]
  /// names the opened key (`vault-key`, `vault-discovery-key`, `entry-key`).
  Future<Uint8List> open({
    required Uint8List wrapped,
    required WrapperContext context,
    required core.SecretKeyHandle recipientSecretKey,
    required String kind,
  }) async => _open(
    wrapped: wrapped,
    context: context,
    recipientSecretKey: recipientSecretKey,
    recipientPublicKey: await _keyWrapper(
      () async => memberPublicKeyFromPrivate(
        recipientSecretKey,
        suite: context.suiteId,
      ),
    ),
    kind: kind,
  );

  Future<Uint8List> _open({
    required Uint8List wrapped,
    required WrapperContext context,
    required core.SecretKeyHandle recipientSecretKey,
    required Uint8List recipientPublicKey,
    required String kind,
  }) async {
    if (wrapped.length != context.suiteId.packageBytes) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidPayload);
    }
    final recipient = RecipientPublicKey(
      suite: context.suiteId,
      keyKind:
          RecipientKeyKind.tryParse(context.recipientKeyKind) ??
          (throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor)),
      keyVersion: context.recipientKeyVersion,
      publicKey: recipientPublicKey,
    );
    final opened = await _keyWrapper(
      () => KeyWrapper().open(
        descriptor: context.toDescriptor(),
        encodedPackage: _b64(wrapped),
        recipient: recipient,
        recipientPrivateKey: recipientSecretKey,
        kind: kind,
      ),
    );
    // Transitional (decision 34): Vault keys become handles in the next step.
    try {
      return opened.exportBytes();
    } finally {
      opened.dispose();
    }
  }

  /// Opens a reason DEK with a Vault Agent message private key.
  Future<Uint8List> openWithAgentMessageKeyBytes({
    required Uint8List wrapped,
    required WrapperContext context,
    required Uint8List recipientSecretKey,
  }) async {
    // Transitional (decision 34): the Agent message key becomes a handle from
    // the core with the Vault key handles; the core lets it open only a
    // ReasonDEK.
    final recipient = core.SecretKeyHandle.importBytes(
      kindName: 'vault-agent-message-private-key',
      bytes: Uint8List.fromList(recipientSecretKey),
    );
    try {
      return await _open(
        wrapped: wrapped,
        context: context,
        recipientSecretKey: recipient,
        recipientPublicKey: publicKeyFromSeedBytes(
          recipientSecretKey,
          suite: context.suiteId,
        ),
        kind: 'reason-key',
      );
    } finally {
      recipient.dispose();
    }
  }

  static Future<T> _keyWrapper<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on KeyWrapperException catch (error) {
      throw EnvelopeException(switch (error.error) {
        KeyWrapperError.malformedDescriptor ||
        KeyWrapperError.unsupportedPurpose =>
          EnvelopeErrorKind.invalidDescriptor,
        KeyWrapperError.unsupportedSuite ||
        KeyWrapperError.suiteNotAllowedForPurpose ||
        KeyWrapperError.suiteNotWritable => EnvelopeErrorKind.unsupportedSuite,
        KeyWrapperError.malformedPackage => EnvelopeErrorKind.invalidPayload,
        KeyWrapperError.recipientMismatch ||
        KeyWrapperError.openFailed => EnvelopeErrorKind.authenticationFailed,
      });
    }
  }
}

/// Builds the sole ciphertext material added by a FULL grant, sealed with the
/// suite of the Agent's published encryption key. The plaintext Vault key is
/// copied only into the native seal call and is never returned.
Future<Map<String, Object?>> buildAgentWrappedVaultKeyContract({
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
  required int vaultSigningKeyVersion,
  required String vaultSigningKeyFingerprint,
  required String? signatureSuiteId,
  required String Function(Map<String, Object?> unsignedContract) signProducer,
}) async {
  if (vaultSigningKeyVersion <= 0) {
    throw const FormatException('Vault signing producer binding is invalid');
  }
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
  final context = WrapperContext(
    suiteId: agentKeySuite,
    purpose: WrapperPurpose.agentVaultKey,
    scope: EnvelopeScope(
      organizationId: EnvelopeId.parse(organizationId),
      vaultId: EnvelopeId.parse(vaultId),
      grantOrRequestId: EnvelopeId.parse(grantId),
      agentId: EnvelopeId.parse(agentId),
    ),
    resourceRevision: agentAccessEpoch,
    wrappedKeyVersion: vaultKeyVersion,
    recipientKeyVersion: recipientKeyVersion,
    recipientFingerprint: fingerprint,
  );
  Uint8List? sealed;
  try {
    sealed = await RecipientKeyWrapper().seal(
      key: vaultKey,
      context: context,
      recipient: RecipientPublicKey(
        suite: context.suiteId,
        keyKind: RecipientKeyKind.agentEncryption,
        keyVersion: recipientKeyVersion,
        publicKey: agentPublicKey,
      ),
    );
    // The successor format names the hybrid suite; the frozen Ed25519 format
    // has no suite field.
    final unsigned = <String, Object?>{
      'signatureSuiteId': ?signatureSuiteId,
      'vaultSigningKeyFingerprint': vaultSigningKeyFingerprint,
      'vaultSigningKeyVersion': vaultSigningKeyVersion,
      'wrappedVaultKey': context.wrappedKeyJson(sealed),
    };
    return {...unsigned, 'producerSignature': signProducer(unsigned)};
  } finally {
    fingerprint.fillRange(0, fingerprint.length, 0);
    sealed?.fillRange(0, sealed.length, 0);
  }
}
