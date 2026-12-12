import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../support/vector_helpers.dart';

void main() {
  // The vector's access context carries JavaScript timestamps that the mobile
  // cache state never produces, so it is opened through the core binding.
  test('the core opens the shared vector and rejects its negatives', () {
    final vector = readJsonFixture(
      'test/fixtures/member-search-index-v1/vectors.json',
    );
    final binding = vector['binding'] as Map<String, dynamic>;
    core.MemberSearchIndexStream stream([String? sequence]) =>
        core.MemberSearchIndexStream(
          scope: binding['scope'] as String,
          sequence: sequence ?? binding['sequence'] as String,
          accessContext: binding['accessContext'] as String,
        );
    final vaultKey = testKeyFrom(
      'vault-key',
      base64Url.decode(base64Url.normalize(vector['vaultKey'] as String)),
    );
    final opened = core.openMemberSearchIndex(
      encoded: vector['encoded'] as String,
      stream: stream(),
      vaultKey: vaultKey,
    );
    int byId(Object? a, Object? b) => ((a! as Map)['entryId'] as String)
        .compareTo((b! as Map)['entryId'] as String);
    expect(
      (jsonDecode(opened.rowsJson()) as List)..sort(byId),
      (vector['rows'] as List).toList()..sort(byId),
    );
    for (final raw in vector['negative'] as List) {
      final negative = raw as Map<String, dynamic>;
      expect(
        () => core.openMemberSearchIndex(
          encoded: negative['encoded'] as String,
          stream: stream(negative['sequence'] as String?),
          vaultKey: vaultKey,
        ),
        throwsA(isA<core.PalladinCryptoException>()),
        reason: negative['name'] as String,
      );
    }
  });
}
