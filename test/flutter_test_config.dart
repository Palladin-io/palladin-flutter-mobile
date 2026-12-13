import 'dart:async';

import 'package:mocktail/mocktail.dart';
import 'package:palladin_crypto/palladin_crypto.dart';
import 'package:palladin_crypto/test_vectors.dart' as vectors;

/// Loads the host build of the Rust crypto core
/// (`cargo build --release -p palladin-crypto-frb` in the plugin checkout, or
/// `PALLADIN_CRYPTO_LIBRARY`).
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  await PalladinCrypto.initForHostTests();
  registerFallbackValue(
    vectors.importKeyBytes(
      kindName: 'member-private-key',
      bytes: List.filled(32, 0),
    ),
  );
  await testMain();
}
