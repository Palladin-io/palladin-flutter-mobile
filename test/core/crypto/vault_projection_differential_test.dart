// Removal gate for the Dart Vault v2 projection KDF and key fingerprint: the
// frozen Dart implementation and the Rust core must agree.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_fingerprint.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_kdf.dart';

import 'reference/dart_vault_protocol_fingerprint.dart' as old_fp;
import 'reference/dart_vault_protocol_kdf.dart' as old;

const _cases = 10000;
final _random = Random(6910);

Uint8List _bytes(int length) =>
    Uint8List.fromList(List.generate(length, (_) => _random.nextInt(256)));

String _uuid() {
  final b = _bytes(16);
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final hex = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  final text =
      '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  return _random.nextInt(20) == 0 ? text.toUpperCase() : text;
}

String _outcome(Uint8List Function() call) {
  try {
    return base64Encode(call());
  } on FormatException {
    return 'format';
  }
}

void main() {
  test('projection keys agree on valid contexts', () {
    for (var i = 0; i < _cases; i++) {
      final purpose = VaultKdfPurpose.values[_random.nextInt(5)];
      final resourceKind = switch (purpose) {
        VaultKdfPurpose.memberVaultMetadata => 1,
        VaultKdfPurpose.encryptedAsset => 1 + _random.nextInt(2),
        _ => 2,
      };
      final base = _bytes(32);
      final organization = _uuid();
      final vault = _uuid();
      final entry = resourceKind == 2 ? _uuid() : null;
      final keyVersion = 1 + _random.nextInt(0x7fffffff);
      final generation = 1 + _random.nextInt(0x7fffffff);
      expect(
        _outcome(
          () => deriveVaultProjectionKey(
            base,
            VaultKdfContext(
              purpose: purpose,
              resourceKind: resourceKind,
              organizationId: organization,
              vaultId: vault,
              entryId: entry,
              keyVersion: keyVersion,
              memberKeyGeneration: generation,
            ),
          ),
        ),
        _outcome(
          () => old.deriveVaultProjectionKey(
            base,
            old.VaultKdfContext(
              purpose: old.VaultKdfPurpose.values[purpose.index],
              resourceKind: resourceKind,
              organizationId: organization,
              vaultId: vault,
              entryId: entry,
              keyVersion: keyVersion,
              memberKeyGeneration: generation,
            ),
          ),
        ),
      );
    }
  });

  test('public-key fingerprints agree', () {
    for (var i = 0; i < _cases; i++) {
      final kind = VaultPublicKeyKind.values[_random.nextInt(5)];
      final key = _bytes(_random.nextInt(20) == 0 ? 31 : 32);
      expect(
        _outcome(() => vaultPublicKeyFingerprint(kind, key)),
        _outcome(
          () => old_fp.vaultPublicKeyFingerprint(
            old_fp.VaultPublicKeyKind.values[kind.index],
            key,
          ),
        ),
      );
    }
  });
}
