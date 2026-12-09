import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

Map<String, dynamic> readJsonFixture(String path) =>
    jsonDecode(File(path).readAsStringSync()) as Map<String, dynamic>;

Uint8List hexBytes(String value) => Uint8List.fromList([
  for (var i = 0; i < value.length; i += 2)
    int.parse(value.substring(i, i + 2), radix: 16),
]);

String toHex(List<int> bytes) =>
    bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

Uint8List b64urlBytes(String value) =>
    Uint8List.fromList(base64Url.decode(base64Url.normalize(value)));

String b64url(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

/// RFC 8785 bytes of [value] from the shared core, for test fixtures.
Uint8List canonicalVaultJson(Map<String, Object?> value) => Uint8List.fromList(
  utf8.encode(core.canonicalVaultJson(valueJson: jsonEncode(value))),
);

/// Fake Master Key handle for tests that need a session MK.
core.SecretKeyHandle testMasterKey([int fill = 7]) =>
    core.SecretKeyHandle.importBytes(
      kindName: 'master-key',
      bytes: Uint8List(32)..fillRange(0, 32, fill),
    );

/// Fake Member private key handle for tests that need a session key.
core.SecretKeyHandle testMemberPrivateKey([int fill = 9]) =>
    testMemberPrivateKeyFrom(Uint8List(32)..fillRange(0, 32, fill));

/// Member private key handle over fixed test bytes, such as a vector seed.
core.SecretKeyHandle testMemberPrivateKeyFrom(List<int> bytes) =>
    core.SecretKeyHandle.importBytes(
      kindName: 'account-private-key',
      bytes: bytes,
    );

/// Vault key handle over [fill] bytes.
core.SecretKeyHandle testVaultKey([int fill = 3]) =>
    testKeyFrom('vault-key', Uint8List(32)..fillRange(0, 32, fill));

/// Vault Discovery key handle over [fill] bytes.
core.SecretKeyHandle testVaultDiscoveryKey([int fill = 4]) =>
    testKeyFrom('vault-discovery-key', Uint8List(32)..fillRange(0, 32, fill));

/// Entry DEK handle over [fill] bytes.
core.SecretKeyHandle testEntryKey([int fill = 5]) =>
    testKeyFrom('entry-key', Uint8List(32)..fillRange(0, 32, fill));

/// Symmetric key handle of [kind] over fixed test bytes, such as a vector key.
core.SecretKeyHandle testKeyFrom(String kind, List<int> bytes) =>
    core.SecretKeyHandle.importBytes(kindName: kind, bytes: bytes);
