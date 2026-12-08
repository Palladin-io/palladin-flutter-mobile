import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../features/onboarding/domain/crypto_params.dart';

/// Recovery Key: Argon2id(m=19456 KiB, t=2, p=1) over the UTF-8 mnemonic,
/// run by the core on a worker thread.
Future<Uint8List> deriveRecoveryKey(Uint8List mnemonicUtf8, Uint8List salt) =>
    core.argon2Id(
      password: mnemonicUtf8,
      salt: salt,
      memoryKib: CryptoParams.argon2MemoryKiB,
      iterations: CryptoParams.argon2OpsLimit,
      parallelism: 1,
      outputBytes: CryptoParams.derivedKeyLength,
    );
