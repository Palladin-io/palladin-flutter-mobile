import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

/// The account private key wrapper under the MK or Recovery Key, shared with
/// every client: `nonce(24) || secretbox(privateKey(32))`, 72 bytes.
Uint8List sealAccountPrivateKey(Uint8List privateKey, Uint8List wrappingKey) =>
    core.sealAccountPrivateKey(
      privateKey: privateKey,
      wrappingKey: wrappingKey,
    );

/// The wrapped private key, or `null` for a wrong key or any malformed
/// wrapper; callers map both to one indistinguishable failure.
Uint8List? openAccountPrivateKey(Uint8List sealed, Uint8List wrappingKey) {
  try {
    return core.openAccountPrivateKey(sealed: sealed, wrappingKey: wrappingKey);
  } on core.PalladinCryptoException {
    return null;
  }
}
