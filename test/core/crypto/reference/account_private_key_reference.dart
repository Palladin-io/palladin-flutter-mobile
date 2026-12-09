// Frozen Dart `nonce || secretbox` framing removed in CVT-690 (unlock,
// password change, recovery and account creation all used this form).
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

Uint8List frozenSeal(Uint8List plaintext, Uint8List key, Uint8List nonce) {
  final cipher = core.secretboxSeal(
    plaintext: plaintext,
    nonce: nonce,
    key: key,
  );
  final combined = Uint8List(nonce.length + cipher.length);
  combined.setRange(0, nonce.length, nonce);
  combined.setRange(nonce.length, combined.length, cipher);
  return combined;
}

Uint8List? frozenOpen(Uint8List combined, Uint8List key) {
  const nonceBytes = 24;
  if (combined.length <= nonceBytes) return null;
  try {
    return core.secretboxOpen(
      ciphertext: Uint8List.sublistView(combined, nonceBytes),
      nonce: Uint8List.sublistView(combined, 0, nonceBytes),
      key: key,
    );
  } on core.PalladinCryptoException {
    return null;
  }
}
