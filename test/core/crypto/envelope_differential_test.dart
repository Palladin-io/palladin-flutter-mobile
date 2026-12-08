// Removal gate for the Dart Vault protocol 2 envelope encoders and XChaCha
// suite: the frozen Dart implementation and the Rust core must agree.
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_contract.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_suite.dart';
import 'package:mobile_palladin/core/crypto/key_wrapper/key_wrapper.dart'
    show WrapperSuite;

import 'reference/dart_envelope_contract.dart' as old;
import 'reference/dart_envelope_suite.dart' as old_suite;

const _cases = 10000;
final _random = Random(6905);

Uint8List _bytes(int length) =>
    Uint8List.fromList(List.generate(length, (_) => _random.nextInt(256)));

String _uuid() {
  final bytes = _bytes(16);
  bytes[6] = (bytes[6] & 0x0f) | (0x40 + 0x30 * _random.nextInt(2));
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  final text =
      '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  return _random.nextInt(8) == 0 ? text.toUpperCase() : text;
}

int _u32() => 1 + _random.nextInt(0xfffffffe);

/// The same descriptor in both implementations, for a random purpose.
(EnvelopeDescriptor, old.EnvelopeDescriptor) _descriptors() {
  final purpose = EnvelopePurpose.values[_random.nextInt(10)];
  final ids = (
    organization: _uuid(),
    vault: _uuid(),
    entry: _uuid(),
    grant: _uuid(),
    agent: _uuid(),
  );
  final hasEntry = switch (purpose) {
    EnvelopePurpose.memberIndex ||
    EnvelopePurpose.memberSecret ||
    EnvelopePurpose.agentDiscovery ||
    EnvelopePurpose.entryDekByVk ||
    EnvelopePurpose.reason ||
    EnvelopePurpose.grant => true,
    _ => false,
  };
  final hasGrant =
      purpose == EnvelopePurpose.reason || purpose == EnvelopePurpose.grant;
  final revision = 1 + _random.nextInt(1 << 31) * (1 << 20);
  final keyVersion = _u32();
  final generation = _random.nextBool() ? _u32() : null;
  final fingerprint = _bytes(32)..[0] |= 1;
  final commitment = _bytes(32);
  final methods = 1 + _random.nextInt(0xfffe);
  final operation = 1 + _random.nextInt(0xfffe);
  final wrapping = _u32();
  final suite = WrapperSuite.values[_random.nextInt(2)];
  final entryRevision = 1 + _random.nextInt(1 << 31) * (1 << 20);
  final policy = _random.nextInt(3);
  final hasExpiry = _random.nextBool();
  final seconds = _random.nextInt(1 << 31) * (_random.nextBool() ? 1 : -1);
  final nanos = _random.nextInt(1000000000);
  final uses = _random.nextBool() ? _u32() : null;

  EnvelopePurposeData data() => switch (purpose) {
    EnvelopePurpose.memberSecret => MemberSecretPurposeData(
      operation: operation,
    ),
    EnvelopePurpose.entryDekByVk ||
    EnvelopePurpose.vaultDiscoveryKeyByVk ||
    EnvelopePurpose.agentMessagePrivateByVk ||
    EnvelopePurpose.manifestPrivateByVk => WrappingPurposeData(
      wrappingVaultKeyVersion: wrapping,
    ),
    EnvelopePurpose.reason => ReasonPurposeData(
      wrapperSuite: suite,
      agentMessageKeyVersion: keyVersion,
      recipientFingerprint: fingerprint,
      methods: methods,
    ),
    EnvelopePurpose.grant => GrantPurposeData(
      entryRevision: entryRevision,
      wrapperSuite: suite,
      recipientKeyVersion: keyVersion,
      recipientFingerprint: fingerprint,
      methods: methods,
      deliveryPolicy: policy,
      fieldSetCommitment: commitment,
      expiresAtSeconds: hasExpiry ? seconds : null,
      expiresAtNanoseconds: hasExpiry ? nanos : null,
      remainingUses: uses,
    ),
    _ => const NoPurposeData(),
  };

  old.EnvelopePurposeData oldData() => switch (purpose) {
    EnvelopePurpose.memberSecret => old.MemberSecretPurposeData(
      operation: operation,
    ),
    EnvelopePurpose.entryDekByVk ||
    EnvelopePurpose.vaultDiscoveryKeyByVk ||
    EnvelopePurpose.agentMessagePrivateByVk ||
    EnvelopePurpose.manifestPrivateByVk => old.WrappingPurposeData(
      wrappingVaultKeyVersion: wrapping,
    ),
    EnvelopePurpose.reason => old.ReasonPurposeData(
      wrapperSuite: suite,
      agentMessageKeyVersion: keyVersion,
      recipientFingerprint: fingerprint,
      methods: methods,
    ),
    EnvelopePurpose.grant => old.GrantPurposeData(
      entryRevision: entryRevision,
      wrapperSuite: suite,
      recipientKeyVersion: keyVersion,
      recipientFingerprint: fingerprint,
      methods: methods,
      deliveryPolicy: policy,
      fieldSetCommitment: commitment,
      expiresAtSeconds: hasExpiry ? seconds : null,
      expiresAtNanoseconds: hasExpiry ? nanos : null,
      remainingUses: uses,
    ),
    _ => const old.NoPurposeData(),
  };

  final current = EnvelopeDescriptor(
    purpose: purpose,
    scope: EnvelopeScope(
      organizationId: EnvelopeId.parse(ids.organization),
      vaultId: EnvelopeId.parse(ids.vault),
      entryId: hasEntry ? EnvelopeId.parse(ids.entry) : null,
      grantOrRequestId: hasGrant ? EnvelopeId.parse(ids.grant) : null,
      agentId: hasGrant ? EnvelopeId.parse(ids.agent) : null,
    ),
    resourceRevision: revision,
    keyVersion: keyVersion,
    memberKeyGeneration: generation,
    purposeData: data(),
  );
  final reference = old.EnvelopeDescriptor(
    purpose: old.EnvelopePurpose.values[purpose.index],
    scope: old.EnvelopeScope(
      organizationId: old.EnvelopeId.parse(ids.organization),
      vaultId: old.EnvelopeId.parse(ids.vault),
      entryId: hasEntry ? old.EnvelopeId.parse(ids.entry) : null,
      grantOrRequestId: hasGrant ? old.EnvelopeId.parse(ids.grant) : null,
      agentId: hasGrant ? old.EnvelopeId.parse(ids.agent) : null,
    ),
    resourceRevision: revision,
    keyVersion: keyVersion,
    memberKeyGeneration: generation,
    purposeData: oldData(),
  );
  return (current, reference);
}

void main() {
  const suite = XChaChaVaultEnvelopeSuite();
  final reference = old_suite.XChaChaVaultEnvelopeSuite();

  test('AAD, KDF info, subkeys and nonce-fixed payloads are identical; '
      'payloads open across implementations', () async {
    for (var i = 0; i < _cases; i++) {
      final (current, oldDescriptor) = _descriptors();
      expect(current.encodeAad(), oldDescriptor.encodeAad());
      expect(current.encodeKdfInfo(), oldDescriptor.encodeKdfInfo());
      final root = _bytes(32);
      expect(
        suite.deriveSubkey(rootKey: root, descriptor: current),
        reference.deriveSubkey(rootKey: root, descriptor: oldDescriptor),
      );
      final plaintext = _bytes(_random.nextInt(300));
      final nonce = _bytes(24);
      final sealed = await suite.seal(
        descriptor: current,
        rootKey: root,
        plaintext: plaintext,
        nonce: nonce,
      );
      final oldSealed = await reference.seal(
        descriptor: oldDescriptor,
        rootKey: root,
        plaintext: plaintext,
        nonce: nonce,
      );
      expect(sealed.bytes, oldSealed.bytes);
      final fresh = await suite.seal(
        descriptor: current,
        rootKey: root,
        plaintext: plaintext,
      );
      expect(
        await reference.open(
          descriptor: oldDescriptor,
          rootKey: root,
          payload: old_suite.EncodedSuitePayload.fromBytes(fresh.bytes),
        ),
        plaintext,
      );
      final tampered = Uint8List.fromList(fresh.bytes)
        ..[_random.nextInt(fresh.bytes.length)] ^= 1;
      Object? newError;
      Object? oldError;
      try {
        await suite.open(
          descriptor: current,
          rootKey: root,
          payload: EncodedSuitePayload.fromBytes(tampered),
        );
      } on EnvelopeException catch (error) {
        newError = error.kind.name;
      }
      try {
        await reference.open(
          descriptor: oldDescriptor,
          rootKey: root,
          payload: old_suite.EncodedSuitePayload.fromBytes(tampered),
        );
      } on old.EnvelopeException catch (error) {
        oldError = error.kind.name;
      }
      expect(newError, oldError);
      expect(newError, 'authenticationFailed');
    }
  });

  test('field-set commitments agree on valid and invalid id lists', () {
    const alphabet =
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._:-';
    String id() => String.fromCharCodes(
      List.generate(
        1 + _random.nextInt(_random.nextInt(10) == 0 ? 140 : 20),
        (_) => _random.nextInt(20) == 0
            ? 0x20 + _random.nextInt(95)
            : alphabet.codeUnitAt(_random.nextInt(alphabet.length)),
      ),
    );
    String outcome(Object? Function() call) {
      try {
        return '${call()}';
      } on EnvelopeException catch (error) {
        return error.kind.name;
      } on old.EnvelopeException catch (error) {
        return error.kind.name;
      }
    }

    for (var i = 0; i < _cases; i++) {
      final ids = List.generate(1 + _random.nextInt(6), (_) => id());
      if (_random.nextInt(10) == 0) ids.add(ids.first);
      expect(
        outcome(() => computeFieldSetCommitment(ids)),
        outcome(() => old.computeFieldSetCommitment(ids)),
        reason: '$ids',
      );
    }
  });
}
