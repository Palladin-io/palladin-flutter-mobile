import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_plaintext_codec.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_plaintext.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../support/vector_helpers.dart';

void main() {
  final cases =
      (readJsonFixture('test/fixtures/member-secret-v1/cases.json')['cases']
              as List)
          .cast<Map<String, dynamic>>();

  group('palladin-protocol member-secret-v1', () {
    for (final vector in cases.where((item) => item['operation'] == 'encode')) {
      test(vector['id'], () {
        final expected = vector['expected'] as Map<String, dynamic>;
        Object? encode() => VaultPlaintextCodec.encode(
          VaultPlaintextKind.memberSecret,
          Map<String, Object?>.from(vector['input'] as Map),
        );
        if (expected['error'] != null) {
          expect(encode, throwsA(isA<VaultPlaintextFormatException>()));
        } else {
          expect(utf8.decode(encode()! as List<int>), expected['canonical']);
        }
      });
    }

    for (final vector in cases.where((item) => item['operation'] == 'parse')) {
      test(vector['id'], () {
        final expected = vector['expected'] as Map<String, dynamic>;
        Map<String, dynamic> parse() => VaultPlaintextCodec.parse(
          VaultPlaintextKind.memberSecret,
          Uint8List.fromList(utf8.encode(vector['inputJson'] as String)),
        );
        if (expected['error'] != null) {
          expect(parse, throwsA(isA<VaultPlaintextFormatException>()));
        } else if (expected.containsKey('canonical')) {
          expect(parse(), jsonDecode(expected['canonical'] as String));
        } else {
          expect(parse()['icon'], expected['icon']);
        }
      });
    }

    // Mobile projects typed secrets; the shared projection is checked here.
    for (final vector in cases.where(
      (item) => item['operation'] == 'projectMemberIndex',
    )) {
      test(vector['id'], () {
        final index =
            jsonDecode(
                  core.plaintextProject(
                    kind: 'memberIndex',
                    secretJson: jsonEncode(vector['input']),
                    fieldIds: const [],
                    nowMs: 0,
                  ),
                )
                as Map<String, dynamic>;
        expect(
          (index['customIndex'] as List).map((field) => (field as Map)['id']),
          (vector['expected'] as Map)['customIndexIds'],
        );
      });
    }
  });

  // jsonEncode escapes the lone surrogate, so it reaches the core unchanged
  // instead of being replaced with U+FFFD.
  test('a lone UTF-16 surrogate in a secret is rejected, never replaced', () {
    final secret =
        cases.firstWhere(
              (item) => item['id'] == 'secret-values-keep-their-bytes',
            )['input']
            as Map;
    final content = Map<String, Object?>.from(secret['content'] as Map)
      ..['password'] = 'pass\udc00';
    expect(
      () => VaultPlaintextCodec.encode(VaultPlaintextKind.memberSecret, {
        ...Map<String, Object?>.from(secret),
        'content': content,
      }),
      throwsA(isA<VaultPlaintextFormatException>()),
    );
  });
}
