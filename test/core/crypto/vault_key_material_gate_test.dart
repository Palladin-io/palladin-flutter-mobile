import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_contract.dart';
import 'package:mobile_palladin/core/crypto/signature/signature_suite.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_v2_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_signing_key.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:palladin_crypto/test_vectors.dart' as vectors;

import 'reference/reference_vault_key_material.dart';

/// CVT-690 gate: keys sealed under the Vault key by the core
/// (`sealVaultDerivedKey`, `sealEntryKey`) and opened by it
/// (`openVaultDerivedKey`, `openVaultSigningKey`, `openEntryKey`) against the
/// pre-switch Dart paths in [ReferenceVaultKeyMaterial], 10 000 random cases
/// per family in both directions, plus the same rejections.
void main() {
  const cases = 10000;
  const timeout = Timeout(Duration(minutes: 10));
  final rotation = VaultRotationCryptoService();
  final random = Random(690);

  Uint8List bytes(int length) =>
      Uint8List.fromList(List.generate(length, (_) => random.nextInt(256)));
  String uuid() {
    final value = bytes(16);
    value[6] = (value[6] & 0x0f) | 0x40;
    value[8] = (value[8] & 0x3f) | 0x80;
    final hex = value.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  int u32() => 1 + random.nextInt(0xfffffffe);
  int revision() => switch (random.nextInt(3)) {
    0 => 1 + random.nextInt(1000),
    1 => 1 + random.nextInt(0xffffffff),
    _ => 1 + (random.nextInt(1 << 31) << 31) + random.nextInt(1 << 31),
  };
  core.SecretKeyHandle handle(String kind, Uint8List value) =>
      core.SecretKeyHandle.importBytes(kindName: kind, bytes: value);
  Uint8List exported(core.SecretKeyHandle key) {
    try {
      return vectors.exportKeyBytes(key: key);
    } finally {
      key.dispose();
    }
  }

  Map<String, dynamic> copy(Map<String, Object?> value) =>
      (jsonDecode(jsonEncode(value)) as Map).cast<String, dynamic>();
  Map<String, dynamic> descriptorOf(Map<String, dynamic> envelope) =>
      (envelope['descriptor'] as Map).cast<String, dynamic>();

  /// Names the purpose as the API does, which both paths must accept.
  Map<String, dynamic> maybeNamed(Map<String, dynamic> envelope, String name) {
    if (random.nextBool()) descriptorOf(envelope)['purpose'] = name;
    return envelope;
  }

  Future<bool> rejects(Future<Object?> Function() open) async {
    try {
      final result = await open();
      if (result is core.SecretKeyHandle) result.dispose();
      return false;
    } on Object {
      return true;
    }
  }

  Map<String, dynamic> tampered(Map<String, dynamic> envelope) {
    final value = copy(envelope);
    final payload = base64Url.decode(
      base64Url.normalize(value['encodedSuitePayload'] as String),
    );
    payload[random.nextInt(payload.length)] ^= 1 << random.nextInt(8);
    value['encodedSuitePayload'] = base64UrlEncode(payload).replaceAll('=', '');
    return value;
  }

  ({
    String organizationId,
    String vaultId,
    int resourceRevision,
    int keyVersion,
    int memberKeyGeneration,
    int vaultKeyVersion,
  })
  coordinates() => (
    organizationId: uuid(),
    vaultId: uuid(),
    resourceRevision: revision(),
    keyVersion: u32(),
    memberKeyGeneration: u32(),
    vaultKeyVersion: u32(),
  );

  test(
    'Vault Discovery key: 10 000 random cases in both directions',
    () async {
      for (var index = 0; index < cases; index++) {
        final at = coordinates();
        final vaultKey = handle('vault-key', bytes(32));
        final vdkBytes = bytes(32);
        final vdk = handle('vault-discovery-key', vdkBytes);
        try {
          final referenceSeals = index.isEven;
          final envelope = copy(
            referenceSeals
                ? await ReferenceVaultKeyMaterial.sealUnderVaultKey(
                    organizationId: at.organizationId,
                    vaultId: at.vaultId,
                    purpose: EnvelopePurpose.vaultDiscoveryKeyByVk,
                    resourceRevision: at.resourceRevision,
                    keyVersion: at.keyVersion,
                    memberKeyGeneration: at.memberKeyGeneration,
                    wrappingVaultKeyVersion: at.vaultKeyVersion,
                    vaultKey: vaultKey,
                    key: vdk,
                  )
                : VaultCryptoService.sealUnderVaultKey(
                    organizationId: at.organizationId,
                    vaultId: at.vaultId,
                    purpose: EnvelopePurpose.vaultDiscoveryKeyByVk,
                    resourceRevision: at.resourceRevision,
                    keyVersion: at.keyVersion,
                    memberKeyGeneration: at.memberKeyGeneration,
                    vaultKeyVersion: at.vaultKeyVersion,
                    vaultKey: vaultKey,
                    key: vdk,
                  ),
          );
          maybeNamed(envelope, 'vaultDiscoveryKey');
          final opened = referenceSeals
              ? VaultCryptoService.openVaultDiscoveryKey(
                  envelope: envelope,
                  vaultKey: vaultKey,
                  organizationId: at.organizationId,
                  vaultId: at.vaultId,
                  vdkVersion: at.keyVersion,
                )
              : await ReferenceVaultKeyMaterial.openDiscoveryKey(
                  envelope,
                  vaultKey,
                );
          expect(exported(opened), vdkBytes, reason: 'case $index');
        } finally {
          vaultKey.dispose();
          vdk.dispose();
        }
      }
    },
    timeout: timeout,
  );

  test(
    'Vault Agent Message key: 10 000 random cases in both directions',
    () async {
      for (var index = 0; index < cases; index++) {
        final at = coordinates();
        final vaultKey = handle('vault-key', bytes(32));
        final privateBytes = bytes(32);
        final privateKey = handle(
          'vault-agent-message-private-key',
          privateBytes,
        );
        try {
          final referenceSeals = index.isEven;
          final envelope = copy(
            referenceSeals
                ? await ReferenceVaultKeyMaterial.sealUnderVaultKey(
                    organizationId: at.organizationId,
                    vaultId: at.vaultId,
                    purpose: EnvelopePurpose.agentMessagePrivateByVk,
                    resourceRevision: at.resourceRevision,
                    keyVersion: at.keyVersion,
                    memberKeyGeneration: at.memberKeyGeneration,
                    wrappingVaultKeyVersion: at.vaultKeyVersion,
                    vaultKey: vaultKey,
                    plaintext: privateBytes,
                  )
                : VaultCryptoService.sealUnderVaultKey(
                    organizationId: at.organizationId,
                    vaultId: at.vaultId,
                    purpose: EnvelopePurpose.agentMessagePrivateByVk,
                    resourceRevision: at.resourceRevision,
                    keyVersion: at.keyVersion,
                    memberKeyGeneration: at.memberKeyGeneration,
                    vaultKeyVersion: at.vaultKeyVersion,
                    vaultKey: vaultKey,
                    key: privateKey,
                  ),
          );
          maybeNamed(envelope, 'vaultAgentMessagePrivateKey');
          final opened = referenceSeals
              ? exported(
                  await rotation.openCanonicalAgentMessagePrivateKey(
                    envelope,
                    vaultKey,
                    organizationId: at.organizationId,
                    vaultId: at.vaultId,
                    expectedKeyVersion: at.keyVersion,
                  ),
                )
              : await ReferenceVaultKeyMaterial.openVaultPrivateKey(
                  envelope,
                  vaultKey,
                  organizationId: at.organizationId,
                  vaultId: at.vaultId,
                  expectedKeyVersion: at.keyVersion,
                  expectedPurpose: EnvelopePurpose.agentMessagePrivateByVk,
                );
          expect(opened, privateBytes, reason: 'case $index');
        } finally {
          vaultKey.dispose();
          privateKey.dispose();
        }
      }
    },
    timeout: timeout,
  );

  test('Vault signing key: 10 000 random hybrid and Ed25519 cases in both '
      'directions, bound to the publication', () async {
    const suites = SignatureSuiteService();
    for (var index = 0; index < cases; index++) {
      final at = coordinates();
      final vaultKey = handle('vault-key', bytes(32));
      final form = index % 3;
      final Uint8List privateBytes;
      final String suite;
      if (form == 0) {
        final generated = core.generateVaultSigningKey(
          keyVersion: at.keyVersion,
        );
        privateBytes = vectors.exportKeyBytes(key: generated.takePrivateKey());
        suite = SignatureSuiteIds.ed25519MlDsa65;
      } else {
        privateBytes = bytes(32);
        suite = SignatureSuiteIds.ed25519;
      }
      final signingKey = handle('signing-private-key', privateBytes);
      final publication = SigningKeyPublication(
        signatureSuiteId: suite,
        keyKind: SigningKeyKinds.vaultSigning,
        keyVersion: at.keyVersion,
        publicKey: base64UrlEncode(
          suites.derivePublicKey(suite, signingKey),
        ).replaceAll('=', ''),
      );
      // The frozen Ed25519 form may also be stored as seed || publicKey.
      final legacy = form == 2;
      final sealedPlaintext = legacy
          ? Uint8List.fromList([
              ...privateBytes,
              ...base64Url.decode(base64Url.normalize(publication.publicKey)),
            ])
          : privateBytes;
      try {
        final referenceSeals = legacy || index.isEven;
        final envelope = copy(
          referenceSeals
              ? await ReferenceVaultKeyMaterial.sealUnderVaultKey(
                  organizationId: at.organizationId,
                  vaultId: at.vaultId,
                  purpose: EnvelopePurpose.manifestPrivateByVk,
                  resourceRevision: at.resourceRevision,
                  keyVersion: at.keyVersion,
                  memberKeyGeneration: at.memberKeyGeneration,
                  wrappingVaultKeyVersion: at.vaultKeyVersion,
                  vaultKey: vaultKey,
                  plaintext: sealedPlaintext,
                )
              : VaultCryptoService.sealUnderVaultKey(
                  organizationId: at.organizationId,
                  vaultId: at.vaultId,
                  purpose: EnvelopePurpose.manifestPrivateByVk,
                  resourceRevision: at.resourceRevision,
                  keyVersion: at.keyVersion,
                  memberKeyGeneration: at.memberKeyGeneration,
                  vaultKeyVersion: at.vaultKeyVersion,
                  vaultKey: vaultKey,
                  key: signingKey,
                ),
        );
        maybeNamed(envelope, 'vaultManifestSigningPrivateKey');
        final Uint8List opened;
        if (referenceSeals) {
          final signer = VaultSigner.open(
            suites: suites,
            publication: publication,
            envelope: envelope,
            vaultKey: vaultKey,
            organizationId: at.organizationId,
            vaultId: at.vaultId,
          );
          try {
            opened = vectors.exportKeyBytes(key: signer.privateKey);
          } finally {
            signer.dispose();
          }
        } else {
          opened = ReferenceVaultKeyMaterial.openSigningKey(
            publication: publication.toJson(),
            plaintext: await ReferenceVaultKeyMaterial.openVaultPrivateKey(
              envelope,
              vaultKey,
              organizationId: at.organizationId,
              vaultId: at.vaultId,
              expectedKeyVersion: at.keyVersion,
              expectedPurpose: EnvelopePurpose.manifestPrivateByVk,
            ),
          );
        }
        expect(opened, privateBytes, reason: 'case $index');
        if (referenceSeals && legacy) {
          expect(
            ReferenceVaultKeyMaterial.openSigningKey(
              publication: publication.toJson(),
              plaintext: sealedPlaintext,
            ),
            privateBytes,
          );
        }
      } finally {
        vaultKey.dispose();
        signingKey.dispose();
      }
    }
  }, timeout: timeout);

  test('Entry DEK: 10 000 random cases in both directions', () async {
    const entries = EntryV2CryptoService();
    for (var index = 0; index < cases; index++) {
      final at = coordinates();
      final entryId = uuid();
      final vaultKey = handle('vault-key', bytes(32));
      final dekBytes = bytes(32);
      final dek = handle('entry-key', dekBytes);
      try {
        final referenceSeals = index.isEven;
        final reference = await ReferenceVaultKeyMaterial.sealEntryKey(
          organizationId: at.organizationId,
          vaultId: at.vaultId,
          entryId: entryId,
          resourceRevision: at.resourceRevision,
          entryKeyVersion: at.keyVersion,
          memberKeyGeneration: at.memberKeyGeneration,
          vaultKeyVersion: at.vaultKeyVersion,
          vaultKey: vaultKey,
          entryDek: dek,
        );
        final envelope = copy(
          referenceSeals
              ? reference
              : (jsonDecode(
                          core.sealEntryKey(
                            vaultKey: vaultKey,
                            descriptorJson: jsonEncode(reference['descriptor']),
                            entryKey: dek,
                          ),
                        )
                        as Map)
                    .cast<String, Object?>(),
        );
        maybeNamed(envelope, 'entryDekByVaultKey');
        final opened = referenceSeals
            ? await entries.openEntryDek(
                entryKey: envelope,
                vaultKey: vaultKey,
                organizationId: at.organizationId,
                vaultId: at.vaultId,
                entryId: entryId,
              )
            : await ReferenceVaultKeyMaterial.openEntryDek(
                entryKey: envelope,
                vaultKey: vaultKey,
              );
        expect(exported(opened), dekBytes, reason: 'case $index');
      } finally {
        vaultKey.dispose();
        dek.dispose();
      }
    }
  }, timeout: timeout);

  test(
    'both paths reject a wrong Vault key, a tampered payload, a wrong purpose '
    'and changed descriptor coordinates; the core also rejects a wrong '
    'expected scope',
    () async {
      const entries = EntryV2CryptoService();
      const suites = SignatureSuiteService();
      for (var index = 0; index < 500; index++) {
        final at = coordinates();
        final entryId = uuid();
        final vaultKey = handle('vault-key', bytes(32));
        final otherVaultKey = handle('vault-key', bytes(32));
        final vdk = handle('vault-discovery-key', bytes(32));
        final messageBytes = bytes(32);
        final dek = handle('entry-key', bytes(32));
        final generated = core.generateVaultSigningKey(
          keyVersion: at.keyVersion,
        );
        final publication = SigningKeyPublication.fromJson(
          (jsonDecode(generated.publicationJson) as Map)
              .cast<String, Object?>(),
        );
        final signingKey = generated.takePrivateKey();
        try {
          Future<Map<String, dynamic>> seal(
            EnvelopePurpose purpose, {
            Uint8List? plaintext,
            core.SecretKeyHandle? key,
          }) async => copy(
            await ReferenceVaultKeyMaterial.sealUnderVaultKey(
              organizationId: at.organizationId,
              vaultId: at.vaultId,
              purpose: purpose,
              resourceRevision: at.resourceRevision,
              keyVersion: at.keyVersion,
              memberKeyGeneration: at.memberKeyGeneration,
              wrappingVaultKeyVersion: at.vaultKeyVersion,
              vaultKey: vaultKey,
              plaintext: plaintext,
              key: key,
            ),
          );
          final discovery = await seal(
            EnvelopePurpose.vaultDiscoveryKeyByVk,
            key: vdk,
          );
          final message = await seal(
            EnvelopePurpose.agentMessagePrivateByVk,
            plaintext: messageBytes,
          );
          final signing = await seal(
            EnvelopePurpose.manifestPrivateByVk,
            plaintext: vectors.exportKeyBytes(key: signingKey),
          );
          final entryKey = copy(
            await ReferenceVaultKeyMaterial.sealEntryKey(
              organizationId: at.organizationId,
              vaultId: at.vaultId,
              entryId: entryId,
              resourceRevision: at.resourceRevision,
              entryKeyVersion: at.keyVersion,
              memberKeyGeneration: at.memberKeyGeneration,
              vaultKeyVersion: at.vaultKeyVersion,
              vaultKey: vaultKey,
              entryDek: dek,
            ),
          );

          final openers =
              <
                String,
                (
                  Future<Object?> Function(
                    Map<String, dynamic> envelope,
                    core.SecretKeyHandle key, {
                    String? organizationId,
                    String? vaultId,
                    int? keyVersion,
                    String? expectedEntryId,
                  }),
                  Future<Object?> Function(
                    Map<String, dynamic> envelope,
                    core.SecretKeyHandle key,
                  ),
                  Map<String, dynamic>,
                )
              >{
                'discovery': (
                  (
                    envelope,
                    key, {
                    organizationId,
                    vaultId,
                    keyVersion,
                    expectedEntryId,
                  }) async => VaultCryptoService.openVaultDiscoveryKey(
                    envelope: envelope,
                    vaultKey: key,
                    organizationId: organizationId ?? at.organizationId,
                    vaultId: vaultId ?? at.vaultId,
                    vdkVersion: keyVersion ?? at.keyVersion,
                  ),
                  (envelope, key) =>
                      ReferenceVaultKeyMaterial.openDiscoveryKey(envelope, key),
                  discovery,
                ),
                'message': (
                  (
                    envelope,
                    key, {
                    organizationId,
                    vaultId,
                    keyVersion,
                    expectedEntryId,
                  }) => rotation.openCanonicalAgentMessagePrivateKey(
                    envelope,
                    key,
                    organizationId: organizationId ?? at.organizationId,
                    vaultId: vaultId ?? at.vaultId,
                    expectedKeyVersion: keyVersion ?? at.keyVersion,
                  ),
                  (envelope, key) =>
                      ReferenceVaultKeyMaterial.openVaultPrivateKey(
                        envelope,
                        key,
                        organizationId: at.organizationId,
                        vaultId: at.vaultId,
                        expectedKeyVersion: at.keyVersion,
                        expectedPurpose:
                            EnvelopePurpose.agentMessagePrivateByVk,
                      ),
                  message,
                ),
                'signing': (
                  (
                    envelope,
                    key, {
                    organizationId,
                    vaultId,
                    keyVersion,
                    expectedEntryId,
                  }) async {
                    final signer = VaultSigner.open(
                      suites: suites,
                      publication: keyVersion == null
                          ? publication
                          : SigningKeyPublication(
                              signatureSuiteId: publication.signatureSuiteId,
                              keyKind: publication.keyKind,
                              keyVersion: keyVersion,
                              publicKey: publication.publicKey,
                            ),
                      envelope: envelope,
                      vaultKey: key,
                      organizationId: organizationId ?? at.organizationId,
                      vaultId: vaultId ?? at.vaultId,
                    );
                    signer.dispose();
                    return null;
                  },
                  (envelope, key) async =>
                      ReferenceVaultKeyMaterial.openSigningKey(
                        publication: publication.toJson(),
                        plaintext:
                            await ReferenceVaultKeyMaterial.openVaultPrivateKey(
                              envelope,
                              key,
                              organizationId: at.organizationId,
                              vaultId: at.vaultId,
                              expectedKeyVersion: at.keyVersion,
                              expectedPurpose:
                                  EnvelopePurpose.manifestPrivateByVk,
                            ),
                      ),
                  signing,
                ),
                'entry': (
                  (
                    envelope,
                    key, {
                    organizationId,
                    vaultId,
                    keyVersion,
                    expectedEntryId,
                  }) => entries.openEntryDek(
                    entryKey: envelope,
                    vaultKey: key,
                    organizationId: organizationId ?? at.organizationId,
                    vaultId: vaultId ?? at.vaultId,
                    entryId: expectedEntryId ?? entryId,
                  ),
                  (envelope, key) => ReferenceVaultKeyMaterial.openEntryDek(
                    entryKey: envelope,
                    vaultKey: key,
                  ),
                  entryKey,
                ),
              };
          for (final MapEntry(key: family, value: opener) in openers.entries) {
            final (coreOpen, referenceOpen, envelope) = opener;
            Future<Object?> coreDefault(
              Map<String, dynamic> value,
              core.SecretKeyHandle key,
            ) => family == 'entry'
                ? coreOpen(value, key, expectedEntryId: entryId)
                : coreOpen(value, key);
            expect(
              await rejects(() => coreDefault(envelope, vaultKey)),
              isFalse,
              reason: '$family positive',
            );
            expect(
              await rejects(() => referenceOpen(envelope, vaultKey)),
              isFalse,
              reason: '$family reference positive',
            );
            for (final (label, value, key) in [
              ('wrong Vault key', envelope, otherVaultKey),
              ('tampered payload', tampered(envelope), vaultKey),
              ('wrong purpose', _withPurpose(envelope, family), vaultKey),
              (
                'changed coordinate',
                _withCoordinate(envelope, random, uuid),
                vaultKey,
              ),
            ]) {
              expect(
                await rejects(() => coreDefault(value, key)),
                isTrue,
                reason: '$family core: $label',
              );
              expect(
                await rejects(() => referenceOpen(value, key)),
                isTrue,
                reason: '$family reference: $label',
              );
            }
            final wrongExpected = [
              () => coreOpen(
                envelope,
                vaultKey,
                organizationId: uuid(),
                expectedEntryId: entryId,
              ),
              () => coreOpen(
                envelope,
                vaultKey,
                vaultId: uuid(),
                expectedEntryId: entryId,
              ),
              if (family != 'entry')
                () => coreOpen(
                  envelope,
                  vaultKey,
                  keyVersion: at.keyVersion == 1 ? 2 : at.keyVersion - 1,
                ),
              if (family == 'entry')
                () => coreOpen(envelope, vaultKey, expectedEntryId: uuid()),
            ];
            for (final open in wrongExpected) {
              expect(
                await rejects(open),
                isTrue,
                reason: '$family core: wrong expected scope',
              );
            }
          }
        } finally {
          for (final key in [vaultKey, otherVaultKey, vdk, dek, signingKey]) {
            key.dispose();
          }
        }
      }
    },
    timeout: timeout,
  );
}

Map<String, dynamic> _withPurpose(
  Map<String, dynamic> envelope,
  String family,
) {
  final value = (jsonDecode(jsonEncode(envelope)) as Map)
      .cast<String, dynamic>();
  (value['descriptor'] as Map)['purpose'] = switch (family) {
    'discovery' => EnvelopePurpose.agentMessagePrivateByVk.id,
    'message' => EnvelopePurpose.manifestPrivateByVk.id,
    'signing' => EnvelopePurpose.agentMessagePrivateByVk.id,
    _ => EnvelopePurpose.vaultDiscoveryKeyByVk.id,
  };
  return value;
}

/// Changes one authenticated descriptor coordinate, so AAD and KDF differ.
Map<String, dynamic> _withCoordinate(
  Map<String, dynamic> envelope,
  Random random,
  String Function() uuid,
) {
  final value = (jsonDecode(jsonEncode(envelope)) as Map)
      .cast<String, dynamic>();
  final descriptor = value['descriptor'] as Map;
  final binding = descriptor['binding'] as Map;
  switch (random.nextInt(5)) {
    case 0:
      descriptor['resourceRevision'] =
          '${int.parse(descriptor['resourceRevision'] as String) + 1}';
    case 1:
      descriptor['memberKeyGeneration'] =
          (descriptor['memberKeyGeneration'] as int) == 1
          ? 2
          : (descriptor['memberKeyGeneration'] as int) - 1;
    case 2:
      binding['wrappingVaultKeyVersion'] =
          (binding['wrappingVaultKeyVersion'] as int) == 1
          ? 2
          : (binding['wrappingVaultKeyVersion'] as int) - 1;
    case 3:
      descriptor['protocolVersion'] = 1;
    default:
      descriptor['cryptoSuiteId'] = 'palladin-vault-xchacha-v0';
  }
  return value;
}
