import 'dart:convert';
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import 'vault_protocol_bytes.dart';

/// RFC 8785-compatible canonical JSON for the protocol's closed value subset,
/// from the Rust core.
String canonicalizeVaultJson(Object? value) {
  try {
    return core.canonicalVaultJson(valueJson: jsonEncode(value));
  } on core.PalladinCryptoException {
    throw const FormatException('unsupported Vault canonical JSON value');
  } on JsonUnsupportedObjectError {
    throw const FormatException('unsupported Vault canonical JSON value');
  }
}

const _signatureDomains = {
  'PLDNV2SIG:VAULT-MANIFEST:',
  'PLDNV2SIG:ENCRYPTED-REASON:',
  'PLDNV2SIG:SCRIPT-EXECUTION-PACKAGE:',
  'PLDNV2SIG:AGENT-WRAPPED-VAULT-KEY:',
};

Uint8List vaultSignatureInput(String domainPrefix, Object unsignedObject) {
  if (!_signatureDomains.contains(domainPrefix)) {
    throw const FormatException('unsupported Vault signature domain');
  }
  try {
    return core.vaultSignatureInput(
      domainPrefix: domainPrefix,
      unsignedObjectJson: jsonEncode(unsignedObject),
    );
  } on core.PalladinCryptoException {
    throw const FormatException('unsupported Vault canonical JSON value');
  } on JsonUnsupportedObjectError {
    throw const FormatException('unsupported Vault canonical JSON value');
  }
}

/// Verifies frozen Ed25519 protocol-v2 objects. Vault-key signing goes
/// through `VaultSigner`, which takes its suite from the Vault publication.
final class VaultProtocolSignatureService {
  const VaultProtocolSignatureService();

  Future<bool> verify({
    required String domainPrefix,
    required Object unsignedObject,
    required String signature,
    required Uint8List publicKey,
  }) async {
    if (publicKey.length != 32) {
      throw const FormatException('Ed25519 public key must be 32 bytes');
    }
    final signatureBytes = VaultProtocolBytes.base64UrlDecode(signature);
    if (signatureBytes.length != 64) {
      throw const FormatException('Ed25519 signature must be 64 bytes');
    }
    final input = vaultSignatureInput(domainPrefix, unsignedObject);
    try {
      return core.ed25519Verify(
        publicKey: publicKey,
        message: input,
        signature: signatureBytes,
      );
    } finally {
      input.fillRange(0, input.length, 0);
      signatureBytes.fillRange(0, signatureBytes.length, 0);
    }
  }
}
