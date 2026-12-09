import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_aad.dart';

import 'vault_aad_reference.dart';

String _uuid(Random random) {
  final hex = List.generate(32, (_) => random.nextInt(16).toRadixString(16));
  return '${hex.sublist(0, 8).join()}-${hex.sublist(8, 12).join()}-4'
      '${hex.sublist(13, 16).join()}-a${hex.sublist(17, 20).join()}-'
      '${hex.sublist(20).join()}';
}

Object _value(Random random, String type) => switch (type) {
  'u16' => random.nextInt(1 << 16),
  'u32' => random.nextInt(1 << 32),
  'u64' => '${random.nextInt(1 << 32) * (1 << 20) + random.nextInt(1 << 20)}',
  'uuid' => _uuid(random),
  'bytes' =>
    base64Url
        .encode(
          List.generate(1 + random.nextInt(64), (_) => random.nextInt(256)),
        )
        .replaceAll('=', ''),
  _ =>
    '2026-${(1 + random.nextInt(12)).toString().padLeft(2, '0')}-'
        '${(1 + random.nextInt(28)).toString().padLeft(2, '0')}T12:00:00Z',
};

Map<String, Object?> _context(Random random, VaultAadProfile profile) {
  final context = <String, Object?>{
    'header': <String, Object?>{'protocolVersion': 2, 'algorithmSuite': 1},
  };
  for (final (source, type, constant) in frozenBindings(profile)) {
    if (source == 'header.protocolVersion' ||
        source == 'header.algorithmSuite') {
      continue;
    }
    final value = constant ?? _value(random, type);
    if (source.startsWith('header.')) {
      (context['header']! as Map)[source.substring(7)] = value;
    } else {
      context[source] = value;
    }
  }
  return context;
}

Object? _outcome(Object? Function() call) {
  try {
    return call();
  } on FormatException {
    return 'rejected';
  }
}

void main() {
  test('AAD bytes match the frozen Dart encoder for every profile', () {
    final random = Random(6916);
    for (var index = 0; index < 10000; index++) {
      final profile =
          VaultAadProfile.values[index % VaultAadProfile.values.length];
      final context = _context(random, profile);
      expect(
        encodeVaultAad(profile, context),
        frozenEncodeVaultAad(profile, context),
        reason: 'case $index ${jsonEncode(context)}',
      );
    }
  });

  test('binding checks and malformed contexts fail identically', () {
    final random = Random(6917);
    for (var index = 0; index < 10000; index++) {
      final profile =
          VaultAadProfile.values[index % VaultAadProfile.values.length];
      final context = _context(random, profile);
      final header = context['header']! as Map;
      for (final key in [
        'resourceRevision',
        'keyVersion',
        'memberKeyGeneration',
      ]) {
        if (random.nextBool()) {
          final candidates = context.values.whereType<Object>().where(
            (value) => value is! Map,
          );
          header[key] = random.nextBool()
              ? candidates.elementAt(random.nextInt(candidates.length))
              : random.nextInt(9);
        }
      }
      final mutation = random.nextInt(5);
      final keys = context.keys.where((key) => key != 'header').toList();
      final key = keys[random.nextInt(keys.length)];
      switch (mutation) {
        case 0:
          context.remove(key);
        case 1:
          context[key] = 'NOT-CANONICAL';
        case 2:
          header['protocolVersion'] = 3;
        default:
      }
      expect(
        _outcome(() {
          assertVaultEnvelopeBindings(profile, context);
          return 'accepted';
        }),
        _outcome(() {
          frozenAssertVaultEnvelopeBindings(profile, context);
          return 'accepted';
        }),
        reason: 'case $index ${profile.name} ${jsonEncode(context)}',
      );
    }
  });

  // Intended divergence: a u64 is canonical decimal text, as in TypeScript.
  // The frozen encoder also accepted a Dart int.
  test('a u64 given as a number is rejected', () {
    final context = _context(Random(6918), VaultAadProfile.memberSecret);
    context['revision'] = 7;
    expect(
      frozenEncodeVaultAad(VaultAadProfile.memberSecret, context),
      isNotEmpty,
    );
    expect(
      () => encodeVaultAad(VaultAadProfile.memberSecret, context),
      throwsFormatException,
    );
  });
}
