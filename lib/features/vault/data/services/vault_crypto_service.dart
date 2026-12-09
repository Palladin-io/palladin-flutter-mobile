import 'dart:convert';
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../core/crypto/envelope/envelope_contract.dart';
import '../../../../core/crypto/envelope/envelope_suite.dart';
import '../../../../core/crypto/key_wrapper/key_wrapper.dart';
import '../../../../core/crypto/kem/xwing.dart';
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
  }) async {
    final wrappedRoot = json['memberVaultKey'] as Map<String, dynamic>;
    final wrapped = wrappedRoot['wrappedVaultKey'] as Map<String, dynamic>;
    final wrapperJson = wrapped['descriptor'] as Map<String, dynamic>;
    final wrapperPurpose = WrapperPurpose.parseWire(wrapperJson['purpose']);
    if (wrapperPurpose != WrapperPurpose.memberVaultKey) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }
    final wrapperScope = wrapperJson['scope'] as Map<String, dynamic>;
    final scope = EnvelopeScope(
      organizationId: EnvelopeId.parse(
        wrapperScope['organizationId'] as String,
      ),
      vaultId: EnvelopeId.parse(wrapperScope['vaultId'] as String),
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
      recipientKeyVersion: wrapperJson['recipientKeyVersion'] as int,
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
      if (metadataPurpose != EnvelopePurpose.memberVaultMetadata) {
        throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
      }
      final descriptorScope = descriptorJson['scope'] as Map<String, dynamic>;
      final descriptor = EnvelopeDescriptor(
        protocolVersion: descriptorJson['protocolVersion'] as int,
        cryptoSuiteId: CryptoSuiteId.palladinVaultXChaChaV1,
        purpose: metadataPurpose,
        scope: EnvelopeScope(
          organizationId: EnvelopeId.parse(
            descriptorScope['organizationId'] as String,
          ),
          vaultId: EnvelopeId.parse(descriptorScope['vaultId'] as String),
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
      final discoveryJson = json['discoveryKey'];
      if (discoveryJson is Map<String, dynamic>) {
        discoveryKey = await _openDiscoveryKey(discoveryJson, vk);
      }
      final opened = OpenedVaultProjection(
        organizationId: wrapperScope['organizationId'] as String,
        vaultId: wrapperScope['vaultId'] as String,
        vaultKey: vk,
        vaultDiscoveryKey: discoveryKey,
        metadata: MemberVaultMetadata.fromJson(decoded),
        epoch: VaultKeyEpochModel(
          vaultKeyVersion:
              (json['currentKeyEpoch']
                      as Map<String, dynamic>)['vaultKeyVersion']
                  as int,
          vdkVersion:
              (json['currentKeyEpoch'] as Map<String, dynamic>)['vdkVersion']
                  as int,
          agentMessageKeyVersion:
              (json['currentKeyEpoch']
                      as Map<String, dynamic>)['agentMessageKeyVersion']
                  as int,
          manifestSigningKeyVersion:
              (json['currentKeyEpoch']
                      as Map<String, dynamic>)['manifestSigningKeyVersion']
                  as int,
        ),
        memberKeyGeneration: json['memberKeyGeneration'] as int,
        wrapper: MemberVaultKeyWrapperMetadata(
          wrapperSuiteId: wrapperJson['wrapperSuiteId'] as String,
          wrappedKeyVersion: wrapperJson['wrappedKeyVersion'] as int,
          memberKeyGeneration: wrapperJson['memberKeyGeneration'] as int,
          recipientKeyVersion: wrapperJson['recipientKeyVersion'] as int,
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

  Future<core.SecretKeyHandle> _openDiscoveryKey(
    Map<String, dynamic> json,
    core.SecretKeyHandle vaultKey,
  ) async {
    return CryptoSuiteRegistry()
        .resolveWire(
          (json['descriptor'] as Map<String, dynamic>)['cryptoSuiteId']
              as String,
        )
        .openKey(
          descriptor: _vkWrappedDescriptor(
            json,
            EnvelopePurpose.vaultDiscoveryKeyByVk,
          ),
          rootKey: vaultKey,
          payload: EncodedSuitePayload.fromBase64Url(
            json['encodedSuitePayload'] as String,
          ),
          kind: 'vault-discovery-key',
        );
  }

  EnvelopeDescriptor _vkWrappedDescriptor(
    Map<String, dynamic> json,
    EnvelopePurpose expectedPurpose,
  ) {
    final descriptorJson = json['descriptor'] as Map<String, dynamic>;
    final purpose = EnvelopePurpose.parseWire(descriptorJson['purpose']);
    if (purpose != expectedPurpose) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }
    final scopeJson = descriptorJson['scope'] as Map<String, dynamic>;
    final binding = descriptorJson['binding'] as Map<String, dynamic>;
    return EnvelopeDescriptor(
      protocolVersion: descriptorJson['protocolVersion'] as int,
      cryptoSuiteId: CryptoSuiteId.palladinVaultXChaChaV1,
      purpose: purpose,
      scope: EnvelopeScope(
        organizationId: EnvelopeId.parse(scopeJson['organizationId'] as String),
        vaultId: EnvelopeId.parse(scopeJson['vaultId'] as String),
      ),
      resourceRevision: int.parse(descriptorJson['resourceRevision'] as String),
      keyVersion: descriptorJson['keyVersion'] as int,
      memberKeyGeneration: descriptorJson['memberKeyGeneration'] as int?,
      purposeData: WrappingPurposeData(
        wrappingVaultKeyVersion: binding['wrappingVaultKeyVersion'] as int,
      ),
    );
  }

  /// Seals a Vault private key (message key or manifest seed) under the VK
  /// as a descriptor-based `vaultPrivateKeys` envelope.
  Future<Map<String, Object>> sealVaultPrivateKey({
    required String organizationId,
    required String vaultId,
    required EnvelopePurpose purpose,
    required int resourceRevision,
    required int keyVersion,
    required int memberKeyGeneration,
    required int vaultKeyVersion,
    required Uint8List privateKey,
    required core.SecretKeyHandle vaultKey,
  }) async {
    if (purpose != EnvelopePurpose.agentMessagePrivateByVk &&
        purpose != EnvelopePurpose.manifestPrivateByVk) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }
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
    final payload = await XChaChaVaultEnvelopeSuite().seal(
      descriptor: descriptor,
      rootKey: vaultKey,
      plaintext: privateKey,
    );
    return VaultOpaqueEnvelopeModel(
      descriptor: _descriptorJson(descriptor),
      encodedSuitePayload: payload.toBase64Url(),
    ).toJson();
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
  }) async {
    final descriptor = EnvelopeDescriptor(
      purpose: EnvelopePurpose.manifestPrivateByVk,
      scope: EnvelopeScope(
        organizationId: EnvelopeId.parse(organizationId),
        vaultId: EnvelopeId.parse(vaultId),
      ),
      resourceRevision: resourceRevision,
      keyVersion: signer.keyVersion,
      memberKeyGeneration: memberKeyGeneration,
      purposeData: WrappingPurposeData(
        wrappingVaultKeyVersion: vaultKeyVersion,
      ),
    );
    final plaintext = signer.privateKeyCopy();
    try {
      final payload = await XChaChaVaultEnvelopeSuite().seal(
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
    final xwing = const XWing();
    final messagePrivate = xwing.generateSeed();
    final messagePublic = xwing.publicKeyFromSeed(messagePrivate);
    final signer = VaultSigner.generate(
      suites: SignatureSuiteService(),
      keyVersion: 1,
    );
    Uint8List? signingPrivate;
    Uint8List? metadataPlaintext;
    try {
      signingPrivate = signer.privateKeyCopy();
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

      Future<VaultOpaqueEnvelopeModel> wrapByVk({
        required EnvelopePurpose purpose,
        Uint8List? plaintext,
        core.SecretKeyHandle? key,
      }) async {
        final descriptor = EnvelopeDescriptor(
          purpose: purpose,
          scope: vaultScope,
          resourceRevision: 1,
          keyVersion: 1,
          memberKeyGeneration: 1,
          purposeData: const WrappingPurposeData(wrappingVaultKeyVersion: 1),
        );
        final payload = switch ((key, plaintext)) {
          (final carried?, _) => await suite.sealKey(
            descriptor: descriptor,
            rootKey: vk,
            key: carried,
          ),
          (_, final bytes?) => await suite.seal(
            descriptor: descriptor,
            rootKey: vk,
            plaintext: bytes,
          ),
          _ => throw ArgumentError('Envelope plaintext is required'),
        };
        return VaultOpaqueEnvelopeModel(
          descriptor: _descriptorJson(descriptor),
          encodedSuitePayload: payload.toBase64Url(),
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
        discoveryKey: await wrapByVk(
          purpose: EnvelopePurpose.vaultDiscoveryKeyByVk,
          key: vdk,
        ),
        vaultPrivateKeys: [
          await wrapByVk(
            purpose: EnvelopePurpose.agentMessagePrivateByVk,
            plaintext: messagePrivate,
          ),
          await wrapByVk(
            purpose: EnvelopePurpose.manifestPrivateByVk,
            plaintext: signingPrivate,
          ),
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
      messagePrivate.fillRange(0, messagePrivate.length, 0);
      signingPrivate?.fillRange(0, signingPrivate.length, 0);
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
