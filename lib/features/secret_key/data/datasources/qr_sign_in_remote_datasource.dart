import 'package:dio/dio.dart';

import '../../../../core/crypto/identity/qr_sign_in.dart';
import 'secret_key_transfer_remote_datasource.dart';

/// Display-only details of the browser asking to sign in. Any field may be
/// missing; none of them is a cryptographic binding.
final class QrSignInRequester {
  const QrSignInRequester({
    this.browser,
    this.os,
    this.location,
    this.createdAt,
  });

  final String? browser;
  final String? os;

  /// Truncated network of the browser's IP, such as `203.0.113.0/24`.
  final String? location;
  final DateTime? createdAt;
}

/// Phone view of a QR sign-in session (`GET api/account/qr-sign-ins/{id}`).
final class QrSignInSession {
  const QrSignInSession({
    required this.accountId,
    required this.challenge,
    required this.recipientPublicKey,
    required this.requester,
  });

  /// Account the backend bound the session to; must be this phone's own.
  final String accountId;
  final String challenge;
  final String recipientPublicKey;
  final QrSignInRequester requester;
}

/// Opaque relay for QR sign-in approval. Only the browser's public key, the
/// server challenge and the sealed envelope cross this boundary. Errors are
/// [SecretKeyTransferException]s. A 401 (token without the session claim)
/// goes through the shared Dio refresh-and-retry once.
class QrSignInRemoteDatasource {
  QrSignInRemoteDatasource(this._dio);

  final Dio _dio;

  /// The first read binds the session to this account.
  Future<QrSignInSession> read(String signInId) => _guard(() async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/api/account/qr-sign-ins/$signInId',
    );
    final body = response.data;
    final requester = body?['requester'];
    return QrSignInSession(
      accountId: transferString(body, 'accountId'),
      challenge: transferString(body, 'challenge'),
      recipientPublicKey: transferString(body, 'recipientPublicKey'),
      requester: requester is Map<String, dynamic>
          ? QrSignInRequester(
              browser: _text(requester['browser']),
              os: _text(requester['os']),
              location: _text(requester['location']),
              createdAt: switch (requester['createdAt']) {
                final String value => DateTime.tryParse(value),
                _ => null,
              },
            )
          : const QrSignInRequester(),
    );
  });

  Future<void> approve(String signInId, QrSignInEnvelope envelope) => _guard(
    () => _dio.post<void>(
      '/api/account/qr-sign-ins/$signInId/approve',
      data: {
        'kemCiphertext': envelope.kemCiphertext,
        'ciphertext': envelope.ciphertext,
      },
    ),
  );

  Future<void> reject(String signInId) =>
      _guard(() => _dio.delete<void>('/api/account/qr-sign-ins/$signInId'));

  /// 403 means the account has TOTP that this phone session never passed.
  static Future<T> _guard<T>(Future<T> Function() call) =>
      guardTransferRequest(() async {
        try {
          return await call();
        } on DioException catch (error) {
          if (error.response?.statusCode == 403) {
            throw const SecretKeyTransferException(
              SecretKeyTransferErrorKind.stepUpRequired,
            );
          }
          rethrow;
        }
      });

  static String? _text(Object? value) =>
      value is String && value.trim().isNotEmpty ? value.trim() : null;
}
