/// Fresh user verification required before a passkey private key is shown or
/// copied, on top of the already unlocked session.
abstract interface class SecretRevealAuthorizer {
  Future<bool> biometricAvailable();
  Future<bool> authorizeBiometric();

  /// False when [password] is not the current master password.
  Future<bool> authorizePassword(String password);
}
