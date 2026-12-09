import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

/// The account private key wrapper under the MK or Recovery Key, shared with
/// every client: `nonce(24) || secretbox(privateKey(32))`, 72 bytes.
Uint8List sealAccountPrivateKey(
  Uint8List privateKey,
  core.SecretKeyHandle wrappingKey,
) => core.sealAccountPrivateKey(
  // Transitional (decision 34): the member private key is still held as
  // bytes until its consumers move to handles.
  privateKey: core.SecretKeyHandle.importBytes(
    kindName: 'account-private-key',
    bytes: privateKey,
  ),
  wrappingKey: wrappingKey,
);

/// The wrapped private key, or `null` for a wrong key or any malformed
/// wrapper; callers map both to one indistinguishable failure.
Uint8List? openAccountPrivateKey(
  Uint8List sealed,
  core.SecretKeyHandle wrappingKey,
) {
  try {
    return core
        .openAccountPrivateKey(sealed: sealed, wrappingKey: wrappingKey)
        .exportBytes();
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
