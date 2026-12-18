import 'dart:typed_data';

import '../../../vault/data/models/entry_v2_contracts.dart';
import '../../../vault/data/services/entry_v2_crypto_service.dart';
import '../../../vault/data/services/vault_crypto_service.dart';
import '../../../vault/data/services/vault_plaintext_codec.dart';
import '../../../vault/domain/entities/vault_plaintext.dart';
import '../../domain/entities/mcp_server.dart';
import '../models/mcp_server_model.dart';
import 'mcp_crypto_service.dart';
import 'mcp_grant_service.dart';
import 'mcp_server_material.dart';

/// The first access of a new server, given with the member's explicit choice.
typedef McpFirstGrant = ({
  String grantId,
  McpPackageRecipient recipient,
  McpGrantScope scope,
  DateTime? expiresAt,
});

/// Seals everything a new server needs in one Vault: its Entry, the Key
/// Entry of a new API key, the first catalog, policy and token state and,
/// with [McpFirstGrant], the first package. Shared by every way a server is
/// created, so all of them write the same documents.
class McpNewServerSealer {
  const McpNewServerSealer({
    required this._entryCrypto,
    required this._grants,
    this._crypto = const McpCryptoService(),
  });

  final EntryV2CryptoService _entryCrypto;
  final McpGrantService _grants;
  final McpCryptoService _crypto;

  /// `server` is the body of `POST …/mcp-servers` without `vaultId`.
  Future<({Map<String, Object?> server, Map<String, Object?>? grant})> seal({
    required OpenedVaultProjection vault,
    required String entryId,
    required Map<String, Object?> secret,
    required Map<String, dynamic> catalog,
    required Map<String, dynamic>? tokenState,
    ({String entryId, MemberSecret secret})? newKey,
    McpPackageSecret? existingKey,
    McpFirstGrant? grant,
  }) async {
    final discoveryKey =
        vault.vaultDiscoveryKey ??
        (throw const FormatException('Vault discovery key is missing'));
    Future<CreateEntryV2Request> create(
      String id,
      Map<String, Object?> plaintext,
      String deliveryPolicy,
    ) async => CreateEntryV2Request(
      vaultId: vault.vaultId,
      entryId: id,
      deliveryPolicy: deliveryPolicy,
      envelopes: await _entryCrypto.sealJson(
        organizationId: vault.organizationId,
        vaultId: vault.vaultId,
        entryId: id,
        revision: 1,
        vaultKeyVersion: vault.epoch.vaultKeyVersion,
        vdkVersion: vault.epoch.vdkVersion,
        memberKeyGeneration: vault.memberKeyGeneration,
        operation: 1,
        secret: plaintext,
        vaultKey: vault.vaultKey,
        vaultDiscoveryKey: discoveryKey,
      ),
    );

    Uint8List? serverBytes, keyBytes;
    McpServerMaterial? material;
    try {
      final entry = await create(entryId, secret, 'callOnly');
      final keyEntry = newKey == null
          ? null
          : await create(newKey.entryId, newKey.secret.toJson(), 'standard');
      serverBytes = VaultPlaintextCodec.encode(
        VaultPlaintextKind.memberSecret,
        secret,
      );
      if (newKey != null) {
        keyBytes = VaultPlaintextCodec.encode(
          VaultPlaintextKind.memberSecret,
          newKey.secret.toJson(),
        );
      }
      material = McpServerMaterial.open(
        serverBytes,
        scope: {
          'organizationId': vault.organizationId,
          'vaultId': vault.vaultId,
          'entryId': entryId,
        },
      );
      final objects = _crypto.sealNewObjects(
        material,
        catalog: catalog,
        tokenState: tokenState,
      );
      final key =
          existingKey ??
          (newKey == null
              ? null
              : McpPackageSecret(
                  entryId: newKey.entryId,
                  revision: '1',
                  bytes: keyBytes!,
                ));
      return (
        server: {
          'entry': entry.toJson(),
          if (keyEntry != null) 'keyEntry': keyEntry.toJson(),
          if (existingKey != null) 'keyEntryId': existingKey.entryId,
          ...objects,
        },
        grant: grant == null
            ? null
            : await _grants.sealNewServerGrant(
                vaultId: vault.vaultId,
                grantId: grant.grantId,
                server: McpPackageSecret(
                  entryId: entryId,
                  revision: '1',
                  bytes: serverBytes,
                ),
                key: key,
                recipient: grant.recipient,
                scope: grant.scope,
                expiresAt: grant.expiresAt,
              ),
      );
    } finally {
      material?.dispose();
      serverBytes?.fillRange(0, serverBytes.length, 0);
      keyBytes?.fillRange(0, keyBytes.length, 0);
    }
  }
}
