/// Bitwise permission flag constants mirroring the backend `Permission` enum.
///
/// Convention: `kRead{Resource}` / `kWrite{Resource}` — never per-action.
/// Bits 256/512 are reserved for billing plan feature flags.
abstract final class Permissions {
  /// All-bits mask stored by the immutable system Administrator role.
  ///
  /// This is an authorization mask, not a legacy fallback: an Administrator
  /// intentionally receives every current and future permission bit.
  static const int administratorRoleMask = 0x7FFFFFFF;

  /// Invite new members and manage pending invitations.
  static const int addUser = 1;

  /// Manage organization membership and roles.
  static const int organizationManagement = 2;

  /// Create organization vaults.
  static const int vaultCreate = 4;

  /// Manage organization vaults.
  static const int vaultManage = 8;

  /// Agent administration — see every agent, approve new ones, cut off any
  /// agent and assign an owner.
  static const int agentManage = 16;

  /// Agent management — connect own agents and manage those one owns or
  /// guards. CVT-940 design value; the backend bit is not assigned yet.
  static const int agentOwn = 1024;

  /// Manage grants — list, view, approve, deny and revoke agent grants.
  static const int grantManage = 32;

  /// View audit logs — read the org/vault/entry audit-log surfaces.
  static const int auditView = 128;

  /// Billing plan flag — may own more than one vault (bit 256). Granted by the
  /// backend; mirrors web `PERMISSION_MULTIPLE_VAULTS`.
  static const int multipleVaults = 256;

  static const int readApiKey = 4096;
  static const int writeApiKey = 8192;

  /// Mirrors web `canPairAgent`: Agent management or administration plus a
  /// way to bind an API key (an existing readable key or a new one). The
  /// backend re-checks.
  static bool canPairAgent(int permissions) =>
      (permissions & (agentOwn | agentManage)) != 0 &&
      (permissions & (readApiKey | writeApiKey)) != 0;
}
