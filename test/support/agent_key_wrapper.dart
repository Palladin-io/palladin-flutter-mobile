import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:mobile_palladin/core/crypto/key_wrapper/key_wrapper.dart';
import 'package:mobile_palladin/core/crypto/recipient_key_wrapper.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:palladin_crypto/test_vectors.dart' as vectors;

import 'vector_helpers.dart';
import 'xwing.dart';

/// Agent-side opening of a key-wrapper package with the Agent's raw X-Wing
/// seed. Production Member code cannot open Agent-only purposes (grant,
/// Script execution), so the opened key is imported as `entry-key` here.
core.SecretKeyHandle agentOpenWrappedKey({
  required WrapperContext context,
  required Uint8List wrapped,
  required Uint8List agentSeed,
}) {
  final dek = vectors.keyWrapperOpenForVectors(
    descriptorJson: jsonEncode(context.toDescriptor().toJson()),
    encodedPackage: base64Url.encode(wrapped).replaceAll('=', ''),
    recipientJson: jsonEncode({
      'keySuiteId': context.suiteId.wireValue,
      'keyKind': context.recipientKeyKind,
      'keyVersion': context.recipientKeyVersion,
    }),
    publicKey: const XWing().publicKeyFromSeed(agentSeed),
    privateKey: agentSeed,
  );
  try {
    return testKeyFrom('entry-key', dek);
  } finally {
    dek.fillRange(0, dek.length, 0);
  }
}

/// Agent-side sealing of [key] (for example a ReasonDEK) to [recipient].
Future<Uint8List> agentSealWrappedKey({
  required core.SecretKeyHandle key,
  required WrapperContext context,
  required RecipientPublicKey recipient,
}) async {
  final random = Random.secure();
  final encoded = await const KeyWrapper().sealDerandomized(
    descriptor: context.toDescriptor(),
    key: key,
    recipient: recipient,
    encapsulationRandomness: Uint8List.fromList(
      List<int>.generate(64, (_) => random.nextInt(256)),
    ),
  );
  return base64Url.decode(base64Url.normalize(encoded));
}
