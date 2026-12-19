import '../entities/agent_guardianship.dart';

/// Owner, guardians and visible Vaults of one Agent.
///
/// Failures surface as `AgentsException`. Hand-over (owner) and reassignment
/// (Agent administration) stay separate: they differ in authorization and in
/// what happens to the previous owner.
abstract interface class AgentGuardianshipRepository {
  Future<AgentGuardianshipSnapshot> guardianship(String agentId);

  Future<void> showVault(String agentId, String vaultId);

  Future<AgentVaultHidden> hideVault(String agentId, String vaultId);

  Future<void> addGuardians(String agentId, List<String> userIds);

  /// Also used by a guardian to step down.
  Future<void> removeGuardian(String agentId, String userId);

  /// The owner passes the Agent on and stays its guardian.
  Future<void> handOver(String agentId, String newOwnerId);

  /// Agent administration replaces the owner; returns revoked grants.
  Future<int> reassign(String agentId, String newOwnerId);
}
