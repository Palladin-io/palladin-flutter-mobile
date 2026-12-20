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
  /// [generateKey] is a test seam for observing that fresh DEKs are disposed.
  const EntryV2CryptoService({this.generateKey = _generateKey});

  final core.SecretKeyHandle Function(String kind) generateKey;

  static core.SecretKeyHandle _generateKey(String kind) =>
      core.SecretKeyHandle.generate(kindName: kind);

  /// Seals the borrowed Vault key to one authoritative Agent identity.
  /// The returned package is grant/Agent/access-epoch/VK-version bound and is
  /// the only extra ciphertext stored for a FULL grant; [signer] is the
  /// Vault's current signing key and selects the producer format.
  Future<Map<String, Object?>> sealAgentVaultKey({
    required core.SecretKeyHandle vaultKey,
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

  /// Seals the GrantPayload v3 projection of [secret]'s [approvedFieldIds]
  /// to an Agent recipient. The core generates, uses and wraps the grant DEK,
  /// so it never reaches Dart.
  Map<String, Object?> sealGrant({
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
    required Map<String, Object?> secret,
    required List<String> approvedFieldIds,
    int grantEnvelopeRevision = 1,
    int grantKeyVersion = 1,
    DateTime? expiresAt,
    int? remainingUses,
  }) {
    if (!agentKeySuite.canSeal) throw const KeyMigrationPendingException();
    final input = jsonEncode({
      'organizationId': organizationId,
      'vaultId': vaultId,
      'entryId': entryId,
      'grantId': grantId,
      'agentId': agentId,
      'entryRevision': entryRevision.toString(),
      'memberKeyGeneration': memberKeyGeneration,
      'agentPublicKey': base64Encode(agentPublicKey),
      'agentKeySuiteId': agentKeySuite.wireValue,
      'recipientKeyVersion': recipientKeyVersion,
      'grantEnvelopeRevision': grantEnvelopeRevision.toString(),
      'grantKeyVersion': grantKeyVersion,
      'approvedFieldIds': approvedFieldIds,
      'approvedMethods': approvedMethods,
      'deliveryPolicy': deliveryPolicy,
      'expiresAt': ?expiresAt?.toUtc().toIso8601String(),
      'remainingUses': ?remainingUses,
    });
    final secretJson = jsonEncode(secret);
    try {
      return (jsonDecode(
                core.buildGrantEnvelope(
                  inputJson: input,
                  secretJson: secretJson,
                  version: 3,
                  nowMs: 0,
                ),
              )
              as Map)
          .cast<String, Object?>();
    } on core.PalladinCryptoException catch (error) {
      if (error.kind == 'KeyWrapperError') {
        throw const FormatException('Invalid Agent recipient key');
      }
      throw const EnvelopeException(EnvelopeErrorKind.invalidPayload);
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
    required core.SecretKeyHandle vaultKey,
    required core.SecretKeyHandle vaultDiscoveryKey,
    core.SecretKeyHandle? existingEntryDek,
  }) => sealJson(
    organizationId: organizationId,
    vaultId: vaultId,
    entryId: entryId,
    revision: revision,
    entryKeyRevision: entryKeyRevision,
    memberIndexRevision: memberIndexRevision,
    agentDiscoveryRevision: agentDiscoveryRevision,
    entryKeyVersion: entryKeyVersion,
    vaultKeyVersion: vaultKeyVersion,
    vdkVersion: vdkVersion,
    memberKeyGeneration: memberKeyGeneration,
    operation: operation,
    secret: secret.toJson(),
    vaultKey: vaultKey,
    vaultDiscoveryKey: vaultDiscoveryKey,
    existingEntryDek: existingEntryDek,
  );

  /// [seal] for a canonical MemberSecret object, such as an MCP server's,
  /// which has no typed model. The core validates it while encoding.
  Future<EntryEnvelopeBundleModel> sealJson({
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
    required Map<String, Object?> secret,
    required core.SecretKeyHandle vaultKey,
    required core.SecretKeyHandle vaultDiscoveryKey,
    core.SecretKeyHandle? existingEntryDek,
  }) async {
    final entryDek = existingEntryDek ?? generateKey('entry-key');
    Uint8List? secretBytes, indexBytes, discoveryBytes;
    try {
      final discoveryDescriptor = EnvelopeDescriptor(
        purpose: EnvelopePurpose.agentDiscovery,
        scope: _scope(organizationId, vaultId, entryId),
        resourceRevision: agentDiscoveryRevision ?? revision,
        keyVersion: vdkVersion,
        memberKeyGeneration: memberKeyGeneration,
      );
      secretBytes = VaultPlaintextCodec.encode(
        VaultPlaintextKind.memberSecret,
        secret,
      );
      indexBytes = VaultPlaintextCodec.encode(
        VaultPlaintextKind.memberIndex,
        VaultPlaintextCodec.memberIndexOfJson(secret),
      );
      final discovery = VaultPlaintextCodec.agentDiscoveryOfJson(secret);
      discoveryBytes = discovery == null
          ? null
          : VaultPlaintextCodec.encode(
              VaultPlaintextKind.agentDiscovery,
              discovery,
            );
      return await _sealPlaintexts(
        organizationId: organizationId,
        vaultId: vaultId,
        entryId: entryId,
        revision: revision,
        entryKeyRevision: entryKeyRevision ?? revision,
        memberIndexRevision: memberIndexRevision ?? revision,
        entryKeyVersion: entryKeyVersion,
        vaultKeyVersion: vaultKeyVersion,
        memberKeyGeneration: memberKeyGeneration,
        operation: operation,
        indexBytes: indexBytes,
        secretBytes: secretBytes,
        vaultKey: vaultKey,
        entryDek: entryDek,
        agentDiscovery: discoveryBytes == null
            ? null
            : await _sealEnvelope(
                const XChaChaVaultEnvelopeSuite(),
                discoveryDescriptor,
                vaultDiscoveryKey,
                discoveryBytes,
              ),
      );
    } finally {
      if (existingEntryDek == null) entryDek.dispose();
      secretBytes?.fillRange(0, secretBytes.length, 0);
      indexBytes?.fillRange(0, indexBytes.length, 0);
      discoveryBytes?.fillRange(0, discoveryBytes.length, 0);
    }
  }

  /// The `deleted` revision of an Entry without a generic plaintext flow: the
  /// current MemberIndex and MemberSecret sealed again byte for byte under a
  /// fresh Entry DEK, so a restore brings back the same document. The secret is
  /// never parsed and a generic type is refused.
  Future<EntryEnvelopeBundleModel> resealOpaqueForDeletion({
    required String organizationId,
    required String vaultId,
    required String entryId,
    required int revision,
    required int entryKeyVersion,
    required int vaultKeyVersion,
    required int memberKeyGeneration,
    required Map<String, dynamic> entryKey,
    required Map<String, dynamic> memberIndex,
    required Map<String, dynamic> memberSecret,
    required core.SecretKeyHandle vaultKey,
  }) async {
    core.SecretKeyHandle? currentDek, entryDek;
    Uint8List? secretBytes, indexBytes;
    try {
      currentDek = await openEntryDek(
        entryKey: entryKey,
        vaultKey: vaultKey,
        organizationId: organizationId,
        vaultId: vaultId,
        entryId: entryId,
      );
      indexBytes = await _openOpaqueIndex(memberIndex, currentDek, const {
        VaultEntryType.mcp,
        VaultEntryType.unsupported,
      });
      secretBytes = await _open(
        memberSecret,
        currentDek,
        EnvelopePurpose.memberSecret,
      );
      if (_isMcp(secretBytes)) {
        core.mcpCheckMemberSecretSuccessor(
          previous: secretBytes,
          next: secretBytes,
        );
      }
      entryDek = generateKey('entry-key');
      return await _sealPlaintexts(
        organizationId: organizationId,
        vaultId: vaultId,
        entryId: entryId,
        revision: revision,
        entryKeyRevision: 1,
        memberIndexRevision: revision,
        entryKeyVersion: entryKeyVersion,
        vaultKeyVersion: vaultKeyVersion,
        memberKeyGeneration: memberKeyGeneration,
        operation: 5,
        indexBytes: indexBytes,
        secretBytes: secretBytes,
        vaultKey: vaultKey,
        entryDek: entryDek,
      );
    } finally {
      currentDek?.dispose();
      entryDek?.dispose();
      secretBytes?.fillRange(0, secretBytes.length, 0);
      indexBytes?.fillRange(0, indexBytes.length, 0);
    }
  }

  /// The `restored` revision of an MCP server. Its MemberSecret is sealed again
  /// byte for byte, so the state, catalog and policy keys stay the ones the
  /// stored token state, catalog and policy are encrypted with.
  Future<EntryEnvelopeBundleModel> resealMcpForRestore({
    required String organizationId,
    required String vaultId,
    required String entryId,
    required int revision,
    required int entryKeyRevision,
    required int memberIndexRevision,
    required int agentDiscoveryRevision,
    required int entryKeyVersion,
    required int vaultKeyVersion,
    required int vdkVersion,
    required int memberKeyGeneration,
    required Map<String, dynamic> entryKey,
    required Map<String, dynamic> memberIndex,
    required Map<String, dynamic> memberSecret,
    required core.SecretKeyHandle vaultKey,
    required core.SecretKeyHandle vaultDiscoveryKey,
  }) async {
    final sealed = await resealMcp(
      organizationId: organizationId,
      vaultId: vaultId,
      entryId: entryId,
      revision: revision,
      entryKeyRevision: entryKeyRevision,
      memberIndexRevision: memberIndexRevision,
      agentDiscoveryRevision: agentDiscoveryRevision,
      entryKeyVersion: entryKeyVersion,
      vaultKeyVersion: vaultKeyVersion,
      vdkVersion: vdkVersion,
      memberKeyGeneration: memberKeyGeneration,
      entryKey: entryKey,
      memberIndex: memberIndex,
      memberSecret: memberSecret,
      vaultKey: vaultKey,
      vaultDiscoveryKey: vaultDiscoveryKey,
      operation: 4,
    );
    // The returned MemberSecret holds the state, catalog and policy keys.
    sealed.secret.fillRange(0, sealed.secret.length, 0);
    return sealed.bundle;
  }

  /// Seals the next revision of an MCP server from its current head. [next]
  /// derives the new MemberSecret from the current one; without it the bytes
  /// stay exactly the same. The caller wipes the returned [secret].
  Future<
    ({EntryEnvelopeBundleModel bundle, Uint8List secret, bool discoveryChanged})
  >
  resealMcp({
    required String organizationId,
    required String vaultId,
    required String entryId,
    required int revision,
    required int entryKeyRevision,
    required int memberIndexRevision,
    required int agentDiscoveryRevision,
    required int entryKeyVersion,
    required int vaultKeyVersion,
    required int vdkVersion,
    required int memberKeyGeneration,
    required Map<String, dynamic> entryKey,
    required Map<String, dynamic> memberIndex,
    required Map<String, dynamic> memberSecret,
    required core.SecretKeyHandle vaultKey,
    required core.SecretKeyHandle vaultDiscoveryKey,
    required int operation,
    Uint8List Function(Uint8List current)? next,
  }) async {
    core.SecretKeyHandle? entryDek;
    Uint8List? secretBytes, indexBytes, discoveryBytes;
    Map<String, dynamic>? secret;
    String? previousDiscovery;
    try {
      entryDek = await openEntryDek(
        entryKey: entryKey,
        vaultKey: vaultKey,
        organizationId: organizationId,
        vaultId: vaultId,
        entryId: entryId,
      );
      indexBytes = await _openOpaqueIndex(memberIndex, entryDek, const {
        VaultEntryType.mcp,
      });
      secretBytes = await _open(
        memberSecret,
        entryDek,
        EnvelopePurpose.memberSecret,
      );
      if (next != null) {
        final current = secretBytes;
        try {
          final opened = VaultPlaintextCodec.parse(
            VaultPlaintextKind.memberSecret,
            current,
          );
          try {
            previousDiscovery = jsonEncode(
              VaultPlaintextCodec.agentDiscoveryOfJson(opened),
            );
          } finally {
            opened.clear();
          }
          secretBytes = next(current);
          // Only a state key rotation may change the MCP keys, and only so.
          core.mcpCheckMemberSecretSuccessor(
            previous: current,
            next: secretBytes,
          );
        } finally {
          current.fillRange(0, current.length, 0);
        }
      } else {
        core.mcpCheckMemberSecretSuccessor(
          previous: secretBytes,
          next: secretBytes,
        );
      }
      secret = VaultPlaintextCodec.parse(
        VaultPlaintextKind.memberSecret,
        secretBytes,
      );
      if (next != null) {
        // Names, description and icon live in the index too.
        indexBytes.fillRange(0, indexBytes.length, 0);
        indexBytes = VaultPlaintextCodec.encode(
          VaultPlaintextKind.memberIndex,
          VaultPlaintextCodec.memberIndexOfJson(secret),
        );
      }
      final discovery = VaultPlaintextCodec.agentDiscoveryOfJson(secret);
      discoveryBytes = discovery == null
          ? null
          : VaultPlaintextCodec.encode(
              VaultPlaintextKind.agentDiscovery,
              discovery,
            );
      final bundle = await _sealPlaintexts(
        organizationId: organizationId,
        vaultId: vaultId,
        entryId: entryId,
        revision: revision,
        entryKeyRevision: entryKeyRevision,
        memberIndexRevision: memberIndexRevision,
        entryKeyVersion: entryKeyVersion,
        vaultKeyVersion: vaultKeyVersion,
        memberKeyGeneration: memberKeyGeneration,
        operation: operation,
        indexBytes: indexBytes,
        secretBytes: secretBytes,
        vaultKey: vaultKey,
        entryDek: entryDek,
        agentDiscovery: discoveryBytes == null
            ? null
            : await _sealEnvelope(
                const XChaChaVaultEnvelopeSuite(),
                EnvelopeDescriptor(
                  purpose: EnvelopePurpose.agentDiscovery,
                  scope: _scope(organizationId, vaultId, entryId),
                  resourceRevision: agentDiscoveryRevision,
                  keyVersion: vdkVersion,
                  memberKeyGeneration: memberKeyGeneration,
                ),
                vaultDiscoveryKey,
                discoveryBytes,
              ),
      );
      final sealed = secretBytes;
      secretBytes = null;
      return (
        bundle: bundle,
        secret: sealed,
        discoveryChanged:
            previousDiscovery != null &&
            previousDiscovery != jsonEncode(discovery),
      );
    } finally {
      entryDek?.dispose();
      secret?.clear();
      secretBytes?.fillRange(0, secretBytes.length, 0);
      indexBytes?.fillRange(0, indexBytes.length, 0);
      discoveryBytes?.fillRange(0, discoveryBytes.length, 0);
    }
  }

  /// Reads only the type: an unsupported Entry has a schema this app does
  /// not know.
  static bool _isMcp(Uint8List memberSecret) {
    final secret = jsonDecode(utf8.decode(memberSecret));
    try {
      return secret is Map && secret['entryType'] == 'mcp';
    } finally {
      if (secret is Map) secret.clear();
    }
  }

  /// MemberIndex bytes of an Entry whose type is one of [types]. The caller
  /// wipes them.
  Future<Uint8List> _openOpaqueIndex(
    Map<String, dynamic> memberIndex,
    core.SecretKeyHandle entryDek,
    Set<VaultEntryType> types,
  ) async {
    final bytes = await _open(
      memberIndex,
      entryDek,
      EnvelopePurpose.memberIndex,
    );
    try {
      final index = VaultPlaintextCodec.parse(
        VaultPlaintextKind.memberIndex,
        bytes,
      );
      if (!types.any((type) => type.name == index['entryType'])) {
        throw const FormatException('Entry type has its own lifecycle flow');
      }
      return bytes;
    } catch (_) {
      bytes.fillRange(0, bytes.length, 0);
      rethrow;
    }
  }

  Future<EntryEnvelopeBundleModel> _sealPlaintexts({
    required String organizationId,
    required String vaultId,
    required String entryId,
    required int revision,
    required int entryKeyRevision,
    required int memberIndexRevision,
    required int entryKeyVersion,
    required int vaultKeyVersion,
    required int memberKeyGeneration,
    required int operation,
    required Uint8List indexBytes,
    required Uint8List secretBytes,
    required core.SecretKeyHandle vaultKey,
    required core.SecretKeyHandle entryDek,
    Map<String, Object?>? agentDiscovery,
  }) async {
    const suite = XChaChaVaultEnvelopeSuite();
    final scope = _scope(organizationId, vaultId, entryId);
    final entryKeyDescriptor = EnvelopeDescriptor(
      purpose: EnvelopePurpose.entryDekByVk,
      scope: scope,
      resourceRevision: entryKeyRevision,
      keyVersion: entryKeyVersion,
      memberKeyGeneration: memberKeyGeneration,
      purposeData: WrappingPurposeData(
        wrappingVaultKeyVersion: vaultKeyVersion,
      ),
    );
    final indexDescriptor = EnvelopeDescriptor(
      purpose: EnvelopePurpose.memberIndex,
      scope: scope,
      resourceRevision: memberIndexRevision,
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
    return EntryEnvelopeBundleModel(
      entryKey: _sealEntryKey(entryKeyDescriptor, vaultKey, entryDek),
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
      agentDiscovery: agentDiscovery,
    );
  }

  static EnvelopeScope _scope(
    String organizationId,
    String vaultId,
    String entryId,
  ) => EnvelopeScope(
    organizationId: EnvelopeId.parse(organizationId),
    vaultId: EnvelopeId.parse(vaultId),
    entryId: EnvelopeId.parse(entryId),
  );

  Future<Map<String, dynamic>> openMemberIndex({
    required Map<String, dynamic> envelope,
    required core.SecretKeyHandle vaultKey,
  }) => _openJson(
    envelope,
    vaultKey,
    EnvelopePurpose.memberIndex,
    VaultPlaintextKind.memberIndex,
  );

  /// [organizationId], [vaultId] and [entryId] come from authenticated
  /// state, never from the envelopes being opened.
  Future<Map<String, dynamic>> openMemberSecret({
    required Map<String, dynamic> entryKey,
    required Map<String, dynamic> memberSecret,
    required core.SecretKeyHandle vaultKey,
    required String organizationId,
    required String vaultId,
    required String entryId,
  }) async {
    final dek = await openEntryDek(
      entryKey: entryKey,
      vaultKey: vaultKey,
      organizationId: organizationId,
      vaultId: vaultId,
      entryId: entryId,
    );
    try {
      return await _openJson(
        memberSecret,
        dek,
        EnvelopePurpose.memberSecret,
        VaultPlaintextKind.memberSecret,
      );
    } finally {
      dek.dispose();
    }
  }

  /// Opens authenticated MemberSecret bytes without decoding the complete
  /// secret object. Callers own and must wipe the returned buffer.
  Future<Uint8List> openMemberSecretBytes({
    required Map<String, dynamic> entryKey,
    required Map<String, dynamic> memberSecret,
    required core.SecretKeyHandle vaultKey,
    required String organizationId,
    required String vaultId,
    required String entryId,
  }) async {
    final dek = await openEntryDek(
      entryKey: entryKey,
      vaultKey: vaultKey,
      organizationId: organizationId,
      vaultId: vaultId,
      entryId: entryId,
    );
    try {
      return await _open(memberSecret, dek, EnvelopePurpose.memberSecret);
    } finally {
      dek.dispose();
    }
  }

  /// Opens the Entry DEK under the borrowed Vault key into a handle the
  /// caller owns. The core binds the envelope to [organizationId], [vaultId]
  /// and [entryId] from authenticated state.
  Future<core.SecretKeyHandle> openEntryDek({
    required Map<String, dynamic> entryKey,
    required core.SecretKeyHandle vaultKey,
    required String organizationId,
    required String vaultId,
    required String entryId,
  }) async {
    final envelopeJson = coreEnvelopeJson(entryKey);
    try {
      return core.openEntryKey(
        entryKeyJson: envelopeJson,
        vaultKey: vaultKey,
        expectedJson: jsonEncode({
          'organizationId': organizationId,
          'vaultId': vaultId,
          'entryId': entryId,
        }),
      );
    } on core.PalladinCryptoException {
      throw const EnvelopeException(EnvelopeErrorKind.authenticationFailed);
    }
  }

  Map<String, Object?> _sealEntryKey(
    EnvelopeDescriptor descriptor,
    core.SecretKeyHandle vaultKey,
    core.SecretKeyHandle entryDek,
  ) {
    try {
      return (jsonDecode(
                core.sealEntryKey(
                  vaultKey: vaultKey,
                  descriptorJson: jsonEncode(_descriptorJson(descriptor)),
                  entryKey: entryDek,
                ),
              )
              as Map)
          .cast<String, Object?>();
    } on core.PalladinCryptoException {
      throw const EnvelopeException(EnvelopeErrorKind.invalidPayload);
    }
  }

  Future<Map<String, Object?>> _sealEnvelope(
    ClientEnvelopeSuite suite,
    EnvelopeDescriptor descriptor,
    core.SecretKeyHandle rootKey,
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
    core.SecretKeyHandle key,
    EnvelopePurpose purpose,
    VaultPlaintextKind kind,
  ) async {
    final plaintext = await _open(envelope, key, purpose);
    try {
      return VaultPlaintextCodec.parse(kind, plaintext);
    } finally {
      plaintext.fillRange(0, plaintext.length, 0);
    }
  }

  Future<Uint8List> _open(
    Map<String, dynamic> envelope,
    core.SecretKeyHandle key,
    EnvelopePurpose purpose,
  ) async {
    final (descriptor, payload) = _parse(envelope, purpose);
    return XChaChaVaultEnvelopeSuite().open(
      descriptor: descriptor,
      rootKey: key,
      payload: payload,
    );
  }

  (EnvelopeDescriptor, EncodedSuitePayload) _parse(
    Map<String, dynamic> envelope,
    EnvelopePurpose purpose,
  ) {
    final descriptorJson = envelope['descriptor'] as Map<String, dynamic>;
    final descriptor = entryEnvelopeDescriptorFromJson(descriptorJson, purpose);
    if (descriptorJson['cryptoSuiteId'] !=
        CryptoSuiteId.palladinVaultXChaChaV1.wireValue) {
      throw const EnvelopeException(EnvelopeErrorKind.unsupportedSuite);
    }
    return (
      descriptor,
      EncodedSuitePayload.fromBase64Url(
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
