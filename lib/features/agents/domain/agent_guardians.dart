import 'package:flutter/foundation.dart';
import 'package:get_it/get_it.dart';

import '../../vault/domain/entities/vault_entity.dart';
import 'entities/agent.dart';

/// Organization member as named by guardianship screens.
/// A member from the organization directory: id and display name only.
typedef GuardianPerson = ({String id, String name});

/// Active access that a change revokes: names from the caller's Vaults and a
/// count for other Vaults. [hiddenVaults] are the caller's Vaults the Agent no
/// longer sees; it held their keys, so they need rotation even without access.
typedef RevokedAccess = ({
  List<String> names,
  int foreign,

  /// Vaults the caller is not in that hold the [foreign] access.
  int foreignVaults,
  List<VaultEntity> hiddenVaults,

  /// The same access per Agent, for a breakdown on demand.
  List<({String agentId, List<String> names, int foreign})> byAgent,
});

/// One of the caller's Vaults and its visibility to an Agent.
class GuardedVault {
  const GuardedVault({
    required this.vault,
    required this.shownByMe,
    required this.shownByOthers,
    required this.accessCount,
  });

  final VaultEntity vault;
  final bool shownByMe;
  final List<GuardianPerson> shownByOthers;
  final int accessCount;

  bool get isVisible => shownByMe || shownByOthers.isNotEmpty;
}

/// Guardianship of one Agent as the caller may see it. Vaults the caller is
/// not in carry a count per person, never a name.
class AgentGuardianship {
  const AgentGuardianship({
    required this.owner,
    required this.guardians,
    required this.vaults,
    required this.otherVaults,
    required this.isOwner,
    required this.isGuardian,
    required this.isAdministrator,
  });

  final GuardianPerson? owner;
  final List<GuardianPerson> guardians;
  final List<GuardedVault> vaults;
  final List<({GuardianPerson person, int count})> otherVaults;
  final bool isOwner;
  final bool isGuardian;
  final bool isAdministrator;

  bool get isMine => isOwner || isGuardian;

  /// Removes guardians, changes the owner, edits and reactivates. Only the
  /// owner adds guardians.
  bool get canManage => isOwner || isAdministrator;
  bool get canDeactivate => isMine || isAdministrator;
}

/// What removing a member does: revoked access, Vaults deleted with the
/// member, the Agents they own and who may take each over.
typedef MemberRemovalPreview = ({
  RevokedAccess revoked,
  int deletedVaultCount,
  List<({Agent agent, int revokedCount})> ownedAgents,
  List<GuardianPerson> ownerCandidates,
});

/// Agent guardians (CVT-940). Screens use it only when an implementation is
/// registered; without one every screen keeps its previous behaviour.
///
/// Mutations revoke access in Vaults nobody shows any more; with `dryRun` they
/// only report what would be revoked and change nothing.
abstract class AgentGuardians extends ChangeNotifier {
  static AgentGuardians? get maybeInstance =>
      GetIt.instance.isRegistered<AgentGuardians>()
      ? GetIt.instance<AgentGuardians>()
      : null;

  GuardianPerson get me;
  bool get isAdministrator;

  /// Every Vault the caller belongs to.
  List<VaultEntity> get myVaults;

  /// The latest known guardianship; an unknown Agent starts loading and
  /// notifies listeners when it arrives.
  AgentGuardianship of(String agentId);

  /// [of] once an unknown Agent's guardianship has arrived.
  Future<AgentGuardianship> loaded(String agentId) async => of(agentId);

  /// What the Agents list already says about [agentId], without loading its
  /// Vaults; for lists that show many Agents at once.
  AgentGuardianship listed(String agentId) => of(agentId);

  /// Only an administrator, the owner or a guardian opens an Agent.
  bool canOpen(String agentId) {
    final guardianship = listed(agentId);
    return guardianship.isAdministrator || guardianship.isMine;
  }

  /// The caller's own and guarded Agents and how they see [vaultId]: the same
  /// choice as in each Agent's Vaults, seen from the Vault.
  Future<List<({Agent agent, GuardedVault vault})>> agentsForVault(
    String vaultId,
  );
  bool hasVault(String vaultId);

  /// Guardians grant access up front, only in Vaults visible to the Agent.
  bool canGrant(String agentId, {String? vaultId});

  /// Members who may become a guardian, or with [owner] the next owner.
  Future<List<GuardianPerson>> candidates(
    String agentId, {
    required bool owner,
  });

  /// Vaults the next owner shows right after the change.
  Future<int> nextOwnerVaultCount(String agentId, String userId);

  /// Agents [userId] owns or guards, owned first.
  List<({Agent agent, bool isOwner})> agentsOf(String userId);

  /// The member who paired a pending Agent; it stays its owner on approval.
  GuardianPerson? pairedBy(String agentId);

  /// Vaults left hidden by the next approval; the approver becomes the owner.
  void hideOnApproval(Set<String> vaultIds);

  /// Whether approving a waiting (API-key) Agent can leave Vaults hidden.
  /// Pairing always can; otherwise the new owner hides them afterwards.
  bool get hidesOnAgentApproval => true;

  /// Vaults the next approval leaves hidden; kept across failed attempts.
  Set<String> get hiddenOnApproval;

  Future<RevokedAccess> setVaultShown(
    String agentId,
    String vaultId,
    bool shown, {
    bool dryRun = false,
  });
  Future<RevokedAccess> addGuardians(
    String agentId,
    List<String> userIds, {
    Set<String> hiddenVaultIds = const {},
    bool dryRun = false,
  });

  /// Also used by a guardian to step down.
  Future<RevokedAccess> removeGuardian(
    String agentId,
    String userId, {
    bool dryRun = false,
  });

  /// The owner passes the Agent on and stays its guardian.
  Future<RevokedAccess> handOver(
    String agentId,
    String userId, {
    Set<String> hiddenVaultIds = const {},
    bool dryRun = false,
  });

  /// An administrator changes the owner, who then leaves the Agent. Of their
  /// Vaults the new owner keeps showing those they are in themselves.
  Future<RevokedAccess> reassignOwner(
    String agentId,
    String userId, {
    bool dryRun = false,
  });

  /// [successors] maps owned Agents to a new owner, as in [reassignOwner];
  /// an Agent without one is deactivated. Agents the member owns that are
  /// already deactivated are deleted with them.
  Future<MemberRemovalPreview> previewMemberRemoval(
    String userId,
    Map<String, String> successors,
  );
  Future<void> removeMember(String userId, Map<String, String> successors);
}

/// Nothing revoked; also shown before the first preview arrives.
const RevokedAccess noRevokedAccess = (
  names: <String>[],
  foreign: 0,
  foreignVaults: 0,
  hiddenVaults: <VaultEntity>[],
  byAgent: <({String agentId, List<String> names, int foreign})>[],
);

extension RevokedAccessCount on RevokedAccess {
  int get count => names.length + foreign;
}
