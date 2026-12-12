import 'dart:convert';
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../core/crypto/envelope/envelope_contract.dart';
import '../../../../core/crypto/envelope/envelope_suite.dart';
import '../../../../core/crypto/key_wrapper/key_wrapper.dart';
import '../../../../core/crypto/recipient_key_wrapper.dart';
import '../../../../core/crypto/signature/signature_suite.dart';
import '../../../../core/crypto/vault_session_store.dart';
import '../../domain/entities/vault_entity.dart';
import '../../domain/entities/vault_plaintext.dart';
import '../models/vault_v2_contracts.dart';
import 'vault_protocol/vault_protocol_fingerprint.dart' as protocol;
import 'vault_protocol/vault_signing_key.dart';
import 'vault_plaintext_codec.dart';

/// Zero-knowledge crypto pipeline for Vault creation and opening.
class VaultCryptoService {
  const VaultCryptoService();

  /// Opens the caller-specific VK wrapper and authenticated Vault metadata.
  Future<OpenedVaultProjection> openVaultProjection({
    required Map<String, dynamic> json,
    required core.SecretKeyHandle memberPrivateKey,
    required int memberKeyVersion,
    required String organizationId,
    required String vaultId,
  }) async {
    final wrappedRoot = json['memberVaultKey'] as Map<String, dynamic>;
    final wrapped = wrappedRoot['wrappedVaultKey'] as Map<String, dynamic>;
    final wrapperJson = wrapped['descriptor'] as Map<String, dynamic>;
    final wrapperPurpose = WrapperPurpose.parseWire(wrapperJson['purpose']);
    if (wrapperPurpose != WrapperPurpose.memberVaultKey) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }
    final wrapperScope = wrapperJson['scope'] as Map<String, dynamic>;
    if (wrapperScope['organizationId'] != organizationId ||
        wrapperScope['vaultId'] != vaultId ||
        wrapperJson['recipientKeyVersion'] != memberKeyVersion) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }
    final scope = EnvelopeScope(
      organizationId: EnvelopeId.parse(organizationId),
      vaultId: EnvelopeId.parse(vaultId),
      memberId: EnvelopeId.parse(wrapperScope['memberId'] as String),
    );
    // The member key suite comes from the release registry for this
    // account's security version, never from the envelope.
    if (wrapperJson['wrapperSuiteId'] !=
        WrapperSuite.memberKeySuite.wireValue) {
      throw const EnvelopeException(EnvelopeErrorKind.authenticationFailed);
    }
    final wrapper = WrapperContext(
      protocolVersion: wrapperJson['protocolVersion'] as int,
      suiteId: WrapperSuite.memberKeySuite,
      purpose: wrapperPurpose,
      scope: scope,
      resourceRevision: int.parse(wrapperJson['resourceRevision'] as String),
      wrappedKeyVersion: wrapperJson['wrappedKeyVersion'] as int,
      memberKeyGeneration: wrapperJson['memberKeyGeneration'] as int,
      recipientKeyKind: protocol.VaultPublicKeyKind.parseWire(
        wrapperJson['recipientKeyKind'],
      ).id,
      recipientKeyVersion: memberKeyVersion,
      recipientFingerprint: _decode(
        wrapperJson['recipientFingerprint'] as String,
      ),
    );
    final vk = await RecipientKeyWrapper().open(
      wrapped: _decode(wrapped['encodedSealedKeyPackage'] as String),
      context: wrapper,
      recipientSecretKey: memberPrivateKey,
      kind: 'vault-key',
    );
    Uint8List? plaintext;
    core.SecretKeyHandle? discoveryKey;
    var handedOff = false;
    try {
      final metadataJson = json['memberVaultMetadata'] as Map<String, dynamic>;
      final descriptorJson = metadataJson['descriptor'] as Map<String, dynamic>;
      final metadataPurpose = EnvelopePurpose.parseWire(
        descriptorJson['purpose'],
      );
      // The revision is bound to the response's own `metadataRevision`
      // field, never only to the envelope it is validated against.
      if (metadataPurpose != EnvelopePurpose.memberVaultMetadata ||
          json['metadataRevision'] is! String ||
          descriptorJson['resourceRevision'] != json['metadataRevision']) {
        throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
      }
      final descriptorScope = descriptorJson['scope'] as Map<String, dynamic>;
      if (descriptorScope['organizationId'] != organizationId ||
          descriptorScope['vaultId'] != vaultId) {
        throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
      }
      final descriptor = EnvelopeDescriptor(
        protocolVersion: descriptorJson['protocolVersion'] as int,
        cryptoSuiteId: CryptoSuiteId.palladinVaultXChaChaV1,
        purpose: metadataPurpose,
        scope: EnvelopeScope(
          organizationId: scope.organizationId,
          vaultId: scope.vaultId,
        ),
        resourceRevision: int.parse(
          descriptorJson['resourceRevision'] as String,
        ),
        keyVersion: descriptorJson['keyVersion'] as int,
        memberKeyGeneration: descriptorJson['memberKeyGeneration'] as int,
      );
      plaintext = await CryptoSuiteRegistry()
          .resolveWire(descriptorJson['cryptoSuiteId'] as String)
          .open(
            descriptor: descriptor,
            rootKey: vk,
            payload: EncodedSuitePayload.fromBase64Url(
              metadataJson['encodedSuitePayload'] as String,
            ),
          );
      final decoded = VaultPlaintextCodec.parse(
        VaultPlaintextKind.memberVaultMetadata,
        plaintext,
      );
      final epochJson = json['currentKeyEpoch'] as Map<String, dynamic>;
      final discoveryJson = json['discoveryKey'];
      if (discoveryJson is Map<String, dynamic>) {
        discoveryKey = openVaultDiscoveryKey(
          envelope: discoveryJson,
          vaultKey: vk,
          organizationId: scope.organizationId.canonical,
          vaultId: scope.vaultId.canonical,
          vdkVersion: epochJson['vdkVersion'] as int,
        );
      }
      final opened = OpenedVaultProjection(
        organizationId: organizationId,
        vaultId: vaultId,
        vaultKey: vk,
        vaultDiscoveryKey: discoveryKey,
        metadata: MemberVaultMetadata.fromJson(decoded),
        epoch: VaultKeyEpochModel(
          vaultKeyVersion: epochJson['vaultKeyVersion'] as int,
          vdkVersion: epochJson['vdkVersion'] as int,
          agentMessageKeyVersion: epochJson['agentMessageKeyVersion'] as int,
          manifestSigningKeyVersion:
              epochJson['manifestSigningKeyVersion'] as int,
        ),
        memberKeyGeneration: json['memberKeyGeneration'] as int,
        wrapper: MemberVaultKeyWrapperMetadata(
          wrapperSuiteId: wrapperJson['wrapperSuiteId'] as String,
          wrappedKeyVersion: wrapperJson['wrappedKeyVersion'] as int,
          memberKeyGeneration: wrapperJson['memberKeyGeneration'] as int,
          recipientKeyVersion: memberKeyVersion,
          recipientFingerprint: wrapperJson['recipientFingerprint'] as String,
        ),
      );
      handedOff = true;
      return opened;
    } finally {
      plaintext?.fillRange(0, plaintext.length, 0);
      if (!handedOff) {
        discoveryKey?.dispose();
        vk.dispose();
      }
    }
  }

  /// Opens the Vault Discovery key under the borrowed Vault key into a handle
  /// the caller owns. Organization and Vault come from the caller's
  /// authenticated session and request; the VDK version from the Vault epoch.
  static core.SecretKeyHandle openVaultDiscoveryKey({
    required Map<String, dynamic> envelope,
    required core.SecretKeyHandle vaultKey,
    required String organizationId,
    required String vaultId,
    required int vdkVersion,
  }) {
    try {
      return core.openVaultDerivedKey(
        envelopeJson: coreEnvelopeJson(envelope),
        vaultKey: vaultKey,
        expectedJson: jsonEncode({
          'organizationId': organizationId,
          'vaultId': vaultId,
          'keyVersion': vdkVersion,
        }),
        kind: 'vault-discovery-key',
      );
    } on core.PalladinCryptoException {
      throw const EnvelopeException(EnvelopeErrorKind.authenticationFailed);
    }
  }

  /// Seals a Vault Discovery key, Agent Message private key or Vault signing
  /// key handle under the borrowed Vault key; the [purpose] must name the
  /// handle's kind.
  static Map<String, Object?> sealUnderVaultKey({
    required String organizationId,
    required String vaultId,
    required EnvelopePurpose purpose,
    required int resourceRevision,
    required int keyVersion,
    required int memberKeyGeneration,
    required int vaultKeyVersion,
    required core.SecretKeyHandle vaultKey,
    required core.SecretKeyHandle key,
  }) {
    final descriptor = EnvelopeDescriptor(
      purpose: purpose,
      scope: EnvelopeScope(
        organizationId: EnvelopeId.parse(organizationId),
        vaultId: EnvelopeId.parse(vaultId),
      ),
      resourceRevision: resourceRevision,
      keyVersion: keyVersion,
      memberKeyGeneration: memberKeyGeneration,
      purposeData: WrappingPurposeData(
        wrappingVaultKeyVersion: vaultKeyVersion,
      ),
    );
    try {
      return (jsonDecode(
                core.sealVaultDerivedKey(
                  vaultKey: vaultKey,
                  descriptorJson: jsonEncode(_descriptorJson(descriptor)),
                  key: key,
                ),
              )
              as Map)
          .cast<String, Object?>();
    } on core.PalladinCryptoException {
      throw const EnvelopeException(EnvelopeErrorKind.invalidPayload);
    }
  }

  /// Seals the next canonical MemberVaultMetadata revision using the exact
  /// protocol-v2 descriptor contract consumed by backend and web.
  Future<Map<String, dynamic>> sealMemberVaultMetadata({
    required Map<String, dynamic> currentEnvelope,
    required MemberVaultMetadata metadata,
    required core.SecretKeyHandle vaultKey,
    required String organizationId,
    required String vaultId,
    required int memberKeyGeneration,
  }) async {
    final currentJson = currentEnvelope['descriptor'];
    if (currentJson is! Map<String, dynamic>) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }
    final purpose = EnvelopePurpose.parseWire(currentJson['purpose']);
    final scopeJson = currentJson['scope'];
    if (purpose != EnvelopePurpose.memberVaultMetadata ||
        scopeJson is! Map<String, dynamic> ||
        scopeJson['organizationId'] != organizationId ||
        scopeJson['vaultId'] != vaultId ||
        currentJson['memberKeyGeneration'] != memberKeyGeneration) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }
    final currentRevision = int.tryParse(
      currentJson['resourceRevision'] as String? ?? '',
    );
    if (currentRevision == null || currentRevision < 0) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }
    final descriptor = EnvelopeDescriptor(
      protocolVersion: currentJson['protocolVersion'] as int,
      cryptoSuiteId: CryptoSuiteId.palladinVaultXChaChaV1,
      purpose: purpose,
      scope: EnvelopeScope(
        organizationId: EnvelopeId.parse(organizationId),
        vaultId: EnvelopeId.parse(vaultId),
      ),
      resourceRevision: currentRevision + 1,
      keyVersion: currentJson['keyVersion'] as int,
      memberKeyGeneration: memberKeyGeneration,
    );
    final plaintext = VaultPlaintextCodec.encode(
      VaultPlaintextKind.memberVaultMetadata,
      metadata.toJson(),
    );
    try {
      final suite = CryptoSuiteRegistry().resolveWire(
        currentJson['cryptoSuiteId'] as String,
      );
      final payload = await suite.seal(
        descriptor: descriptor,
        rootKey: vaultKey,
        plaintext: plaintext,
      );
      return {
        'descriptor': _descriptorJson(descriptor),
        'encodedSuitePayload': payload.toBase64Url(),
      };
    } finally {
      plaintext.fillRange(0, plaintext.length, 0);
    }
  }

  /// Seals [signer]'s private key into the Vault's `manifestPrivateByVk`
  /// envelope for its keyVersion, advancing the envelope revision by one.
  Future<Map<String, Object?>> sealManifestSigningPrivateKey({
    required String organizationId,
    required String vaultId,
    required core.SecretKeyHandle vaultKey,
    required int vaultKeyVersion,
    required int memberKeyGeneration,
    required int resourceRevision,
    required VaultSigner signer,
  }) async => sealUnderVaultKey(
    organizationId: organizationId,
    vaultId: vaultId,
    purpose: EnvelopePurpose.manifestPrivateByVk,
    resourceRevision: resourceRevision,
    keyVersion: signer.keyVersion,
    memberKeyGeneration: memberKeyGeneration,
    vaultKeyVersion: vaultKeyVersion,
    vaultKey: vaultKey,
    key: signer.privateKey,
  );

  /// Builds the complete challenge-bound protocol-v2 Vault transition. The
  /// Vault signing key is a fresh hybrid generation at keyVersion 1.
  Future<CreatedVaultBundle> createVaultBundle({
    required String organizationId,
    required String memberId,
    required int memberKeyVersion,
    required String vaultId,
    required core.SecretKeyHandle memberPrivateKey,
    required String name,
    String? description,
    String? icon,
    String? color,
    required GrantMode grantMode,
  }) async {
    final vk = core.SecretKeyHandle.generate(kindName: 'vault-key');
    final vdk = core.SecretKeyHandle.generate(kindName: 'vault-discovery-key');
    var handedOff = false;
    final messagePair = core.generateAgentMessageKeyPair(
      suiteId: WrapperSuite.active.wireValue,
    );
    final messagePublic = messagePair.publicKey;
    final messagePrivate = messagePair.takePrivateKey();
    final signer = VaultSigner.generate(
      suites: SignatureSuiteService(),
      keyVersion: 1,
    );
    Uint8List? metadataPlaintext;
    try {
      final memberPublic = memberPublicKeyFromPrivate(memberPrivateKey);
      final scope = EnvelopeScope(
        organizationId: EnvelopeId.parse(organizationId),
        vaultId: EnvelopeId.parse(vaultId),
        memberId: EnvelopeId.parse(memberId),
      );
      final vaultScope = EnvelopeScope(
        organizationId: scope.organizationId,
        vaultId: scope.vaultId,
      );
      final suite = XChaChaVaultEnvelopeSuite();
      final metadataDescriptor = EnvelopeDescriptor(
        purpose: EnvelopePurpose.memberVaultMetadata,
        scope: vaultScope,
        resourceRevision: 1,
        keyVersion: 1,
        memberKeyGeneration: 1,
      );
      final metadata = MemberVaultMetadata(
        name: name,
        description: description,
        icon: icon == null ? null : GlyphVaultIcon(icon),
        color: color?.toUpperCase(),
        grantMode: grantMode == GrantMode.full ? 'full' : 'granular',
      );
      metadataPlaintext = VaultPlaintextCodec.encode(
        VaultPlaintextKind.memberVaultMetadata,
        metadata.toJson(),
      );
      final metadataPayload = await suite.seal(
        descriptor: metadataDescriptor,
        rootKey: vk,
        plaintext: metadataPlaintext,
      );

      VaultOpaqueEnvelopeModel wrapByVk(
        EnvelopePurpose purpose,
        core.SecretKeyHandle key,
      ) {
        final envelope = sealUnderVaultKey(
          organizationId: organizationId,
          vaultId: vaultId,
          purpose: purpose,
          resourceRevision: 1,
          keyVersion: 1,
          memberKeyGeneration: 1,
          vaultKeyVersion: 1,
          vaultKey: vk,
          key: key,
        );
        return VaultOpaqueEnvelopeModel(
          descriptor: (envelope['descriptor']! as Map).cast<String, Object?>(),
          encodedSuitePayload: envelope['encodedSuitePayload']! as String,
        );
      }

      final wrapperContext = WrapperContext(
        suiteId: WrapperSuite.memberKeySuite,
        purpose: WrapperPurpose.memberVaultKey,
        scope: scope,
        resourceRevision: 1,
        wrappedKeyVersion: 1,
        memberKeyGeneration: 1,
        recipientKeyKind: 5,
        recipientKeyVersion: memberKeyVersion,
        recipientFingerprint: _memberFingerprint(memberPublic),
      );
      final sealedVk = await RecipientKeyWrapper().seal(
        key: vk,
        context: wrapperContext,
        recipient: RecipientPublicKey(
          suite: WrapperSuite.memberKeySuite,
          keyKind: RecipientKeyKind.memberEncryption,
          keyVersion: memberKeyVersion,
          publicKey: memberPublic,
        ),
      );
      final messageFingerprint = recipientFingerprint(
        WrapperSuite.active,
        RecipientKeyKind.vaultAgentMessage.id,
        messagePublic,
      );
      final request = CreateVaultV2Request(
        vaultId: vaultId,
        memberVaultMetadata: VaultOpaqueEnvelopeModel(
          descriptor: _descriptorJson(metadataDescriptor),
          encodedSuitePayload: metadataPayload.toBase64Url(),
        ),
        currentKeyEpoch: const VaultKeyEpochModel(
          vaultKeyVersion: 1,
          vdkVersion: 1,
          agentMessageKeyVersion: 1,
          manifestSigningKeyVersion: 1,
        ),
        creatorVaultKey: X25519WrappedKeyModel(
          descriptor: _wrapperJson(wrapperContext),
          encodedSealedKeyPackage: _b64(sealedVk),
        ),
        discoveryKey: wrapByVk(EnvelopePurpose.vaultDiscoveryKeyByVk, vdk),
        vaultPrivateKeys: [
          wrapByVk(EnvelopePurpose.agentMessagePrivateByVk, messagePrivate),
          wrapByVk(EnvelopePurpose.manifestPrivateByVk, signer.privateKey),
        ],
        vaultAgentMessagePublicKey: VaultPublicKeyContractModel(
          schemeId: WrapperSuite.active.wireValue,
          keyKind: VaultPublicKeyKind.agentMessage,
          keyVersion: 1,
          encodedPublicKey: _b64(messagePublic),
          fingerprint: _b64(messageFingerprint),
        ),
        vaultManifestSigningPublicKey: VaultPublicKeyContractModel(
          schemeId: signer.signatureSuiteId,
          keyKind: VaultPublicKeyKind.manifestSigning,
          keyVersion: signer.keyVersion,
          encodedPublicKey: signer.publication.publicKey,
          fingerprint: signer.fingerprint,
        ),
      );
      final bundle = CreatedVaultBundle(
        request: request,
        vaultKey: vk,
        vaultDiscoveryKey: vdk,
        metadata: metadata,
        memberFingerprint: _b64(_memberFingerprint(memberPublic)),
      );
      handedOff = true;
      return bundle;
    } finally {
      if (!handedOff) {
        vk.dispose();
        vdk.dispose();
      }
      messagePrivate.dispose();
      metadataPlaintext?.fillRange(0, metadataPlaintext.length, 0);
      signer.dispose();
    }
  }
}

/// Complete create transition plus the Vault key handles the caller owns.
final class CreatedVaultBundle {
  const CreatedVaultBundle({
    required this.request,
    required this.vaultKey,
    required this.vaultDiscoveryKey,
    required this.metadata,
    required this.memberFingerprint,
  });
  final CreateVaultV2Request request;
  final core.SecretKeyHandle vaultKey;
  final core.SecretKeyHandle vaultDiscoveryKey;
  final MemberVaultMetadata metadata;
  final String memberFingerprint;

  void dispose() {
    vaultKey.dispose();
    vaultDiscoveryKey.dispose();
  }
}

/// Decrypted metadata plus the Vault key handles the caller owns.
final class OpenedVaultProjection {
  const OpenedVaultProjection({
    required this.organizationId,
    required this.vaultId,
    required this.vaultKey,
    required this.vaultDiscoveryKey,
    required this.metadata,
    required this.epoch,
    required this.memberKeyGeneration,
    required this.wrapper,
  });
  final String organizationId;
  final String vaultId;
  final core.SecretKeyHandle vaultKey;
  final core.SecretKeyHandle? vaultDiscoveryKey;
  final MemberVaultMetadata metadata;
  final VaultKeyEpochModel epoch;
  final int memberKeyGeneration;
  final MemberVaultKeyWrapperMetadata wrapper;

  void dispose() {
    vaultKey.dispose();
    vaultDiscoveryKey?.dispose();
  }
}

Map<String, Object?> _scopeJson(EnvelopeScope scope) => {
  'organizationId': _idString(scope.organizationId),
  'vaultId': _idString(scope.vaultId),
  'entryId': scope.entryId == null ? null : _idString(scope.entryId!),
  'grantOrRequestId': scope.grantOrRequestId == null
      ? null
      : _idString(scope.grantOrRequestId!),
  'agentId': scope.agentId == null ? null : _idString(scope.agentId!),
  'memberId': scope.memberId == null ? null : _idString(scope.memberId!),
};

Map<String, Object?> _descriptorJson(EnvelopeDescriptor value) => {
  'protocolVersion': value.protocolVersion,
  'cryptoSuiteId': value.cryptoSuiteId.wireValue,
  'purpose': value.purpose.id,
  'scope': _scopeJson(value.scope),
  'resourceRevision': value.resourceRevision.toString(),
  'keyVersion': value.keyVersion,
  'memberKeyGeneration': value.memberKeyGeneration,
  'binding': switch (value.purposeData) {
    WrappingPurposeData(:final wrappingVaultKeyVersion) => {
      'wrappingVaultKeyVersion': wrappingVaultKeyVersion,
    },
    _ => <String, Object>{},
  },
};

X25519WrapperDescriptorModel _wrapperJson(WrapperContext value) =>
    X25519WrapperDescriptorModel(
      protocolVersion: value.protocolVersion,
      wrapperSuiteId: value.suiteId.wireValue,
      purpose: value.purpose.id,
      scope: _scopeJson(value.scope),
      resourceRevision: value.resourceRevision.toString(),
      wrappedKeyVersion: value.wrappedKeyVersion,
      memberKeyGeneration: value.memberKeyGeneration,
      recipientKeyKind: value.recipientKeyKind,
      recipientKeyVersion: value.recipientKeyVersion,
      recipientFingerprint: _b64(value.recipientFingerprint),
      parentDescriptorHash: value.parentDescriptorHash == null
          ? null
          : _b64(value.parentDescriptorHash!),
    );

Uint8List _memberFingerprint(List<int> publicKey) => recipientFingerprint(
  WrapperSuite.memberKeySuite,
  RecipientKeyKind.memberEncryption.id,
  publicKey,
);

String _b64(List<int> value) => base64UrlEncode(value).replaceAll('=', '');

Uint8List _decode(String value) =>
    Uint8List.fromList(base64Url.decode(base64Url.normalize(value)));

String _idString(EnvelopeId id) {
  final hex = id.bytes
      .map((value) => value.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
