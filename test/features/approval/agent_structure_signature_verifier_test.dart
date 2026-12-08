import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/signature/signature_suite.dart';
import 'package:mobile_palladin/features/approval/data/services/agent_structure_signature_verifier.dart';
import 'package:sodium/sodium_sumo.dart';

import '../../support/native_sodium.dart';

void main() {
  final contract = readJsonFixture(
    'test/fixtures/agent-structure-signatures-v1/contract.json',
  );
  final fixture = readJsonFixture(
    'test/fixtures/agent-structure-signatures-v1/fixture.json',
  );
  final keys = fixture['keys'] as Map<String, dynamic>;
  late SodiumSumo sodium;
  late AgentStructureSignatureVerifier verifier;

  setUpAll(() async {
    sodium = await loadTestSodium();
    verifier = AgentStructureSignatureVerifier(SignatureSuiteService(sodium));
  });

  SigningKeyPublication keyFor(String name) =>
      SigningKeyPublication.fromJson(keys[name] as Map<String, dynamic>);

  ReasonSignedParts partsFrom(Map<String, dynamic> json) => ReasonSignedParts(
    descriptorAad: hexBytes(json['descriptorAadHex'] as String),
    encodedSuitePayload: b64urlBytes(json['encodedSuitePayload'] as String),
    wrapperSuiteId: json['wrapperSuiteId'] as String,
    encodedSealedKeyPackage: b64urlBytes(
      json['encodedSealedKeyPackage'] as String,
    ),
  );

  final reasonParts = fixture['reasonParts'] as Map<String, dynamic>;

  void verify(Map<String, dynamic> vector, {SigningKeyPublication? key}) {
    final currentKey = key ?? keyFor(vector['currentKey'] as String);
    if (vector['kind'] == 'submission') {
      return verifier.verifySubmission(
        currentKey: currentKey,
        submission: vector['submission'] as Map<String, dynamic>,
      );
    }
    final reason = vector['reason'] as Map<String, dynamic>;
    verifier.verifyReason(
      currentKey: currentKey,
      signatureSuiteId: reason['signatureSuiteId'] as String?,
      agentSigningKeyVersion: reason['agentSigningKeyVersion'] as int?,
      agentSignature: reason['agentSignature'] as String,
      parts: partsFrom(
        (vector['parts'] ?? reasonParts) as Map<String, dynamic>,
      ),
    );
  }

  Matcher failsWith(String code) => throwsA(
    isA<AgentStructureSignatureException>().having(
      (error) => error.code.wireValue,
      'code',
      code,
    ),
  );

  // Mobile verifies submissions and reasons; it never verifies the Agent
  // encryption key rotation statement.
  bool supported(Map<String, dynamic> vector) =>
      vector['kind'] == 'submission' || vector['kind'] == 'reason';

  Map<String, dynamic> vectorNamed(String name) => (fixture['vectors'] as List)
      .cast<Map<String, dynamic>>()
      .singleWhere((vector) => vector['name'] == name);

  test('error codes match the contract', () {
    expect(
      AgentStructureSignatureErrorCode.values.map((code) => code.wireValue),
      contract['errors'],
    );
  });

  for (final vector
      in (fixture['vectors'] as List).cast<Map<String, dynamic>>().where(
        supported,
      )) {
    test('positive ${vector['name']}', () {
      final transcriptHex = vector['transcriptHex'] as String?;
      if (transcriptHex != null) {
        final reason = vector['reason'] as Map<String, dynamic>?;
        final transcript = reason == null
            ? AgentStructureSignatureVerifier.submissionTranscript(
                vector['submission'] as Map<String, dynamic>,
              )
            : AgentStructureSignatureVerifier.reasonTranscript(
                signatureSuiteId: reason['signatureSuiteId'] as String,
                agentSigningKeyVersion: reason['agentSigningKeyVersion'] as int,
                parts: partsFrom(reasonParts),
              );
        expect(toHex(transcript), transcriptHex);
      }
      verify(vector);
    });
  }

  for (final vector
      in (fixture['negative'] as List).cast<Map<String, dynamic>>().where(
        supported,
      )) {
    test(
      'negative ${vector['name']} fails with ${vector['expectedError']}',
      () => expect(
        () => verify(vector),
        failsWith(vector['expectedError'] as String),
      ),
    );
  }

  group('the current key alone is the authority', () {
    test('hybrid submission against the frozen Ed25519 key', () {
      expect(
        () =>
            verify(vectorNamed('submission-v3-hybrid'), key: keyFor('ed25519')),
        failsWith('suite-mismatch'),
      );
    });

    test('frozen submission is a downgrade once the key is hybrid', () {
      expect(
        () => verify(
          vectorNamed('submission-v2-ed25519-before-rotation'),
          key: keyFor('hybrid'),
        ),
        failsWith('legacy-format-rejected'),
      );
    });

    test('frozen reason is a downgrade once the key is hybrid', () {
      expect(
        () => verify(
          vectorNamed('reason-ed25519-before-rotation'),
          key: keyFor('hybrid'),
        ),
        failsWith('legacy-format-rejected'),
      );
    });

    test('another Agent hybrid key with the same version', () {
      final other = SignatureSuiteService(
        sodium,
      ).generateKeyPair(SignatureSuiteIds.ed25519MlDsa65);
      addTearDown(
        () => other.privateKey.fillRange(0, other.privateKey.length, 0),
      );
      expect(
        () => verify(
          vectorNamed('submission-v3-hybrid'),
          key: SigningKeyPublication(
            signatureSuiteId: SignatureSuiteIds.ed25519MlDsa65,
            keyKind: SigningKeyKinds.agentSigning,
            keyVersion: 2,
            publicKey: b64url(other.publicKey),
          ),
        ),
        failsWith('verification-failed'),
      );
    });

    test('a Vault signing key is not an Agent signing authority', () {
      expect(
        () => verify(
          vectorNamed('submission-v3-hybrid'),
          key: SigningKeyPublication.fromJson({
            ...keys['hybrid'] as Map<String, dynamic>,
            'keyKind': SigningKeyKinds.vaultSigning,
          }),
        ),
        failsWith('signer-mismatch'),
      );
    });
  });

  test('a reason with only one versioned header field is malformed', () {
    final reason = vectorNamed('reason-hybrid')['reason'] as Map;
    expect(
      () => verifier.verifyReason(
        currentKey: keyFor('hybrid'),
        signatureSuiteId: reason['signatureSuiteId'] as String,
        agentSigningKeyVersion: null,
        agentSignature: reason['agentSignature'] as String,
        parts: partsFrom(reasonParts),
      ),
      throwsFormatException,
    );
  });

  test('an unknown submission schema is malformed', () {
    final submission = Map<String, dynamic>.of(
      vectorNamed('submission-v3-hybrid')['submission'] as Map<String, dynamic>,
    )..['schema'] = 'palladin.agent-entry-submission.v4';
    expect(
      () => verifier.verifySubmission(
        currentKey: keyFor('hybrid'),
        submission: submission,
      ),
      throwsFormatException,
    );
  });

  test('submission transcript is canonical JSON without the signature', () {
    final transcript = AgentStructureSignatureVerifier.submissionTranscript({
      'b': 1,
      'agentSignature': 'x',
      'a': 'é',
    });
    final prefix = ascii.encode(
      AgentStructureSignatureVerifier.submissionContext,
    );
    expect(
      utf8.decode(transcript.sublist(prefix.length + 2)),
      '{"a":"é","b":1}',
    );
  });
}
