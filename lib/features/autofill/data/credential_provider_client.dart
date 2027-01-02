import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

/// The device key the app registered, as the iOS extension's native side
/// reports it for the unlocked account. Public values only.
final class ProviderDeviceKeyBinding {
  const ProviderDeviceKeyBinding({
    required this.keyId,
    required this.userId,
    required this.organizationId,
    required this.apiBaseUrl,
    required this.jwk,
  });

  final String keyId;
  final String userId;
  final String organizationId;
  final String apiBaseUrl;

  /// The registered public key; `alg` is absent for a P-256 key alone.
  final Map<String, String> jwk;

  static ProviderDeviceKeyBinding? parse(Object? raw) {
    if (raw is! Map) return null;
    final values = [
      raw['keyId'],
      raw['userId'],
      raw['organizationId'],
      raw['apiBaseUrl'],
    ];
    if (values.any((value) => value is! String || value.isEmpty)) return null;
    final jwk = raw['jwk'];
    if (jwk is! Map || jwk.isEmpty) return null;
    final api = Uri.tryParse(raw['apiBaseUrl'] as String);
    if (api == null || !api.hasScheme || api.host.isEmpty) return null;
    return ProviderDeviceKeyBinding(
      keyId: values[0] as String,
      userId: values[1] as String,
      organizationId: values[2] as String,
      apiBaseUrl: values[3] as String,
      jwk: jwk.cast<String, String>(),
    );
  }
}

enum CredentialProviderFailure { unavailable, accountMismatch }

final class CredentialProviderException implements Exception {
  const CredentialProviderException(this.kind);
  final CredentialProviderFailure kind;
}

/// The Credential Provider's narrow API session: proves possession of the
/// Secure Enclave key with an RFC 9449 style proof over a single-use server
/// nonce and receives a short-lived bearer token limited to `passkey.create`.
/// It never sees an app access or refresh token.
class CredentialProviderClient {
  CredentialProviderClient({
    required this._binding,
    required this._sign,
    required this._principalId,
    required this._organizationId,
    Dio? dio,
    DateTime Function()? now,
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               baseUrl: _binding.apiBaseUrl,
               connectTimeout: const Duration(seconds: 10),
               receiveTimeout: const Duration(seconds: 20),
             ),
           ),
       _now = now ?? DateTime.now;

  final ProviderDeviceKeyBinding _binding;

  /// Native JWS signature by the Secure Enclave key for its `alg`.
  final Future<Uint8List> Function(Uint8List message) _sign;

  /// The unlocked account; a token for any other account is refused.
  final String _principalId;
  final String _organizationId;
  final Dio _dio;
  final DateTime Function() _now;
  String? _token;
  DateTime? _tokenExpiry;

  static const _tokenPath = '/api/credential-provider/tokens';

  Future<Map<String, dynamic>> getEncryptedVault(String vaultId) async {
    final path = '/api/credential-provider/vaults/$vaultId';
    final response = await _dio.get<Map<String, dynamic>>(
      path,
      options: await _authorized('GET', path),
    );
    return response.data ?? (throw const FormatException('Empty Vault'));
  }

  Future<String> issueCreationChallenge(String vaultId) async {
    final path =
        '/api/credential-provider/vaults/$vaultId/entries/creation-challenges';
    final response = await _dio.post<Map<String, dynamic>>(
      path,
      data: {'count': 1},
      options: await _authorized('POST', path),
    );
    final items = response.data?['items'];
    final entryId = items is List && items.length == 1
        ? (items.single as Map)['entryId']
        : null;
    if (entryId is! String) {
      throw const FormatException('Invalid creation challenge');
    }
    return entryId;
  }

  Future<void> createPasskeyEntry(
    String vaultId,
    Map<String, dynamic> request,
  ) async {
    final path = '/api/credential-provider/vaults/$vaultId/entries';
    await _dio.post<void>(
      path,
      data: request,
      options: await _authorized('POST', path),
    );
  }

  void close() {
    _token = null;
    _tokenExpiry = null;
    _dio.close(force: true);
  }

  /// The token is DPoP-bound (`cnf.jkt`, RFC 9449 §7): every request carries
  /// a fresh proof for its method and target, bound to the token by `ath`.
  Future<Options> _authorized(String method, String path) async {
    final expiry = _tokenExpiry;
    var token = _token;
    if (token == null ||
        expiry == null ||
        !_now().isBefore(expiry.subtract(const Duration(seconds: 10)))) {
      token = await _exchange();
    }
    final proof = await _proof(method: method, path: path, accessToken: token);
    return Options(headers: {'Authorization': 'DPoP $token', 'DPoP': proof});
  }

  Future<String> _exchange() async {
    try {
      final nonce = await _dio.post<Map<String, dynamic>>(
        '/api/credential-provider/nonces',
        data: {'keyId': _binding.keyId},
      );
      final value = nonce.data?['nonce'];
      if (value is! String) throw const FormatException('Invalid nonce');
      final response = await _dio.post<Map<String, dynamic>>(
        _tokenPath,
        data: {'keyId': _binding.keyId},
        options: Options(
          headers: {
            'DPoP': await _proof(
              method: 'POST',
              path: _tokenPath,
              nonce: value,
            ),
          },
        ),
      );
      final body = response.data ?? const {};
      final token = body['accessToken'];
      final expiresAt = DateTime.tryParse(body['expiresAt'] as String? ?? '');
      if (token is! String || expiresAt == null) {
        throw const FormatException('Invalid token');
      }
      if (!_same(body['userId'], _principalId) ||
          !_same(body['organizationId'], _organizationId)) {
        throw const CredentialProviderException(
          CredentialProviderFailure.accountMismatch,
        );
      }
      _token = token;
      _tokenExpiry = expiresAt;
      return token;
    } on CredentialProviderException {
      rethrow;
    } catch (_) {
      throw const CredentialProviderException(
        CredentialProviderFailure.unavailable,
      );
    }
  }

  /// A compact JWS proof (RFC 9449 §4.2): with the server nonce for the
  /// token request, with `ath` for a resource request.
  Future<String> _proof({
    required String method,
    required String path,
    String? nonce,
    String? accessToken,
  }) async {
    final header = {
      'typ': 'dpop+jwt',
      'alg': _binding.jwk['alg'] ?? 'ES256',
      'jwk': _binding.jwk,
    };
    final random = Random.secure();
    final payload = {
      'jti': _encode(List<int>.generate(16, (_) => random.nextInt(256))),
      'htm': method,
      'htu': _target(path),
      'iat': _now().toUtc().millisecondsSinceEpoch ~/ 1000,
      'nonce': ?nonce,
      if (accessToken != null)
        'ath': _encode(core.sha256(input: ascii.encode(accessToken))),
    };
    final input =
        '${_encode(utf8.encode(jsonEncode(header)))}.'
        '${_encode(utf8.encode(jsonEncode(payload)))}';
    final signature = await _sign(Uint8List.fromList(ascii.encode(input)));
    if (signature.isEmpty) throw const FormatException('Invalid proof');
    return '$input.${_encode(signature)}';
  }

  /// The endpoint as Dio reaches it (base path kept), without query or
  /// fragment (RFC 9449 §4.2).
  String _target(String path) {
    final base = Uri.parse(_binding.apiBaseUrl);
    final prefix = base.path.endsWith('/')
        ? base.path.substring(0, base.path.length - 1)
        : base.path;
    return Uri(
      scheme: base.scheme,
      host: base.host,
      port: base.hasPort ? base.port : null,
      path: '$prefix$path',
    ).toString();
  }

  static bool _same(Object? value, String expected) =>
      value is String && value.toLowerCase() == expected.toLowerCase();

  static String _encode(List<int> bytes) =>
      base64Url.encode(bytes).replaceAll('=', '');
}
