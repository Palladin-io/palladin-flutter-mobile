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
  });

  final String vaultId;
  final bool visible;
  final bool shownByMe;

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
