import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_aad.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_bytes.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_envelope_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_fingerprint.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_kdf.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_signature_service.dart';
import 'package:palladin_crypto/test_vectors.dart' as vectors;

import '../../../../support/vector_helpers.dart';

const _pinnedManifestSha256 =
    'b3cbd9bee6a663789fae4047931e411abb3ad0c15fa2204a747be6c09b54fd9e';

final _fixtureRoot = Directory('test/fixtures/vault_protocol_2');

Map<String, dynamic> _fixture(Directory root, String path) =>
    (jsonDecode(File('${root.path}/$path').readAsStringSync()) as Map)
        .cast<String, dynamic>();

Map<String, Object?> _objectMap(Object? value) =>
    (value as Map).cast<String, Object?>();

VaultAadProfile _profile(String value) => switch (value) {
  'member-vault-metadata' => VaultAadProfile.memberVaultMetadata,
  'member-index' => VaultAadProfile.memberIndex,
  'member-secret' => VaultAadProfile.memberSecret,
  'agent-discovery' => VaultAadProfile.agentDiscovery,
  'entry-key-wrapper' => VaultAadProfile.entryKeyWrapper,
  'vault-private-key' => VaultAadProfile.vaultPrivateKey,
  'vault-discovery-key' => VaultAadProfile.vaultDiscoveryKey,
  'encrypted-reason' => VaultAadProfile.encryptedReason,
  'grant-payload' => VaultAadProfile.grantPayload,
  _ => throw FormatException('unsupported fixture profile: $value'),
};

VaultKdfPurpose _purpose(String value) => switch (value) {
  'member-vault-metadata' => VaultKdfPurpose.memberVaultMetadata,
  'member-index' => VaultKdfPurpose.memberIndex,
  'member-secret' => VaultKdfPurpose.memberSecret,
  'agent-discovery' => VaultKdfPurpose.agentDiscovery,
  'encrypted-asset' => VaultKdfPurpose.encryptedAsset,
  _ => throw FormatException('unsupported fixture purpose: $value'),
};

VaultPublicKeyKind _keyKind(int value) => switch (value) {
  1 => VaultPublicKeyKind.agentEncryption,
  2 => VaultPublicKeyKind.agentSigning,
  3 => VaultPublicKeyKind.vaultSigning,
  4 => VaultPublicKeyKind.vaultAgentMessage,
  5 => VaultPublicKeyKind.memberEncryption,
  _ => throw FormatException('unsupported fixture key kind: $value'),
};

VaultEnvelopeExpectations _expectations(Map<String, Object?> envelope) {
  final header = _objectMap(envelope['header']);
  return VaultEnvelopeExpectations(
    aadContext: envelope,
    minimumMemberKeyGeneration: header['memberKeyGeneration']! as int,
  );
}

void main() {
  final isCi = Platform.environment['CI'] == 'true';
  final root = _fixtureRoot;
  if (!File('${root.path}/manifest.json').existsSync()) {
    test(
      'vendored Vault protocol 2 fixtures are present',
      () => fail(
        'Vendored fixtures are missing from ${root.path}. Restore the tracked '
        'test fixture directory before running the suite.',
      ),
      skip: isCi ? false : 'Vendored protocol fixtures are missing.',
    );
    return;
  }

  final aad = _fixture(root, 'vectors/aad.json');
  final keyDerivation = _fixture(root, 'vectors/key-derivation.json');
  final envelopes = _fixture(root, 'vectors/envelopes.json');
  final rotation = _fixture(root, 'vectors/rotation.json');
  final signatures = _fixture(root, 'vectors/signatures.json');
  final negatives = _fixture(root, 'negative/corruption.json');

  late VaultProtocolEnvelopeService envelopeService;
  late VaultProtocolSignatureService signatureService;
  setUpAll(() {
    envelopeService = const VaultProtocolEnvelopeService();
    signatureService = const VaultProtocolSignatureService();
  });

  test('pins the vendored fixture manifest', () {
    final bytes = File('${root.path}/manifest.json').readAsBytesSync();
    expect(sha256.convert(bytes).toString(), _pinnedManifestSha256);
    final manifest = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    for (final raw in manifest['files']! as List) {
      final pinned = _objectMap(raw);
      final fixtureBytes = File(
        '${root.path}/${pinned['path']}',
      ).readAsBytesSync();
      expect(
        sha256.convert(fixtureBytes).toString(),
        pinned['sha256'],
        reason: pinned['path']! as String,
      );
    }
  });

  for (final raw in aad['vectors']! as List) {
    final vector = _objectMap(raw);
    test('encodes ${vector['id']} AAD byte-for-byte', () {
      final allAead = [
        ...envelopes['aeadVectors']! as List,
        ...rotation['pendingAeadVectors']! as List,
      ];
      final source = allAead
          .map(_objectMap)
          .firstWhere((item) => item['id'] == vector['id']);
      final encoded = encodeVaultAad(
        _profile(vector['profile']! as String),
        _objectMap(source['envelope']),
      );
      expect(VaultProtocolBytes.hexEncode(encoded), vector['aadHex']);
    });
  }

  for (final raw in keyDerivation['hkdfVectors']! as List) {
    final vector = _objectMap(raw);
    test('derives ${vector['purpose']} projection key byte-for-byte', () {
      final baseKey = _key(vector['baseKeyHex']! as String);
      final derived = deriveVaultProjectionKey(
        baseKey,
        VaultKdfContext(
          purpose: _purpose(vector['purpose']! as String),
          resourceKind: vector['resourceKind'] == 'vault' ? 1 : 2,
          organizationId: vector['organizationId']! as String,
          vaultId: vector['vaultId']! as String,
          entryId: vector['entryId'] as String?,
          keyVersion: vector['keyVersion']! as int,
          memberKeyGeneration: vector['memberKeyGeneration']! as int,
        ),
      );
      expect(derived.kind, 'vault-key');
      expect(
        VaultProtocolBytes.hexEncode(vectors.exportKeyBytes(key: derived)),
        vector['outputHex'],
      );
      derived.dispose();
      baseKey.dispose();
    });
  }

  for (final raw in keyDerivation['fingerprintVectors']! as List) {
    final vector = _objectMap(raw);
    test('derives ${vector['name']} fingerprint byte-for-byte', () {
      final fingerprint = vaultPublicKeyFingerprint(
        _keyKind(vector['keyKind']! as int),
        VaultProtocolBytes.hex(vector['publicKeyHex']! as String),
      );
      expect(
        VaultProtocolBytes.hexEncode(fingerprint),
        vector['fingerprintHex'],
      );
      fingerprint.fillRange(0, fingerprint.length, 0);
    });
  }

  final positiveAead = [
    ...envelopes['aeadVectors']! as List,
    ...rotation['pendingAeadVectors']! as List,
  ].map(_objectMap).toList();
  for (final vector in positiveAead) {
    test('decrypts authenticated ${vector['id']} envelope', () async {
      final envelope = _objectMap(vector['envelope']);
      final profile = vector['aadProfile']! as String;
      final key = _key(vector['decryptionKeyHex']! as String, profile);
      final wrappedKind = _wrappedKeyKind(profile, envelope);
      if (wrappedKind != null) {
        final opened = await envelopeService.decryptKey(
          profile: _profile(profile),
          envelope: envelope,
          key: key,
          expected: _expectations(envelope),
          kind: wrappedKind,
        );
        expect(opened.kind, wrappedKind);
        expect(
          VaultProtocolBytes.hexEncode(vectors.exportKeyBytes(key: opened)),
          vector['plaintextHex'],
        );
        opened.dispose();
        await expectLater(
          envelopeService.decrypt(
            profile: _profile(profile),
            envelope: envelope,
            key: key,
            expected: _expectations(envelope),
          ),
          throwsFormatException,
        );
        return;
      }
      final plaintext = await envelopeService.decrypt(
        profile: _profile(profile),
        envelope: envelope,
        key: key,
        expected: _expectations(envelope),
      );
      expect(VaultProtocolBytes.hexEncode(plaintext), vector['plaintextHex']);
      plaintext.fillRange(0, plaintext.length, 0);
    });
  }

  for (final raw in signatures['vectors']! as List) {
    final vector = _objectMap(raw);
    test('verifies canonical ${vector['id']} signature', () async {
      final unsigned = vector['unsignedObject']!;
      expect(
        canonicalizeVaultJson(unsigned),
        vector['canonicalUnsignedObject'],
      );
      expect(
        VaultProtocolBytes.hexEncode(
          vaultSignatureInput(vector['domainPrefixAscii']! as String, unsigned),
        ),
        vector['signatureInputHex'],
      );
      final signed = _objectMap(vector['signedObject']);
      final encoded = signed['signature'] ?? signed['agentSignature'];
      expect(
        await signatureService.verify(
          domainPrefix: vector['domainPrefixAscii']! as String,
          unsignedObject: unsigned,
          signature: encoded! as String,
          publicKey: VaultProtocolBytes.hex(vector['publicKeyHex']! as String),
        ),
        isTrue,
      );
    });
  }

  test(
    'rejects every concrete AEAD corruption and substitution vector',
    () async {
      final byId = {for (final vector in positiveAead) vector['id']: vector};
      for (final raw in negatives['cases']! as List) {
        final negative = _objectMap(raw);
        if ({
          'invalid-vault-manifest-signature',
          'sealed-box-wrong-recipient',
        }.contains(negative['id'])) {
          continue;
        }
        final source = byId[negative['sourceVector']]!;
        final target = negative['targetVector'] == null
            ? source
            : byId[negative['targetVector']]!;
        final envelope = _objectMap(negative['envelope']);
        final keyHex =
            negative['decryptionKeyHex'] as String? ??
            source['decryptionKeyHex']! as String;
        await expectLater(
          () => envelopeService.decrypt(
            profile: _profile(source['aadProfile']! as String),
            envelope: envelope,
            key: _key(keyHex, source['aadProfile']! as String),
            expected: _expectations(_objectMap(target['envelope'])),
          ),
          throwsA(anything),
          reason: negative['id']! as String,
        );
      }
    },
  );

  test('rejects invalid signature', () async {
    final cases = (negatives['cases']! as List).map(_objectMap).toList();
    final invalidSignature = cases.firstWhere(
      (item) => item['id'] == 'invalid-vault-manifest-signature',
    );
    final signatureVector = (signatures['vectors']! as List)
        .map(_objectMap)
        .firstWhere((item) => item['id'] == invalidSignature['sourceVector']);
    final signed = _objectMap(invalidSignature['signedObject']);
    final signature = signed.remove('signature')! as String;
    expect(
      await signatureService.verify(
        domainPrefix: signatureVector['domainPrefixAscii']! as String,
        unsignedObject: signed,
        signature: signature,
        publicKey: VaultProtocolBytes.hex(
          signatureVector['publicKeyHex']! as String,
        ),
      ),
      isFalse,
    );
  });

  test(
    'fails closed before crypto on versions, bounds, and stale generation',
    () async {
      final source = positiveAead.first;
      final envelope = _objectMap(source['envelope']);
      final header = _objectMap(envelope['header']);
      for (final patch in [
        {'protocolVersion': 1},
        {'algorithmSuite': 99},
      ]) {
        final changed = <String, Object?>{
          ...envelope,
          'header': <String, Object?>{...header, ...patch},
        };
        await expectLater(
          envelopeService.decrypt(
            profile: _profile(source['aadProfile']! as String),
            envelope: changed,
            key: testVaultKey(0),
            expected: _expectations(envelope),
          ),
          throwsA(anything),
        );
      }
      await expectLater(
        envelopeService.decrypt(
          profile: _profile(source['aadProfile']! as String),
          envelope: envelope,
          key: testVaultKey(0),
          expected: VaultEnvelopeExpectations(
            aadContext: envelope,
            minimumMemberKeyGeneration:
                (header['memberKeyGeneration']! as int) + 1,
          ),
        ),
        throwsA(isA<FormatException>()),
      );
    },
  );

  test('canonical bytes reject aliases and non-NFC/non-scalar text', () {
    expect(
      () => VaultProtocolBytes.base64UrlDecode('AA=='),
      throwsFormatException,
    );
    expect(
      () => VaultProtocolBytes.utf8Encode('e\u0301'),
      throwsFormatException,
    );
    expect(
      () => VaultProtocolBytes.utf8Encode(String.fromCharCode(0xd800)),
      throwsFormatException,
    );
    final publicKey = Uint8List.fromList(List<int>.generate(32, (i) => i));
    final padded = base64.encode(publicKey);
    expect(
      VaultProtocolBytes.base64Decode(padded, maximumBytes: 32),
      publicKey,
    );
    expect(
      () => VaultProtocolBytes.base64Decode(
        padded.replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', ''),
        maximumBytes: 32,
      ),
      throwsFormatException,
    );
    expect(canonicalizeVaultJson({'value': '🔐'}), '{"value":"🔐"}');
    expect(
      () => vaultSignatureInput('PLDNV2SIG:UNKNOWN:', const {}),
      throwsFormatException,
    );
  });
}

/// The encrypted reason is sealed under its ReasonDEK; every other envelope
/// under a Vault-held key.
/// Key-carrying profiles open only as handles, never as plaintext bytes.
String? _wrappedKeyKind(String profile, Map<String, Object?> envelope) =>
    switch (profile) {
      'entry-key-wrapper' => 'entry-key',
      'vault-discovery-key' => 'vault-discovery-key',
      'vault-private-key' => switch (envelope['privateKeyKind']) {
        1 => 'vault-agent-message-private-key',
        2 => 'signing-private-key',
        _ => throw const FormatException('unknown fixture private key kind'),
      },
      _ => null,
    };

core.SecretKeyHandle _key(String hex, [String profile = '']) => testKeyFrom(
  profile == 'encrypted-reason' ? 'reason-key' : 'vault-key',
  VaultProtocolBytes.hex(hex),
);
