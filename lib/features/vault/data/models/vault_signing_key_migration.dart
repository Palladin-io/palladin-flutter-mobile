import 'agent_discovery_provisioning.dart';

/// One Agent with a current Discovery envelope: the stored envelope and its
/// signed manifest, re-signed (not re-sealed) by the migration.
final class VaultSigningKeyMigrationDiscovery {
  const VaultSigningKeyMigrationDiscovery({
    required this.agent,
    required this.envelope,
    required this.manifest,
  });

  factory VaultSigningKeyMigrationDiscovery.fromJson(
    Map<String, dynamic> json,
  ) {
    final envelope = json['envelope'];
    final manifest = json['manifest'];
    if (envelope is! Map || manifest is! Map) {
      throw const FormatException('Discovery item lacks its stored envelope');
    }
    return VaultSigningKeyMigrationDiscovery(
      agent: AgentDiscoveryProvisioning.fromJson(json),
      envelope: Map<String, dynamic>.from(envelope),
      manifest: Map<String, dynamic>.from(manifest),
    );
  }

  final AgentDiscoveryProvisioning agent;
  final Map<String, dynamic> envelope;
  final Map<String, dynamic> manifest;
}

/// One active FULL grant whose AgentWrappedVaultKey a Vault signing key
/// migration re-signs.
final class VaultSigningKeyMigrationFullGrant {
  const VaultSigningKeyMigrationFullGrant({
    required this.grantId,
    required this.agentId,
    required this.agentWrappedVaultKey,
  });

  final String grantId;
  final String agentId;
  final Map<String, dynamic> agentWrappedVaultKey;
}

/// One active Script grant whose package a migration rebuilds, with the
/// Agent's current recipient key.
final class VaultSigningKeyMigrationScriptGrant {
  const VaultSigningKeyMigrationScriptGrant({
    required this.grantId,
    required this.agentId,
    required this.publicKey,
    required this.keySuiteId,
    required this.recipientKeyVersion,
    required this.scriptExecutionPackage,
  });

  final String grantId;
  final String agentId;
  final String publicKey;
  final String keySuiteId;
  final int recipientKeyVersion;
  final Map<String, dynamic> scriptExecutionPackage;
}

/// `GET api/vaults/{vaultId}/manifest-signing-key/migration-source`: the
/// complete set the migration compare-and-swap requires.
final class VaultSigningKeyMigrationSource {
  const VaultSigningKeyMigrationSource({
    required this.manifestSigningKeyVersion,
    required this.signatureSuiteId,
    required this.discoveryAgents,
    required this.fullGrants,
    required this.scriptGrants,
  });

  factory VaultSigningKeyMigrationSource.fromJson(Map<String, dynamic> json) {
    final version = json['manifestSigningKeyVersion'];
    final suite = json['signatureSuiteId'];
    if (version is! int || suite is! String) {
      throw const FormatException('Malformed signing key migration source');
    }
    return VaultSigningKeyMigrationSource(
      manifestSigningKeyVersion: version,
      signatureSuiteId: suite,
      discoveryAgents: _maps(
        json['discoveryAgents'],
      ).map(VaultSigningKeyMigrationDiscovery.fromJson).toList(growable: false),
      fullGrants: _maps(json['fullGrants'])
          .map(
            (item) => VaultSigningKeyMigrationFullGrant(
              grantId: item['grantId'] as String,
              agentId: item['agentId'] as String,
              agentWrappedVaultKey: Map<String, dynamic>.from(
                item['agentWrappedVaultKey'] as Map,
              ),
            ),
          )
          .toList(growable: false),
      scriptGrants: _maps(json['scriptExecutionGrants'])
          .map(
            (item) => VaultSigningKeyMigrationScriptGrant(
              grantId: item['grantId'] as String,
              agentId: item['agentId'] as String,
              publicKey: item['publicKey'] as String,
              keySuiteId: item['keySuiteId'] as String,
              recipientKeyVersion: item['recipientKeyVersion'] as int,
              scriptExecutionPackage: Map<String, dynamic>.from(
                item['scriptExecutionPackage'] as Map,
              ),
            ),
          )
          .toList(growable: false),
    );
  }

  final int manifestSigningKeyVersion;
  final String signatureSuiteId;
  final List<VaultSigningKeyMigrationDiscovery> discoveryAgents;
  final List<VaultSigningKeyMigrationFullGrant> fullGrants;
  final List<VaultSigningKeyMigrationScriptGrant> scriptGrants;
}

List<Map<String, dynamic>> _maps(Object? value) {
  if (value is! List) {
    throw const FormatException('Malformed signing key migration source');
  }
  return value
      .map((item) => Map<String, dynamic>.from(item as Map))
      .toList(growable: false);
}
