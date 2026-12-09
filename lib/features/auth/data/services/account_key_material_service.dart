import 'dart:convert';
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../core/crypto/recovery_kdf.dart';

import '../../../../core/crypto/key_wrapper/key_wrapper.dart';
import '../../../onboarding/domain/crypto_params.dart';
import '../../../unlock/data/services/identity_kdf_service.dart';
import '../../../../core/crypto/account_private_key.dart';

/// Security-version-2 key material for setup, migration and recovery.
///
/// Only the wire fields leave the device. The caller owns [accountSecret],
/// [masterKey], [memberPrivateKey] and [authCredential] and must call
/// [dispose] once they are handed off or abandoned.
final class AccountKeyMaterialV2 {
  AccountKeyMaterialV2._({
    required this.accountSecret,
    required this.kdfSalt,
    required this.authCredential,
    required core.SecretKeyHandle this._masterKey,
    required this.memberPrivateKey,
    required this.memberPublicKey,
    required this.encryptedPrivateKey,
    required this.recoverySalt,
    required this.encryptedPrivateKeyByRecovery,
  });

  final Uint8List accountSecret;
  final Uint8List kdfSalt;
  final Uint8List authCredential;
  core.SecretKeyHandle? _masterKey;

  core.SecretKeyHandle get masterKey =>
      _masterKey ?? (throw StateError('Master Key already handed off'));

  /// Moves the Master Key to its new owner; [dispose] no longer releases it.
  core.SecretKeyHandle takeMasterKey() {
    final key = masterKey;
    _masterKey = null;
    return key;
  }

  final Uint8List memberPrivateKey;
  final Uint8List memberPublicKey;
  final Uint8List encryptedPrivateKey;
  final Uint8List recoverySalt;
  final Uint8List encryptedPrivateKeyByRecovery;

  WrapperSuite get memberKeySuite => WrapperSuite.memberKeySuite;

  void dispose() {
    for (final secret in [accountSecret, authCredential, memberPrivateKey]) {
      secret.fillRange(0, secret.length, 0);
    }
    _masterKey?.dispose();
    _masterKey = null;
  }
}

/// Builds version-2 credentials, wraps and recovery material client-side.
class AccountKeyMaterialService {
  AccountKeyMaterialService({required this._identityKdfService});

  final IdentityKdfService _identityKdfService;

  /// Generates a fresh Secret Key, KDF salt and recovery salt. Without
  /// [existingMemberPrivateKey] a new member key is generated; recovery passes
  /// the unchanged key.
  Future<AccountKeyMaterialV2> build({
    required String password,
    required String accountId,
    required List<String> recoveryMnemonic,
    Uint8List? existingMemberPrivateKey,
  }) async {
    final accountSecret = core.randomBytes(
      length: IdentityKdfProfileV2.accountSecretBytes,
    );
    final kdfSalt = core.randomBytes(length: IdentityKdfProfileV2.saltBytes);
    final recoverySalt = core.randomBytes(length: CryptoParams.saltLength);
    final memberPrivateKey = existingMemberPrivateKey == null
        ? core.randomBytes(length: 32)
        : Uint8List.fromList(existingMemberPrivateKey);
    IdentityKdfOutputs? outputs;
    Uint8List? recoveryKey;
    final mnemonic = Uint8List.fromList(
      utf8.encode(recoveryMnemonic.join(' ')),
    );
    try {
      outputs = await _identityKdfService.deriveV2(
        password: password,
        accountId: accountId,
        kdfSalt: kdfSalt,
        accountSecret: accountSecret,
      );
      recoveryKey = await deriveRecoveryKey(mnemonic, recoverySalt);
      final encryptedPrivateKey = sealAccountPrivateKey(
        memberPrivateKey,
        outputs.masterKey,
      );
      final encryptedPrivateKeyByRecovery = sealAccountPrivateKey(
        memberPrivateKey,
        recoveryKeyHandle(recoveryKey),
      );
      return AccountKeyMaterialV2._(
        accountSecret: accountSecret,
        kdfSalt: kdfSalt,
        authCredential: Uint8List.fromList(outputs.authCredential),
        masterKey: outputs.takeMasterKey(),
        memberPrivateKey: memberPrivateKey,
        memberPublicKey: memberPublicKeyFromPrivate(memberPrivateKey),
        encryptedPrivateKey: encryptedPrivateKey,
        recoverySalt: recoverySalt,
        encryptedPrivateKeyByRecovery: encryptedPrivateKeyByRecovery,
      );
    } catch (_) {
      accountSecret.fillRange(0, accountSecret.length, 0);
      memberPrivateKey.fillRange(0, memberPrivateKey.length, 0);
      rethrow;
    } finally {
      outputs?.dispose();
      mnemonic.fillRange(0, mnemonic.length, 0);
      recoveryKey?.fillRange(0, recoveryKey.length, 0);
    }
  }
}
