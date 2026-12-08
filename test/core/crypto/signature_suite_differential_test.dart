// Removal gate for the Dart signature-suite v1 protocol: the frozen Dart
// implementation and the Rust core must agree byte for byte and code for code.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/signature/signature_suite.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import 'reference/dart_signature_suite.dart' as old;

const _cases = 10000;
final _random = Random(6903);

Uint8List _bytes(int length) =>
    Uint8List.fromList(List.generate(length, (_) => _random.nextInt(256)));

String _b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

String _context() => String.fromCharCodes(
  List.generate(1 + _random.nextInt(24), (_) => 0x21 + _random.nextInt(94)),
);

String _outcome(void Function() call) {
  try {
    call();
    return 'ok';
  } on SignatureSuiteException catch (error) {
    return error.code.wireValue;
  } on old.SignatureSuiteException catch (error) {
    return error.code.wireValue;
  }
}

void main() {
  const current = SignatureSuiteService();
  final reference = old.SignatureSuiteService();
  const kinds = [2, 3, 7];

  test('keys, fingerprints and deterministic signatures are identical', () {
    for (var i = 0; i < _cases; i++) {
      final suite = i.isEven
          ? SignatureSuiteIds.ed25519
          : SignatureSuiteIds.ed25519MlDsa65;
      final privateKey = _bytes(suite == SignatureSuiteIds.ed25519 ? 32 : 64);
      final publicKey = current.derivePublicKey(suite, privateKey);
      expect(reference.derivePublicKey(suite, privateKey), publicKey);
      final publication = SigningKeyPublication(
        signatureSuiteId: suite,
        keyKind: kinds[_random.nextInt(kinds.length)],
        keyVersion: 1 + _random.nextInt(1 << 20),
        publicKey: _b64(publicKey),
      );
      final oldPublication = old.SigningKeyPublication(
        signatureSuiteId: publication.signatureSuiteId,
        keyKind: publication.keyKind,
        keyVersion: publication.keyVersion,
        publicKey: publication.publicKey,
      );
      expect(
        current.fingerprint(publication),
        reference.fingerprint(oldPublication),
      );
      final context = _context();
      final message = Uint8List.fromList([
        ...ascii.encode(context),
        ..._bytes(_random.nextInt(200)),
      ]);
      if (suite == SignatureSuiteIds.ed25519) {
        expect(
          current.sign(suite, privateKey, context, message),
          reference.sign(suite, privateKey, context, message),
        );
      } else {
        final randomness = _bytes(32);
        final contextBytes = ascii.encode(context);
        expect(
          const Ed25519MlDsa65V1().signWithRandomness(
            privateKey,
            contextBytes,
            message,
            randomness,
          ),
          const old.Ed25519MlDsa65V1().signWithRandomness(
            privateKey,
            contextBytes,
            message,
            randomness,
          ),
        );
        expect(
          Ed25519MlDsa65V1.messageRepresentative(message, contextBytes),
          old.Ed25519MlDsa65V1.messageRepresentative(message, contextBytes),
        );
      }
    }
  });

  test('cross verification and mutated inputs give identical outcomes', () {
    for (var i = 0; i < _cases; i++) {
      final suite = i.isEven
          ? SignatureSuiteIds.ed25519
          : SignatureSuiteIds.ed25519MlDsa65;
      final pair = current.generateKeyPair(suite);
      final keyKind = kinds[_random.nextInt(kinds.length)];
      final keyVersion = 1 + _random.nextInt(1000);
      final context = _context();
      final message = Uint8List.fromList([
        ...ascii.encode(context),
        ..._bytes(_random.nextInt(100)),
      ]);
      final signed = i % 4 < 2
          ? current.sign(suite, pair.privateKey, context, message)
          : reference.sign(suite, pair.privateKey, context, message);
      final publication = {
        'signatureSuiteId': suite,
        'keyKind': keyKind,
        'keyVersion': keyVersion,
        'publicKey': _b64(pair.publicKey),
      };
      final fingerprint = _b64(
        current.fingerprint(
          SigningKeyPublication(
            signatureSuiteId: suite,
            keyKind: keyKind,
            keyVersion: keyVersion,
            publicKey: _b64(pair.publicKey),
          ),
        ),
      );
      var pinned = {
        'signatureSuiteId': suite,
        'keyKind': keyKind,
        'keyVersion': keyVersion,
        'fingerprint': fingerprint,
      };
      var envelope = {'signatureSuiteId': suite, 'signature': signed};
      var verifiedContext = context;
      var verifiedMessage = message;
      switch (_random.nextInt(10)) {
        case 0:
          pinned = {...pinned, 'keyVersion': keyVersion + 1};
        case 1:
          pinned = {...pinned, 'fingerprint': _b64(_bytes(32))};
        case 2:
          envelope = {
            ...envelope,
            'signatureSuiteId': suite == SignatureSuiteIds.ed25519
                ? SignatureSuiteIds.ed25519MlDsa65
                : SignatureSuiteIds.ed25519,
          };
        case 3:
          envelope = {...envelope, 'signature': '$signed='};
        case 4:
          final bytes = base64Url.decode(base64Url.normalize(signed));
          bytes[_random.nextInt(bytes.length)] ^= 1;
          envelope = {...envelope, 'signature': _b64(bytes)};
        case 5:
          verifiedMessage = Uint8List.fromList(message)
            ..[message.length - 1] ^= message.length > context.length ? 1 : 0;
        case 6:
          verifiedContext = '$context x';
        case 7:
          envelope = {...envelope, 'signatureSuiteId': 'palladin-unknown-v1'};
        default:
          break;
      }
      expect(
        _outcome(
          () => current.verify(
            pinned: PinnedSigningKey(
              signatureSuiteId: pinned['signatureSuiteId']! as String,
              keyKind: pinned['keyKind']! as int,
              keyVersion: pinned['keyVersion']! as int,
              fingerprint: pinned['fingerprint']! as String,
            ),
            publication: SigningKeyPublication.fromJson(publication),
            envelope: SignatureEnvelope(
              signatureSuiteId: envelope['signatureSuiteId']!,
              signature: envelope['signature']!,
            ),
            context: verifiedContext,
            message: verifiedMessage,
          ),
        ),
        _outcome(
          () => reference.verify(
            pinned: old.PinnedSigningKey(
              signatureSuiteId: pinned['signatureSuiteId']! as String,
              keyKind: pinned['keyKind']! as int,
              keyVersion: pinned['keyVersion']! as int,
              fingerprint: pinned['fingerprint']! as String,
            ),
            publication: old.SigningKeyPublication.fromJson(publication),
            envelope: old.SignatureEnvelope(
              signatureSuiteId: envelope['signatureSuiteId']!,
              signature: envelope['signature']!,
            ),
            context: verifiedContext,
            message: verifiedMessage,
          ),
        ),
        reason: '$pinned $envelope',
      );
    }
  });

  test('core composite primitives match the reference on hedged output', () {
    for (var i = 0; i < 1000; i++) {
      final privateKey = _bytes(64);
      final publicKey = core.compositePublicKey(privateKey: privateKey);
      final context = _bytes(_random.nextInt(32));
      final message = _bytes(_random.nextInt(200));
      final signature = core.compositeSign(
        privateKey: privateKey,
        message: message,
        context: context,
      );
      expect(
        const old.Ed25519MlDsa65V1().verify(
          publicKey,
          context,
          message,
          signature,
        ),
        isTrue,
      );
      final hedged = const old.Ed25519MlDsa65V1().sign(
        privateKey,
        context,
        message,
      );
      expect(
        core.compositeVerify(
          publicKey: publicKey,
          message: message,
          context: context,
          signature: hedged,
        ),
        isTrue,
      );
    }
  });
}
