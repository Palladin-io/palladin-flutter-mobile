import 'dart:convert';
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

const vaultProtocolVersion = 2;
const vaultAlgorithmSuite = 1;

enum VaultAadProfile {
  memberVaultMetadata('member-vault-metadata'),
  memberIndex('member-index'),
  memberSecret('member-secret'),
  agentDiscovery('agent-discovery'),
  entryKeyWrapper('entry-key-wrapper'),
  vaultPrivateKey('vault-private-key'),
  vaultDiscoveryKey('vault-discovery-key'),
  encryptedReason('encrypted-reason'),
  grantPayload('grant-payload');

  const VaultAadProfile(this.wireName);

  final String wireName;
}

/// Encodes the exact frozen binary TLV AAD for [profile] (shared core).
Uint8List encodeVaultAad(
  VaultAadProfile profile,
  Map<String, Object?> context,
) => _guard(
  () => core.encodeVaultAad(
    profile: profile.wireName,
    contextJson: jsonEncode(context),
  ),
);

/// Checks the envelope context against its profile's header bindings.
void assertVaultEnvelopeBindings(
  VaultAadProfile profile,
  Map<String, Object?> context,
) => _guard(
  () => core.assertVaultEnvelopeBindings(
    profile: profile.wireName,
    contextJson: jsonEncode(context),
  ),
);

T _guard<T>(T Function() call) {
  try {
    return call();
  } on core.PalladinCryptoException catch (error) {
    throw FormatException(error.message);
  }
}
