import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

/// The account private key wrapper under the MK or Recovery Key, shared with
/// every client: `nonce(24) || secretbox(privateKey(32))`, 72 bytes.
Uint8List sealAccountPrivateKey(
  core.SecretKeyHandle privateKey,
  core.SecretKeyHandle wrappingKey,
) => core.sealAccountPrivateKey(
  privateKey: privateKey,
  wrappingKey: wrappingKey,
);

/// The wrapped private key, owned by the caller, or `null` for a wrong key or
/// any malformed wrapper; callers map both to one indistinguishable failure.
core.SecretKeyHandle? openAccountPrivateKey(
  Uint8List sealed,
  core.SecretKeyHandle wrappingKey,
) {
  try {
    return core.openAccountPrivateKey(sealed: sealed, wrappingKey: wrappingKey);
  } on core.PalladinCryptoException {
    return null;
  }
}

/// A Recovery Key derived in Dart, as a handle for the wrapper above.
core.SecretKeyHandle recoveryKeyHandle(Uint8List recoveryKey) =>
    core.SecretKeyHandle.importBytes(
      kindName: 'recovery-key',
      bytes: recoveryKey,
    );
