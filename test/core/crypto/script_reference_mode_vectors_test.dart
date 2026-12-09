import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../support/vector_helpers.dart';

void main() {
  final fixture = readJsonFixture(
    'test/fixtures/script-execution-v1/reference-mode-cases.json',
  );

  for (final raw in fixture['referenceModeCases'] as List<dynamic>) {
    final testCase = raw as Map<String, dynamic>;
    test(testCase['name'], () {
      String project() => core.plaintextProject(
        kind: 'scriptReferencePayload',
        secretJson: jsonEncode(testCase['memberSecret']),
        fieldIds: List<String>.from(testCase['fieldIds'] as List),
        nowMs: 0,
      );
      if (testCase['rejected'] == true) {
        expect(project, throwsA(isA<core.PalladinCryptoException>()));
      } else {
        expect(
          (jsonDecode(project()) as Map<String, dynamic>)['fields'],
          testCase['fields'],
        );
      }
    });
  }
}
