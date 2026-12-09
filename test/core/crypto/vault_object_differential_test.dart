// Removal gate for the Dart Vault canonical JSON, signature inputs and agent
// structure transcripts: the frozen Dart encoders and the Rust core must agree.
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/signature/signature_suite.dart';
import 'package:mobile_palladin/features/approval/data/services/agent_structure_signature_verifier.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_signature_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_signing_key.dart';

import 'reference/dart_agent_structure_signature_verifier.dart' as old_agent;
import 'reference/dart_vault_protocol_signature_service.dart' as old;
import 'reference/dart_vault_signing_key_continuity.dart' as old_continuity;

const _cases = 10000;
final _random = Random(6908);

Uint8List _bytes(int length) =>
    Uint8List.fromList(List.generate(length, (_) => _random.nextInt(256)));

String _text() => String.fromCharCodes(
  List.generate(_random.nextInt(12), (_) {
    final pick = _random.nextInt(10);
    if (pick < 6) return 0x20 + _random.nextInt(95);
    // Latin only, no combining marks: the frozen Dart reference's NFC check
    // (package:unicode) disagrees with current Unicode for some sequences,
    // where the core matches ICU and Python.
    if (pick < 8) return 0x80 + _random.nextInt(0x270);
    if (pick < 9) return 0x4e00 + _random.nextInt(0x100);
    return _random.nextInt(0x20);
  }),
);

/// A random JSON value, mostly within the protocol subset but with numbers
/// and nesting that probe its boundaries.
Object? _value(int depth) {
  switch (_random.nextInt(depth > 3 ? 5 : 8)) {
    case 0:
      return null;
    case 1:
      return _random.nextBool();
    case 2:
      return _text();
    case 3:
      return switch (_random.nextInt(6)) {
        0 => -_random.nextInt(1000),
        1 => 9007199254740991 + _random.nextInt(3),
        _ => _random.nextInt(1 << 31),
      };
    case 4:
      return _text();
    case 5:
    case 6:
      return {
        for (var i = 0; i < _random.nextInt(5); i++) _text(): _value(depth + 1),
      };
    default:
      return [for (var i = 0; i < _random.nextInt(5); i++) _value(depth + 1)];
  }
}

String _outcome(Object? Function() call) {
  try {
    final value = call();
    return value is Uint8List ? base64Encode(value) : '$value';
  } on FormatException {
    return 'format';
  } on ClientSigningKeyException catch (error) {
    return error.code.name;
  }
}

void main() {
  test('canonical JSON and signature inputs agree', () {
    const domains = [
      'PLDNV2SIG:VAULT-MANIFEST:',
      'PLDNV2SIG:ENCRYPTED-REASON:',
      'PLDNV2SIG:SCRIPT-EXECUTION-PACKAGE:',
      'PLDNV2SIG:AGENT-WRAPPED-VAULT-KEY:',
      'PLDNV2SIG:OTHER:',
    ];
    for (var i = 0; i < _cases; i++) {
      final value = _value(0);
      expect(
        _outcome(() => canonicalizeVaultJson(value)),
        _outcome(() => old.canonicalizeVaultJson(value)),
        reason: jsonEncode(value),
      );
      final object = {
        for (var j = 0; j < _random.nextInt(6); j++) _text(): _value(1),
      };
      final domain = domains[_random.nextInt(domains.length)];
      expect(
        _outcome(() => vaultSignatureInput(domain, object)),
        _outcome(() => old.vaultSignatureInput(domain, object)),
        reason: jsonEncode(object),
      );
      final submission = {
        'schema': 'palladin.agent-entry-submission.v3',
        'agentSignature': 'x',
        ...object,
      };
      expect(
        _outcome(
          () =>
              AgentStructureSignatureVerifier.submissionTranscript(submission),
        ),
        _outcome(
          () => old_agent.AgentStructureSignatureVerifier.submissionTranscript(
            submission,
          ),
        ),
      );
    }
  });

  test('EncryptedReason transcripts agree', () {
    for (var i = 0; i < _cases; i++) {
      final hybrid = _random.nextBool();
      final suite = SignatureSuiteIds.ed25519MlDsa65;
      final version = 1 + _random.nextInt(1 << 30);
      final parts = (
        aad: _bytes(_random.nextInt(200)),
        payload: _bytes(40 + _random.nextInt(200)),
        wrapper: _random.nextBool()
            ? 'palladin-xwing-v1'
            : 'palladin-x25519-sealed-box-v1',
        package: _bytes(_random.nextInt(1200)),
      );
      expect(
        AgentStructureSignatureVerifier.reasonTranscript(
          signatureSuiteId: hybrid ? suite : null,
          agentSigningKeyVersion: hybrid ? version : null,
          parts: ReasonSignedParts(
            descriptorAad: parts.aad,
            encodedSuitePayload: parts.payload,
            wrapperSuiteId: parts.wrapper,
            encodedSealedKeyPackage: parts.package,
          ),
        ),
        old_agent.AgentStructureSignatureVerifier.reasonTranscript(
          signatureSuiteId: hybrid ? suite : null,
          agentSigningKeyVersion: hybrid ? version : null,
          parts: old_agent.ReasonSignedParts(
            descriptorAad: parts.aad,
            encodedSuitePayload: parts.payload,
            wrapperSuiteId: parts.wrapper,
            encodedSealedKeyPackage: parts.package,
          ),
        ),
      );
    }
  });

  test('Vault signing key continuity transcripts agree', () {
    const suites = SignatureSuiteService();
    String uuid() {
      final b = _bytes(16);
      // Version 4: the frozen Dart profile accepted only versions 1-5.
      b[6] = (b[6] & 0x0f) | 0x40;
      b[8] = (b[8] & 0x3f) | 0x80;
      final hex = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
      return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
          '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
          '${hex.substring(20)}';
    }

    SigningKeyPublication publication() {
      final id = _random.nextBool()
          ? SignatureSuiteIds.ed25519
          : SignatureSuiteIds.ed25519MlDsa65;
      final pair = suites.generateKeyPair(id);
      return SigningKeyPublication(
        signatureSuiteId: id,
        keyKind: SigningKeyKinds.vaultSigning,
        keyVersion: 1 + _random.nextInt(1 << 30),
        publicKey: base64Url.encode(pair.publicKey).replaceAll('=', ''),
      );
    }

    for (var i = 0; i < 2000; i++) {
      final organization = uuid();
      final vault = _random.nextInt(20) == 0 ? uuid().toUpperCase() : uuid();
      final previous = publication();
      final next = publication();
      expect(
        _outcome(
          () => vaultSigningKeyContinuityTranscript(
            suites: suites,
            organizationId: organization,
            vaultId: vault,
            previous: previous,
            next: next,
          ),
        ),
        _outcome(
          () => old_continuity.vaultSigningKeyContinuityTranscript(
            suites: suites,
            organizationId: organization,
            vaultId: vault,
            previous: previous,
            next: next,
          ),
        ),
      );
    }
  });
}
