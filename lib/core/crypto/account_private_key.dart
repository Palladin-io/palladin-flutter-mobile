import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

// Transitional (decision 34): callers still hold key bytes, imported into
// handles here until the session keeps handles end to end.

/// The account private key wrapper under the MK or Recovery Key, shared with
/// every client: `nonce(24) || secretbox(privateKey(32))`, 72 bytes.
Uint8List sealAccountPrivateKey(
  Uint8List privateKey,
  Uint8List wrappingKey, {
  bool recoveryKey = false,
}) => core.sealAccountPrivateKey(
  privateKey: core.SecretKeyHandle.importBytes(
    kindName: 'account-private-key',
    bytes: privateKey,
  ),
  wrappingKey: _wrapping(wrappingKey, recoveryKey: recoveryKey),
);

/// The wrapped private key, or `null` for a wrong key or any malformed
/// wrapper; callers map both to one indistinguishable failure.
Uint8List? openAccountPrivateKey(
  Uint8List sealed,
  Uint8List wrappingKey, {
  bool recoveryKey = false,
}) {
  try {
    return core
        .openAccountPrivateKey(
          sealed: sealed,
          wrappingKey: _wrapping(wrappingKey, recoveryKey: recoveryKey),
        )
        .exportBytes();
  } on core.PalladinCryptoException {
    return null;
  }
}

core.SecretKeyHandle _wrapping(Uint8List key, {required bool recoveryKey}) =>
    core.SecretKeyHandle.importBytes(
      kindName: recoveryKey ? 'recovery-key' : 'master-key',
      bytes: key,
    );
