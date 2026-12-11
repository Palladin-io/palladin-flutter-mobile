import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_contract.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_suite.dart';
import 'package:mobile_palladin/core/crypto/key_wrapper/key_wrapper.dart'
    show WrapperSuite;
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:palladin_crypto/test_vectors.dart' as vectors;

import '../../support/vector_helpers.dart';
import 'reference/descriptor_envelope_reference.dart';

/// Differential gate: the core's role-aware descriptor-envelope pair against
/// the former generic path. Sealing is randomized, so every case is crossed:
/// the reference opens the pair's output and the pair opens the reference's.
void main() {
  const cases = 3000;
  final random = Random(6902);
  const suite = XChaChaVaultEnvelopeSuite();

  EnvelopeId id() => EnvelopeId.parse(_uuid(random));
  Uint8List bytes(int length) => Uint8List.fromList(
    List<int>.generate(length, (_) => random.nextInt(256)),
  );
  Uint8List nonZero32() {
    final value = bytes(32);
    value[0] |= 1;
    return value;
  }

  ({EnvelopeDescriptor descriptor, String rootKind}) descriptorFor(
    EnvelopePurpose purpose,
  ) {
    final organizationId = id();
    final vaultId = id();
    final common = (
      resourceRevision: 1 + random.nextInt(1 << 30),
      keyVersion: 1 + random.nextInt(1000),
      memberKeyGeneration: 1 + random.nextInt(1000),
    );
    EnvelopeScope entryScope({bool grant = false}) => EnvelopeScope(
      organizationId: organizationId,
      vaultId: vaultId,
      entryId: id(),
      grantOrRequestId: grant ? id() : null,
      agentId: grant ? id() : null,
    );
    EnvelopeDescriptor build(EnvelopeScope scope, EnvelopePurposeData data) =>
        EnvelopeDescriptor(
          purpose: purpose,
          scope: scope,
          resourceRevision: common.resourceRevision,
          keyVersion: common.keyVersion,
          memberKeyGeneration: common.memberKeyGeneration,
          purposeData: data,
        );
    final suiteId = random.nextBool()
        ? WrapperSuite.xwingV1
        : WrapperSuite.x25519SealedBoxV1;
    return switch (purpose) {
      EnvelopePurpose.memberVaultMetadata => (
        descriptor: build(
          EnvelopeScope(organizationId: organizationId, vaultId: vaultId),
          const NoPurposeData(),
        ),
        rootKind: 'vault-key',
      ),
      EnvelopePurpose.memberIndex => (
        descriptor: build(entryScope(), const NoPurposeData()),
        rootKind: 'entry-key',
      ),
      EnvelopePurpose.memberSecret => (
        descriptor: build(
          entryScope(),
          MemberSecretPurposeData(operation: 1 + random.nextInt(65535)),
        ),
        rootKind: 'entry-key',
      ),
      EnvelopePurpose.agentDiscovery => (
        descriptor: build(entryScope(), const NoPurposeData()),
        rootKind: 'vault-discovery-key',
      ),
      EnvelopePurpose.reason => (
        descriptor: build(
          entryScope(grant: true),
          ReasonPurposeData(
            wrapperSuite: suiteId,
            agentMessageKeyVersion: 1 + random.nextInt(1000),
            recipientFingerprint: nonZero32(),
            methods: 1 + random.nextInt(7),
          ),
        ),
        rootKind: 'reason-key',
      ),
      EnvelopePurpose.grant => () {
        final expires = random.nextBool();
        return (
          descriptor: build(
            entryScope(grant: true),
            GrantPurposeData(
              entryRevision: 1 + random.nextInt(1 << 30),
              wrapperSuite: suiteId,
              recipientKeyVersion: 1 + random.nextInt(1000),
              recipientFingerprint: nonZero32(),
              methods: 1 + random.nextInt(7),
              deliveryPolicy: random.nextInt(3),
              fieldSetCommitment: bytes(32),
              expiresAtSeconds: expires ? random.nextInt(1 << 31) : null,
              expiresAtNanoseconds: expires ? random.nextInt(1000000000) : null,
              remainingUses: random.nextBool()
                  ? null
                  : 1 + random.nextInt(1000),
            ),
          ),
          rootKind: 'entry-key',
        );
      }(),
      _ => throw StateError('not a data purpose: $purpose'),
    };
  }

  const dataPurposes = [
    EnvelopePurpose.memberVaultMetadata,
    EnvelopePurpose.memberIndex,
    EnvelopePurpose.memberSecret,
    EnvelopePurpose.agentDiscovery,
    EnvelopePurpose.reason,
    EnvelopePurpose.grant,
  ];

  test(
    'the core pair and the generic path open each other ($cases cases)',
    () async {
      var crossed = 0;
      for (var index = 0; index < cases; index++) {
        final purpose = dataPurposes[index % dataPurposes.length];
        final (:descriptor, :rootKind) = descriptorFor(purpose);
        final root = testKeyFrom(rootKind, bytes(32));
        final plaintext = bytes(random.nextInt(512));
        try {
          final sealed = await suite.seal(
            descriptor: descriptor,
            rootKey: root,
            plaintext: plaintext,
          );
          expect(
            ReferenceDescriptorEnvelope.open(descriptor, root, sealed.bytes),
            plaintext,
            reason: '$index pair→reference',
          );
          final reference = ReferenceDescriptorEnvelope.seal(
            descriptor,
            root,
            plaintext,
          );
          expect(
            await suite.open(
              descriptor: descriptor,
              rootKey: root,
              payload: EncodedSuitePayload.fromBytes(reference),
            ),
            plaintext,
            reason: '$index reference→pair',
          );
          crossed++;
        } finally {
          root.dispose();
        }
      }
      expect(crossed, cases);
    },
  );

  test('another descriptor binding does not open a pair envelope', () async {
    final (:descriptor, :rootKind) = descriptorFor(
      EnvelopePurpose.memberSecret,
    );
    final root = testKeyFrom(rootKind, bytes(32));
    final sealed = await suite.seal(
      descriptor: descriptor,
      rootKey: root,
      plaintext: Uint8List.fromList([1, 2, 3]),
    );
    final moved = EnvelopeDescriptor(
      purpose: descriptor.purpose,
      scope: descriptor.scope,
      resourceRevision: descriptor.resourceRevision + 1,
      keyVersion: descriptor.keyVersion,
      memberKeyGeneration: descriptor.memberKeyGeneration,
      purposeData: descriptor.purposeData,
    );
    await expectLater(
      suite.open(descriptor: moved, rootKey: root, payload: sealed),
      throwsA(isA<EnvelopeException>()),
    );
    root.dispose();
  });

  test('a root of another role neither seals nor opens', () async {
    final (:descriptor, rootKind: _) = descriptorFor(
      EnvelopePurpose.memberIndex,
    );
    final entryKey = testKeyFrom('entry-key', bytes(32));
    final sealed = await suite.seal(
      descriptor: descriptor,
      rootKey: entryKey,
      plaintext: Uint8List.fromList([4]),
    );
    for (final kind in ['vault-key', 'vault-discovery-key', 'reason-key']) {
      final other = testKeyFrom(kind, exportedBytes(entryKey));
      await expectLater(
        suite.open(descriptor: descriptor, rootKey: other, payload: sealed),
        throwsA(isA<EnvelopeException>()),
        reason: kind,
      );
      await expectLater(
        suite.seal(
          descriptor: descriptor,
          rootKey: other,
          plaintext: Uint8List.fromList([4]),
        ),
        throwsA(isA<EnvelopeException>()),
        reason: kind,
      );
      other.dispose();
    }
    entryKey.dispose();
  });

  test('key-carrying purposes never open or seal as data', () async {
    final vaultKey = testKeyFrom('vault-key', bytes(32));
    for (final purpose in [
      EnvelopePurpose.vaultDiscoveryKeyByVk,
      EnvelopePurpose.agentMessagePrivateByVk,
      EnvelopePurpose.manifestPrivateByVk,
      EnvelopePurpose.entryDekByVk,
    ]) {
      final descriptor = EnvelopeDescriptor(
        purpose: purpose,
        scope: EnvelopeScope(
          organizationId: id(),
          vaultId: id(),
          entryId: purpose == EnvelopePurpose.entryDekByVk ? id() : null,
        ),
        resourceRevision: 1,
        keyVersion: 1,
        memberKeyGeneration: 1,
        purposeData: const WrappingPurposeData(wrappingVaultKeyVersion: 1),
      );
      final reference = ReferenceDescriptorEnvelope.seal(
        descriptor,
        vaultKey,
        bytes(32),
      );
      await expectLater(
        suite.open(
          descriptor: descriptor,
          rootKey: vaultKey,
          payload: EncodedSuitePayload.fromBytes(reference),
        ),
        throwsA(isA<EnvelopeException>()),
        reason: '$purpose open',
      );
      await expectLater(
        suite.seal(
          descriptor: descriptor,
          rootKey: vaultKey,
          plaintext: bytes(32),
        ),
        throwsA(isA<EnvelopeException>()),
        reason: '$purpose seal',
      );
    }
    vaultKey.dispose();
  });
}

Uint8List exportedBytes(core.SecretKeyHandle key) =>
    vectors.exportKeyBytes(key: key);

String _uuid(Random random) {
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}
