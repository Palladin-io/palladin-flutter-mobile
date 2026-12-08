import 'dart:typed_data';

import '../../../../../core/crypto/signature/signature_suite.dart';
import 'vault_protocol_bytes.dart';
import 'vault_protocol_signature_service.dart';

/// Error codes of palladin-protocol `client-signing-keys/v1`.
enum ClientSigningKeyErrorCode {
  unsupportedSuite('unsupported-suite'),
  malformedPublication('malformed-publication'),
  malformedObject('malformed-object'),
  signerMismatch('signer-mismatch'),
  suiteMismatch('suite-mismatch'),
  malformedSignature('malformed-signature'),
  verificationFailed('verification-failed'),
  legacyFormatRejected('legacy-format-rejected'),
  continuityMissing('continuity-missing'),
  continuityInvalid('continuity-invalid'),
  keyReuse('key-reuse'),
  agentKeyMismatch('agent-key-mismatch'),
  rollbackRevision('rollback-revision'),
  reintroductionRequired('reintroduction-required');

  const ClientSigningKeyErrorCode(this.wireValue);
  final String wireValue;
}

/// Carries only a contract error code; never key material or signed content.
final class ClientSigningKeyException implements Exception {
  const ClientSigningKeyException(this.code);
  final ClientSigningKeyErrorCode code;

  @override
  String toString() => 'ClientSigningKeyException(${code.wireValue})';
}

abstract final class VaultSignatureContexts {
  static const manifest = 'PLDNV2SIG:VAULT-MANIFEST:';
  static const agentWrappedVaultKey = 'PLDNV2SIG:AGENT-WRAPPED-VAULT-KEY:';
  static const scriptExecutionPackage = 'PLDNV2SIG:SCRIPT-EXECUTION-PACKAGE:';
  static const continuity = 'PLDNV2SIG:VAULT-SIGNING-KEY-CONTINUITY:';
}

/// Parses the manifest-signing `VaultPublicKeyContract` of an authenticated
/// Vault response into a signature-suite publication. The suite is the
/// contract's `schemeId`; the published fingerprint must be the suite
/// fingerprint of the published key.
SigningKeyPublication vaultSigningPublication(
  Object? contract,
  SignatureSuiteService suites,
) {
  if (contract is! Map) {
    throw const ClientSigningKeyException(
      ClientSigningKeyErrorCode.malformedPublication,
    );
  }
  final suite = contract['schemeId'];
  final keyKind = contract['keyKind'];
  final keyVersion = contract['keyVersion'];
  final publicKey = contract['encodedPublicKey'];
  final fingerprint = contract['fingerprint'];
  if (suite is! String ||
      (keyKind != 'manifestSigning' && keyKind != 2) ||
      keyVersion is! int ||
      publicKey is! String ||
      fingerprint is! String) {
    throw const ClientSigningKeyException(
      ClientSigningKeyErrorCode.malformedPublication,
    );
  }
  final publication = SigningKeyPublication(
    signatureSuiteId: suite,
    keyKind: SigningKeyKinds.vaultSigning,
    keyVersion: keyVersion,
    publicKey: publicKey,
  );
  if (_fingerprint(suites, publication) != fingerprint) {
    throw const ClientSigningKeyException(
      ClientSigningKeyErrorCode.malformedPublication,
    );
  }
  return publication;
}

/// `PLDNV2SIG:VAULT-SIGNING-KEY-CONTINUITY:` transcript binding one Vault
/// signing key generation to its successor.
Uint8List vaultSigningKeyContinuityTranscript({
  required SignatureSuiteService suites,
  required String organizationId,
  required String vaultId,
  required SigningKeyPublication previous,
  required SigningKeyPublication next,
}) {
  Uint8List sized(String value) {
    final bytes = VaultProtocolBytes.utf8Encode(value);
    return VaultProtocolBytes.concat([
      VaultProtocolBytes.u16(bytes.length),
      bytes,
    ]);
  }

  return VaultProtocolBytes.concat([
    VaultProtocolBytes.utf8Encode(VaultSignatureContexts.continuity),
    VaultProtocolBytes.u16(signatureSuiteProtocolVersion),
    VaultProtocolBytes.uuid(organizationId),
    VaultProtocolBytes.uuid(vaultId),
    sized(previous.signatureSuiteId),
    VaultProtocolBytes.u32(previous.keyVersion),
    _suiteCall(() => suites.fingerprint(previous)),
    sized(next.signatureSuiteId),
    VaultProtocolBytes.u32(next.keyVersion),
    _suiteCall(() => suites.fingerprint(next)),
  ]);
}

/// One opened Vault signing key generation. The private key lives only in
/// this object's memory and [dispose] wipes it.
final class VaultSigner {
  VaultSigner._(this._suites, this.publication, this._privateKey);

  /// Opens the private key of the generation named by [publication], the
  /// authoritative Vault publication of that keyVersion. The suite comes from
  /// the publication, never from the plaintext length, and the derived public
  /// key must equal the published one before anything is signed.
  ///
  /// [plaintext] is the `manifestPrivateByVk` envelope plaintext: the frozen
  /// Ed25519 key is a 32-byte seed or libsodium's `seed || publicKey`; the
  /// hybrid key is `ML-DSA-65 seed || Ed25519 seed`.
  factory VaultSigner.open({
    required SignatureSuiteService suites,
    required SigningKeyPublication publication,
    required Uint8List plaintext,
  }) {
    if (publication.keyKind != SigningKeyKinds.vaultSigning) {
      throw const ClientSigningKeyException(
        ClientSigningKeyErrorCode.malformedPublication,
      );
    }
    final published = _decodePublicKey(publication);
    final Uint8List privateKey;
    Uint8List? embeddedPublicKey;
    switch (publication.signatureSuiteId) {
      case SignatureSuiteIds.ed25519 when plaintext.length == 32:
        privateKey = Uint8List.fromList(plaintext);
      case SignatureSuiteIds.ed25519 when plaintext.length == 64:
        privateKey = Uint8List.fromList(
          Uint8List.sublistView(plaintext, 0, 32),
        );
        embeddedPublicKey = Uint8List.fromList(
          Uint8List.sublistView(plaintext, 32),
        );
      case SignatureSuiteIds.ed25519MlDsa65 when plaintext.length == 64:
        privateKey = Uint8List.fromList(plaintext);
      case SignatureSuiteIds.ed25519 || SignatureSuiteIds.ed25519MlDsa65:
        throw const ClientSigningKeyException(
          ClientSigningKeyErrorCode.signerMismatch,
        );
      default:
        throw const ClientSigningKeyException(
          ClientSigningKeyErrorCode.unsupportedSuite,
        );
    }
    try {
      final derived = _suiteCall(
        () => suites.derivePublicKey(publication.signatureSuiteId, privateKey),
      );
      if (!VaultProtocolBytes.constantTimeEquals(derived, published) ||
          (embeddedPublicKey != null &&
              !VaultProtocolBytes.constantTimeEquals(
                derived,
                embeddedPublicKey,
              ))) {
        throw const ClientSigningKeyException(
          ClientSigningKeyErrorCode.signerMismatch,
        );
      }
      return VaultSigner._(suites, publication, privateKey);
    } catch (_) {
      privateKey.fillRange(0, privateKey.length, 0);
      rethrow;
    } finally {
      embeddedPublicKey?.fillRange(0, embeddedPublicKey.length, 0);
    }
  }

  /// A fresh hybrid generation: every new Vault signing key is
  /// `palladin-ed25519-mldsa65-v1` with independent component keys.
  factory VaultSigner.generate({
    required SignatureSuiteService suites,
    required int keyVersion,
  }) {
    final pair = suites.generateKeyPair(SignatureSuiteIds.ed25519MlDsa65);
    return VaultSigner._(
      suites,
      SigningKeyPublication(
        signatureSuiteId: pair.signatureSuiteId,
        keyKind: SigningKeyKinds.vaultSigning,
        keyVersion: keyVersion,
        publicKey: VaultProtocolBytes.base64UrlEncode(pair.publicKey),
      ),
      pair.privateKey,
    );
  }

  final SignatureSuiteService _suites;
  final SigningKeyPublication publication;
  final Uint8List _privateKey;

  String get signatureSuiteId => publication.signatureSuiteId;
  int get keyVersion => publication.keyVersion;
  bool get isHybrid =>
      publication.signatureSuiteId == SignatureSuiteIds.ed25519MlDsa65;

  /// Canonical base64url suite fingerprint (key kind 3).
  String get fingerprint => _fingerprint(_suites, publication);

  /// Raw public key bytes of [publication].
  Uint8List publicKeyBytes() => _decodePublicKey(publication);

  /// A copy of the suite private key for sealing it into a Vault envelope;
  /// the caller wipes it.
  Uint8List privateKeyCopy() => Uint8List.fromList(_privateKey);

  /// The manifest-signing `VaultPublicKeyContract` of this generation.
  Map<String, Object> publicKeyContract() => {
    'protocolVersion': vaultSigningProtocolVersion,
    'schemeId': signatureSuiteId,
    'keyKind': 2,
    'keyVersion': keyVersion,
    'encodedPublicKey': publication.publicKey,
    'fingerprint': fingerprint,
  };

  /// Signs [transcript], which begins with ASCII([context]), in this key's
  /// suite.
  String sign(String context, Uint8List transcript) => _suiteCall(
    () => _suites.sign(signatureSuiteId, _privateKey, context, transcript),
  );

  /// Signs a VaultManifest without `signature`; the manifest already names
  /// its format through `signatureSuiteId`.
  String signManifest(Map<String, Object?> unsigned) {
    if (unsigned['signatureSuiteId'] != signatureSuiteId) {
      throw const ClientSigningKeyException(
        ClientSigningKeyErrorCode.suiteMismatch,
      );
    }
    return _signObject(VaultSignatureContexts.manifest, unsigned);
  }

  /// Signs an AgentWrappedVaultKey or ScriptExecutionPackage producer object
  /// without `producerSignature`. The successor format names the hybrid
  /// suite in `signatureSuiteId`; the frozen Ed25519 format has no such
  /// field.
  String signProducer(String context, Map<String, Object?> unsigned) {
    if (context != VaultSignatureContexts.agentWrappedVaultKey &&
        context != VaultSignatureContexts.scriptExecutionPackage) {
      throw const FormatException('Unsupported Vault producer context');
    }
    if (unsigned['signatureSuiteId'] != producerSignatureSuiteId ||
        unsigned['vaultSigningKeyVersion'] != keyVersion ||
        unsigned['vaultSigningKeyFingerprint'] != fingerprint) {
      throw const ClientSigningKeyException(
        ClientSigningKeyErrorCode.signerMismatch,
      );
    }
    final transcript = vaultProducerTranscript(context, unsigned);
    try {
      return sign(context, transcript);
    } finally {
      transcript.fillRange(0, transcript.length, 0);
    }
  }

  /// The `signatureSuiteId` a producer object signed by this key carries:
  /// absent (null) in the frozen Ed25519 format.
  String? get producerSignatureSuiteId => isHybrid ? signatureSuiteId : null;

  /// Continuity proof by this generation for its direct successor [next].
  String signContinuity({
    required String organizationId,
    required String vaultId,
    required SigningKeyPublication next,
  }) {
    if (next.keyVersion != keyVersion + 1 ||
        next.signatureSuiteId != SignatureSuiteIds.ed25519MlDsa65) {
      throw const ClientSigningKeyException(
        ClientSigningKeyErrorCode.continuityInvalid,
      );
    }
    final transcript = vaultSigningKeyContinuityTranscript(
      suites: _suites,
      organizationId: organizationId,
      vaultId: vaultId,
      previous: publication,
      next: next,
    );
    try {
      return sign(VaultSignatureContexts.continuity, transcript);
    } finally {
      transcript.fillRange(0, transcript.length, 0);
    }
  }

  void dispose() => _privateKey.fillRange(0, _privateKey.length, 0);

  String _signObject(String context, Map<String, Object?> unsigned) {
    final transcript = vaultSignatureInput(context, unsigned);
    try {
      return sign(context, transcript);
    } finally {
      transcript.fillRange(0, transcript.length, 0);
    }
  }
}

const vaultSigningProtocolVersion = 2;

/// Producer transcript `context || u16be(2) || JCS(unsigned)`. The frozen
/// Ed25519 AgentWrappedVaultKey keeps the transcript signed before
/// client-signing-keys v1: absent optional wrapper fields are written as JSON
/// null (`frozenCanonicalization`); the wire object never carries them.
Uint8List vaultProducerTranscript(
  String context,
  Map<String, Object?> unsigned,
) {
  if (context != VaultSignatureContexts.agentWrappedVaultKey ||
      unsigned.containsKey('signatureSuiteId')) {
    return vaultSignatureInput(context, unsigned);
  }
  final wrapped = unsigned['wrappedVaultKey'];
  final descriptor = wrapped is Map ? wrapped['descriptor'] : null;
  final scope = descriptor is Map ? descriptor['scope'] : null;
  if (descriptor is! Map || scope is! Map) {
    throw const ClientSigningKeyException(
      ClientSigningKeyErrorCode.malformedObject,
    );
  }
  Map<String, Object?> withNulls(
    Map<Object?, Object?> source,
    List<String> fields,
  ) => {
    for (final field in fields) field: null,
    for (final entry in source.entries) entry.key as String: entry.value,
  };
  return vaultSignatureInput(context, {
    ...unsigned,
    'wrappedVaultKey': {
      ...wrapped as Map<Object?, Object?>,
      'descriptor': {
        ...withNulls(descriptor, const [
          'memberKeyGeneration',
          'parentDescriptorHash',
        ]),
        'scope': withNulls(scope, const [
          'agentId',
          'entryId',
          'grantOrRequestId',
          'memberId',
        ]),
      },
    },
  });
}

/// Verifies an AgentWrappedVaultKey or ScriptExecutionPackage producer
/// signature with the pinned Vault signing key [pinned], in the order of the
/// contract's reference verifier. The frozen Ed25519 format is accepted only
/// while [pinned] is Ed25519.
void verifyVaultProducerSignature({
  required SignatureSuiteService suites,
  required SigningKeyPublication pinned,
  required String context,
  required Map<String, Object?> object,
}) {
  final claimed = object['signatureSuiteId'];
  final frozen = !object.containsKey('signatureSuiteId');
  if (frozen && pinned.signatureSuiteId != SignatureSuiteIds.ed25519) {
    throw const ClientSigningKeyException(
      ClientSigningKeyErrorCode.legacyFormatRejected,
    );
  }
  if (!frozen) {
    if (claimed is! String ||
        !SignatureSuiteIds.registered.contains(claimed) ||
        claimed == SignatureSuiteIds.ed25519) {
      throw const ClientSigningKeyException(
        ClientSigningKeyErrorCode.unsupportedSuite,
      );
    }
  }
  final suite = frozen ? SignatureSuiteIds.ed25519 : claimed as String;
  if (suite != pinned.signatureSuiteId) {
    throw const ClientSigningKeyException(
      ClientSigningKeyErrorCode.suiteMismatch,
    );
  }
  final fingerprint = _fingerprint(suites, pinned);
  if (object['vaultSigningKeyVersion'] != pinned.keyVersion ||
      object['vaultSigningKeyFingerprint'] != fingerprint) {
    throw const ClientSigningKeyException(
      ClientSigningKeyErrorCode.signerMismatch,
    );
  }
  final signature = object['producerSignature'];
  if (signature is! String) {
    throw const ClientSigningKeyException(
      ClientSigningKeyErrorCode.malformedSignature,
    );
  }
  final unsigned = Map<String, Object?>.of(object)..remove('producerSignature');
  final transcript = vaultProducerTranscript(context, unsigned);
  try {
    _suiteCall(
      () => suites.verify(
        pinned: PinnedSigningKey(
          signatureSuiteId: pinned.signatureSuiteId,
          keyKind: pinned.keyKind,
          keyVersion: pinned.keyVersion,
          fingerprint: fingerprint,
        ),
        publication: pinned,
        envelope: SignatureEnvelope(
          signatureSuiteId: suite,
          signature: signature,
        ),
        context: context,
        message: transcript,
      ),
    );
  } finally {
    transcript.fillRange(0, transcript.length, 0);
  }
}

String _fingerprint(
  SignatureSuiteService suites,
  SigningKeyPublication publication,
) => VaultProtocolBytes.base64UrlEncode(
  _suiteCall(() => suites.fingerprint(publication)),
);

Uint8List _decodePublicKey(SigningKeyPublication publication) {
  try {
    return VaultProtocolBytes.base64UrlDecode(publication.publicKey);
  } on FormatException {
    throw const ClientSigningKeyException(
      ClientSigningKeyErrorCode.malformedPublication,
    );
  }
}

T _suiteCall<T>(T Function() operation) {
  try {
    return operation();
  } on SignatureSuiteException catch (error) {
    throw ClientSigningKeyException(switch (error.code) {
      SignatureSuiteErrorCode.unsupportedSuite ||
      SignatureSuiteErrorCode.suiteNotWritable =>
        ClientSigningKeyErrorCode.unsupportedSuite,
      SignatureSuiteErrorCode.malformedPublication ||
      SignatureSuiteErrorCode.invalidContext =>
        ClientSigningKeyErrorCode.malformedPublication,
      SignatureSuiteErrorCode.signerMismatch =>
        ClientSigningKeyErrorCode.signerMismatch,
      SignatureSuiteErrorCode.suiteMismatch =>
        ClientSigningKeyErrorCode.suiteMismatch,
      SignatureSuiteErrorCode.malformedSignature =>
        ClientSigningKeyErrorCode.malformedSignature,
      SignatureSuiteErrorCode.verificationFailed =>
        ClientSigningKeyErrorCode.verificationFailed,
    });
  }
}
