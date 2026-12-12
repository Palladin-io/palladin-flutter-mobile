import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:palladin_crypto/test_vectors.dart' as vectors;

import '../../../../core/storage/account_secret_store.dart';

/// Frozen password-only Identity KDF v1 profile.
abstract final class IdentityKdfProfile {
  static const securityVersion = 1;
  static const id = 'identity-argon2id-password-v1';
  static const memoryKiB = 32768;
  static const iterations = 2;
  static const parallelism = 1;
  static const outputBytes = 32;
  static const saltBytes = 16;
}

/// Identity security version 2 profile: password plus Secret Key
/// (`identity-kdf/v2` Account Secret, unchanged by the v3 addendum).
abstract final class IdentityKdfProfileV2 {
  static const securityVersion = 2;
  static const id = 'identity-argon2id-account-secret-v2';
  static const memoryKiB = 32768;
  static const iterations = 2;
  static const parallelism = 1;
  static const outputBytes = 32;
  static const saltBytes = 16;
  static const accountSecretBytes = 32;
  static const maximumPasswordUtf8Bytes = 1024;
}

/// Public metadata authenticated by the backend Identity state machine.
final class IdentityKdfMetadata {
  const IdentityKdfMetadata({
    required this.securityVersion,
    required this.minimumSecurityVersion,
    required this.profileId,
    required this.kdfSalt,
    required this.credentialRevision,
    required this.privateKeyWrapRevision,
    this.deviceWrapperMetadata,
  });

  final int securityVersion;
  final int minimumSecurityVersion;
  final String profileId;
  final String kdfSalt;
  final int credentialRevision;
  final int privateKeyWrapRevision;
  final String? deviceWrapperMetadata;

  factory IdentityKdfMetadata.fromJson(Map<String, dynamic> json) =>
      IdentityKdfMetadata(
        securityVersion: json['securityVersion'] as int,
        minimumSecurityVersion: json['minimumSecurityVersion'] as int,
        profileId: json['profileId'] as String,
        kdfSalt: json['kdfSalt'] as String,
        credentialRevision: json['credentialRevision'] as int,
        privateKeyWrapRevision: json['privateKeyWrapRevision'] as int,
        deviceWrapperMetadata: json['deviceWrapperMetadata'] as String?,
      );
}

/// Thrown before Argon2 allocation for unsupported or downgraded metadata.
final class UnsupportedIdentityKdfException implements Exception {
  const UnsupportedIdentityKdfException(this.code);
  final String code;
}

/// A password-only security-version-1 account; this release cannot sign in
/// to it (`upgrade-required`) and the owner re-creates it.
final class AccountRecreationRequiredException implements Exception {
  const AccountRecreationRequiredException();
}

/// The account is at security version 2 but this device holds no Secret Key.
final class AccountSecretRequiredException implements Exception {
  const AccountSecretRequiredException();
}

/// Domain-separated outputs of the Identity derivation. The Master Key is a
/// Rust-held handle; its bytes never enter Dart.
final class IdentityKdfOutputs {
  IdentityKdfOutputs({
    required this.authCredential,
    required core.SecretKeyHandle this._masterKey,
  });

  final Uint8List authCredential;
  core.SecretKeyHandle? _masterKey;

  core.SecretKeyHandle get masterKey =>
      _masterKey ?? (throw StateError('Master Key already taken'));

  /// Moves the Master Key out; [dispose] no longer releases it.
  core.SecretKeyHandle takeMasterKey() {
    final key = masterKey;
    _masterKey = null;
    return key;
  }

  void dispose() {
    authCredential.fillRange(0, authCredential.length, 0);
    _masterKey?.dispose();
    _masterKey = null;
  }
}

/// Implements the byte-exact, versioned Identity KDF contract.
class IdentityKdfService {
  IdentityKdfService({this._accountSecrets});

  final AccountSecretStore? _accountSecrets;

  /// Runs [action] with this device's Secret Key for [accountId] and wipes
  /// the copy afterwards.
  Future<T> withStoredAccountSecret<T>(
    String accountId,
    Future<T> Function(Uint8List accountSecret) action,
  ) async {
    final secret = await (_accountSecrets ?? AccountSecretStore()).read(
      accountId,
    );
    if (secret == null) throw const AccountSecretRequiredException();
    try {
      return await action(secret);
    } finally {
      secret.fillRange(0, secret.length, 0);
    }
  }

  /// Version-2 derivation with the Secret Key stored on this device.
  Future<IdentityKdfOutputs> deriveWithStoredSecret({
    required String password,
    required String accountId,
    required Uint8List kdfSalt,
  }) => withStoredAccountSecret(
    accountId,
    (secret) => deriveV2(
      password: password,
      accountId: accountId,
      kdfSalt: kdfSalt,
      accountSecret: secret,
    ),
  );

  /// Validates all server-selected metadata before allocating KDF memory.
  /// Password-only version-1 accounts are not supported and must be
  /// re-created.
  void assertSupported(IdentityKdfMetadata metadata) {
    if (metadata.minimumSecurityVersion >
        IdentityKdfProfileV2.securityVersion) {
      throw const UnsupportedIdentityKdfException('upgrade-required');
    }
    if (metadata.securityVersion < metadata.minimumSecurityVersion) {
      throw const UnsupportedIdentityKdfException('security-version-downgrade');
    }
    if (metadata.securityVersion == IdentityKdfProfile.securityVersion) {
      throw const AccountRecreationRequiredException();
    }
    if (metadata.securityVersion != IdentityKdfProfileV2.securityVersion ||
        metadata.profileId != IdentityKdfProfileV2.id) {
      throw const UnsupportedIdentityKdfException('unsupported-kdf-profile');
    }
    _decodeBase64Url(
      metadata.kdfSalt,
      IdentityKdfProfileV2.saltBytes,
    ).fillRange(0, IdentityKdfProfileV2.saltBytes, 0);
  }

  /// Generates a fresh per-account v1 Argon2id salt.
  Future<Uint8List> generateKdfSalt() async =>
      core.randomBytes(length: IdentityKdfProfile.saltBytes);

  /// Derives password-only v1 outputs (frozen contract vectors). The core
  /// runs Argon2id on a worker thread, never on the UI isolate.
  Future<IdentityKdfOutputs> derive({
    required String password,
    required String accountId,
    required Uint8List kdfSalt,
  }) async => _outputs(
    await _guardAsync(
      () => core.identityV1Derive(
        password: password,
        accountId: accountId,
        kdfSalt: kdfSalt,
      ),
    ),
  );

  /// Derives security-version-2 outputs from the password and Secret Key.
  Future<IdentityKdfOutputs> deriveV2({
    required String password,
    required String accountId,
    required Uint8List kdfSalt,
    required Uint8List accountSecret,
  }) async => _outputs(
    await _guardAsync(
      () => core.identityV2Derive(
        password: password,
        accountSecret: accountSecret,
        accountId: accountId,
        kdfSalt: kdfSalt,
      ),
    ),
  );

  /// `HMAC-SHA-256(AccountSecret, PLDNID2PW || u16(2) || u32(len) || pw)`.
  @visibleForTesting
  Uint8List passwordPrehashV2({
    required String password,
    required Uint8List accountSecret,
  }) {
    final passwordBytes = Uint8List.fromList(utf8.encode(password));
    try {
      if (passwordBytes.length >
          IdentityKdfProfileV2.maximumPasswordUtf8Bytes) {
        throw const FormatException('Password exceeds the Identity KDF limit');
      }
      return _guard(
        () => vectors.identityV2Prehash(
          password: passwordBytes,
          accountSecret: accountSecret,
        ),
      );
    } finally {
      passwordBytes.fillRange(0, passwordBytes.length, 0);
    }
  }

  /// Non-Argon portion of the v2 derivation for contract vectors.
  @visibleForTesting
  IdentityKdfOutputs deriveV2OutputsFromRoot({
    required Uint8List accountRoot,
    required String accountId,
    required Uint8List kdfSalt,
  }) => _outputs(
    _guard(
      () => vectors.identityV2OutputsFromRoot(
        root: accountRoot,
        accountId: accountId,
        salt: kdfSalt,
      ),
    ),
  );

  /// Non-Argon portion of the v1 derivation for language-neutral vectors.
  @visibleForTesting
  IdentityKdfOutputs deriveOutputsFromRoot({
    required Uint8List accountRoot,
    required String accountId,
    required Uint8List kdfSalt,
  }) => _outputs(
    _guard(
      () => vectors.identityV1OutputsFromRoot(
        root: accountRoot,
        accountId: accountId,
        salt: kdfSalt,
      ),
    ),
  );

  static IdentityKdfOutputs _outputs(core.IdentityKeyMaterial material) =>
      IdentityKdfOutputs(
        authCredential: material.authCredential,
        masterKey: material.takeMasterKey(),
      );

  /// Length and account-id violations keep their historic FormatException.
  static T _guard<T>(T Function() call) {
    try {
      return call();
    } on core.PalladinCryptoException {
      throw const FormatException('Invalid Identity KDF input');
    }
  }

  static Future<T> _guardAsync<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on core.PalladinCryptoException {
      throw const FormatException('Invalid Identity KDF input');
    }
  }

  Uint8List _decodeBase64Url(String value, int expectedLength) {
    final normalized = base64Url.normalize(value);
    final decoded = Uint8List.fromList(base64Url.decode(normalized));
    if (decoded.length != expectedLength) {
      decoded.fillRange(0, decoded.length, 0);
      throw const FormatException('Invalid base64url field length');
    }
    return decoded;
  }
}
