import 'package:palladin_crypto/palladin_crypto.dart' as core;

/// Base class for all authentication events.
sealed class AuthEvent {
  const AuthEvent();
}

/// Requests a token refresh using stored credentials.
final class AuthRefreshRequested extends AuthEvent {
  const AuthRefreshRequested();
}

/// Logs out the current user and clears stored credentials.
final class AuthLogoutRequested extends AuthEvent {
  const AuthLogoutRequested();
}

/// Checks whether the user is already authenticated from a previous
/// session (e.g. on app startup).
final class AuthCheckRequested extends AuthEvent {
  const AuthCheckRequested();
}

/// Emitted after a successful master-password unlock. Carries the
/// derived keys into [AuthAuthenticated] so downstream features can
/// decrypt vault items without re-prompting the user.
final class VaultUnlocked extends AuthEvent {
  const VaultUnlocked({
    required this.masterKey,
    required this.privateKey,
    required this.memberKeyVersion,
  });

  final core.SecretKeyHandle masterKey;
  final core.SecretKeyHandle privateKey;

  /// From the authenticated account; `null` when the flow had none.
  final int? memberKeyVersion;
}

/// Locks the vault — clears the in-memory [masterKey] and [privateKey]
/// and flips `isVaultLocked` back to `true` so the router redirects to
/// `/unlock`.
final class VaultLockRequested extends AuthEvent {
  const VaultLockRequested();
}

/// Fired after a successful email + master-password session is
/// established (registration, a non-TOTP login, or a completed TOTP
/// challenge). The tokens have already been persisted by the flow's
/// cubit, so `AuthBloc` reads userId / permissions / email /
/// emailVerified from storage and carries the freshly derived
/// [masterKey] and [privateKey] into an unlocked [AuthAuthenticated]
/// state — the user just typed their password, so there is no separate
/// unlock step.
final class PasswordSessionEstablished extends AuthEvent {
  const PasswordSessionEstablished({
    required this.masterKey,
    required this.privateKey,
    required this.memberKeyVersion,
  });

  final core.SecretKeyHandle masterKey;
  final core.SecretKeyHandle privateKey;
  final int? memberKeyVersion;
}

/// Fired after the user's email is verified (via the deep-link result
/// screen). Best-effort refreshes the access token so the updated
/// `email_verified` claim propagates, then flips `emailVerified` on the
/// current session **without** dropping the in-memory keys — a user who
/// verified in the same session stays unlocked. A no-op when the user is
/// not currently authenticated.
final class AuthEmailVerified extends AuthEvent {
  const AuthEmailVerified();
}
