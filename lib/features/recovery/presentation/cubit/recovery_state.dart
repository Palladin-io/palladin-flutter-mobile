/// Base class for all states of the account-recovery flow.
sealed class RecoveryState {
  const RecoveryState();
}

/// Idle — nothing in flight, no error.
final class RecoveryInitial extends RecoveryState {
  const RecoveryInitial();
}

/// An operation is running — either validating the recovery mnemonic
/// (step 1) or executing the full recovery pipeline (step 2).
///
/// Typically 300 ms – 2 s on mobile because each Argon2id derivation
/// takes a non-trivial amount of time.
final class RecoveryLoading extends RecoveryState {
  const RecoveryLoading();
}

/// Step 1 success — the supplied mnemonic opened
/// `encryptedPrivateKeyByRecovery`. The UI advances to step 2 where
/// the user sets a new master password.
///
/// Carries [validatedMnemonic] so step 2 can re-run the full pipeline
/// without asking the user to retype it.
final class RecoveryKeyValidated extends RecoveryState {
  const RecoveryKeyValidated({required this.validatedMnemonic});

  final String validatedMnemonic;
}

/// Step 2 prepared — new keys exist only in memory and nothing is stored or
/// committed. The UI shows the new Emergency Kit and recovery phrase; the
/// user confirms the phrase before [RecoveryCubit.confirmRecovery] commits.
final class RecoveryAwaitingConfirmation extends RecoveryState {
  const RecoveryAwaitingConfirmation({
    required this.newRecoveryMnemonic,
    required this.accountId,
    required this.email,
  });

  /// The new Secret Key for the Emergency Kit step is read from the cubit.
  final String accountId;
  final String email;
  final List<String> newRecoveryMnemonic;
}

/// The backend replaced the credential, KDF metadata and recovery material
/// atomically; the new Secret Key is the current one on this device.
final class RecoveryCompleted extends RecoveryState {
  const RecoveryCompleted();
}

/// Any failure from either step — wrong mnemonic, missing recovery
/// material, or network/server error. The presentation layer maps
/// [error] to a localized message via `AppLocalizations`.
final class RecoveryFailed extends RecoveryState {
  const RecoveryFailed(this.error);

  final Object error;
}
