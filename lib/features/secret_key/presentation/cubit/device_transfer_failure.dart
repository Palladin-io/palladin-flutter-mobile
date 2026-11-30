import '../../../../core/crypto/identity/device_pairing.dart';
import '../../../../core/crypto/identity/qr_sign_in.dart';
import '../../data/datasources/secret_key_transfer_remote_datasource.dart';

/// Presentation-level outcome of a failed Secret Key transfer step.
enum DeviceTransferFailure {
  invalidCode,

  /// A new device's code was scanned where a computer's code is expected.
  codeForSignedInDevice,

  /// A computer's code was scanned on a signed-in phone.
  codeForNewDevice,
  keyMismatch,
  accountMismatch,
  decryptFailed,
  secretKeyMissing,

  /// The phone session must sign in again (two-factor step-up) to approve.
  stepUpRequired,

  /// Neither biometrics nor the device passcode could verify the user.
  verificationUnavailable,
  expired,
  network,
  server,
}

DeviceTransferFailure transferFailureOf(Object error) => switch (error) {
  SecretKeyTransferException(:final kind) => switch (kind) {
    SecretKeyTransferErrorKind.expired ||
    SecretKeyTransferErrorKind.consumed ||
    SecretKeyTransferErrorKind.notFound => DeviceTransferFailure.expired,
    SecretKeyTransferErrorKind.network => DeviceTransferFailure.network,
    SecretKeyTransferErrorKind.server => DeviceTransferFailure.server,
    SecretKeyTransferErrorKind.stepUpRequired =>
      DeviceTransferFailure.stepUpRequired,
  },
  DevicePairingException(:final error) => switch (error) {
    DevicePairingError.malformedQr => DeviceTransferFailure.invalidCode,
    DevicePairingError.recipientKeyDigestMismatch ||
    DevicePairingError.challengeMismatch => DeviceTransferFailure.keyMismatch,
    DevicePairingError.malformedEnvelope ||
    DevicePairingError.aeadFailure => DeviceTransferFailure.decryptFailed,
  },
  QrSignInException(:final error) => switch (error) {
    QrSignInError.malformedQr => DeviceTransferFailure.invalidCode,
    QrSignInError.challengeMismatch ||
    QrSignInError.recipientKeyDigestMismatch =>
      DeviceTransferFailure.keyMismatch,
    QrSignInError.malformedMaterial ||
    QrSignInError.unsupportedMemberKeySuite => DeviceTransferFailure.server,
  },
  _ => DeviceTransferFailure.server,
};
