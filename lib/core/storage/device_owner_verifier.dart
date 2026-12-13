import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';

import '../utils/app_logger.dart';

enum DeviceOwnerVerification { verified, canceled, unavailable }

/// One OS user-verification prompt per sensitive operation: biometrics, or
/// the device passcode when biometrics are unavailable. Nothing is unlocked
/// or stored by the prompt itself.
class DeviceOwnerVerifier {
  DeviceOwnerVerifier([LocalAuthentication? localAuth])
    : _localAuth = localAuth ?? LocalAuthentication();

  final LocalAuthentication _localAuth;

  Future<DeviceOwnerVerification> verify(String reason) async {
    try {
      final verified = await _localAuth.authenticate(
        localizedReason: reason,
        options: const AuthenticationOptions(stickyAuth: true),
      );
      return verified
          ? DeviceOwnerVerification.verified
          : DeviceOwnerVerification.canceled;
    } on PlatformException catch (error) {
      AppLogger.w('DeviceOwner', 'Verification unavailable: ${error.code}');
      return DeviceOwnerVerification.unavailable;
    }
  }
}
