// Removal gate for the Dart Entry sharing v1 implementation: the frozen Dart
// code and the Rust core must agree on AAD bytes, open each other's packets
// and reject the same scopes.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_sharing/entry_share_aad.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_sharing/entry_share_crypto_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_share.dart';

import 'reference/dart_entry_share_aad.dart' as old;
import 'reference/dart_entry_share_crypto_service.dart' as old_service;

const _cases = 10000;
final _random = Random(6906);

Uint8List _bytes(int length) =>
    Uint8List.fromList(List.generate(length, (_) => _random.nextInt(256)));

String _uuid() {
  final bytes = _bytes(16);
  bytes[6] = (bytes[6] & 0x0f) | ((1 + _random.nextInt(8)) << 4);
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

String _two(int value) => value.toString().padLeft(2, '0');

String _expiry() {
  final year = 1970 + _random.nextInt(100);
  final fraction = switch (_random.nextInt(3)) {
    0 => '',
    1 => '.${_random.nextInt(1000).toString().padLeft(3, '0')}',
    _ =>
      '.${List.generate(1 + _random.nextInt(9), (_) => _random.nextInt(10)).join()}',
  };
  return '$year-${_two(1 + _random.nextInt(12))}-${_two(1 + _random.nextInt(28))}'
      'T${_two(_random.nextInt(24))}:${_two(_random.nextInt(60))}:'
      '${_two(_random.nextInt(60))}${fraction}Z';
}

EntryShareScope _scope() {
  final scope = {
    'shareId': _uuid(),
    'organizationId': _uuid(),
    'vaultId': _uuid(),
    'entryId': _uuid(),
    'sourceRevision': '${1 + _random.nextInt(1 << 31) * (1 << 20)}',
    'expiresAt': _expiry(),
  };
  switch (_random.nextInt(12)) {
    case 0:
      scope['entryId'] = scope['entryId']!.toUpperCase();
    case 1:
      scope['sourceRevision'] = '0${scope['sourceRevision']}';
    case 2:
      scope['sourceRevision'] = '18446744073709551616';
    case 3:
      scope['expiresAt'] = scope['expiresAt']!.replaceFirst('Z', '+00:00');
    case 4:
      scope['expiresAt'] = '2023-02-29T00:00:00Z';
    case 5:
      scope['expiresAt'] = '1969-12-31T23:59:59Z';
    case 6:
      scope['shareId'] = '00000000-0000-0000-0000-000000000000';
    default:
      break;
  }
  return EntryShareScope(
    shareId: scope['shareId']!,
    organizationId: scope['organizationId']!,
    vaultId: scope['vaultId']!,
    entryId: scope['entryId']!,
    sourceRevision: scope['sourceRevision']!,
    expiresAt: scope['expiresAt']!,
  );
}

EntryShareSnapshot _snapshot() => EntryShareSnapshot.fromJson({
  'schema': 'palladin.entry-share.v1',
  'title': 'Title ${_random.nextInt(1 << 30)} ąęł🔐',
  'entryType': 'credential',
  'fields': [
    {
      'id': 'credential.password',
      'label': 'Password',
      'type': 'concealed',
      'value': base64Encode(_bytes(_random.nextInt(64))),
    },
  ],
});

String _outcome(Object? Function() call) {
  try {
    return base64Encode(call()! as List<int>);
  } on EntryShareException {
    return 'invalid';
  }
}

void main() {
  const current = EntryShareCryptoService();
  const reference = old_service.EntryShareCryptoService();

  test('AAD bytes and scope rejections are identical', () {
    for (var i = 0; i < _cases; i++) {
      final scope = _scope();
      expect(
        _outcome(() => entryShareAad(scope)),
        _outcome(() => old.entryShareAad(scope)),
        reason: '${scope.entryId} ${scope.sourceRevision} ${scope.expiresAt}',
      );
    }
  });

  test('packets open across implementations; tampering fails alike', () async {
    var opened = 0;
    for (var i = 0; i < _cases; i++) {
      final scope = _scope();
      final snapshot = _snapshot();
      final fromCore = i.isEven;
      PreparedEntryShare? prepared;
      old_service.PreparedEntryShare? oldPrepared;
      try {
        if (fromCore) {
          prepared = await current.prepare(scope: scope, snapshot: snapshot);
        } else {
          oldPrepared = await reference.prepare(
            scope: scope,
            snapshot: snapshot,
          );
        }
      } on EntryShareException {
        await expectLater(
          fromCore
              ? reference.prepare(scope: scope, snapshot: snapshot)
              : current.prepare(scope: scope, snapshot: snapshot),
          throwsA(isA<EntryShareException>()),
        );
        continue;
      }
      final packet = prepared?.packet ?? oldPrepared!.packet;
      final key = prepared?.secrets.key ?? oldPrepared!.secrets.key;
      var ciphertext = packet.ciphertext;
      if (_random.nextInt(4) == 0) {
        final bytes = base64Decode(ciphertext);
        bytes[_random.nextInt(bytes.length)] ^= 1;
        ciphertext = base64Encode(bytes);
      }
      final tamperedPacket = EntryShareCiphertext(
        nonce: packet.nonce,
        ciphertext: ciphertext,
      );
      Future<String> run(Future<EntryShareSnapshot> Function() open) async {
        try {
          return jsonEncode((await open()).toJson());
        } on EntryShareException {
          return 'invalid';
        }
      }

      final newResult = await run(
        () => current.open(
          packet: tamperedPacket,
          authority: scope,
          requestedShareId: scope.shareId,
          key: key,
        ),
      );
      final oldResult = await run(
        () => reference.open(
          packet: tamperedPacket,
          authority: scope,
          requestedShareId: scope.shareId,
          key: key,
        ),
      );
      expect(newResult, oldResult);
      if (newResult != 'invalid') {
        opened++;
        expect(newResult, jsonEncode(snapshot.toJson()));
      }
      prepared?.dispose();
      oldPrepared?.dispose();
    }
    expect(opened, greaterThan(_cases ~/ 4));
  });
}
