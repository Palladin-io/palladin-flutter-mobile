// Frozen pre-Rust Vault signing key continuity transcript, differential reference.
import 'dart:typed_data';

import 'package:mobile_palladin/core/crypto/signature/signature_suite.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_bytes.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_signing_key.dart'
    show VaultSignatureContexts;

/// `PLDNV2SIG:VAULT-SIGNING-KEY-CONTINUITY:` transcript binding one Vault
/// signing key generation to its successor.
Uint8List vaultSigningKeyContinuityTranscript({
  required SignatureSuiteService suites,
  required String organizationId,
  required String vaultId,
  required SigningKeyPublication previous,
  required SigningKeyPublication next,
}) {
  Uint8List sized(String value) {
    final bytes = VaultProtocolBytes.utf8Encode(value);
    return VaultProtocolBytes.concat([
      VaultProtocolBytes.u16(bytes.length),
      bytes,
    ]);
  }

  return VaultProtocolBytes.concat([
    VaultProtocolBytes.utf8Encode(VaultSignatureContexts.continuity),
    VaultProtocolBytes.u16(signatureSuiteProtocolVersion),
    VaultProtocolBytes.uuid(organizationId),
    VaultProtocolBytes.uuid(vaultId),
    sized(previous.signatureSuiteId),
    VaultProtocolBytes.u32(previous.keyVersion),
    suites.fingerprint(previous),
    sized(next.signatureSuiteId),
    VaultProtocolBytes.u32(next.keyVersion),
    suites.fingerprint(next),
  ]);
}
