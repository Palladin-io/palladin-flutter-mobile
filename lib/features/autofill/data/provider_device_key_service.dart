import 'package:dio/dio.dart';
import 'package:flutter/services.dart';

/// The iOS Credential Provider device key, seen from the app: a Secure Enclave
/// key (native, non-exportable) registered with the backend so the extension
/// can later prove possession and obtain a short-lived `passkey.create` token.
/// The app only enrolls and revokes; signing happens in the extension.
class ProviderDeviceKeyService {
  ProviderDeviceKeyService({
    required this._dio,
    required this._apiBaseUrl,
    this._channel = const MethodChannel(
      'io.palladin.mobile/provider-device-key',
    ),
  });

  final Dio _dio;
  final String _apiBaseUrl;
  final MethodChannel _channel;
  String? _enrolledThisProcess;
  Future<void> _enrollment = Future.value();

  /// Registers a fresh key once per app process and account. Re-enrolling on
  /// each launch picks up server-side invalidation (membership or
  /// authorization change) without the extension ever holding app tokens.
  Future<void> ensureEnrolled({
    required String userId,
    required String organizationId,
  }) {
    // Serialized: each native create replaces the account's key, so an
    // overlapping enrollment could bind its key ID to the other's key.
    final next = _enrollment
        .catchError((Object _) {})
        .then((_) => _enroll(userId: userId, organizationId: organizationId));
    _enrollment = next;
    return next;
  }

  Future<void> _enroll({
    required String userId,
    required String organizationId,
  }) async {
    final scope = '$userId/$organizationId';
    if (_enrolledThisProcess == scope) return;
    if (await _channel.invokeMethod<bool>('isAvailable') != true) return;
    final point = await _channel.invokeMapMethod<String, String>('create', {
      'userId': userId,
    });
    final x = point?['x'];
    final y = point?['y'];
    if (x == null || y == null) return;
    final response = await _dio.post<Map<String, dynamic>>(
      '/api/credential-provider/device-keys',
      data: {
        'publicKeyJwk': {'kty': 'EC', 'crv': 'P-256', 'x': x, 'y': y},
      },
    );
    final keyId = response.data?['keyId'];
    if (keyId is! String) {
      await _channel.invokeMethod<void>('delete', {'userId': userId});
      return;
    }
    await _channel.invokeMethod<void>('bind', {
      'keyId': keyId,
      'userId': userId,
      'organizationId': organizationId,
      'apiBaseUrl': _apiBaseUrl,
    });
    _enrolledThisProcess = scope;
  }

  /// Revokes the server registration (best effort, while the session still
  /// authenticates) and always removes every local key and binding.
  Future<void> revoke({required String? userId}) async {
    // An in-flight enrollment must not recreate a key after logout cleanup.
    await _enrollment.catchError((Object _) {});
    _enrolledThisProcess = null;
    try {
      if (userId != null) {
        final binding = await _channel.invokeMapMethod<String, String>(
          'binding',
          {'userId': userId},
        );
        final keyId = binding?['keyId'];
        if (keyId != null) {
          await _dio.delete<void>(
            '/api/credential-provider/device-keys/$keyId',
          );
        }
      }
    } finally {
      // Logout also revokes the bound session server-side.
      await _channel.invokeMethod<void>('deleteAll');
    }
  }
}
