import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:mobile_palladin/core/crypto/member_key_authority.dart';
import 'package:mobile_palladin/core/crypto/signature/signature_suite.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_signing_key.dart';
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
      kindName: 'member-private-key',
      bytes: bytes,
    );

/// Member private key bound to the session authority a real unlock records.
core.SecretKeyHandle testSessionMemberKeyFrom(
  List<int> bytes, {
  required String organizationId,
  int keyVersion = 1,
}) {
  final key = testMemberPrivateKeyFrom(bytes);
  MemberKeyAuthority.bind(
    key,
    organizationId: organizationId,
    keyVersion: keyVersion,
  );
  return key;
}

/// Session-bound [testMemberPrivateKey].
core.SecretKeyHandle testSessionMemberKey({
  int fill = 9,
  required String organizationId,
  int keyVersion = 1,
}) => testSessionMemberKeyFrom(
  Uint8List(32)..fillRange(0, 32, fill),
  organizationId: organizationId,
  keyVersion: keyVersion,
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

/// Organization, Vault and Entry of an Entry-key envelope a test sealed
/// itself; production callers pass these from authenticated state.
({String organizationId, String vaultId, String entryId}) entryScope(
  Object? entryKey,
) {
  final scope = ((entryKey! as Map)['descriptor'] as Map)['scope'] as Map;
  return (
    organizationId: scope['organizationId'] as String,
    vaultId: scope['vaultId'] as String,
    entryId: scope['entryId'] as String,
  );
}

/// `signing-private-key` handle over fixed vector bytes.
core.SecretKeyHandle testSigningKey(List<int> bytes) =>
    testKeyFrom('signing-private-key', bytes);

/// A Vault signer over fixed vector bytes of the key [publication] names; the
/// frozen Ed25519 `seed || publicKey` form signs with its seed.
VaultSigner testVaultSigner(
  SigningKeyPublication publication,
  List<int> privateKey,
) => VaultSigner.adopt(
  suites: const SignatureSuiteService(),
  publication: publication,
  privateKey: testSigningKey(
    publication.signatureSuiteId == SignatureSuiteIds.ed25519 &&
            privateKey.length == 64
        ? privateKey.sublist(0, 32)
        : privateKey,
  ),
);
