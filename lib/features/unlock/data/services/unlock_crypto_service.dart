import 'dart:convert';
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../domain/unlock_exceptions.dart';
import 'identity_kdf_service.dart';

/// Result of a successful master-password unlock — the two pieces of
/// key material that downstream features (vault decryption, grant
/// approval, etc.) need in memory.
class UnlockResult {
  const UnlockResult({required this.masterKey, required this.privateKey});

  /// 32-byte Argon2id-derived master key.
  final Uint8List masterKey;

  /// 32-byte member private key decrypted with [masterKey].
  final Uint8List privateKey;
}

/// Zero-knowledge crypto pipeline for the unlock flow.
///
/// Mirrors [OnboardingCryptoService] but in reverse:
/// 1. Derive the master key (MK) from the user's master password via
///    Argon2id using the salt returned by the backend.
/// 2. Split the base64-decoded ciphertext into `nonce || cipher`.
/// 3. Open the ciphertext with `crypto_secretbox_open_easy` to recover
///    the plaintext X25519 private key.
///
/// A failed decryption surfaces as [WrongMasterPasswordException] —
/// the Poly1305 check is constant-time, so the caller should not
/// distinguish between "wrong password" and "tampered ciphertext".
class UnlockCryptoService {
  UnlockCryptoService({IdentityKdfService? identityKdfService})
    : _identityKdfService = identityKdfService ?? IdentityKdfService();

  final IdentityKdfService _identityKdfService;

  /// Rejects account metadata this release cannot unlock, before any key use.
  void assertSupported(IdentityKdfMetadata kdf) =>
      _identityKdfService.assertSupported(kdf);

  /// Derives the master key from [masterPassword] and [saltBase64],
  /// then decrypts [encryptedPrivateKeyBase64] with it.
  ///
  /// Throws [WrongMasterPasswordException] if decryption fails.
  Future<UnlockResult> deriveAndDecrypt({
    required String masterPassword,
    required String accountId,
    required IdentityKdfMetadata kdf,
    required String encryptedPrivateKeyBase64,
    Uint8List? accountSecret,
  }) async {
    _identityKdfService.assertSupported(kdf);
    final salt = _decodeWireBytes(kdf.kdfSalt);
    IdentityKdfOutputs? outputs;
    try {
      outputs = accountSecret != null
          ? await _identityKdfService.deriveV2(
              password: masterPassword,
              accountId: accountId,
              kdfSalt: salt,
              accountSecret: accountSecret,
            )
          : await _identityKdfService.deriveWithStoredSecret(
              password: masterPassword,
              accountId: accountId,
              kdfSalt: salt,
            );
      final privateKeyBytes = _openPrivateKey(
        outputs.masterKey,
        encryptedPrivateKeyBase64,
      );

      // Detached MK copy: the KDF outputs are wiped below.
      return UnlockResult(
        masterKey: Uint8List.fromList(outputs.masterKey),
        privateKey: privateKeyBytes,
      );
    } finally {
      salt.fillRange(0, salt.length, 0);
      outputs?.dispose();
    }
  }

  /// Decrypts the private-key ciphertext using an already-derived
  /// master key — used by the biometric unlock path where the MK has
  /// been recovered from the OS keychain/keystore and there's no need
  /// to re-run Argon2id.
  ///
  /// Throws [WrongMasterPasswordException] if decryption fails (e.g.
  /// the backend ciphertext has rotated and the stashed MK is stale).
  Future<UnlockResult> decryptWithMasterKey({
    required Uint8List masterKey,
    required String encryptedPrivateKeyBase64,
  }) async {
    final privateKeyBytes = _openPrivateKey(
      masterKey,
      encryptedPrivateKeyBase64,
    );
    return UnlockResult(
      masterKey: Uint8List.fromList(masterKey),
      privateKey: privateKeyBytes,
    );
  }

  /// Splits the base64-decoded blob into `nonce || ciphertext` and
  /// runs `crypto_secretbox_open_easy` against [key].
  Uint8List _openPrivateKey(Uint8List key, String encryptedPrivateKeyBase64) {
    final combined = _decodeWireBytes(encryptedPrivateKeyBase64);
    final nonceBytes = 24;

    if (combined.length <= nonceBytes) {
      // Too short to contain both a nonce and an authenticated
      // ciphertext — treat as wrong-password for the user, the blob is
      // clearly not what the onboarding flow produced.
      throw const WrongMasterPasswordException();
    }

    final nonce = Uint8List.sublistView(combined, 0, nonceBytes);
    final cipher = Uint8List.sublistView(combined, nonceBytes);

    try {
      return core.secretboxOpen(ciphertext: cipher, nonce: nonce, key: key);
    } on core.PalladinCryptoException {
      throw const WrongMasterPasswordException();
    }
  }

  Uint8List _decodeWireBytes(String value) {
    try {
      return Uint8List.fromList(base64Url.decode(base64Url.normalize(value)));
    } on FormatException {
      return Uint8List.fromList(base64.decode(value));
    }
  }
}
