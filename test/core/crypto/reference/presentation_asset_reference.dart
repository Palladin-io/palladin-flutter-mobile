// Frozen Dart encrypted presentation asset container (CVT-690 removal gate).
import 'dart:convert';
import 'dart:typed_data';

import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_bytes.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_kdf.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

const _mediaIds = {'image/jpeg': 1, 'image/png': 2, 'image/webp': 3};

Uint8List _aad(
  String org,
  String vault,
  String asset,
  int target,
  String? entry,
  int media,
  int keyVersion,
  int generation,
) => VaultProtocolBytes.concat([
  VaultProtocolBytes.utf8Encode('PLDNV2AA'),
  VaultProtocolBytes.u16(1),
  VaultProtocolBytes.uuid(org),
  VaultProtocolBytes.uuid(vault),
  VaultProtocolBytes.uuid(asset),
  VaultProtocolBytes.u16(target),
  entry == null ? Uint8List(16) : VaultProtocolBytes.uuid(entry),
  VaultProtocolBytes.u16(media),
  VaultProtocolBytes.u32(keyVersion),
  VaultProtocolBytes.u32(generation),
]);

Uint8List _key(
  Uint8List baseKey,
  String org,
  String vault,
  int target,
  String? entry,
  int keyVersion,
  int generation,
) => deriveVaultProjectionKey(
  baseKey,
  VaultKdfContext(
    purpose: VaultKdfPurpose.encryptedAsset,
    resourceKind: target,
    organizationId: org,
    vaultId: vault,
    entryId: entry,
    keyVersion: keyVersion,
    memberKeyGeneration: generation,
  ),
);

Uint8List frozenSealAsset({
  required Uint8List plaintext,
  required String mime,
  required String org,
  required String vault,
  required String asset,
  String? entry,
  required int keyVersion,
  required int generation,
  required Uint8List baseKey,
  required Uint8List nonce,
}) {
  final target = entry == null ? 1 : 2;
  final media = _mediaIds[mime]!;
  final ciphertext = core.xchachaSeal(
    plaintext: plaintext,
    aad: _aad(org, vault, asset, target, entry, media, keyVersion, generation),
    nonce: nonce,
    key: _key(baseKey, org, vault, target, entry, keyVersion, generation),
  );
  return VaultProtocolBytes.concat([
    VaultProtocolBytes.utf8Encode('PLDNV2AS'),
    VaultProtocolBytes.u16(1),
    VaultProtocolBytes.u16(2),
    VaultProtocolBytes.u16(1),
    VaultProtocolBytes.u16(target),
    VaultProtocolBytes.u16(media),
    VaultProtocolBytes.u16(0),
    VaultProtocolBytes.u32(keyVersion),
    VaultProtocolBytes.u32(generation),
    VaultProtocolBytes.uuid(asset),
    entry == null ? Uint8List(16) : VaultProtocolBytes.uuid(entry),
    nonce,
    ciphertext,
  ]);
}

/// The plaintext, or `null` for any rejection.
Uint8List? frozenOpenAsset({
  required Uint8List container,
  required String mime,
  required String org,
  required String vault,
  required String asset,
  String? entry,
  required int keyVersion,
  required int generation,
  required Uint8List baseKey,
}) {
  int u16(int o) => (container[o] << 8) | container[o + 1];
  int u32(int o) =>
      (container[o] << 24) |
      (container[o + 1] << 16) |
      (container[o + 2] << 8) |
      container[o + 3];
  final target = entry == null ? 1 : 2;
  final media = _mediaIds[mime]!;
  if (container.length <= 84 + 16 ||
      ascii.decode(container.sublist(0, 8), allowInvalid: true) != 'PLDNV2AS' ||
      u16(8) != 1 ||
      u16(10) != 2 ||
      u16(12) != 1 ||
      u16(14) != target ||
      u16(16) != media ||
      u16(18) != 0 ||
      u32(20) != keyVersion ||
      u32(24) != generation ||
      VaultProtocolBytes.hexEncode(Uint8List.sublistView(container, 28, 44)) !=
          asset.replaceAll('-', '') ||
      (entry == null
          ? container.sublist(44, 60).any((b) => b != 0)
          : VaultProtocolBytes.hexEncode(
                  Uint8List.sublistView(container, 44, 60),
                ) !=
                entry.replaceAll('-', ''))) {
    return null;
  }
  try {
    return core.xchachaOpen(
      ciphertext: Uint8List.sublistView(container, 84),
      aad: _aad(
        org,
        vault,
        asset,
        target,
        entry,
        media,
        keyVersion,
        generation,
      ),
      nonce: Uint8List.sublistView(container, 60, 84),
      key: _key(baseKey, org, vault, target, entry, keyVersion, generation),
    );
  } on core.PalladinCryptoException {
    return null;
  }
}
