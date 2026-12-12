import 'package:dio/dio.dart';

import '../models/refresh_token_result_model.dart';

/// Remote data source for authentication endpoints.
///
/// Communicates with the .NET backend Identity module at `/api/auth/`.
class AuthRemoteDatasource {
  AuthRemoteDatasource(this._dio);

  final Dio _dio;

  /// Exchanges a refresh token for a fresh access/refresh token pair.
  Future<RefreshTokenResultModel> refreshToken(String refreshToken) async {
    final response = await _dio.post(
      '/api/auth/refresh',
      data: {'refreshToken': refreshToken},
    );
    try {
      return RefreshTokenResultModel.fromJson(
        response.data as Map<String, dynamic>,
      );
    } on TypeError catch (_) {
      throw FormatException(
        'Unexpected refresh response format: expected a token pair, '
        'got ${response.data.runtimeType}',
      );
    } on FormatException {
      rethrow;
    } catch (e) {
      throw FormatException('Failed to parse refresh response: $e');
    }
  }

  /// Invalidates the given refresh token on the backend.
  Future<void> logout(String refreshToken) async {
    await _dio.post('/api/auth/logout', data: {'refreshToken': refreshToken});
  }
}
