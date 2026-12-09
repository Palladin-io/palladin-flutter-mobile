import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:palladin_crypto/test_vectors.dart' as vectors;

import 'presentation_asset_reference.dart';

Uint8List _bytes(Random random, int length) =>
    Uint8List.fromList(List.generate(length, (_) => random.nextInt(256)));

String _uuid(Random random) {
  final hex = List.generate(32, (_) => random.nextInt(16).toRadixString(16));
  return '${hex.sublist(0, 8).join()}-${hex.sublist(8, 12).join()}-4'
      '${hex.sublist(13, 16).join()}-a${hex.sublist(17, 20).join()}-'
      '${hex.sublist(20).join()}';
}

/// Structurally valid synthetic images: signature and terminator only.
(Uint8List, String) _image(Random random) {
  final body = _bytes(random, 32 + random.nextInt(200));
  switch (random.nextInt(3)) {
    case 0:
      return (
        Uint8List.fromList([
          137, 80, 78, 71, 13, 10, 26, 10, ...body,
          0, 0, 0, 0, 73, 69, 78, 68, 0xae, 0x42, 0x60, 0x82, //
        ]),
        'image/png',
      );
    case 1:
      return (
        Uint8List.fromList([0xff, 0xd8, ...body, 0xff, 0xd9]),
        'image/jpeg',
      );
    default:
      final payload = [...ascii.encode('WEBP'), ...body];
      final length = payload.length;
      return (
        Uint8List.fromList([
          ...ascii.encode('RIFF'),
          length & 0xff, (length >> 8) & 0xff, (length >> 16) & 0xff,
          (length >> 24) & 0xff, ...payload, //
        ]),
        'image/webp',
      );
  }
}

void main() {
  test('containers match the frozen Dart format and open both ways', () {
    final random = Random(6919);
    for (var index = 0; index < 10000; index++) {
      final (image, mime) = _image(random);
      final org = _uuid(random);
      final vault = _uuid(random);
      final asset = _uuid(random);
      final entry = random.nextBool() ? _uuid(random) : null;
      final keyVersion = 1 + random.nextInt(1 << 20);
      final generation = 1 + random.nextInt(1 << 20);
      final baseKey = _bytes(random, 32);
      final nonce = _bytes(random, 24);
      final scope = jsonEncode({
        'organizationId': org,
        'vaultId': vault,
        'assetId': asset,
        'target': entry == null ? 1 : 2,
        'entryId': entry,
        'keyVersion': keyVersion,
        'memberKeyGeneration': generation,
      });
      final frozen = frozenSealAsset(
        plaintext: image,
        mime: mime,
        org: org,
        vault: vault,
        asset: asset,
        entry: entry,
        keyVersion: keyVersion,
        generation: generation,
        baseKey: baseKey,
        nonce: nonce,
      );
      expect(
        vectors.sealPresentationAssetForVectors(
          plaintext: image,
          mime: mime,
          scopeJson: scope,
          baseKey: baseKey,
          nonce: nonce,
        ),
        frozen,
        reason: 'case $index',
      );
      final opened = core.openPresentationAsset(
        container: frozen,
        scopeJson: scope,
        baseKey: baseKey,
        expectedMime: mime,
      );
      expect(opened.bytes, image);
      expect(opened.mime, mime);
      final fresh = core.sealPresentationAsset(
        plaintext: image,
        mime: mime,
        scopeJson: scope,
        baseKey: baseKey,
      );
      expect(
        frozenOpenAsset(
          container: fresh,
          mime: mime,
          org: org,
          vault: vault,
          asset: asset,
          entry: entry,
          keyVersion: keyVersion,
          generation: generation,
          baseKey: baseKey,
        ),
        image,
      );
      final tampered = Uint8List.fromList(frozen)
        ..[random.nextInt(frozen.length)] ^= 1 << random.nextInt(8);
      Object? coreOpen(Uint8List container, String scopeJson) {
        try {
          return core
              .openPresentationAsset(
                container: container,
                scopeJson: scopeJson,
                baseKey: baseKey,
                expectedMime: mime,
              )
              .bytes;
        } on core.PalladinCryptoException {
          return null;
        }
      }

      expect(
        coreOpen(tampered, scope),
        frozenOpenAsset(
          container: tampered,
          mime: mime,
          org: org,
          vault: vault,
          asset: asset,
          entry: entry,
          keyVersion: keyVersion,
          generation: generation,
          baseKey: baseKey,
        ),
        reason: 'case $index',
      );
      final otherAsset = jsonEncode({
        ...jsonDecode(scope) as Map,
        'assetId': _uuid(random),
      });
      expect(coreOpen(frozen, otherAsset), isNull);
    }
  });
}
