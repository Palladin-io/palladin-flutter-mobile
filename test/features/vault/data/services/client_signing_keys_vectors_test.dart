import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/signature/signature_suite.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_signature_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_signing_key.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_plaintext.dart';
import 'package:sodium/sodium_sumo.dart';

import '../../../../support/native_sodium.dart';

void main() {
  final contract = readJsonFixture(
    'test/fixtures/client-signing-keys-v1/contract.json',
  );
  final fixture = readJsonFixture(
    'test/fixtures/client-signing-keys-v1/fixture.json',
  );
  final scope = fixture['scope'] as Map<String, dynamic>;
  final organizationId = scope['organizationId'] as String;
  final vaultId = scope['vaultId'] as String;
  late SodiumSumo sodium;
  late SignatureSuiteService suites;

  setUpAll(() async {
    sodium = await loadTestSodium();
    suites = SignatureSuiteService(sodium);
  });

  SigningKeyPublication vaultKey(int version) => SigningKeyPublication.fromJson(
    (fixture['vaultKeys'] as Map<String, dynamic>)['$version']
        as Map<String, dynamic>,
  );

  VaultSigner signer(int version) => VaultSigner.open(
    suites: suites,
    publication: vaultKey(version),
    plaintext: hexBytes(
      (fixture['vaultPrivateKeysHex'] as Map<String, dynamic>)['$version']
          as String,
    ),
  );

  List<Map<String, dynamic>> vectors(String kind, {bool negative = false}) =>
      (fixture[negative ? 'negative' : 'vectors'] as List)
          .cast<Map<String, dynamic>>()
          .where((vector) => vector['kind'] == kind)
          .toList();

  Matcher failsWith(String code) => throwsA(
    isA<ClientSigningKeyException>().having(
      (error) => error.code.wireValue,
      'code',
      code,
    ),
  );

  void verifySignature(
    SigningKeyPublication key,
    String context,
    Map<String, dynamic> object,
    String signatureField,
  ) {
    final unsigned = Map<String, Object?>.of(object)..remove(signatureField);
    try {
      suites.verify(
        pinned: PinnedSigningKey(
          signatureSuiteId: key.signatureSuiteId,
          keyKind: key.keyKind,
          keyVersion: key.keyVersion,
          fingerprint: b64url(suites.fingerprint(key)),
        ),
        publication: key,
        envelope: SignatureEnvelope(
          signatureSuiteId: key.signatureSuiteId,
          signature: object[signatureField] as String,
        ),
        context: context,
        message: vaultSignatureInput(context, unsigned),
      );
    } on SignatureSuiteException catch (error) {
      throw ClientSigningKeyException(
        ClientSigningKeyErrorCode.values.singleWhere(
          (code) => code.wireValue == error.code.wireValue,
        ),
      );
    }
  }

  test('error codes match the contract', () {
    expect(
      ClientSigningKeyErrorCode.values.map((code) => code.wireValue),
      contract['errors'],
    );
  });

  group('Vault signing key', () {
    test('opens every fixture generation against its publication', () {
      for (final version in [1, 2, 3]) {
        final opened = signer(version);
        expect(opened.signatureSuiteId, vaultKey(version).signatureSuiteId);
        expect(b64url(opened.publicKeyBytes()), vaultKey(version).publicKey);
        opened.dispose();
      }
    });

    test('the suite comes from the publication, never the key length', () {
      final hybridPrivateKey = hexBytes(
        (fixture['vaultPrivateKeysHex'] as Map<String, dynamic>)['2'] as String,
      );
      final ed25519AsLegacy = SigningKeyPublication(
        signatureSuiteId: SignatureSuiteIds.ed25519,
        keyKind: SigningKeyKinds.vaultSigning,
        keyVersion: 2,
        publicKey: b64url(hybridPrivateKey.sublist(32)),
      );
      expect(
        () => VaultSigner.open(
          suites: suites,
          publication: ed25519AsLegacy,
          plaintext: hybridPrivateKey,
        ),
        failsWith('signer-mismatch'),
      );
      expect(
        () => VaultSigner.open(
          suites: suites,
          publication: vaultKey(3),
          plaintext: hybridPrivateKey,
        ),
        failsWith('signer-mismatch'),
      );
    });

    test('a publication with a foreign fingerprint is malformed', () {
      final key = vaultKey(2);
      expect(
        () => vaultSigningPublication({
          'protocolVersion': 2,
          'schemeId': key.signatureSuiteId,
          'keyKind': 'manifestSigning',
          'keyVersion': 2,
          'encodedPublicKey': key.publicKey,
          'fingerprint': b64url(suites.fingerprint(vaultKey(3))),
        }, suites),
        failsWith('malformed-publication'),
      );
    });

    test('a new generation is hybrid with fresh component keys', () {
      final first = VaultSigner.generate(suites: suites, keyVersion: 1);
      final second = VaultSigner.generate(suites: suites, keyVersion: 1);
      expect(first.signatureSuiteId, SignatureSuiteIds.ed25519MlDsa65);
      expect(first.publicKeyBytes(), hasLength(1984));
      expect(first.publication.publicKey, hasLength(2646));
      expect(
        first.publicKeyBytes().sublist(1952),
        isNot(second.publicKeyBytes().sublist(1952)),
      );
      final contract = first.publicKeyContract();
      expect(
        vaultSigningPublication(contract, suites).publicKey,
        first.publication.publicKey,
      );
      first.dispose();
      second.dispose();
    });
  });

  group('continuity', () {
    final chain = (fixture['vaultChain'] as List).cast<Map<String, dynamic>>();

    test('transcripts are byte-identical to the fixture', () {
      for (final vector in vectors('vaultChain')) {
        final expected = vector['continuityTranscriptHex'] as String?;
        if (expected == null) continue;
        final target = vector['targetVersion'] as int;
        final transcript = vaultSigningKeyContinuityTranscript(
          suites: suites,
          organizationId: organizationId,
          vaultId: vaultId,
          previous: vaultKey(target - 1),
          next: vaultKey(target),
        );
        expect(toHex(transcript), expected, reason: vector['name'] as String);
      }
    });

    test('every chain link verifies with its predecessor', () {
      for (final item in chain.skip(1)) {
        final version = item['keyVersion'] as int;
        final previous = vaultKey(version - 1);
        final transcript = vaultSigningKeyContinuityTranscript(
          suites: suites,
          organizationId: organizationId,
          vaultId: vaultId,
          previous: previous,
          next: vaultKey(version),
        );
        suites.verify(
          pinned: PinnedSigningKey(
            signatureSuiteId: previous.signatureSuiteId,
            keyKind: previous.keyKind,
            keyVersion: previous.keyVersion,
            fingerprint: b64url(suites.fingerprint(previous)),
          ),
          publication: previous,
          envelope: SignatureEnvelope(
            signatureSuiteId: previous.signatureSuiteId,
            signature: item['continuitySignature'] as String,
          ),
          context: VaultSignatureContexts.continuity,
          message: transcript,
        );
      }
    });

    test('the Ed25519 key reproduces the migration proof exactly', () {
      final previous = signer(1);
      expect(
        previous.signContinuity(
          organizationId: organizationId,
          vaultId: vaultId,
          next: vaultKey(2),
        ),
        chain[1]['continuitySignature'],
      );
      previous.dispose();
    });

    test('a hedged hybrid proof by the hybrid predecessor verifies', () {
      final previous = signer(2);
      final signature = previous.signContinuity(
        organizationId: organizationId,
        vaultId: vaultId,
        next: vaultKey(3),
      );
      previous.dispose();
      final key = vaultKey(2);
      suites.verify(
        pinned: PinnedSigningKey(
          signatureSuiteId: key.signatureSuiteId,
          keyKind: key.keyKind,
          keyVersion: key.keyVersion,
          fingerprint: b64url(suites.fingerprint(key)),
        ),
        publication: key,
        envelope: SignatureEnvelope(
          signatureSuiteId: key.signatureSuiteId,
          signature: signature,
        ),
        context: VaultSignatureContexts.continuity,
        message: vaultSigningKeyContinuityTranscript(
          suites: suites,
          organizationId: organizationId,
          vaultId: vaultId,
          previous: key,
          next: vaultKey(3),
        ),
      );
    });

    test('a successor must be the next hybrid generation', () {
      final previous = signer(1);
      expect(
        () => previous.signContinuity(
          organizationId: organizationId,
          vaultId: vaultId,
          next: vaultKey(3),
        ),
        failsWith('continuity-invalid'),
      );
      previous.dispose();
    });
  });

  group('VaultManifest', () {
    test('transcripts are byte-identical and signatures verify', () {
      for (final vector in vectors('manifest')) {
        final manifest = vector['manifest'] as Map<String, dynamic>;
        final unsigned = Map<String, Object?>.of(manifest)..remove('signature');
        if (vector['transcriptHex'] case final String expected) {
          expect(
            toHex(
              vaultSignatureInput(VaultSignatureContexts.manifest, unsigned),
            ),
            expected,
          );
        }
        verifySignature(
          vaultKey(vector['vaultKeyVersion'] as int),
          VaultSignatureContexts.manifest,
          manifest,
          'signature',
        );
      }
    });

    test('forged manifest signatures are rejected', () {
      for (final vector in vectors('manifest', negative: true).where(
        (vector) => const {
          'malformed-signature',
          'verification-failed',
        }.contains(vector['expectedError']),
      )) {
        expect(
          () => verifySignature(
            vaultKey(vector['vaultKeyVersion'] as int),
            VaultSignatureContexts.manifest,
            vector['manifest'] as Map<String, dynamic>,
            'signature',
          ),
          failsWith(vector['expectedError'] as String),
          reason: vector['name'] as String,
        );
      }
    });

    test('the hybrid key signs a manifest that verifies', () {
      final vector = vectors('manifest').first;
      final unsigned = Map<String, Object?>.of(
        vector['manifest'] as Map<String, dynamic>,
      )..remove('signature');
      final hybrid = signer(2);
      final signature = hybrid.signManifest(unsigned);
      hybrid.dispose();
      verifySignature(vaultKey(2), VaultSignatureContexts.manifest, {
        ...unsigned,
        'signature': signature,
      }, 'signature');
    });

    test('a manifest naming another suite is not signed', () {
      final vector = vectors('manifest').singleWhere(
        (vector) => vector['name'] == 'manifest-frozen-before-migration',
      );
      final unsigned = Map<String, Object?>.of(
        vector['manifest'] as Map<String, dynamic>,
      )..remove('signature');
      final hybrid = signer(2);
      expect(() => hybrid.signManifest(unsigned), failsWith('suite-mismatch'));
      hybrid.dispose();
    });
  });

  group('producer signatures', () {
    const contexts = {
      'agentWrappedVaultKey': VaultSignatureContexts.agentWrappedVaultKey,
      'scriptExecutionPackage': VaultSignatureContexts.scriptExecutionPackage,
    };

    void verifyProducer(Map<String, dynamic> vector) =>
        verifyVaultProducerSignature(
          suites: suites,
          pinned: vaultKey(vector['vaultKeyVersion'] as int),
          context: contexts[vector['kind']]!,
          object: vector['object'] as Map<String, dynamic>,
        );

    test('transcripts are byte-identical and positive vectors verify', () {
      for (final kind in contexts.keys) {
        for (final vector in vectors(kind)) {
          final object = vector['object'] as Map<String, dynamic>;
          if (vector['transcriptHex'] case final String expected) {
            final unsigned = Map<String, Object?>.of(object)
              ..remove('producerSignature');
            expect(
              toHex(vaultProducerTranscript(contexts[kind]!, unsigned)),
              expected,
              reason: vector['name'] as String,
            );
          }
          if (vector['transportAadHex'] case final String expectedAad) {
            // Same transport map the package builder canonicalizes into the
            // AAD and the parent descriptor hash.
            final transport = Map<String, Object?>.of(object)
              ..remove('encodedPackageCiphertext')
              ..remove('producerSignature');
            final aad = canonicalVaultJson(transport);
            expect(toHex(aad), expectedAad);
            expect(
              toHex(
                sha256.convert([
                  ...ascii.encode('PLDNSCRIPTAAD1'),
                  ...aad,
                ]).bytes,
              ),
              vector['parentDescriptorHashHex'],
            );
          }
          verifyProducer(vector);
        }
      }
    });

    test('negative vectors fail with the contract error', () {
      for (final kind in contexts.keys) {
        for (final vector in vectors(kind, negative: true)) {
          expect(
            () => verifyProducer(vector),
            failsWith(vector['expectedError'] as String),
            reason: vector['name'] as String,
          );
        }
      }
    });

    test('the signer reproduces the successor and frozen formats', () {
      for (final kind in contexts.keys) {
        for (final vector in vectors(kind)) {
          final version = vector['vaultKeyVersion'] as int;
          final unsigned = Map<String, Object?>.of(
            vector['object'] as Map<String, dynamic>,
          )..remove('producerSignature');
          final opened = signer(version);
          final signature = opened.signProducer(contexts[kind]!, unsigned);
          opened.dispose();
          if (version == 1) {
            // Ed25519 is deterministic: the frozen signature is reproduced.
            expect(
              signature,
              (vector['object'] as Map<String, dynamic>)['producerSignature'],
            );
          }
          verifyVaultProducerSignature(
            suites: suites,
            pinned: vaultKey(version),
            context: contexts[kind]!,
            object: {...unsigned, 'producerSignature': signature},
          );
        }
      }
    });

    test('the signer refuses an object bound to another key', () {
      final vector = vectors('agentWrappedVaultKey').singleWhere(
        (vector) => vector['name'] == 'agentWrappedVaultKey-hybrid',
      );
      final unsigned = Map<String, Object?>.of(
        vector['object'] as Map<String, dynamic>,
      )..remove('producerSignature');
      final other = signer(3);
      expect(
        () => other.signProducer(
          VaultSignatureContexts.agentWrappedVaultKey,
          unsigned,
        ),
        failsWith('signer-mismatch'),
      );
      other.dispose();
    });
  });
}
