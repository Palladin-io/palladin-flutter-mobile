import 'dart:convert';
import 'dart:typed_data';

import 'package:mobile_palladin/core/crypto/envelope/envelope_contract.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_suite.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:palladin_crypto/test_vectors.dart' as vectors;

/// Test-only copy of the Dart paths at 9660f6b7 that sealed and opened keys
/// under the Vault key and signed with signing-key bytes, before the switch
/// to `openVaultDerivedKey`, `openVaultSigningKey`, `sealVaultDerivedKey`,
/// `openEntryKey`, `sealEntryKey` and handle signing. Sources:
/// `vault_crypto_service.dart` (`wrapByVk`, `sealVaultPrivateKey`,
/// `sealManifestSigningPrivateKey`, `_openDiscoveryKey`), the XChaCha suite of
/// `envelope_suite.dart`, `vault_rotation_crypto_service.dart`
/// (`canonicalPrivateKeyEnvelope`, `_openCanonicalVaultPrivateKey`),
/// `vault_signing_key.dart` (`VaultSigner.open`), `entry_v2_crypto_service.dart`
/// (`openEntryDek`, the entry-key seal) and `signature_suite.dart` (`sign`).
abstract final class ReferenceVaultKeyMaterial {
  static Future<EncodedSuitePayload> _suiteSeal({
    required EnvelopeDescriptor descriptor,
    required core.SecretKeyHandle rootKey,
    Uint8List? plaintext,
    core.SecretKeyHandle? key,
  }) async {
    final derived = core.deriveSuiteSubkey(
      root: rootKey,
      info: descriptor.encodeKdfInfo(),
    );
    try {
      return EncodedSuitePayload.fromBytes(
        key != null
            ? core.vaultXchachaSealKey(
                wrapped: key,
                key: derived,
                aad: descriptor.encodeAad(),
              )
            : core.vaultXchachaSeal(
                plaintext: plaintext!,
                key: derived,
                aad: descriptor.encodeAad(),
              ),
      );
    } finally {
      derived.dispose();
    }
  }

  static Future<Uint8List> _suiteOpen({
    required EnvelopeDescriptor descriptor,
    required core.SecretKeyHandle rootKey,
    required EncodedSuitePayload payload,
  }) async {
    final derived = core.deriveSuiteSubkey(
      root: rootKey,
      info: descriptor.encodeKdfInfo(),
    );
    try {
      return core.vaultXchachaOpen(
        payload: payload.bytes,
        key: derived,
        aad: descriptor.encodeAad(),
      );
    } on core.PalladinCryptoException {
      throw const EnvelopeException(EnvelopeErrorKind.authenticationFailed);
    } finally {
      derived.dispose();
    }
  }

  static Future<core.SecretKeyHandle> _suiteOpenKey({
    required EnvelopeDescriptor descriptor,
    required core.SecretKeyHandle rootKey,
    required EncodedSuitePayload payload,
    required String kind,
  }) async {
    final derived = core.deriveSuiteSubkey(
      root: rootKey,
      info: descriptor.encodeKdfInfo(),
    );
    try {
      return core.vaultXchachaOpenKey(
        payload: payload.bytes,
        key: derived,
        aad: descriptor.encodeAad(),
        kind: kind,
      );
    } on core.PalladinCryptoException {
      throw const EnvelopeException(EnvelopeErrorKind.authenticationFailed);
    } finally {
      derived.dispose();
    }
  }

  /// `wrapByVk` / `sealVaultPrivateKey` / `sealManifestSigningPrivateKey`:
  /// a VDK handle ([key]) or private-key bytes ([plaintext]) under the VK.
  static Future<Map<String, Object?>> sealUnderVaultKey({
    required String organizationId,
    required String vaultId,
    required EnvelopePurpose purpose,
    required int resourceRevision,
    required int keyVersion,
    required int memberKeyGeneration,
    required int wrappingVaultKeyVersion,
    required core.SecretKeyHandle vaultKey,
    Uint8List? plaintext,
    core.SecretKeyHandle? key,
  }) async {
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
        wrappingVaultKeyVersion: wrappingVaultKeyVersion,
      ),
    );
    final payload = await _suiteSeal(
      descriptor: descriptor,
      rootKey: vaultKey,
      plaintext: plaintext,
      key: key,
    );
    return {
      'descriptor': _vaultDescriptorJson(descriptor),
      'encodedSuitePayload': payload.toBase64Url(),
    };
  }

  /// `VaultCryptoService._openDiscoveryKey`.
  static Future<core.SecretKeyHandle> openDiscoveryKey(
    Map<String, dynamic> json,
    core.SecretKeyHandle vaultKey,
  ) async {
    CryptoSuiteRegistry().resolveWire(
      (json['descriptor'] as Map<String, dynamic>)['cryptoSuiteId'] as String,
    );
    return _suiteOpenKey(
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

  static EnvelopeDescriptor _vkWrappedDescriptor(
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

  /// `canonicalPrivateKeyEnvelope`'s scope check against the authenticated
  /// Vault, then `_openCanonicalVaultPrivateKey`.
  static Future<Uint8List> openVaultPrivateKey(
    Map<String, dynamic> envelope,
    core.SecretKeyHandle vaultKey, {
    required String organizationId,
    required String vaultId,
    required int expectedKeyVersion,
    required EnvelopePurpose expectedPurpose,
  }) async {
    final scopeOuter = (envelope['descriptor'] as Map)['scope'];
    if (scopeOuter is! Map ||
        scopeOuter['organizationId'] != organizationId ||
        scopeOuter['vaultId'] != vaultId) {
      throw const FormatException('Vault private key scope mismatch');
    }
    final allowedLengths =
        expectedPurpose == EnvelopePurpose.manifestPrivateByVk
        ? const {32, 64}
        : const {32};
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
    final scope = Map<String, dynamic>.from(scopeJson);
    EnvelopeId? optional(Object? value) =>
        value == null ? null : EnvelopeId.parse(value as String);
    final envelopeDescriptor = EnvelopeDescriptor(
      protocolVersion: descriptor['protocolVersion'] as int,
      cryptoSuiteId: CryptoSuiteId.palladinVaultXChaChaV1,
      purpose: purpose,
      scope: EnvelopeScope(
        organizationId: EnvelopeId.parse(scope['organizationId'] as String),
        vaultId: EnvelopeId.parse(scope['vaultId'] as String),
        entryId: optional(scope['entryId']),
        grantOrRequestId: optional(scope['grantOrRequestId']),
        agentId: optional(scope['agentId']),
        memberId: optional(scope['memberId']),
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
    final opened = await _suiteOpen(
      descriptor: envelopeDescriptor,
      rootKey: vaultKey,
      payload: EncodedSuitePayload.fromBase64Url(encodedPayload),
    );
    if (!allowedLengths.contains(opened.length)) {
      opened.fillRange(0, opened.length, 0);
      throw const FormatException('Vault private key has an invalid length');
    }
    return opened;
  }

  /// `VaultSigner.open` over an opened `manifestPrivateByVk` plaintext:
  /// returns the suite private key it signs with, or throws when the key
  /// does not belong to [publication] (JSON of the publication).
  static Uint8List openSigningKey({
    required Map<String, Object?> publication,
    required Uint8List plaintext,
  }) {
    if (publication['keyKind'] != 3) throw const FormatException('keyKind');
    final suite = publication['signatureSuiteId'];
    final Uint8List privateKey;
    Uint8List? embeddedPublicKey;
    if (suite == 'palladin-ed25519-v1' && plaintext.length == 32) {
      privateKey = Uint8List.fromList(plaintext);
    } else if (suite == 'palladin-ed25519-v1' && plaintext.length == 64) {
      privateKey = Uint8List.fromList(Uint8List.sublistView(plaintext, 0, 32));
      embeddedPublicKey = Uint8List.fromList(
        Uint8List.sublistView(plaintext, 32),
      );
    } else if (suite == 'palladin-ed25519-mldsa65-v1' &&
        plaintext.length == 64) {
      privateKey = Uint8List.fromList(plaintext);
    } else {
      throw const FormatException('signer-mismatch');
    }
    final derived = derivePublicKey(suite! as String, privateKey);
    final published = base64Url.decode(
      base64Url.normalize(publication['publicKey']! as String),
    );
    if (!_equal(derived, published) ||
        (embeddedPublicKey != null && !_equal(derived, embeddedPublicKey))) {
      throw const FormatException('signer-mismatch');
    }
    return privateKey;
  }

  /// `SignatureSuiteService.derivePublicKey` over suite private-key bytes.
  static Uint8List derivePublicKey(String suiteId, Uint8List privateKey) {
    final handle = core.SecretKeyHandle.importBytes(
      kindName: 'signing-private-key',
      bytes: privateKey,
    );
    try {
      return core.deriveSigningPublicKey(suiteId: suiteId, privateKey: handle);
    } finally {
      handle.dispose();
    }
  }

  /// `SignatureSuiteService.sign` over suite private-key bytes; the ML-DSA
  /// component takes caller randomness (hedged signing used fresh bytes).
  static String sign(
    String suiteId,
    Uint8List privateKey,
    String context,
    Uint8List message,
    Uint8List mlDsaRandomness,
  ) => vectors.signWithSuiteForVectors(
    suiteId: suiteId,
    privateKey: privateKey,
    contextJson: jsonEncode(context),
    message: message,
    mldsaRandomness: mlDsaRandomness,
  );

  /// `EntryV2CryptoService.openEntryDek` (scope checks were the callers').
  static Future<core.SecretKeyHandle> openEntryDek({
    required Map<String, dynamic> entryKey,
    required core.SecretKeyHandle vaultKey,
  }) async {
    final descriptorJson = entryKey['descriptor'] as Map<String, dynamic>;
    if (EnvelopePurpose.parseWire(descriptorJson['purpose']) !=
        EnvelopePurpose.entryDekByVk) {
      throw const EnvelopeException(EnvelopeErrorKind.invalidDescriptor);
    }
    final scope = descriptorJson['scope'] as Map<String, dynamic>;
    final binding = descriptorJson['binding'] as Map<String, dynamic>;
    final descriptor = EnvelopeDescriptor(
      protocolVersion: descriptorJson['protocolVersion'] as int,
      purpose: EnvelopePurpose.entryDekByVk,
      scope: EnvelopeScope(
        organizationId: EnvelopeId.parse(scope['organizationId'] as String),
        vaultId: EnvelopeId.parse(scope['vaultId'] as String),
        entryId: EnvelopeId.parse(scope['entryId'] as String),
      ),
      resourceRevision: int.parse(descriptorJson['resourceRevision'] as String),
      keyVersion: descriptorJson['keyVersion'] as int,
      memberKeyGeneration: descriptorJson['memberKeyGeneration'] as int?,
      purposeData: WrappingPurposeData(
        wrappingVaultKeyVersion: binding['wrappingVaultKeyVersion'] as int,
      ),
    );
    if (descriptorJson['cryptoSuiteId'] !=
        CryptoSuiteId.palladinVaultXChaChaV1.wireValue) {
      throw const EnvelopeException(EnvelopeErrorKind.unsupportedSuite);
    }
    return _suiteOpenKey(
      descriptor: descriptor,
      rootKey: vaultKey,
      payload: EncodedSuitePayload.fromBase64Url(
        entryKey['encodedSuitePayload'] as String,
      ),
      kind: 'entry-key',
    );
  }

  /// The `entryKey` envelope of `EntryV2CryptoService.seal`.
  static Future<Map<String, Object?>> sealEntryKey({
    required String organizationId,
    required String vaultId,
    required String entryId,
    required int resourceRevision,
    required int entryKeyVersion,
    required int memberKeyGeneration,
    required int vaultKeyVersion,
    required core.SecretKeyHandle vaultKey,
    required core.SecretKeyHandle entryDek,
  }) async {
    final descriptor = EnvelopeDescriptor(
      purpose: EnvelopePurpose.entryDekByVk,
      scope: EnvelopeScope(
        organizationId: EnvelopeId.parse(organizationId),
        vaultId: EnvelopeId.parse(vaultId),
        entryId: EnvelopeId.parse(entryId),
      ),
      resourceRevision: resourceRevision,
      keyVersion: entryKeyVersion,
      memberKeyGeneration: memberKeyGeneration,
      purposeData: WrappingPurposeData(
        wrappingVaultKeyVersion: vaultKeyVersion,
      ),
    );
    final payload = await _suiteSeal(
      descriptor: descriptor,
      rootKey: vaultKey,
      key: entryDek,
    );
    return {
      'descriptor': _vaultDescriptorJson(descriptor),
      'encodedSuitePayload': payload.toBase64Url(),
    };
  }

  static Map<String, Object?> _vaultDescriptorJson(EnvelopeDescriptor value) =>
      {
        'protocolVersion': value.protocolVersion,
        'cryptoSuiteId': value.cryptoSuiteId.wireValue,
        'purpose': value.purpose.id,
        'scope': {
          'organizationId': value.scope.organizationId.canonical,
          'vaultId': value.scope.vaultId.canonical,
          'entryId': value.scope.entryId?.canonical,
          'grantOrRequestId': value.scope.grantOrRequestId?.canonical,
          'agentId': value.scope.agentId?.canonical,
          'memberId': value.scope.memberId?.canonical,
        },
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

  static bool _equal(List<int> left, List<int> right) {
    if (left.length != right.length) return false;
    var difference = 0;
    for (var index = 0; index < left.length; index++) {
      difference |= left[index] ^ right[index];
    }
    return difference == 0;
  }
}
