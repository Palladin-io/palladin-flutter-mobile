// Removal gate for the Dart recipient key wrapper (legacy sealed-box open and
// context checks): the frozen Dart implementation and the Rust core agree.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_contract.dart';
import 'package:mobile_palladin/core/crypto/key_wrapper/key_wrapper.dart';
import 'package:mobile_palladin/core/crypto/recipient_key_wrapper.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import 'reference/dart_recipient_key_wrapper.dart' as old;

const _cases = 10000;
final _random = Random(6909);

Uint8List _bytes(int length) =>
    Uint8List.fromList(List.generate(length, (_) => _random.nextInt(256)));

String _uuid() {
  final b = _bytes(16);
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final hex = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// One context description shared by both implementations.
({
  WrapperPurpose purpose,
  Map<String, String?> scope,
  int revision,
  int wrappedVersion,
  int? generation,
  int keyKind,
  int keyVersion,
  Uint8List? parent,
})
_context() {
  final purpose = WrapperPurpose.values[_random.nextInt(6)];
  final (entry, grant, agent, member) = switch (purpose) {
    WrapperPurpose.memberVaultKey => (false, false, false, true),
    WrapperPurpose.agentVdk => (false, false, true, false),
    WrapperPurpose.agentVaultKey => (false, true, true, false),
    _ => (true, true, true, false),
  };
  final keyKind = switch (purpose) {
    WrapperPurpose.memberVaultKey => 5,
    WrapperPurpose.reasonDek => 4,
    _ => 1,
  };
  final generation = switch (purpose) {
    WrapperPurpose.memberVaultKey ||
    WrapperPurpose.reasonDek ||
    WrapperPurpose.grantDek => 1 + _random.nextInt(1000),
    _ => null,
  };
  final parent =
      purpose == WrapperPurpose.reasonDek ||
          purpose == WrapperPurpose.grantDek ||
          purpose == WrapperPurpose.scriptExecutionDek
      ? _bytes(32)
      : null;
  return (
    purpose: purpose,
    scope: {
      'organizationId': _uuid(),
      'vaultId': _uuid(),
      'entryId': entry ? _uuid() : null,
      'grantOrRequestId': grant ? _uuid() : null,
      'agentId': agent ? _uuid() : null,
      'memberId': member ? _uuid() : null,
    },
    revision: 1 + _random.nextInt(1 << 30),
    wrappedVersion: 1 + _random.nextInt(1000),
    generation: generation,
    keyKind: keyKind,
    keyVersion: 1 + _random.nextInt(1000),
    parent: parent,
  );
}

EnvelopeId? _id(String? value) =>
    value == null ? null : EnvelopeId.parse(value);

void main() {
  test('legacy sealed-box and X-Wing packages open alike, tampering fails '
      'alike', () async {
    var opened = 0;
    for (var i = 0; i < _cases; i++) {
      final suite = i.isEven
          ? WrapperSuite.x25519SealedBoxV1
          : WrapperSuite.xwingV1;
      final c = _context();
      final secret = _bytes(32);
      final publicKey = memberPublicKeyFromPrivate(secret, suite: suite);
      final fingerprint = recipientFingerprint(suite, c.keyKind, publicKey);
      final scope = EnvelopeScope(
        organizationId: _id(c.scope['organizationId'])!,
        vaultId: _id(c.scope['vaultId'])!,
        entryId: _id(c.scope['entryId']),
        grantOrRequestId: _id(c.scope['grantOrRequestId']),
        agentId: _id(c.scope['agentId']),
        memberId: _id(c.scope['memberId']),
      );
      final context = WrapperContext(
        suiteId: suite,
        purpose: c.purpose,
        scope: scope,
        resourceRevision: c.revision,
        wrappedKeyVersion: c.wrappedVersion,
        memberKeyGeneration: c.generation,
        recipientKeyKind: c.keyKind,
        recipientKeyVersion: c.keyVersion,
        recipientFingerprint: fingerprint,
        parentDescriptorHash: c.parent,
      );
      final oldContext = old.WrapperContext(
        suiteId: suite,
        purpose: old.WrapperPurpose.values[c.purpose.index],
        scope: scope,
        resourceRevision: c.revision,
        wrappedKeyVersion: c.wrappedVersion,
        memberKeyGeneration: c.generation,
        recipientKeyKind: c.keyKind,
        recipientKeyVersion: c.keyVersion,
        recipientFingerprint: fingerprint,
        parentDescriptorHash: c.parent,
      );
      final key = _bytes(32);
      final Uint8List package;
      if (suite == WrapperSuite.xwingV1) {
        package = await RecipientKeyWrapper().seal(
          key: key,
          context: context,
          recipient: RecipientPublicKey(
            suite: suite,
            keyKind: RecipientKeyKind.tryParse(c.keyKind)!,
            keyVersion: c.keyVersion,
            publicKey: publicKey,
          ),
        );
      } else {
        // A pre-migration producer: PLDNX2K1 || key || SHA-256(PLDNX2CTX ||
        // context), sealed to the X25519 key.
        final encoded = const KeyWrapper().encodeContext(
          context.toDescriptor(),
        );
        package = core.boxSeal(
          plaintext: [
            ...ascii.encode('PLDNX2K1'),
            ...key,
            ...core.sha256(input: [...ascii.encode('PLDNX2CTX'), ...encoded]),
          ],
          recipientPublicKey: publicKey,
        );
      }
      final mutation = _random.nextInt(5);
      final wrapped = switch (mutation) {
        0 => Uint8List.fromList(
          package,
        )..[_random.nextInt(package.length)] ^= 1,
        _ => package,
      };
      final openWith = mutation == 1 ? _bytes(32) : secret;
      Future<String> run(Future<Uint8List> Function() open) async {
        try {
          return base64Encode(await open());
        } on EnvelopeException catch (error) {
          return error.kind.name;
        }
      }

      final newResult = await run(
        () => RecipientKeyWrapper().open(
          wrapped: wrapped,
          context: context,
          recipientSecretKey: openWith,
        ),
      );
      final oldResult = await run(
        () => old.RecipientKeyWrapper().open(
          wrapped: wrapped,
          context: oldContext,
          recipientSecretKey: openWith,
        ),
      );
      expect(newResult, oldResult, reason: '$suite $mutation');
      if (newResult == base64Encode(key)) opened++;
    }
    expect(opened, greaterThan(_cases ~/ 2));
  });
}
