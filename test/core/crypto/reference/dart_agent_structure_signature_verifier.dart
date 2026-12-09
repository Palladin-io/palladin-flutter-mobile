// Frozen pre-Rust agent structure transcripts, differential reference.
import 'dart:convert';
import 'dart:typed_data';

import 'package:mobile_palladin/core/crypto/signature/signature_suite.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_bytes.dart';
import 'dart_vault_protocol_signature_service.dart';

enum AgentStructureSignatureErrorCode {
  legacyFormatRejected('legacy-format-rejected'),
  unsupportedSuite('unsupported-suite'),
  suiteMismatch('suite-mismatch'),
  signerMismatch('signer-mismatch'),
  malformedSignature('malformed-signature'),
  verificationFailed('verification-failed');

  const AgentStructureSignatureErrorCode(this.wireValue);
  final String wireValue;
}

/// Carries only a contract error code; never key material or signed content.
final class AgentStructureSignatureException implements Exception {
  const AgentStructureSignatureException(this.code);
  final AgentStructureSignatureErrorCode code;

  @override
  String toString() => 'AgentStructureSignatureException(${code.wireValue})';
}

/// Decoded bytes an EncryptedReason signature covers after its versioned
/// header. [wrapperSuiteId] is the Vault Agent message key suite named by the
/// verified Vault, never the suite the reason claims.
final class ReasonSignedParts {
  const ReasonSignedParts({
    required this.descriptorAad,
    required this.encodedSuitePayload,
    required this.wrapperSuiteId,
    required this.encodedSealedKeyPackage,
  });

  final Uint8List descriptorAad;
  final Uint8List encodedSuitePayload;
  final String wrapperSuiteId;
  final Uint8List encodedSealedKeyPackage;
}

/// Verifies Agent-signed structures of palladin-protocol
/// `contracts/agent-structure-signatures/v1`: the hybrid successors and the
/// frozen Ed25519 formats.
///
/// `currentKey` is the Agent's current signing key publication from
/// authenticated Palladin state; it alone selects suite and key. The suite
/// inside a structure must merely equal it. Once the current key is hybrid,
/// frozen Ed25519 formats are rejected (no downgrade).
final class AgentStructureSignatureVerifier {
  AgentStructureSignatureVerifier(this._suites);

  static const submissionSchema = 'palladin.agent-entry-submission.v3';
  static const frozenSubmissionSchemas = {
    'palladin.agent-entry-submission.v1',
    'palladin.agent-entry-submission.v2',
  };
  static const submissionContext = 'PLDNSUB1SIG:AGENT-SUBMISSION:';
  static const reasonContext = 'PLDNV2SIG:ENCRYPTED-REASON:';

  final SignatureSuiteService _suites;

  void verifySubmission({
    required SigningKeyPublication currentKey,
    required Map<String, Object?> submission,
  }) {
    final transcript = submissionTranscript(submission);
    final signature = submission['agentSignature'];
    final schema = submission['schema'];
    if (frozenSubmissionSchemas.contains(schema)) {
      return _verifyFrozen(
        currentKey,
        signature,
        submissionContext,
        transcript,
      );
    }
    if (schema != submissionSchema) {
      throw const FormatException('Unknown Agent submission schema');
    }
    _verifyHybrid(
      currentKey,
      submission['signatureSuiteId'],
      submission['agentSigningKeyVersion'],
      signature,
      submissionContext,
      transcript,
    );
  }

  /// [signatureSuiteId] and [agentSigningKeyVersion] are both present (hybrid
  /// format) or both absent (frozen Ed25519 format).
  void verifyReason({
    required SigningKeyPublication currentKey,
    required String? signatureSuiteId,
    required int? agentSigningKeyVersion,
    required String agentSignature,
    required ReasonSignedParts parts,
  }) {
    if ((signatureSuiteId == null) != (agentSigningKeyVersion == null)) {
      throw const FormatException('Partial EncryptedReason signature header');
    }
    final transcript = reasonTranscript(
      signatureSuiteId: signatureSuiteId,
      agentSigningKeyVersion: agentSigningKeyVersion,
      parts: parts,
    );
    try {
      if (signatureSuiteId == null) {
        return _verifyFrozen(
          currentKey,
          agentSignature,
          reasonContext,
          transcript,
        );
      }
      _verifyHybrid(
        currentKey,
        signatureSuiteId,
        agentSigningKeyVersion,
        agentSignature,
        reasonContext,
        transcript,
      );
    } finally {
      transcript.fillRange(0, transcript.length, 0);
    }
  }

  /// ASCII(context) || u16be(2) || RFC 8785 UTF-8 of every field except
  /// `agentSignature`.
  static Uint8List submissionTranscript(Map<String, Object?> submission) =>
      VaultProtocolBytes.concat([
        ascii.encode(submissionContext),
        VaultProtocolBytes.u16(signatureSuiteProtocolVersion),
        utf8.encode(
          canonicalizeVaultJson({
            for (final MapEntry(:key, :value) in submission.entries)
              if (key != 'agentSignature') key: value,
          }),
        ),
      ]);

  static Uint8List reasonTranscript({
    required String? signatureSuiteId,
    required int? agentSigningKeyVersion,
    required ReasonSignedParts parts,
  }) {
    final wrapperSuite = ascii.encode(parts.wrapperSuiteId);
    return VaultProtocolBytes.concat([
      ascii.encode(reasonContext),
      VaultProtocolBytes.u16(signatureSuiteProtocolVersion),
      if (signatureSuiteId != null && agentSigningKeyVersion != null) ...[
        VaultProtocolBytes.u16(signatureSuiteId.length),
        ascii.encode(signatureSuiteId),
        (ByteData(
          4,
        )..setUint32(0, agentSigningKeyVersion)).buffer.asUint8List(),
      ],
      parts.descriptorAad,
      parts.encodedSuitePayload,
      VaultProtocolBytes.u16(wrapperSuite.length),
      wrapperSuite,
      parts.encodedSealedKeyPackage,
    ]);
  }

  void _verifyFrozen(
    SigningKeyPublication currentKey,
    Object? signature,
    String context,
    Uint8List transcript,
  ) {
    if (currentKey.signatureSuiteId != SignatureSuiteIds.ed25519) {
      throw const AgentStructureSignatureException(
        AgentStructureSignatureErrorCode.legacyFormatRejected,
      );
    }
    _verifyWithCurrentKey(
      currentKey,
      SignatureSuiteIds.ed25519,
      signature,
      context,
      transcript,
    );
  }

  void _verifyHybrid(
    SigningKeyPublication currentKey,
    Object? signatureSuiteId,
    Object? keyVersion,
    Object? signature,
    String context,
    Uint8List transcript,
  ) {
    if (signatureSuiteId is! String ||
        signatureSuiteId == SignatureSuiteIds.ed25519 ||
        !SignatureSuiteIds.registered.contains(signatureSuiteId)) {
      throw const AgentStructureSignatureException(
        AgentStructureSignatureErrorCode.unsupportedSuite,
      );
    }
    if (signatureSuiteId != currentKey.signatureSuiteId) {
      throw const AgentStructureSignatureException(
        AgentStructureSignatureErrorCode.suiteMismatch,
      );
    }
    if (keyVersion != currentKey.keyVersion) {
      throw const AgentStructureSignatureException(
        AgentStructureSignatureErrorCode.signerMismatch,
      );
    }
    _verifyWithCurrentKey(
      currentKey,
      signatureSuiteId,
      signature,
      context,
      transcript,
    );
  }

  // The pinned anchor is derived from the authenticated current key itself:
  // that publication is the authority, never the signed structure.
  void _verifyWithCurrentKey(
    SigningKeyPublication currentKey,
    String signatureSuiteId,
    Object? signature,
    String context,
    Uint8List transcript,
  ) {
    if (currentKey.keyKind != SigningKeyKinds.agentSigning) {
      throw const AgentStructureSignatureException(
        AgentStructureSignatureErrorCode.signerMismatch,
      );
    }
    if (signature is! String) {
      throw const AgentStructureSignatureException(
        AgentStructureSignatureErrorCode.malformedSignature,
      );
    }
    try {
      _suites.verify(
        pinned: PinnedSigningKey(
          signatureSuiteId: currentKey.signatureSuiteId,
          keyKind: currentKey.keyKind,
          keyVersion: currentKey.keyVersion,
          fingerprint: VaultProtocolBytes.base64UrlEncode(
            _suites.fingerprint(currentKey),
          ),
        ),
        publication: currentKey,
        envelope: SignatureEnvelope(
          signatureSuiteId: signatureSuiteId,
          signature: signature,
        ),
        context: context,
        message: transcript,
      );
    } on SignatureSuiteException catch (error) {
      throw AgentStructureSignatureException(_map(error.code));
    }
  }

  static AgentStructureSignatureErrorCode _map(SignatureSuiteErrorCode code) =>
      switch (code) {
        SignatureSuiteErrorCode.unsupportedSuite =>
          AgentStructureSignatureErrorCode.unsupportedSuite,
        SignatureSuiteErrorCode.suiteMismatch =>
          AgentStructureSignatureErrorCode.suiteMismatch,
        SignatureSuiteErrorCode.malformedSignature =>
          AgentStructureSignatureErrorCode.malformedSignature,
        SignatureSuiteErrorCode.verificationFailed ||
        SignatureSuiteErrorCode.invalidContext =>
          AgentStructureSignatureErrorCode.verificationFailed,
        SignatureSuiteErrorCode.suiteNotWritable ||
        SignatureSuiteErrorCode.malformedPublication ||
        SignatureSuiteErrorCode.signerMismatch =>
          AgentStructureSignatureErrorCode.signerMismatch,
      };
}
