import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/vault/data/services/member_search_index_codec.dart';
import 'package:mobile_palladin/features/vault/data/services/member_sync_cache.dart';
import 'package:mobile_palladin/features/vault/domain/entities/member_index_entry.dart';

import '../../features/vault/data/services/member_search_index_codec_test.dart'
    show state;
import 'reference/member_search_index_reference.dart';

/// CVT-690 gate: the core search index codec against the pre-switch Dart
/// codec. Sealing is randomized, so the gate is a cross matrix: each side
/// opens and rebinds what the other sealed, and both reject the same
/// tampered, rebound or wrongly keyed caches.
void main() {
  const codec = MemberSearchIndexCodec();
  const reference = ReferenceSearchIndexCodec();
  final random = Random(690);

  Uint8List key() =>
      Uint8List.fromList(List.generate(32, (_) => random.nextInt(256)));

  String text(int maximum) => String.fromCharCodes(
    List.generate(
      random.nextInt(maximum + 1),
      (_) =>
          [0x41, 0x7a, 0xe9, 0x4e2d, 0x1f600][random.nextInt(5)] +
          random.nextInt(3),
    ),
  );

  List<MemberIndexEntry> entries() => List.generate(
    random.nextInt(40),
    (index) => MemberIndexEntry(
      entryId: 'entry-$index-${random.nextInt(1 << 30)}',
      entryType: random.nextInt(4),
      memberLabel: text(20),
      searchFields: List.generate(random.nextInt(4), (_) => text(12)),
      revision: '${random.nextInt(1000)}',
      currentKeyVersion: 1 + random.nextInt(9),
      state: MemberEntryState
          .values[random.nextInt(MemberEntryState.values.length)],
      autofillDomains: List.generate(random.nextInt(3), (_) => text(10)),
      iconReference: random.nextBool() ? text(8) : null,
      username: random.nextBool() ? text(8) : null,
      corrupt: random.nextBool(),
    ),
  );

  List<Map<String, Object?>> rows(List<MemberIndexEntry> values) =>
      [
        for (final value in values)
          {
            'entryId': value.entryId,
            'entryType': value.entryType,
            'memberLabel': value.memberLabel,
            'searchFields': value.searchFields,
            'revision': value.revision,
            'currentKeyVersion': value.currentKeyVersion,
            'state': value.state.name,
            'autofillDomains': value.autofillDomains,
            'iconReference': value.iconReference,
            'username': value.username,
            'corrupt': value.corrupt,
          },
      ]..sort(
        (a, b) => (a['entryId']! as String).compareTo(b['entryId']! as String),
      );

  Future<String?> openWithCore(
    String encoded,
    MemberSyncCacheState cacheState,
    Uint8List k,
  ) async {
    try {
      final opened = await codec.open(
        encoded: encoded,
        state: cacheState,
        vaultKey: k,
      );
      return jsonEncode(rows(opened.entries));
    } on MemberSearchIndexException {
      return null;
    }
  }

  Future<String?> openWithReference(
    String encoded,
    MemberSyncCacheState cacheState,
    Uint8List k,
  ) async {
    try {
      final opened = await reference.open(
        encoded: encoded,
        state: cacheState,
        vaultKey: k,
      );
      return jsonEncode(rows(opened.entries));
    } on MemberSearchIndexException {
      return null;
    }
  }

  test('300 random caches cross-open, rebind and reject alike', () async {
    var accepted = 0;
    var rejected = 0;
    for (var index = 0; index < 300; index++) {
      final values = entries();
      final vaultKey = key();
      final sequence = '${random.nextInt(1 << 32)}';
      final cacheState = state(sequence: sequence);
      final expected = jsonEncode(rows(values));
      final encoded = index.isEven
          ? (await codec.seal(
              entries: values,
              state: cacheState,
              vaultKey: vaultKey,
            )).encoded
          : (await reference.seal(
              entries: values,
              state: cacheState,
              vaultKey: vaultKey,
            )).encoded;

      expect(await openWithCore(encoded, cacheState, vaultKey), expected);
      expect(await openWithReference(encoded, cacheState, vaultKey), expected);
      accepted++;

      final nextState = state(sequence: '${int.parse(sequence) + 1}');
      final reboundByCore = await codec.rebind(
        previous: await codec.open(
          encoded: encoded,
          state: cacheState,
          vaultKey: vaultKey,
        ),
        state: nextState,
        vaultKey: vaultKey,
      );
      expect(
        await openWithReference(reboundByCore!.encoded, nextState, vaultKey),
        expected,
      );
      final reboundByReference = await reference.rebind(
        previous: await reference.open(
          encoded: encoded,
          state: cacheState,
          vaultKey: vaultKey,
        ),
        state: nextState,
        vaultKey: vaultKey,
      );
      expect(
        await openWithCore(reboundByReference!.encoded, nextState, vaultKey),
        expected,
      );

      final (tampered, tamperedState, tamperedKey) = switch (random.nextInt(
        4,
      )) {
        0 => (encoded, cacheState, key()),
        1 => (encoded, nextState, vaultKey),
        2 => (
          encoded,
          state(sequence: sequence, changes: {'memberKeyGeneration': 2}),
          vaultKey,
        ),
        _ => (_flipCiphertext(encoded, random), cacheState, vaultKey),
      };
      expect(await openWithCore(tampered, tamperedState, tamperedKey), isNull);
      expect(
        await openWithReference(tampered, tamperedState, tamperedKey),
        isNull,
      );
      rejected++;
    }
    expect(accepted, 300);
    expect(rejected, 300);
  });
}

String _flipCiphertext(String encoded, Random random) {
  final value = jsonDecode(encoded) as Map<String, dynamic>;
  final chunks = List<String>.from(value['chunks'] as List);
  final bucket = random.nextInt(chunks.length);
  final raw = base64.decode(base64.normalize(chunks[bucket]));
  raw[random.nextInt(raw.length)] ^= 1;
  chunks[bucket] = base64.encode(raw);
  value['chunks'] = chunks;
  return jsonEncode(value);
}
