import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_aad.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_bytes.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_envelope_service.dart';

import 'reference/vault_envelope_reference.dart';

/// CVT-690 gate: the core-backed Vault protocol 2 envelope service against the
/// pre-switch Dart logic, on the shared vectors and 10 000 random cases.
void main() {
  const core = VaultProtocolEnvelopeService();
  const reference = ReferenceVaultEnvelopeService();
  final root = Directory('test/fixtures/vault_protocol_2/vectors');
  Map<String, Object?> read(String name) =>
      (jsonDecode(File('${root.path}/$name').readAsStringSync()) as Map)
          .cast<String, Object?>();
  final templates = [
    ...read('envelopes.json')['aeadVectors']! as List,
    ...read('rotation.json')['pendingAeadVectors']! as List,
  ].map((value) => (value as Map).cast<String, Object?>()).toList();

  VaultAadProfile profile(Object? name) =>
      VaultAadProfile.values.singleWhere((value) => value.wireName == name);

  Map<String, Object?> deepCopy(Map<String, Object?> value) =>
      (jsonDecode(jsonEncode(value)) as Map).cast<String, Object?>();

  Map<String, Object?> contextOf(Map<String, Object?> envelope) {
    final context = deepCopy(envelope)
      ..remove('ciphertext')
      ..remove('wrappedEntryDekByVk');
    (context['header']! as Map).remove('nonce');
    return context;
  }

  Future<(bool, String?)> outcome(Future<Uint8List> Function() open) async {
    try {
      return (true, VaultProtocolBytes.hexEncode(await open()));
    } on FormatException {
      return (false, null);
    }
  }

  test(
    'both implementations open every shared positive vector alike',
    () async {
      for (final vector in templates) {
        final envelope = (vector['envelope']! as Map).cast<String, Object?>();
        final header = (envelope['header']! as Map).cast<String, Object?>();
        final expected = VaultEnvelopeExpectations(
          aadContext: envelope,
          minimumMemberKeyGeneration: header['memberKeyGeneration']! as int,
        );
        Future<Uint8List> open(VaultEnvelopeCryptography service) =>
            service.decrypt(
              profile: profile(vector['aadProfile']),
              envelope: envelope,
              key: VaultProtocolBytes.hex(
                vector['decryptionKeyHex']! as String,
              ),
              expected: expected,
            );
        expect(
          await outcome(() => open(core)),
          await outcome(() => open(reference)),
          reason: vector['id'] as String,
        );
        expect(
          VaultProtocolBytes.hexEncode(await open(core)),
          vector['plaintextHex'],
        );
      }
    },
  );

  test('10 000 random seal/open cases agree in both directions', () async {
    final random = Random(690);
    Uint8List bytes(int length) =>
        Uint8List.fromList(List.generate(length, (_) => random.nextInt(256)));
    var accepted = 0;
    var rejected = 0;
    for (var index = 0; index < 10000; index++) {
      final template = templates[random.nextInt(templates.length)];
      final aadProfile = profile(template['aadProfile']);
      final context = contextOf(
        (template['envelope']! as Map).cast<String, Object?>(),
      );
      final header = (context['header']! as Map).cast<String, Object?>();
      final generation = header['memberKeyGeneration']! as int;
      final limit =
          VaultProtocolEnvelopeService.maximumCiphertextBytes(aadProfile) - 16;
      final plaintext = bytes(random.nextInt(min(limit, 600) + 1));
      final key = bytes(32);
      final sealer = index.isEven ? core : reference;
      final opener = index.isEven ? reference : core;
      final sealed = await sealer.encrypt(
        profile: aadProfile,
        context: context,
        plaintext: plaintext,
        key: key,
      );
      final ciphertextField =
          (template['envelope']! as Map).containsKey('wrappedEntryDekByVk')
          ? 'wrappedEntryDekByVk'
          : 'ciphertext';
      final envelope = deepCopy(context)
        ..[ciphertextField] = sealed['ciphertext'];
      (envelope['header']! as Map)['nonce'] = sealed['nonce'];
      var openKey = key;
      var minimum = generation;
      var expectedContext = context;
      switch (random.nextInt(6)) {
        case 0:
          openKey = bytes(32);
        case 1:
          final raw = VaultProtocolBytes.base64UrlDecode(
            envelope[ciphertextField]! as String,
          );
          raw[random.nextInt(raw.length)] ^= 1 << random.nextInt(8);
          envelope[ciphertextField] = VaultProtocolBytes.base64UrlEncode(raw);
        case 2:
          minimum = generation + 1 + random.nextInt(3);
        case 3:
          final changed = deepCopy(context);
          final changedHeader = changed['header']! as Map;
          final numeric = [
            for (final entry in changedHeader.entries)
              if (entry.value is int) entry.key,
          ];
          if (numeric.isNotEmpty) {
            final field = numeric[random.nextInt(numeric.length)];
            changedHeader[field] = (changedHeader[field]! as int) + 1;
          }
          expectedContext = changed;
        default:
          break;
      }
      Future<Uint8List> open(VaultEnvelopeCryptography service) =>
          service.decrypt(
            profile: aadProfile,
            envelope: envelope,
            key: openKey,
            expected: VaultEnvelopeExpectations(
              aadContext: expectedContext,
              minimumMemberKeyGeneration: minimum,
            ),
          );
      final fromOpener = await outcome(() => open(opener));
      final fromSealer = await outcome(() => open(sealer));
      expect(fromOpener, fromSealer, reason: 'case $index');
      if (fromOpener.$1) {
        expect(fromOpener.$2, VaultProtocolBytes.hexEncode(plaintext));
        accepted++;
      } else {
        rejected++;
      }
    }
    expect(accepted, greaterThan(3000));
    expect(rejected, greaterThan(3000));
  });
}
