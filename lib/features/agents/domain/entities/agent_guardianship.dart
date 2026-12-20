/// How the caller relates to an Agent; decides what they may change.
enum AgentViewerRole {
  owner,
  guardian,
  admin;

  /// Unknown or missing roles grant nothing.
  static AgentViewerRole? parse(String? value) => switch (value) {
    'owner' => owner,
    'guardian' => guardian,
    'admin' => admin,
    _ => null,
  };
}

/// One of the caller's Vaults and who shows it to the Agent.
class AgentVaultVisibility {
  const AgentVaultVisibility({
    required this.vaultId,
    required this.visible,
    required this.shownByMe,
    required this.shownBy,
    this.activeGrantCount = 0,
  });

  final String vaultId;
  final bool visible;
  final bool shownByMe;
  final int activeGrantCount;

  /// User ids of everyone who shows the Vault, the caller included.
  final List<String> shownBy;
}

/// Vaults the caller is not in, counted per person who shows them.
class AgentOtherVaults {
  const AgentOtherVaults({required this.shownBy, required this.vaultCount});

  final String shownBy;
  final int vaultCount;
}

/// Owner, guardians and Vault visibility of one Agent, as the backend
/// reports it to the caller. Names are resolved by the presentation layer.
class AgentGuardianshipSnapshot {
  const AgentGuardianshipSnapshot({
    required this.agentId,
    required this.ownerId,
    required this.guardianIds,
    required this.viewerRole,
    required this.myVaults,
    required this.otherVaults,
  });

  final String agentId;
  final String? ownerId;
  final List<String> guardianIds;
  final AgentViewerRole? viewerRole;
  final List<AgentVaultVisibility> myVaults;
  final List<AgentOtherVaults> otherVaults;
}

/// Result of hiding a Vault from an Agent.
class AgentVaultHidden {
  const AgentVaultHidden({
    required this.visible,
    required this.revokedGrantCount,
    required this.rotationRequired,
  });

  /// Still visible because someone else shows it.
  final bool visible;
  final int revokedGrantCount;
  final bool rotationRequired;
}

/// One active grant a change would revoke, in one of the caller's Vaults.
class RevokedGrantRef {
  const RevokedGrantRef({
    required this.grantId,
    required this.vaultId,
    this.entryId,
  });

  final String grantId;
  final String vaultId;

  /// `null` for a Vault-wide grant.
  final String? entryId;
}

/// Read-only preview of the active grants a change revokes. Grants in Vaults
/// the caller is not in are only counted, never listed.
class RevocationPreview {
  const RevocationPreview({
    required this.revokedGrantCount,
    required this.revokedGrants,
    required this.foreignVaultCount,
    this.newOwnerVaultCount,
  });

  static const none = RevocationPreview(
    revokedGrantCount: 0,
    revokedGrants: [],
    foreignVaultCount: 0,
  );

  final int revokedGrantCount;
  final List<RevokedGrantRef> revokedGrants;
  final int foreignVaultCount;

  /// Only for a reassignment: the Vaults the new owner keeps showing.
  final int? newOwnerVaultCount;
}

/// An owned Agent in the member-removal preview.
class OwnedAgentRemoval {
  const OwnedAgentRemoval({
    required this.agentId,
    required this.name,
    required this.status,
    required this.revokedGrantCount,
  });

  final String agentId;
  final String? name;

  /// Wire status, e.g. `active` or `deactivated`.
  final String status;
  final int revokedGrantCount;
}

/// What removing a member does, for the chosen Agent reassignments.
class MemberRemovalPreflight {
  const MemberRemovalPreflight({
    required this.vaultCount,
    required this.deletedVaultCount,
    required this.ownedAgents,
    required this.revocation,
    required this.ownerCandidates,
  });

  final int vaultCount;
  final int deletedVaultCount;
  final List<OwnedAgentRemoval> ownedAgents;
  final RevocationPreview revocation;
  final List<({String userId, String displayName})> ownerCandidates;
}
