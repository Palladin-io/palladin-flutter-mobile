import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../core/storage/biometric_key_store.dart';
import '../../../../core/crypto/vault_session_store.dart';
import '../../../../core/utils/app_logger.dart';
import '../../domain/repositories/auth_repository.dart';
import 'auth_event.dart';
import 'auth_state.dart';
import '../../../../core/crypto/member_key_authority.dart';

export 'auth_event.dart';
export 'auth_state.dart';

/// BLoC responsible for managing the app-wide authentication state.
///
/// Emits [AuthAuthenticated] on successful login/check, and
/// [AuthUnauthenticated] after logout or when no stored session exists.
class AuthBloc extends Bloc<AuthEvent, AuthState> {
  AuthBloc({required this.authRepository, this._vaultSessionStore})
    : super(const AuthInitial()) {
    on<AuthRefreshRequested>(_onRefreshRequested);
    on<AuthLogoutRequested>(_onLogout);
    on<AuthCheckRequested>(_onCheck);
    on<VaultUnlocked>(_onVaultUnlocked);
    on<VaultLockRequested>(_onVaultLockRequested);
    on<PasswordSessionEstablished>(_onPasswordSessionEstablished);
    on<AuthEmailVerified>(_onEmailVerified);
  }

  final AuthRepository authRepository;
  final VaultSessionStore? _vaultSessionStore;

  void _emitUnauthenticated(Emitter<AuthState> emit) {
    _vaultSessionStore?.clear();
    final previous = state;
    emit(const AuthUnauthenticated());
    _releaseKeys(previous);
  }

  /// Drops the Rust-held Master Key and Member private key of [previous];
  /// dropping zeroes them. Keys in [keep] stay owned by the new state.
  void _releaseKeys(
    AuthState previous, {
    List<core.SecretKeyHandle> keep = const [],
  }) {
    if (previous is! AuthAuthenticated) return;
    for (final key in [previous.masterKey, previous.privateKey]) {
      if (key != null && !keep.any((kept) => identical(kept, key))) {
        key.dispose();
      }
    }
  }

  /// A keyless session replaced [previous]: the Vault sessions derived from
  /// its keys end with them.
  void _dropReplacedKeys(AuthState previous) {
    if (previous is! AuthAuthenticated ||
        (previous.masterKey == null && previous.privateKey == null)) {
      return;
    }
    _vaultSessionStore?.clear();
    _releaseKeys(previous);
  }

  /// Without an authenticated organization and Member key version the key
  /// stays unbound, so no Vault key wrapper can be opened with it.
  void _bindMemberKeyAuthority(
    core.SecretKeyHandle privateKey, {
    required String? organizationId,
    required int? memberKeyVersion,
  }) {
    if (organizationId == null || memberKeyVersion == null) {
      AppLogger.w('AuthBloc', 'Member key authority unavailable');
      return;
    }
    MemberKeyAuthority.bind(
      privateKey,
      organizationId: organizationId,
      keyVersion: memberKeyVersion,
    );
  }

  @override
  Future<void> close() {
    if (state case AuthAuthenticated(
      :final masterKey,
      :final privateKey,
    ) when masterKey != null || privateKey != null) {
      _vaultSessionStore?.clear();
      _releaseKeys(state);
    }
    return super.close();
  }

  Future<void> _onRefreshRequested(
    AuthRefreshRequested event,
    Emitter<AuthState> emit,
  ) async {
    AppLogger.d('AuthBloc', 'Token refresh requested');
    try {
      await authRepository.refreshToken();
      final userId = await authRepository.getUserId();
      final isOnboarded = await authRepository.isOnboarded();
      final permissions = await authRepository.getPermissions();
      final email = await authRepository.getEmail();
      final emailVerified = await authRepository.isEmailVerified();
      final authProvider = await authRepository.getAuthProvider();
      if (userId == null) {
        AppLogger.w('AuthBloc', 'Refresh succeeded without a stored userId');
        _emitUnauthenticated(emit);
        return;
      }
      AppLogger.i('AuthBloc', 'Refresh successful: userId=$userId');
      final previous = state;
      emit(
        AuthAuthenticated(
          userId: userId,
          isOnboarded: isOnboarded,
          permissions: permissions,
          email: email,
          emailVerified: emailVerified,
          authProvider: authProvider,
        ),
      );
      _dropReplacedKeys(previous);
    } catch (e) {
      AppLogger.w('AuthBloc', 'Refresh failed: ${e.runtimeType}');
      _emitUnauthenticated(emit);
    }
  }

  Future<void> _onLogout(
    AuthLogoutRequested event,
    Emitter<AuthState> emit,
  ) async {
    AppLogger.d('AuthBloc', 'Logout requested');
    final stateBeforeLogout = state;
    emit(const AuthLoading());
    try {
      await authRepository.logout();
    } on BiometricKeyCleanupException catch (e) {
      // Tokens are already revoked. Never resurrect the unlocked session just
      // because the platform could not confirm deletion of protected material.
      _vaultSessionStore?.clear();
      _releaseKeys(stateBeforeLogout);
      emit(AuthError(e));
      return;
    } catch (e) {
      // Security-critical local revocation/storage cleanup failed. We cannot
      // claim the session ended until AutoFill access, tokens, and the
      // biometric key are reliably unavailable; remote failures are swallowed
      // by the repository before they reach this branch.
      AppLogger.w('AuthBloc', 'Logout aborted: ${e.runtimeType}');
      emit(stateBeforeLogout);
      return;
    }
    AppLogger.i('AuthBloc', 'Logout complete');
    _emitUnauthenticated(emit);
    _releaseKeys(stateBeforeLogout);
  }

  Future<void> _onCheck(
    AuthCheckRequested event,
    Emitter<AuthState> emit,
  ) async {
    try {
      AppLogger.d('AuthBloc', 'Checking stored auth state');
      final authenticated = await authRepository.isAuthenticated();
      if (!authenticated) {
        AppLogger.i('AuthBloc', 'No stored session, unauthenticated');
        _emitUnauthenticated(emit);
        return;
      }

      final userId = await authRepository.getUserId();
      final isOnboarded = await authRepository.isOnboarded();
      final permissions = await authRepository.getPermissions();
      final email = await authRepository.getEmail();
      final emailVerified = await authRepository.isEmailVerified();
      final authProvider = await authRepository.getAuthProvider();

      if (userId != null) {
        AppLogger.i('AuthBloc', 'Restored session: userId=$userId');
        final previous = state;
        emit(
          AuthAuthenticated(
            userId: userId,
            isOnboarded: isOnboarded,
            permissions: permissions,
            email: email,
            emailVerified: emailVerified,
            authProvider: authProvider,
          ),
        );
        _dropReplacedKeys(previous);
      } else {
        AppLogger.w('AuthBloc', 'Token present but no userId, unauthenticated');
        _emitUnauthenticated(emit);
      }
    } catch (error) {
      // A failed initial read must not leave the startup cover mounted forever.
      // Never replace an established session because a recheck failed.
      if (state is! AuthInitial) rethrow;
      AppLogger.w('AuthBloc', 'Session restore failed: ${error.runtimeType}');
      emit(AuthError(error));
    }
  }

  /// Handles a successful master-password (or biometric) unlock by
  /// carrying the derived keys into the existing [AuthAuthenticated]
  /// state. No-op if the user is no longer authenticated (e.g. logged
  /// out mid-unlock).
  Future<void> _onVaultUnlocked(
    VaultUnlocked event,
    Emitter<AuthState> emit,
  ) async {
    final current = state;
    if (current is! AuthAuthenticated) {
      AppLogger.w('AuthBloc', 'VaultUnlocked ignored — not authenticated');
      event.masterKey.dispose();
      event.privateKey.dispose();
      return;
    }
    final organizationId = await authRepository.getOrganizationId();
    if (!identical(state, current)) {
      AppLogger.w('AuthBloc', 'VaultUnlocked ignored — session changed');
      event.masterKey.dispose();
      event.privateKey.dispose();
      return;
    }
    AppLogger.i('AuthBloc', 'Vault unlocked for userId=${current.userId}');
    _bindMemberKeyAuthority(
      event.privateKey,
      organizationId: organizationId,
      memberKeyVersion: event.memberKeyVersion,
    );
    _vaultSessionStore?.setMemberPrivateKey(event.privateKey);
    emit(
      current.copyWith(
        isVaultLocked: false,
        masterKey: event.masterKey,
        privateKey: event.privateKey,
      ),
    );
    _releaseKeys(current, keep: [event.masterKey, event.privateKey]);
  }

  /// Locks the vault by clearing the in-memory key material. Keeps the
  /// user authenticated so the unlock screen stays scoped to the
  /// current session.
  void _onVaultLockRequested(
    VaultLockRequested event,
    Emitter<AuthState> emit,
  ) {
    final current = state;
    if (current is! AuthAuthenticated) return;
    AppLogger.i('AuthBloc', 'Vault lock requested');
    _vaultSessionStore?.clear();
    emit(current.copyWith(isVaultLocked: true, clearKeys: true));
    _releaseKeys(current);
  }

  /// Handles a completed email + master-password authentication. The
  /// flow's cubit has already persisted the tokens, so read the
  /// session metadata from storage and carry the freshly derived keys
  /// into an unlocked session. A password account whose email is not yet
  /// verified is still marked unlocked here — the router shows the
  /// verification gate ahead of the vault based on [emailVerified].
  Future<void> _onPasswordSessionEstablished(
    PasswordSessionEstablished event,
    Emitter<AuthState> emit,
  ) async {
    final userId = await authRepository.getUserId();
    if (userId == null) {
      AppLogger.w('AuthBloc', 'PasswordSession — no userId in storage');
      event.masterKey.dispose();
      event.privateKey.dispose();
      _emitUnauthenticated(emit);
      return;
    }
    final permissions = await authRepository.getPermissions();
    final email = await authRepository.getEmail();
    final emailVerified = await authRepository.isEmailVerified();
    final authProvider = await authRepository.getAuthProvider();
    final organizationId = await authRepository.getOrganizationId();
    AppLogger.i(
      'AuthBloc',
      'Password session established for userId=$userId '
          '(emailVerified=$emailVerified)',
    );
    _bindMemberKeyAuthority(
      event.privateKey,
      organizationId: organizationId,
      memberKeyVersion: event.memberKeyVersion,
    );
    _vaultSessionStore?.setMemberPrivateKey(event.privateKey);
    final previous = state;
    emit(
      AuthAuthenticated(
        userId: userId,
        isOnboarded: true,
        isVaultLocked: false,
        masterKey: event.masterKey,
        privateKey: event.privateKey,
        permissions: permissions,
        email: email,
        emailVerified: emailVerified,
        authProvider: authProvider,
      ),
    );
    _releaseKeys(previous, keep: [event.masterKey, event.privateKey]);
  }

  /// Flips the current session to verified after the user confirms their
  /// email. Best-effort refreshes the token so the `email_verified` claim
  /// propagates to future API calls, then re-emits the authenticated
  /// state with the keys preserved (a same-session verification stays
  /// unlocked). No-op when not authenticated.
  Future<void> _onEmailVerified(
    AuthEmailVerified event,
    Emitter<AuthState> emit,
  ) async {
    final current = state;
    if (current is! AuthAuthenticated) {
      AppLogger.w('AuthBloc', 'EmailVerified ignored — not authenticated');
      return;
    }
    try {
      final claimAlreadyUpdated = await authRepository.isEmailVerified();
      if (!claimAlreadyUpdated) {
        await authRepository.refreshToken();
      }
    } catch (e) {
      // The verification already succeeded server-side; a failed refresh
      // only means the local token still carries the stale claim until the
      // next refresh. Proceed optimistically so the user is not stuck.
      AppLogger.w('AuthBloc', 'Post-verify refresh failed: ${e.runtimeType}');
    }
    AppLogger.i('AuthBloc', 'Email verified for userId=${current.userId}');
    emit(current.copyWith(emailVerified: true));
  }
}
