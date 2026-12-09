import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../core/crypto/envelope/envelope_contract.dart';
import '../../../../core/crypto/envelope/envelope_suite.dart';
import '../../../../core/crypto/kem/xwing.dart';
import '../../../../core/crypto/signature/signature_suite.dart';
import '../../../../core/crypto/key_wrapper/key_wrapper.dart'
    show publicKeyFromSeedBytes;
import '../../../../core/crypto/recipient_key_wrapper.dart';
import '../models/agent_discovery_provisioning.dart';
import '../models/vault_rotation_models.dart';
import 'vault_protocol/vault_protocol_aad.dart';
import 'vault_protocol/vault_protocol_bytes.dart';
import 'vault_protocol/vault_protocol_envelope_service.dart';
import 'vault_protocol/vault_protocol_fingerprint.dart';
import 'vault_protocol/vault_protocol_kdf.dart';
import 'vault_protocol/vault_protocol_signature_service.dart';
import 'vault_protocol/vault_signing_key.dart';

final class VaultRotationKeys {
  VaultRotationKeys({
    required this.vaultKey,
    required this.vdk,
    required this.agentMessagePrivateKey,
    required this.manifestSigningPrivateKey,
  });

  final core.SecretKeyHandle vaultKey;
  final core.SecretKeyHandle vdk;
  final Uint8List agentMessagePrivateKey;

  /// A fresh hybrid Vault signing key: ML-DSA-65 seed || Ed25519 seed.
  final Uint8List manifestSigningPrivateKey;

  /// Disposes every key except the handles in [adopted], whose ownership
  /// moved to the caller.
  void dispose({Iterable<core.SecretKeyHandle?> adopted = const []}) {
    for (final key in [vaultKey, vdk]) {
      if (!adopted.any((value) => identical(value, key))) key.dispose();
    }
    for (final key in [agentMessagePrivateKey, manifestSigningPrivateKey]) {
      key.fillRange(0, key.length, 0);
    }
  }
}

EnvelopeId? _optionalEnvelopeId(Object? value) =>
    value == null ? null : EnvelopeId.parse(value as String);

/// All cryptographic transformations used by the staged rotation engine.
class VaultRotationCryptoService {
  VaultRotationCryptoService({
    VaultProtocolEnvelopeService? envelopes,
    CryptoSuiteRegistry? cryptoSuites,
  }) : _envelopes = envelopes ?? VaultProtocolEnvelopeService(),
       _cryptoSuites =
           cryptoSuites ??
           CryptoSuiteRegistry(suites: [XChaChaVaultEnvelopeSuite()]);

  Future<SignatureSuiteService> signatureSuites() async =>
      SignatureSuiteService();

  /// Opens the Vault's current signing key from an authenticated
  /// `GET /api/vaults/{id}` response. The suite and public key come from the
  /// Vault's `vaultManifestSigningPublicKey` publication of the current
  /// keyVersion; the opened key must derive exactly that public key.
  Future<VaultSigner> openVaultSigner({
    required Map<String, dynamic> vault,
    required core.SecretKeyHandle vaultKey,
  }) async {
    final epoch = vault['currentKeyEpoch'];
    final keyVersion = epoch is Map ? epoch['manifestSigningKeyVersion'] : null;
    if (keyVersion is! int) {
      throw const FormatException('Malformed Vault signing key context');
    }
    final suites = await signatureSuites();
    final publication = vaultSigningPublication(
      vault['vaultManifestSigningPublicKey'],
      suites,
    );
    if (publication.keyVersion != keyVersion) {
      throw const ClientSigningKeyException(
        ClientSigningKeyErrorCode.signerMismatch,
      );
    }
    final envelope = canonicalPrivateKeyEnvelope(
      vault,
      EnvelopePurpose.manifestPrivateByVk,
    );
    final plaintext = await openCanonicalManifestSigningPrivateKey(
      envelope,
      vaultKey,
      expectedKeyVersion: keyVersion,
    );
    try {
      return VaultSigner.open(
        suites: suites,
        publication: publication,
        plaintext: plaintext,
      );
    } finally {
      plaintext.fillRange(0, plaintext.length, 0);
    }
  }

  /// The single canonical private-key envelope of [purpose] in an
  /// authenticated Vault response, scoped to that Vault.
  static Map<String, dynamic> canonicalPrivateKeyEnvelope(
    Map<String, dynamic> vault,
    EnvelopePurpose purpose,
  ) {
    final envelopes = vault['vaultPrivateKeys'];
    if (envelopes is! List) {
      throw const FormatException('Malformed Vault private-key directory');
    }
    final matches = envelopes
        .whereType<Map>()
        .map(Map<String, dynamic>.from)
        .where((envelope) {
          final descriptor = envelope['descriptor'];
          return descriptor is Map &&
              EnvelopePurpose.parseWire(descriptor['purpose']) == purpose;
        })
        .toList(growable: false);
    if (matches.length != 1) {
      throw const FormatException('Vault private key is unavailable');
    }
    final scope = (matches.single['descriptor'] as Map)['scope'];
    if (scope is! Map ||
        scope['organizationId'] != vault['organizationId'] ||
        scope['vaultId'] != vault['id']) {
      throw const FormatException('Vault private key scope mismatch');
    }
    return matches.single;
  }

  /// Opens a rotation's hybrid target signing key: a generation this device
  /// generated or prepared earlier under the target Vault key.
  Future<VaultSigner> openRotationTargetSigner(
    Uint8List privateKey, {
    required int keyVersion,
  }) async {
    final suites = await signatureSuites();
    final Uint8List publicKey;
    try {
      publicKey = suites.derivePublicKey(
        SignatureSuiteIds.ed25519MlDsa65,
        privateKey,
      );
    } on SignatureSuiteException {
      throw const ClientSigningKeyException(
        ClientSigningKeyErrorCode.signerMismatch,
      );
    }
    return VaultSigner.open(
      suites: suites,
      publication: SigningKeyPublication(
        signatureSuiteId: SignatureSuiteIds.ed25519MlDsa65,
        keyKind: SigningKeyKinds.vaultSigning,
        keyVersion: keyVersion,
        publicKey: VaultProtocolBytes.base64UrlEncode(publicKey),
      ),
      plaintext: privateKey,
    );
  }

  Future<Map<String, Map<String, Object>>> createPublicTrustAnchors({
    required Uint8List agentMessagePrivateKey,
    required VaultSigner manifestSigner,
    required int agentMessageKeyVersion,
  }) async {
    if (agentMessageKeyVersion <= 0) {
      throw const FormatException('Invalid Vault public-key version');
    }
    Uint8List? messagePublic;
    try {
      messagePublic = agentMessagePublicKey(agentMessagePrivateKey);
      return {
        'agentMessage': {
          'protocolVersion': 2,
          'schemeId': WrapperSuite.active.wireValue,
          'keyKind': 1,
          'keyVersion': agentMessageKeyVersion,
          'encodedPublicKey': VaultProtocolBytes.base64UrlEncode(messagePublic),
          'fingerprint': VaultProtocolBytes.base64UrlEncode(
            recipientFingerprint(
              WrapperSuite.active,
              RecipientKeyKind.vaultAgentMessage.id,
              messagePublic,
            ),
          ),
        },
        'manifestSigning': manifestSigner.publicKeyContract(),
      };
    } finally {
      messagePublic?.fillRange(0, messagePublic.length, 0);
    }
  }

  /// Public half of a Vault Agent message key (an X-Wing seed).
  static Uint8List agentMessagePublicKey(Uint8List privateKey) {
    if (privateKey.length != 32) {
      throw const FormatException('Vault Agent message key length');
    }
    return const XWing().publicKeyFromSeed(privateKey);
  }

  final VaultProtocolEnvelopeService _envelopes;
  final CryptoSuiteRegistry _cryptoSuites;

  /// Selects one canonical Vault private-key envelope by authenticated
  /// descriptor fields. The current API does not expose legacy flattened
  /// `privateKeyKind` / `privateKeyVersion` properties.
  static Map<String, dynamic> requirePrivateKeyEnvelope({
    required Object? envelopes,
    required String purpose,
    required int keyVersion,
  }) {
    if (envelopes is! List || keyVersion <= 0) {
      throw const FormatException('Malformed Vault private-key directory');
    }
    final matches = envelopes
        .whereType<Map>()
        .map(Map<String, dynamic>.from)
        .where((item) {
          final descriptor = item['descriptor'];
          if (descriptor is! Map) return false;
          return descriptor['purpose'] == purpose &&
              descriptor['keyVersion'] == keyVersion;
        })
        .toList(growable: false);
    if (matches.length != 1) {
      throw const FormatException('Vault private key is unavailable');
    }
    return matches.single;
  }

  /// A rotated Vault Agent message key is always created on the active
  /// suite; its private key is the 32-byte X-Wing seed.
  Future<VaultRotationKeys> generateKeys() async {
    return VaultRotationKeys(
      vaultKey: core.SecretKeyHandle.generate(kindName: 'vault-key'),
      vdk: core.SecretKeyHandle.generate(kindName: 'vault-discovery-key'),
      agentMessagePrivateKey: const XWing().generateSeed(),
      manifestSigningPrivateKey: SignatureSuiteService()
          .generateKeyPair(SignatureSuiteIds.ed25519MlDsa65)
          .privateKey,
    );
  }

  Future<Map<String, Object?>> sealAgentVaultKey({
    required RotationFullGrantRecipient recipient,
    required String organizationId,
    required String vaultId,
    required int vaultKeyVersion,
    required core.SecretKeyHandle vaultKey,
    required VaultSigner signer,
  }) async {
    if (!recipient.keySuite.canSeal) throw const KeyMigrationPendingException();
    final publicKey = VaultProtocolBytes.base64UrlDecode(
      recipient.publicKey,
      maximumBytes: recipient.keySuite.publicKeyBytes,
    );
    _requireDirectoryFingerprint(
      recipient.keySuite,
      RecipientKeyKind.agentEncryption,
      publicKey,
      recipient.recipientKeyFingerprint,
    );
    try {
      return await buildAgentWrappedVaultKeyContract(
        vaultKey: vaultKey,
        organizationId: organizationId,
        vaultId: vaultId,
        grantId: recipient.grantId,
        agentId: recipient.agentId,
        agentAccessEpoch: recipient.agentAccessEpoch,
        vaultKeyVersion: vaultKeyVersion,
        agentPublicKey: publicKey,
        agentKeySuite: recipient.keySuite,
        recipientKeyVersion: recipient.recipientKeyVersion,
        vaultSigningKeyVersion: signer.keyVersion,
        vaultSigningKeyFingerprint: signer.fingerprint,
        signatureSuiteId: signer.producerSignatureSuiteId,
        signProducer: (unsigned) => signer.signProducer(
          VaultSignatureContexts.agentWrappedVaultKey,
          unsigned,
        ),
      );
    } finally {
      publicKey.fillRange(0, publicKey.length, 0);
    }
  }

  /// The caller owns the returned Vault key handle.
  Future<core.SecretKeyHandle> openMemberVaultKey(
    Map<String, dynamic> envelope,
    core.SecretKeyHandle memberPrivateKey, {
    String? expectedOrganizationId,
    String? expectedVaultId,
    int? expectedVaultKeyVersion,
    int? expectedMemberKeyGeneration,
  }) async {
    if (memberPrivateKey.isDisposed || envelope['wrappedVaultKey'] is! Map) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }
    final wrapped = Map<String, dynamic>.from(
      envelope['wrappedVaultKey'] as Map,
    );
    if (wrapped['descriptor'] is! Map) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }
    final descriptor = Map<String, dynamic>.from(wrapped['descriptor'] as Map);
    final purpose = WrapperPurpose.parseWire(descriptor['purpose']);
    final scopeJson = descriptor['scope'];
    if (purpose != WrapperPurpose.memberVaultKey ||
        scopeJson is! Map ||
        descriptor['wrapperSuiteId'] != WrapperSuite.memberKeySuite.wireValue) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }
    final scope = Map<String, dynamic>.from(scopeJson);
    final protocolVersion = descriptor['protocolVersion'];
    final organizationId = scope['organizationId'];
    final vaultId = scope['vaultId'];
    final memberId = scope['memberId'];
    final resourceRevision = descriptor['resourceRevision'];
    final wrappedKeyVersion = descriptor['wrappedKeyVersion'];
    final memberKeyGeneration = descriptor['memberKeyGeneration'];
    final recipientKeyKind = descriptor['recipientKeyKind'];
    final recipientKeyVersion = descriptor['recipientKeyVersion'];
    final recipientFingerprint = descriptor['recipientFingerprint'];
    final encodedSealedKeyPackage = wrapped['encodedSealedKeyPackage'];
    if (protocolVersion is! int ||
        organizationId is! String ||
        vaultId is! String ||
        memberId is! String ||
        resourceRevision is! String ||
        wrappedKeyVersion is! int ||
        memberKeyGeneration is! int ||
        recipientKeyVersion is! int ||
        recipientFingerprint is! String ||
        encodedSealedKeyPackage is! String) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }
    if ((expectedOrganizationId != null &&
            organizationId != expectedOrganizationId) ||
        (expectedVaultId != null && vaultId != expectedVaultId) ||
        (expectedVaultKeyVersion != null &&
            wrappedKeyVersion != expectedVaultKeyVersion) ||
        (expectedMemberKeyGeneration != null &&
            memberKeyGeneration != expectedMemberKeyGeneration)) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }

    final parsedRecipientKeyKind = VaultPublicKeyKind.parseWire(
      recipientKeyKind,
    );
    if (parsedRecipientKeyKind != VaultPublicKeyKind.memberEncryption) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }
    final fingerprint = VaultProtocolBytes.base64UrlDecode(
      recipientFingerprint,
      maximumBytes: 32,
    );
    final sealedPackage = VaultProtocolBytes.base64UrlDecode(
      encodedSealedKeyPackage,
      maximumBytes: 4096,
    );
    try {
      final context = WrapperContext(
        protocolVersion: protocolVersion,
        suiteId: WrapperSuite.memberKeySuite,
        purpose: purpose,
        scope: EnvelopeScope(
          organizationId: EnvelopeId.parse(organizationId),
          vaultId: EnvelopeId.parse(vaultId),
          memberId: EnvelopeId.parse(memberId),
        ),
        resourceRevision: int.parse(resourceRevision),
        wrappedKeyVersion: wrappedKeyVersion,
        memberKeyGeneration: memberKeyGeneration,
        recipientKeyKind: parsedRecipientKeyKind.id,
        recipientKeyVersion: recipientKeyVersion,
        recipientFingerprint: fingerprint,
      );
      return await RecipientKeyWrapper().open(
        wrapped: sealedPackage,
        context: context,
        recipientSecretKey: memberPrivateKey,
        kind: 'vault-key',
      );
    } finally {
      fingerprint.fillRange(0, fingerprint.length, 0);
      sealedPackage.fillRange(0, sealedPackage.length, 0);
    }
  }

  /// The caller owns the returned VDK handle.
  Future<core.SecretKeyHandle> openDiscoveryKey(
    Map<String, dynamic> envelope,
    core.SecretKeyHandle vaultKey,
  ) => _envelopes.decryptKey(
    profile: VaultAadProfile.vaultDiscoveryKey,
    envelope: envelope,
    key: vaultKey,
    expected: _selfExpectations(envelope),
    kind: 'vault-discovery-key',
  );

  /// Opens a rotation private-key projection: the 32-byte Agent message key
  /// seed or the Vault signing key (32-byte Ed25519 seed or 64-byte hybrid).
  Future<Uint8List> openPrivateKey(
    Map<String, dynamic> envelope,
    core.SecretKeyHandle vaultKey,
  ) => _openAead(
    VaultAadProfile.vaultPrivateKey,
    envelope,
    vaultKey,
    allowedLengths: envelope['privateKeyKind'] == 2 ? const {32, 64} : null,
  );

  /// Opens the current descriptor-based Agent-message private-key envelope
  /// returned by `GET /api/vaults/{id}`. Rotation claim payloads still use the
  /// frozen binary-AAD projection handled by [openPrivateKey].
  Future<Uint8List> openCanonicalAgentMessagePrivateKey(
    Map<String, dynamic> envelope,
    core.SecretKeyHandle vaultKey, {
    required int expectedKeyVersion,
  }) => _openCanonicalVaultPrivateKey(
    envelope,
    vaultKey,
    expectedKeyVersion: expectedKeyVersion,
    expectedPurpose: EnvelopePurpose.agentMessagePrivateByVk,
    label: 'Agent message private key',
  );

  Future<Uint8List> openCanonicalManifestSigningPrivateKey(
    Map<String, dynamic> envelope,
    core.SecretKeyHandle vaultKey, {
    required int expectedKeyVersion,
  }) => _openCanonicalVaultPrivateKey(
    envelope,
    vaultKey,
    expectedKeyVersion: expectedKeyVersion,
    expectedPurpose: EnvelopePurpose.manifestPrivateByVk,
    label: 'Vault manifest signing key',
    // Ed25519: a 32-byte seed or the legacy seed || public key. Hybrid: the
    // 64-byte suite private key. VaultSigner interprets it by the publication.
    allowedLengths: const {32, 64},
  );

  Future<Uint8List> _openCanonicalVaultPrivateKey(
    Map<String, dynamic> envelope,
    core.SecretKeyHandle vaultKey, {
    required int expectedKeyVersion,
    required EnvelopePurpose expectedPurpose,
    required String label,
    Set<int> allowedLengths = const {32},
  }) async {
    final descriptorJson = envelope['descriptor'];
    final encodedPayload = envelope['encodedSuitePayload'];
    if (descriptorJson is! Map || encodedPayload is! String) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }
    final descriptor = Map<String, dynamic>.from(descriptorJson);
    final scopeJson = descriptor['scope'];
    final bindingJson = descriptor['binding'];
    if (scopeJson is! Map || bindingJson is! Map) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }
    final purpose = EnvelopePurpose.parseWire(descriptor['purpose']);
    final keyVersion = descriptor['keyVersion'];
    final memberKeyGeneration = descriptor['memberKeyGeneration'];
    final resourceRevision = descriptor['resourceRevision'];
    final cryptoSuiteId = descriptor['cryptoSuiteId'];
    final wrappingVaultKeyVersion = bindingJson['wrappingVaultKeyVersion'];
    if (purpose != expectedPurpose ||
        keyVersion is! int ||
        keyVersion != expectedKeyVersion ||
        memberKeyGeneration is! int ||
        resourceRevision is! String ||
        cryptoSuiteId is! String ||
        wrappingVaultKeyVersion is! int) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }
    final revisionBytes = VaultProtocolBytes.u64(resourceRevision);
    revisionBytes.fillRange(0, revisionBytes.length, 0);
    final scope = Map<String, dynamic>.from(scopeJson);
    final envelopeDescriptor = EnvelopeDescriptor(
      protocolVersion: descriptor['protocolVersion'] as int,
      cryptoSuiteId: CryptoSuiteId.palladinVaultXChaChaV1,
      purpose: purpose,
      scope: EnvelopeScope(
        organizationId: EnvelopeId.parse(scope['organizationId'] as String),
        vaultId: EnvelopeId.parse(scope['vaultId'] as String),
        entryId: _optionalEnvelopeId(scope['entryId']),
        grantOrRequestId: _optionalEnvelopeId(scope['grantOrRequestId']),
        agentId: _optionalEnvelopeId(scope['agentId']),
        memberId: _optionalEnvelopeId(scope['memberId']),
      ),
      resourceRevision: int.parse(resourceRevision),
      keyVersion: keyVersion,
      memberKeyGeneration: memberKeyGeneration,
      purposeData: WrappingPurposeData(
        wrappingVaultKeyVersion: wrappingVaultKeyVersion,
      ),
    );
    if (cryptoSuiteId != envelopeDescriptor.cryptoSuiteId.wireValue) {
      throw const EnvelopeException(EnvelopeErrorKind.unsupportedSuite);
    }
    final opened = await _cryptoSuites
        .resolveWire(cryptoSuiteId)
        .open(
          descriptor: envelopeDescriptor,
          rootKey: vaultKey,
          payload: EncodedSuitePayload.fromBase64Url(encodedPayload),
        );
    if (!allowedLengths.contains(opened.length)) {
      opened.fillRange(0, opened.length, 0);
      throw FormatException('$label has an invalid length');
    }
    return opened;
  }

  static VaultEnvelopeExpectations _selfExpectations(
    Map<String, dynamic> envelope,
  ) => VaultEnvelopeExpectations(
    aadContext: envelope,
    minimumMemberKeyGeneration:
        envelope['memberKeyGeneration'] as int? ??
        (envelope['header']! as Map)['memberKeyGeneration']! as int,
  );

  Future<Uint8List> _openAead(
    VaultAadProfile profile,
    Map<String, dynamic> envelope,
    core.SecretKeyHandle key, {
    Set<int>? allowedLengths,
  }) async {
    final opened = await _envelopes.decrypt(
      profile: profile,
      envelope: envelope,
      key: key,
      expected: _selfExpectations(envelope),
    );
    if (!(allowedLengths ?? const {32}).contains(opened.length)) {
      opened.fillRange(0, opened.length, 0);
      throw const FormatException('Vault key material has an invalid length');
    }
    return opened;
  }

  /// Seals the target VK to one member with the suite of that member's key
  /// directory entry; a member still on a read-only suite fails with
  /// [KeyMigrationPendingException].
  Future<Map<String, dynamic>> sealMemberVaultKey({
    required RotationMemberRecipient recipient,
    required String organizationId,
    required String vaultId,
    required int vkVersion,
    required int memberKeyGeneration,
    required core.SecretKeyHandle vaultKey,
  }) async {
    if (!recipient.keySuite.canSeal) throw const KeyMigrationPendingException();
    final publicKey = VaultProtocolBytes.base64UrlDecode(
      recipient.publicKey,
      maximumBytes: recipient.keySuite.publicKeyBytes,
    );
    try {
      final fingerprint = _requireDirectoryFingerprint(
        recipient.keySuite,
        RecipientKeyKind.memberEncryption,
        publicKey,
        recipient.recipientKeyFingerprint,
      );
      final context = WrapperContext(
        suiteId: recipient.keySuite,
        purpose: WrapperPurpose.memberVaultKey,
        scope: EnvelopeScope(
          organizationId: EnvelopeId.parse(organizationId),
          vaultId: EnvelopeId.parse(vaultId),
          memberId: EnvelopeId.parse(recipient.memberId),
        ),
        resourceRevision: vkVersion,
        wrappedKeyVersion: vkVersion,
        memberKeyGeneration: memberKeyGeneration,
        recipientKeyKind: RecipientKeyKind.memberEncryption.id,
        recipientKeyVersion: recipient.recipientKeyVersion,
        recipientFingerprint: fingerprint,
      );
      final sealed = await RecipientKeyWrapper().seal(
        key: vaultKey,
        context: context,
        recipient: RecipientPublicKey(
          suite: recipient.keySuite,
          keyKind: RecipientKeyKind.memberEncryption,
          keyVersion: recipient.recipientKeyVersion,
          publicKey: publicKey,
        ),
      );
      return {'wrappedVaultKey': context.wrappedKeyJson(sealed)};
    } finally {
      publicKey.fillRange(0, publicKey.length, 0);
    }
  }

  /// The directory fingerprint is checked against the suite-bound fingerprint
  /// of the directory's own public key before anything is sealed to it.
  Uint8List _requireDirectoryFingerprint(
    WrapperSuite suite,
    RecipientKeyKind kind,
    Uint8List publicKey,
    String directoryFingerprint,
  ) {
    final Uint8List fingerprint;
    try {
      fingerprint = recipientFingerprint(suite, kind.id, publicKey);
    } on KeyWrapperException {
      throw const FormatException('Recipient key does not match its suite');
    }
    if (VaultProtocolBytes.base64UrlEncode(fingerprint) !=
        directoryFingerprint) {
      throw const FormatException('Key directory fingerprint mismatch');
    }
    return fingerprint;
  }

  Future<Map<String, dynamic>> rewrapEntryKey(
    Map<String, dynamic> source,
    core.SecretKeyHandle currentVaultKey,
    core.SecretKeyHandle targetVaultKey,
    int generation,
    int vaultKeyVersion,
  ) async {
    final dek = await _envelopes.decrypt(
      profile: VaultAadProfile.entryKeyWrapper,
      envelope: source,
      key: currentVaultKey,
      expected: VaultEnvelopeExpectations(
        aadContext: source,
        minimumMemberKeyGeneration: source['memberKeyGeneration']! as int,
      ),
    );
    try {
      if (dek.length != 32) throw const FormatException('Invalid Entry DEK');
      final revision = _next(source['wrapperRevision']! as String);
      final context = <String, Object?>{
        'organizationId': source['organizationId'],
        'vaultId': source['vaultId'],
        'entryId': source['entryId'],
        'wrapperRevision': revision,
        'keyVersion': source['keyVersion'],
        'memberKeyGeneration': generation,
        'wrappingKeyVersion': vaultKeyVersion,
        'header': _header(
          2,
          8,
          revision,
          source['keyVersion']! as int,
          generation,
        ),
      };
      final encrypted = await _envelopes.encrypt(
        profile: VaultAadProfile.entryKeyWrapper,
        context: context,
        plaintext: dek,
        key: targetVaultKey,
      );
      return {
        ...context,
        'header': {...context['header']! as Map, 'nonce': encrypted['nonce']},
        'wrappedEntryDekByVk': encrypted['ciphertext'],
      };
    } finally {
      dek.fillRange(0, dek.length, 0);
    }
  }

  Future<Map<String, dynamic>> rotateProjection({
    required VaultAadProfile profile,
    required Map<String, dynamic> source,
    required core.SecretKeyHandle currentBaseKey,
    required core.SecretKeyHandle targetBaseKey,
    required int targetKeyVersion,
    required int targetGeneration,
  }) async {
    final isMetadata = profile == VaultAadProfile.memberVaultMetadata;
    final revisionField = isMetadata
        ? 'metadataRevision'
        : 'agentDiscoveryRevision';
    final purpose = isMetadata
        ? VaultKdfPurpose.memberVaultMetadata
        : VaultKdfPurpose.agentDiscovery;
    final resourceKind = isMetadata ? 1 : 2;
    final sourceHeader = Map<String, dynamic>.from(source['header']! as Map);
    final currentKey = deriveVaultProjectionKey(
      currentBaseKey,
      VaultKdfContext(
        purpose: purpose,
        resourceKind: resourceKind,
        organizationId: source['organizationId']! as String,
        vaultId: source['vaultId']! as String,
        entryId: source['entryId'] as String?,
        keyVersion: sourceHeader['keyVersion']! as int,
        memberKeyGeneration: sourceHeader['memberKeyGeneration']! as int,
      ),
    );
    Uint8List? plaintext;
    core.SecretKeyHandle? targetKey;
    try {
      plaintext = await _envelopes.decrypt(
        profile: profile,
        envelope: source,
        key: currentKey,
        expected: VaultEnvelopeExpectations(
          aadContext: source,
          minimumMemberKeyGeneration:
              sourceHeader['memberKeyGeneration']! as int,
        ),
      );
      targetKey = deriveVaultProjectionKey(
        targetBaseKey,
        VaultKdfContext(
          purpose: purpose,
          resourceKind: resourceKind,
          organizationId: source['organizationId']! as String,
          vaultId: source['vaultId']! as String,
          entryId: source['entryId'] as String?,
          keyVersion: targetKeyVersion,
          memberKeyGeneration: targetGeneration,
        ),
      );
      final revision = isMetadata
          ? _next(source[revisionField]! as String)
          : source[revisionField]! as String;
      final context = <String, Object?>{
        'organizationId': source['organizationId'],
        'vaultId': source['vaultId'],
        if (!isMetadata) 'entryId': source['entryId'],
        revisionField: revision,
        if (!isMetadata) 'vdkVersion': targetKeyVersion,
        'header': _header(
          resourceKind,
          isMetadata ? 1 : 4,
          revision,
          targetKeyVersion,
          targetGeneration,
        ),
      };
      final encrypted = await _envelopes.encrypt(
        profile: profile,
        context: context,
        plaintext: plaintext,
        key: targetKey,
      );
      return {
        ...context,
        'header': {...context['header']! as Map, 'nonce': encrypted['nonce']},
        'ciphertext': encrypted['ciphertext'],
      };
    } finally {
      currentKey.dispose();
      plaintext?.fillRange(0, plaintext.length, 0);
      targetKey?.dispose();
    }
  }

  Future<Map<String, dynamic>> encryptKeyMaterial({
    required Map<String, dynamic> source,
    required VaultAadProfile profile,
    Uint8List? plaintext,
    core.SecretKeyHandle? wrappedKey,
    required core.SecretKeyHandle targetVaultKey,
    required int targetVersion,
    required int targetGeneration,
    required int targetVaultKeyVersion,
  }) async {
    if (plaintext != null && wrappedKey != null) {
      throw ArgumentError('Pass either plaintext or wrappedKey');
    }
    final isDiscovery = profile == VaultAadProfile.vaultDiscoveryKey;
    final revisionField = isDiscovery
        ? 'discoveryKeyRevision'
        : 'privateKeyRevision';
    final revision = _next(source[revisionField]! as String);
    final context = <String, Object?>{
      'organizationId': source['organizationId'],
      'vaultId': source['vaultId'],
      if (!isDiscovery) 'privateKeyKind': source['privateKeyKind'],
      revisionField: revision,
      if (isDiscovery)
        'vdkVersion': targetVersion
      else
        'privateKeyVersion': targetVersion,
      'memberKeyGeneration': targetGeneration,
      'wrappingKeyVersion': targetVaultKeyVersion,
      'header': _header(
        1,
        isDiscovery ? 12 : 7,
        revision,
        targetVersion,
        targetGeneration,
      ),
    };
    final encrypted = switch ((wrappedKey, plaintext)) {
      (final wrapped?, _) => await _envelopes.encryptKey(
        profile: profile,
        context: context,
        wrapped: wrapped,
        key: targetVaultKey,
      ),
      (_, final bytes?) => await _envelopes.encrypt(
        profile: profile,
        context: context,
        plaintext: bytes,
        key: targetVaultKey,
      ),
      _ => throw ArgumentError('Key material is required'),
    };
    return {
      ...context,
      'header': {...context['header']! as Map, 'nonce': encrypted['nonce']},
      'ciphertext': encrypted['ciphertext'],
    };
  }

  /// Discovery material for one Agent after rotation; the new Vault Agent
  /// message key is always on the active suite.
  Future<Map<String, dynamic>> createAgentMaterial({
    required RotationAgentRecipient agent,
    required String organizationId,
    required String vaultId,
    required VaultKeyEpochModel epoch,
    required core.SecretKeyHandle vdk,
    required Uint8List messagePrivateKey,
    required VaultSigner signer,
    DateTime? now,
  }) {
    if (signer.keyVersion != epoch.manifestSigningKeyVersion) {
      throw const ClientSigningKeyException(
        ClientSigningKeyErrorCode.signerMismatch,
      );
    }
    return _sealAgentDiscoveryMaterial(
      agent: agent,
      organizationId: organizationId,
      vaultId: vaultId,
      vdkVersion: epoch.vdkVersion,
      agentMessageKeyVersion: epoch.agentMessageKeyVersion,
      vdk: vdk,
      agentMessageKeySuite: WrapperSuite.active,
      agentMessagePrivateKey: messagePrivateKey,
      signer: signer,
      now: now,
    );
  }

  /// Agent Discovery material for `PUT /api/vaults/{id}/discovery/agents/{agentId}`.
  /// [agentMessageKeySuite] is the Vault's authenticated
  /// `vaultAgentMessageKeySuiteId`. An Agent or Vault message key still on a
  /// read-only suite fails with [KeyMigrationPendingException].
  Future<Map<String, Object?>> createAgentDiscoveryMaterial({
    required AgentDiscoveryProvisioning agent,
    required String organizationId,
    required String vaultId,
    required int vdkVersion,
    required int agentMessageKeyVersion,
    required core.SecretKeyHandle vdk,
    required WrapperSuite agentMessageKeySuite,
    required Uint8List agentMessagePrivateKey,
    required VaultSigner signer,
    DateTime? now,
  }) => _sealAgentDiscoveryMaterial(
    agent: _recipient(agent),
    organizationId: organizationId,
    vaultId: vaultId,
    vdkVersion: vdkVersion,
    agentMessageKeyVersion: agentMessageKeyVersion,
    vdk: vdk,
    agentMessageKeySuite: agentMessageKeySuite,
    agentMessagePrivateKey: agentMessagePrivateKey,
    signer: signer,
    now: now,
  );

  static RotationAgentRecipient _recipient(AgentDiscoveryProvisioning agent) =>
      RotationAgentRecipient(
        agentId: agent.agentId,
        publicKey: agent.publicKey,
        keySuite:
            WrapperSuite.tryParse(agent.keySuiteId) ??
            (throw const FormatException('Unknown recipient key suite')),
        ed25519PublicKey: agent.ed25519PublicKey,
        agentSigningKey: agent.agentSigningKey,
        recipientKeyVersion: agent.recipientKeyVersion,
        manifestRevision: agent.manifestRevision,
      );

  Future<Map<String, Object?>> _sealAgentDiscoveryMaterial({
    required RotationAgentRecipient agent,
    required String organizationId,
    required String vaultId,
    required int vdkVersion,
    required int agentMessageKeyVersion,
    required core.SecretKeyHandle vdk,
    required WrapperSuite agentMessageKeySuite,
    required Uint8List agentMessagePrivateKey,
    required VaultSigner signer,
    DateTime? now,
  }) async {
    if (!agent.keySuite.canSeal || !agentMessageKeySuite.canSeal) {
      throw const KeyMigrationPendingException();
    }
    final agentPublicKey = _decodeAgentKey(
      agent.publicKey,
      agent.keySuite.publicKeyBytes,
    );
    try {
      final context = _agentVdkContext(
        agent: agent,
        agentPublicKey: agentPublicKey,
        organizationId: organizationId,
        vaultId: vaultId,
        vdkVersion: vdkVersion,
      );
      final wrapped = await RecipientKeyWrapper().seal(
        key: vdk,
        context: context,
        recipient: RecipientPublicKey(
          suite: agent.keySuite,
          keyKind: RecipientKeyKind.agentEncryption,
          keyVersion: agent.recipientKeyVersion,
          publicKey: agentPublicKey,
        ),
      );
      return await buildAgentDiscoveryMaterial(
        agent: agent,
        organizationId: organizationId,
        vaultId: vaultId,
        vdkVersion: vdkVersion,
        agentMessageKeyVersion: agentMessageKeyVersion,
        wrappedVdk: wrapped,
        agentMessageKeySuite: agentMessageKeySuite,
        agentMessagePrivateKey: agentMessagePrivateKey,
        signer: signer,
        now: now,
      );
    } finally {
      agentPublicKey.fillRange(0, agentPublicKey.length, 0);
    }
  }

  /// Re-signs an Agent's current Discovery material with a new Vault signing
  /// key (migration D1) without re-sealing the VDK: the stored wrapped VDK is
  /// reused byte-identically. Before [next] signs anything, the stored
  /// manifest must verify with the [current] key and name exactly the stored
  /// envelope (locally recomputed digest), and the wrapper descriptor must
  /// bind this Vault, Agent, VDK version and the Agent's current recipient
  /// key, so a substituted wrapped VDK is never endorsed.
  Future<Map<String, Object?>> resignAgentDiscoveryMaterial({
    required AgentDiscoveryProvisioning agent,
    required Map<String, dynamic> envelope,
    required Map<String, dynamic> manifest,
    required String organizationId,
    required String vaultId,
    required int vdkVersion,
    required int agentMessageKeyVersion,
    required WrapperSuite agentMessageKeySuite,
    required Uint8List agentMessagePrivateKey,
    required VaultSigner current,
    required VaultSigner next,
    DateTime? now,
  }) async {
    final recipient = _recipient(agent);
    final wrapped = envelope['wrappedVdk'];
    final encodedPackage = wrapped is Map
        ? wrapped['encodedSealedKeyPackage']
        : null;
    if (envelope['protocolVersion'] != 2 ||
        envelope['organizationId'] != organizationId ||
        envelope['vaultId'] != vaultId ||
        envelope['agentId'] != agent.agentId ||
        envelope['vdkVersion'] != vdkVersion ||
        envelope['manifestRevision'] != agent.manifestRevision ||
        encodedPackage is! String) {
      throw const FormatException('Stored Discovery envelope binding mismatch');
    }
    final package = VaultProtocolBytes.base64UrlDecode(
      encodedPackage,
      maximumBytes: recipient.keySuite.packageBytes,
    );
    final agentPublicKey = _decodeAgentKey(
      recipient.publicKey,
      recipient.keySuite.publicKeyBytes,
    );
    try {
      final expected = _agentVdkContext(
        agent: recipient,
        agentPublicKey: agentPublicKey,
        organizationId: organizationId,
        vaultId: vaultId,
        vdkVersion: vdkVersion,
      ).wrappedKeyJson(package);
      if (canonicalizeVaultJson(_withoutNulls(wrapped as Map)) !=
          canonicalizeVaultJson(expected)) {
        throw const FormatException('Stored wrapped VDK binding mismatch');
      }
      _verifyStoredManifest(
        manifest: Map<String, Object?>.from(_withoutNulls(manifest)),
        envelope: envelope,
        organizationId: organizationId,
        vaultId: vaultId,
        agentId: agent.agentId,
        vdkVersion: vdkVersion,
        digest: _wrappedVdkDigest(package),
        current: current,
        suites: await signatureSuites(),
      );
      final material = await buildAgentDiscoveryMaterial(
        agent: recipient,
        organizationId: organizationId,
        vaultId: vaultId,
        vdkVersion: vdkVersion,
        agentMessageKeyVersion: agentMessageKeyVersion,
        wrappedVdk: package,
        agentMessageKeySuite: agentMessageKeySuite,
        agentMessagePrivateKey: agentMessagePrivateKey,
        signer: next,
        now: now,
      );
      final rebuilt = material['envelope']! as Map<String, Object?>;
      return {
        ...material,
        // The stored wrapped VDK, not a re-encoding of it.
        'envelope': {...rebuilt, 'wrappedVdk': wrapped},
      };
    } finally {
      agentPublicKey.fillRange(0, agentPublicKey.length, 0);
      package.fillRange(0, package.length, 0);
    }
  }

  static void _verifyStoredManifest({
    required Map<String, Object?> manifest,
    required Map<String, dynamic> envelope,
    required String organizationId,
    required String vaultId,
    required String agentId,
    required int vdkVersion,
    required Uint8List digest,
    required VaultSigner current,
    required SignatureSuiteService suites,
  }) {
    final signature = manifest['signature'];
    if (manifest['signatureSuiteId'] != current.signatureSuiteId) {
      throw const ClientSigningKeyException(
        ClientSigningKeyErrorCode.suiteMismatch,
      );
    }
    if (manifest['manifestSigningKeyVersion'] != current.keyVersion ||
        manifest['vaultSigningPublicKey'] != current.publication.publicKey ||
        manifest['vaultSigningKeyFingerprint'] != current.fingerprint) {
      throw const ClientSigningKeyException(
        ClientSigningKeyErrorCode.signerMismatch,
      );
    }
    if (signature is! String ||
        signature != envelope['manifestSignature'] ||
        manifest['organizationId'] != organizationId ||
        manifest['vaultId'] != vaultId ||
        manifest['agentId'] != agentId ||
        manifest['vdkVersion'] != vdkVersion ||
        manifest['manifestRevision'] != envelope['manifestRevision'] ||
        manifest['agentWrappedVdkDigest'] !=
            VaultProtocolBytes.base64UrlEncode(digest)) {
      throw const ClientSigningKeyException(
        ClientSigningKeyErrorCode.malformedObject,
      );
    }
    final unsigned = Map<String, Object?>.of(manifest)..remove('signature');
    final transcript = vaultSignatureInput(
      VaultSignatureContexts.manifest,
      unsigned,
    );
    try {
      suites.verify(
        pinned: PinnedSigningKey(
          signatureSuiteId: current.signatureSuiteId,
          keyKind: SigningKeyKinds.vaultSigning,
          keyVersion: current.keyVersion,
          fingerprint: current.fingerprint,
        ),
        publication: current.publication,
        envelope: SignatureEnvelope(
          signatureSuiteId: current.signatureSuiteId,
          signature: signature,
        ),
        context: VaultSignatureContexts.manifest,
        message: transcript,
      );
    } on SignatureSuiteException {
      throw const ClientSigningKeyException(
        ClientSigningKeyErrorCode.verificationFailed,
      );
    } finally {
      transcript.fillRange(0, transcript.length, 0);
    }
  }

  static Uint8List _wrappedVdkDigest(Uint8List package) => Uint8List.fromList(
    sha256
        .convert(
          VaultProtocolBytes.concat([
            VaultProtocolBytes.utf8Encode('PLDNV2DG:AGENT-WRAPPED-VDK:'),
            VaultProtocolBytes.u16(2),
            package,
          ]),
        )
        .bytes,
  );

  /// key-wrapper/v1 and the manifest omit absent fields; transport
  /// deserialization may supply explicit nulls.
  static Map<String, Object?> _withoutNulls(Map<Object?, Object?> value) => {
    for (final entry in value.entries)
      if (entry.value != null)
        entry.key as String: entry.value is Map
            ? _withoutNulls(entry.value as Map)
            : entry.value,
  };

  /// Deterministic part of Discovery material for an already sealed VDK
  /// package; exposed so cross-client vectors can pin it.
  @visibleForTesting
  Future<Map<String, Object?>> buildAgentDiscoveryMaterial({
    required RotationAgentRecipient agent,
    required String organizationId,
    required String vaultId,
    required int vdkVersion,
    required int agentMessageKeyVersion,
    required Uint8List wrappedVdk,
    required WrapperSuite agentMessageKeySuite,
    required Uint8List agentMessagePrivateKey,
    required VaultSigner signer,
    DateTime? now,
  }) async {
    if (agentMessagePrivateKey.length != 32 ||
        wrappedVdk.length != agent.keySuite.packageBytes) {
      throw const FormatException('Invalid Discovery key material length');
    }
    Uint8List? agentPublicKey;
    Uint8List? messagePublic;
    // Every copy is allocated inside the try so a rejected input is wiped too.
    try {
      agentPublicKey = _decodeAgentKey(
        agent.publicKey,
        agent.keySuite.publicKeyBytes,
      );
      final agentKeyBinding = signer.isHybrid
          ? _hybridAgentKeyBinding(agent)
          : _frozenAgentKeyBinding(agent);
      messagePublic = publicKeyFromSeedBytes(
        agentMessagePrivateKey,
        suite: agentMessageKeySuite,
      );
      final context = _agentVdkContext(
        agent: agent,
        agentPublicKey: agentPublicKey,
        organizationId: organizationId,
        vaultId: vaultId,
        vdkVersion: vdkVersion,
      );
      final digest = _wrappedVdkDigest(wrappedVdk);
      final scope = {'organizationId': organizationId, 'vaultId': vaultId};
      final manifestRevision = _next(agent.manifestRevision ?? '0');
      final unsigned = <String, Object?>{
        'protocolVersion': 2,
        'cryptoSuiteId': CryptoSuiteId.palladinVaultXChaChaV1.wireValue,
        'wrapperSuiteId': agent.keySuite.wireValue,
        'signatureSuiteId': signer.signatureSuiteId,
        ...scope,
        'agentId': agent.agentId,
        'agentX25519Fingerprint': VaultProtocolBytes.base64UrlEncode(
          context.recipientFingerprint,
        ),
        ...agentKeyBinding,
        'vaultSigningPublicKey': signer.publication.publicKey,
        'vaultSigningKeyFingerprint': signer.fingerprint,
        'manifestSigningKeyVersion': signer.keyVersion,
        'vaultAgentMessagePublicKey': VaultProtocolBytes.base64UrlEncode(
          messagePublic,
        ),
        'vaultAgentMessageKeyFingerprint': VaultProtocolBytes.base64UrlEncode(
          recipientFingerprint(
            agentMessageKeySuite,
            RecipientKeyKind.vaultAgentMessage.id,
            messagePublic,
          ),
        ),
        // The pre-successor manifest schema has no message-key suite field.
        if (agentMessageKeySuite != WrapperSuite.x25519SealedBoxV1)
          'vaultAgentMessageKeySuiteId': agentMessageKeySuite.wireValue,
        'agentMessageKeyVersion': agentMessageKeyVersion,
        'vdkVersion': vdkVersion,
        'agentWrappedVdkDigest': VaultProtocolBytes.base64UrlEncode(digest),
        'manifestRevision': manifestRevision,
        'issuedAt': _canonicalInstant(now ?? DateTime.now().toUtc()),
        'minimumAgentRuntimeProtocol': 2,
      };
      final signature = signer.signManifest(unsigned);
      return {
        'agentId': agent.agentId,
        'envelope': {
          'protocolVersion': 2,
          ...scope,
          'agentId': agent.agentId,
          'vdkVersion': vdkVersion,
          'wrappedVdk': context.wrappedKeyJson(wrappedVdk),
          'manifestRevision': manifestRevision,
          'manifestSignature': signature,
        },
        'manifest': {...unsigned, 'signature': signature},
      };
    } finally {
      messagePublic?.fillRange(0, messagePublic.length, 0);
      agentPublicKey?.fillRange(0, agentPublicKey.length, 0);
    }
  }

  /// The frozen manifest names the Agent's Ed25519 signing key.
  static Map<String, Object?> _frozenAgentKeyBinding(
    RotationAgentRecipient agent,
  ) {
    final key = _decodeAgentKey(agent.ed25519PublicKey, 32);
    try {
      return {
        'agentEd25519Fingerprint': VaultProtocolBytes.base64UrlEncode(
          vaultPublicKeyFingerprint(VaultPublicKeyKind.agentSigning, key),
        ),
      };
    } finally {
      key.fillRange(0, key.length, 0);
    }
  }

  /// The hybrid manifest names the Agent's current signing key from the
  /// authenticated `agentSigningKey` publication of the provisioning list.
  static Map<String, Object?> _hybridAgentKeyBinding(
    RotationAgentRecipient agent,
  ) {
    final key = agent.agentSigningKey;
    if (key == null || key.keyKind != SigningKeyKinds.agentSigning) {
      throw const ClientSigningKeyException(
        ClientSigningKeyErrorCode.agentKeyMismatch,
      );
    }
    final Uint8List fingerprint;
    try {
      fingerprint = SignatureSuiteService().fingerprint(key);
    } on SignatureSuiteException {
      throw const ClientSigningKeyException(
        ClientSigningKeyErrorCode.agentKeyMismatch,
      );
    }
    return {
      'agentSigningKeySuiteId': key.signatureSuiteId,
      'agentSigningKeyVersion': key.keyVersion,
      'agentSigningKeyFingerprint': VaultProtocolBytes.base64UrlEncode(
        fingerprint,
      ),
    };
  }

  static WrapperContext _agentVdkContext({
    required RotationAgentRecipient agent,
    required Uint8List agentPublicKey,
    required String organizationId,
    required String vaultId,
    required int vdkVersion,
  }) {
    final Uint8List fingerprint;
    try {
      fingerprint = recipientFingerprint(
        agent.keySuite,
        RecipientKeyKind.agentEncryption.id,
        agentPublicKey,
      );
    } on KeyWrapperException {
      throw const FormatException('Agent key does not match its suite');
    }
    return WrapperContext(
      suiteId: agent.keySuite,
      purpose: WrapperPurpose.agentVdk,
      scope: EnvelopeScope(
        organizationId: EnvelopeId.parse(organizationId),
        vaultId: EnvelopeId.parse(vaultId),
        agentId: EnvelopeId.parse(agent.agentId),
      ),
      resourceRevision: vdkVersion,
      wrappedKeyVersion: vdkVersion,
      recipientKeyKind: RecipientKeyKind.agentEncryption.id,
      recipientKeyVersion: agent.recipientKeyVersion,
      recipientFingerprint: fingerprint,
    );
  }

  static Uint8List _decodeAgentKey(String encoded, int length) {
    final decoded = Uint8List.fromList(base64.decode(encoded));
    if (decoded.length != length) {
      decoded.fillRange(0, decoded.length, 0);
      throw const FormatException('Agent public key length is invalid');
    }
    return decoded;
  }

  Map<String, Object?> _header(
    int resourceKind,
    int projectionKind,
    String revision,
    int keyVersion,
    int generation,
  ) => {
    'protocolVersion': 2,
    'algorithmSuite': 1,
    'resourceKind': resourceKind,
    'projectionKind': projectionKind,
    'resourceRevision': revision,
    'keyVersion': keyVersion,
    'memberKeyGeneration': generation,
    'nonce': '',
  };

  String _next(String value) => (BigInt.parse(value) + BigInt.one).toString();

  String _canonicalInstant(DateTime value) {
    var result = value.toUtc().toIso8601String();
    result = result.replaceFirst(RegExp(r'0+Z$'), 'Z');
    return result.replaceFirst('.Z', 'Z');
  }
}
