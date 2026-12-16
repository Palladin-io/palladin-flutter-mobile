import 'package:flutter/foundation.dart';
import 'package:get_it/get_it.dart';

import '../../vault/domain/entities/vault_entity.dart';
import 'entities/agent.dart';

/// Organization member as named by guardianship screens.
typedef GuardianPerson = ({String id, String name});

/// Active access that a change revokes: names from the caller's Vaults, a
/// count for other Vaults, and the caller's Vaults worth a key rotation.
typedef RevokedAccess = ({
  List<String> names,
  int foreign,
  List<VaultEntity> ownVaults,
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
  bool get canManage => isOwner || isAdministrator;
  bool get canDeactivate => isMine || isAdministrator;
  bool get hasVisibleVaults =>
      otherVaults.isNotEmpty || vaults.any((item) => item.isVisible);
}

/// Agent guardians (CVT-940). Design preview only: production registers no
/// implementation, so every screen keeps its current behaviour.
///
/// Mutations revoke access in Vaults nobody shows any more; with `dryRun` they
/// only report what would be revoked.
abstract class AgentGuardians extends ChangeNotifier {
  static AgentGuardians? get maybeInstance =>
      GetIt.instance.isRegistered<AgentGuardians>()
      ? GetIt.instance<AgentGuardians>()
      : null;

  GuardianPerson get me;
  List<GuardianPerson> get members;
  bool get isAdministrator;

  /// Every Vault the caller belongs to.
  List<VaultEntity> get myVaults;

  AgentGuardianship of(String agentId);
  bool hasVault(String vaultId);

  /// Guardians grant access up front, only in Vaults visible to the Agent.
  bool canGrant(String agentId, {String? vaultId});
  int vaultsShownBy(String agentId, String userId);
  List<Agent> ownedBy(String userId);

  /// Vaults that would lose their last member.
  int soleVaultCount(String userId);

  /// Vaults left hidden by the next approval; the approver becomes the owner.
  void hideOnApproval(Set<String> vaultIds);

  RevokedAccess setVaultShown(
    String agentId,
    String vaultId,
    bool shown, {
    bool dryRun = false,
  });
  RevokedAccess addGuardians(
    String agentId,
    List<String> userIds, {
    Set<String> hiddenVaultIds = const {},
    bool dryRun = false,
  });
  RevokedAccess removeGuardian(
    String agentId,
    String userId, {
    bool dryRun = false,
  });
  RevokedAccess changeOwner(
    String agentId,
    String userId, {
    Set<String> hiddenVaultIds = const {},
    bool dryRun = false,
  });

  /// Removes a member. [successors] maps owned Agents to a new owner; an Agent
  /// without one is deactivated.
  RevokedAccess removeMember(
    String userId,
    Map<String, String> successors, {
    bool dryRun = false,
  });
}

extension RevokedAccessCount on RevokedAccess {
  int get count => names.length + foreign;
}
