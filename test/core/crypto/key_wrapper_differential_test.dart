// Removal gate for the Dart key-wrapper v1 protocol: the frozen Dart
// implementation and the Rust core must agree byte for byte and code for code.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/key_wrapper/key_wrapper.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import 'reference/dart_key_wrapper.dart' as old;

const _cases = 10000;
final _random = Random(6902);

// (id, scope bitmap, recipient kinds, generation rule, parent hash required)
// for registry purposes 1-9; purpose 10 postdates the frozen reference.
const _purposes = [
  (1, 35, [5], 'required', false),
  (2, 19, [1], 'optional', false),
  (3, 31, [4], 'optional', true),
  (4, 31, [1], 'optional', true),
  (5, 27, [1], 'forbidden', false),
  (6, 31, [1], 'forbidden', true),
  (7, 25, [1, 6], 'forbidden', true),
  (8, 33, [5], 'forbidden', false),
  (9, 33, [5], 'forbidden', false),
];
const _scopeFields = [
  ('organizationId', 1),
  ('vaultId', 2),
  ('entryId', 4),
  ('grantOrRequestId', 8),
  ('agentId', 16),
  ('memberId', 32),
];

Uint8List _bytes(int length) =>
    Uint8List.fromList(List.generate(length, (_) => _random.nextInt(256)));

String _b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

String _uuid() {
  final bytes = _bytes(16);
  bytes[6] = (bytes[6] & 0x0f) | 0x70;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// A valid descriptor plus recipient material for a random registered purpose.
({
  Map<String, dynamic> descriptor,
  WrapperSuite suite,
  int keyKind,
  int keyVersion,
  Uint8List publicKey,
  Uint8List privateKey,
})
_valid(WrapperSuite suite) {
  final (id, bitmap, kinds, generation, parent) =
      _purposes[_random.nextInt(_purposes.length)];
  final keyKind = kinds[_random.nextInt(kinds.length)];
  final keyVersion = 1 + _random.nextInt(1000);
  final privateKey = _bytes(32);
  final publicKey = memberPublicKeyFromPrivate(privateKey, suite: suite);
  final descriptor = <String, dynamic>{
    'protocolVersion': 2,
    'wrapperSuiteId': suite.wireValue,
    'purpose': id,
    'scope': {
      for (final (field, bit) in _scopeFields)
        if (bitmap & bit != 0) field: _uuid(),
    },
    'resourceRevision': '${1 + _random.nextInt(1 << 30)}',
    'wrappedKeyVersion': 1 + _random.nextInt(1000),
    if (generation == 'required' ||
        (generation == 'optional' && _random.nextBool()))
      'memberKeyGeneration': 1 + _random.nextInt(1000),
    'recipientKeyKind': keyKind,
    'recipientKeyVersion': keyVersion,
    'recipientFingerprint': _b64(
      recipientFingerprint(suite, keyKind, publicKey),
    ),
    if (parent) 'parentDescriptorHash': _b64(_bytes(32)),
  };
  return (
    descriptor: descriptor,
    suite: suite,
    keyKind: keyKind,
    keyVersion: keyVersion,
    publicKey: publicKey,
    privateKey: privateKey,
  );
}

/// One random contract violation (or none) applied to a valid descriptor.
Map<String, dynamic> _mutate(Map<String, dynamic> valid) {
  final descriptor = Map<String, dynamic>.from(valid)
    ..['scope'] = Map<String, dynamic>.from(valid['scope'] as Map);
  final scope = descriptor['scope'] as Map<String, dynamic>;
  switch (_random.nextInt(14)) {
    case 0:
      descriptor['protocolVersion'] = 1;
    case 1:
      descriptor['purpose'] = 11 + _random.nextInt(5);
    case 2:
      descriptor['wrapperSuiteId'] = 'palladin-unknown-v1';
    case 3:
      descriptor['resourceRevision'] = '0${descriptor['resourceRevision']}';
    case 4:
      descriptor['resourceRevision'] = 7;
    case 5:
      descriptor['wrappedKeyVersion'] = 0;
    case 6:
      descriptor['recipientKeyVersion'] = 1 << 33;
    case 7:
      descriptor['unexpected'] = true;
    case 8:
      scope.remove(scope.keys.first);
    case 9:
      scope[scope.keys.first] = 'NOT-A-UUID';
    case 10:
      descriptor['recipientKeyKind'] = 2;
    case 11:
      descriptor['recipientFingerprint'] = _b64(_bytes(31));
    case 12:
      if (descriptor.containsKey('memberKeyGeneration')) {
        descriptor.remove('memberKeyGeneration');
      } else {
        descriptor['memberKeyGeneration'] = 3;
      }
    case 13:
      break;
  }
  return descriptor;
}

String _outcome(Object? Function() call) {
  try {
    call();
    return 'ok';
  } on KeyWrapperException catch (error) {
    return error.error.code;
  } on old.KeyWrapperException catch (error) {
    return error.error.code;
  }
}

Future<String> _asyncOutcome(Future<Object?> Function() call) async {
  try {
    await call();
    return 'ok';
  } on KeyWrapperException catch (error) {
    return error.error.code;
  } on old.KeyWrapperException catch (error) {
    return error.error.code;
  } on KeyMigrationPendingException {
    return 'key-migration-pending';
  } on old.KeyMigrationPendingException {
    return 'key-migration-pending';
  }
}

void main() {
  const current = KeyWrapper();
  const reference = old.KeyWrapper();

  RecipientPublicKey recipient(
    WrapperSuite suite,
    int kind,
    int version,
    Uint8List key,
  ) => RecipientPublicKey(
    suite: suite,
    keyKind: RecipientKeyKind.tryParse(kind)!,
    keyVersion: version,
    publicKey: key,
  );

  old.RecipientPublicKey oldRecipient(
    WrapperSuite suite,
    int kind,
    int version,
    Uint8List key,
  ) => old.RecipientPublicKey(
    suite: old.WrapperSuite.parse(suite.wireValue),
    keyKind: old.RecipientKeyKind.tryParse(kind)!,
    keyVersion: version,
    publicKey: key,
  );

  test(
    'X-Wing seal: identical packages and context bytes; both open both',
    () async {
      for (var i = 0; i < _cases; i++) {
        final v = _valid(WrapperSuite.xwingV1);
        final key = _bytes(32);
        final randomness = _bytes(64);
        final newRecipient = recipient(
          v.suite,
          v.keyKind,
          v.keyVersion,
          v.publicKey,
        );
        final referenceRecipient = oldRecipient(
          v.suite,
          v.keyKind,
          v.keyVersion,
          v.publicKey,
        );
        final descriptor = KeyWrapperDescriptor.fromJson(v.descriptor);
        final oldDescriptor = old.KeyWrapperDescriptor.fromJson(v.descriptor);
        expect(
          current.encodeContext(descriptor),
          reference.encodeContext(oldDescriptor),
        );
        final sealed = await current.sealDerandomized(
          descriptor: descriptor,
          key: key,
          recipient: newRecipient,
          encapsulationRandomness: randomness,
        );
        expect(
          await reference.sealDerandomized(
            descriptor: oldDescriptor,
            key: key,
            recipient: referenceRecipient,
            encapsulationRandomness: randomness,
          ),
          sealed,
        );
        final fresh = await current.seal(
          descriptor: descriptor,
          key: key,
          recipient: newRecipient,
        );
        expect(
          await reference.open(
            descriptor: oldDescriptor,
            encodedPackage: fresh,
            recipient: referenceRecipient,
            recipientPrivateKey: v.privateKey,
          ),
          key,
        );
        final oldFresh = await reference.seal(
          descriptor: oldDescriptor,
          key: key,
          recipient: referenceRecipient,
        );
        expect(
          await current.open(
            descriptor: descriptor,
            encodedPackage: oldFresh,
            recipient: newRecipient,
            recipientPrivateKey: v.privateKey,
          ),
          key,
        );
      }
    },
  );

  test(
    'sealed box (read-only): both open legacy packages, neither seals',
    () async {
      for (var i = 0; i < 2000; i++) {
        final v = _valid(WrapperSuite.x25519SealedBoxV1);
        final key = _bytes(32);
        final descriptor = KeyWrapperDescriptor.fromJson(v.descriptor);
        final oldDescriptor = old.KeyWrapperDescriptor.fromJson(v.descriptor);
        final context = current.encodeContext(descriptor);
        expect(context, reference.encodeContext(oldDescriptor));
        // A legacy package exactly as the pre-v2 sealed-box producer wrote it.
        final hash = Uint8List.fromList(
          core.sha256(input: [...'PLDNX2CTX'.codeUnits, ...context]),
        );
        final legacy = _b64(
          core.boxSeal(
            plaintext: [...'PLDNX2K1'.codeUnits, ...key, ...hash],
            recipientPublicKey: v.publicKey,
          ),
        );
        final newRecipient = recipient(
          v.suite,
          v.keyKind,
          v.keyVersion,
          v.publicKey,
        );
        final referenceRecipient = oldRecipient(
          v.suite,
          v.keyKind,
          v.keyVersion,
          v.publicKey,
        );
        final newOpen = await _asyncOutcome(
          () => current.open(
            descriptor: descriptor,
            encodedPackage: legacy,
            recipient: newRecipient,
            recipientPrivateKey: v.privateKey,
          ),
        );
        final oldOpen = await _asyncOutcome(
          () => reference.open(
            descriptor: oldDescriptor,
            encodedPackage: legacy,
            recipient: referenceRecipient,
            recipientPrivateKey: v.privateKey,
          ),
        );
        expect(newOpen, oldOpen);
        expect(
          await _asyncOutcome(
            () => current.seal(
              descriptor: descriptor,
              key: key,
              recipient: newRecipient,
            ),
          ),
          await _asyncOutcome(
            () => reference.seal(
              descriptor: oldDescriptor,
              key: key,
              recipient: referenceRecipient,
            ),
          ),
        );
      }
    },
  );

  test('mutated descriptors and packages fail with the same code', () async {
    for (var i = 0; i < _cases; i++) {
      final v = _valid(WrapperSuite.xwingV1);
      final key = _bytes(32);
      final valid = KeyWrapperDescriptor.fromJson(v.descriptor);
      final package = await current.seal(
        descriptor: valid,
        key: key,
        recipient: recipient(v.suite, v.keyKind, v.keyVersion, v.publicKey),
      );
      final mutated = _mutate(v.descriptor);
      final descriptor = KeyWrapperDescriptor.fromJson(mutated);
      final oldDescriptor = old.KeyWrapperDescriptor.fromJson(mutated);
      expect(
        _outcome(() => current.encodeContext(descriptor)),
        _outcome(() => reference.encodeContext(oldDescriptor)),
        reason: '$mutated',
      );
      final bytes = Uint8List.fromList(
        base64Url.decode(base64Url.normalize(package)),
      );
      final tamperedPackage = switch (_random.nextInt(4)) {
        0 => _b64(
          Uint8List.fromList(bytes)..[_random.nextInt(bytes.length)] ^= 1,
        ),
        1 => _b64(bytes.sublist(0, bytes.length - 1)),
        2 => '$package=',
        _ => package,
      };
      final wrongKey = _random.nextInt(8) == 0;
      final privateKey = wrongKey ? _bytes(32) : v.privateKey;
      expect(
        await _asyncOutcome(
          () => current.open(
            descriptor: descriptor,
            encodedPackage: tamperedPackage,
            recipient: recipient(v.suite, v.keyKind, v.keyVersion, v.publicKey),
            recipientPrivateKey: privateKey,
          ),
        ),
        await _asyncOutcome(
          () => reference.open(
            descriptor: oldDescriptor,
            encodedPackage: tamperedPackage,
            recipient: oldRecipient(
              v.suite,
              v.keyKind,
              v.keyVersion,
              v.publicKey,
            ),
            recipientPrivateKey: privateKey,
          ),
        ),
        reason: '$mutated',
      );
    }
  });
}
