import '../entities/agent_guardianship.dart';

/// Owner, guardians and visible Vaults of Agents, and the Agent side of
/// removing a member.
///
/// Failures surface as `AgentsException`. Hand-over (owner) and reassignment
/// (Agent administration) stay separate: they differ in authorization and in
/// what happens to the previous owner. Previews are read-only and use the same
/// authorization as their change.
abstract interface class AgentGuardianshipRepository {
  Future<AgentGuardianshipSnapshot> guardianship(String agentId);

  Future<void> showVault(String agentId, String vaultId);
  Future<RevocationPreview> hidePreview(String agentId, String vaultId);
  Future<AgentVaultHidden> hideVault(String agentId, String vaultId);

  Future<RevocationPreview> addGuardiansPreview(
    String agentId,
    List<String> userIds,
    Set<String> hiddenVaultIds,
  );
  Future<void> addGuardians(
    String agentId,
    List<String> userIds,
    Set<String> hiddenVaultIds,
  );

  /// Also used by a guardian to step down.
  Future<RevocationPreview> guardianRemovalPreview(
    String agentId,
    String userId,
  );
  Future<int> removeGuardian(String agentId, String userId);

  /// The owner passes the Agent on and stays its guardian.
  Future<RevocationPreview> handOverPreview(
    String agentId,
    String newOwnerId,
    Set<String> hiddenVaultIds,
  );
  Future<void> handOver(
    String agentId,
    String newOwnerId,
    Set<String> hiddenVaultIds,
  );

  /// Agent administration replaces the owner, who leaves the Agent.
  Future<RevocationPreview> reassignPreview(String agentId, String newOwnerId);
  Future<int> reassign(String agentId, String newOwnerId);

  Future<List<({String agentId, AgentVaultVisibility visibility})>>
  agentVisibility(String vaultId);

  /// Members who may become a guardian, or with [owner] the next owner.
  Future<List<({String userId, String displayName})>> candidates(
    String agentId, {
    required bool owner,
  });

  /// [successors] maps owned Agents to their next owner.
  Future<MemberRemovalPreflight> memberRemovalPreflight(
    String memberId,
    Map<String, String> successors,
  );
  Future<void> removeMember(String memberId, Map<String, String> successors);
}
