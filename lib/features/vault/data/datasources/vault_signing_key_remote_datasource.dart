import 'package:dio/dio.dart';

import '../models/vault_signing_key_migration.dart';

enum VaultSigningKeyMigrationErrorKind {
  /// The Vault signing key changed under the migration (409
  /// `manifest-signing-key-changed`) or its object set did (400
  /// `incomplete-migration`); reload and retry.
  changed,

  /// More objects than one migration request may carry (409
  /// `migration-too-large`).
  tooLarge,

  /// An Agent with a Script grant still has an encryption key on a read-only
  /// suite, so its package cannot be rebuilt; the Agent must update and
  /// reconnect first. Detected before any request.
  agentKeyPending,
}

final class VaultSigningKeyMigrationException implements Exception {
  const VaultSigningKeyMigrationException(this.kind);
  final VaultSigningKeyMigrationErrorKind kind;

  @override
  String toString() => 'VaultSigningKeyMigrationException(${kind.name})';
}

/// Separate migration slice of the Vault signing key onto the hybrid
/// signature suite; it never uses the Vault key rotation workflow.
class VaultSigningKeyRemoteDatasource {
  VaultSigningKeyRemoteDatasource(this._dio);
  final Dio _dio;

  Future<VaultSigningKeyMigrationSource> migrationSource(String vaultId) =>
      _mapErrors(() async {
        final response = await _dio.get<Map<String, dynamic>>(
          '/api/vaults/$vaultId/manifest-signing-key/migration-source',
        );
        return VaultSigningKeyMigrationSource.fromJson(
          response.data ?? (throw const FormatException('Empty source')),
        );
      });

  Future<void> migrate(String vaultId, Map<String, Object?> request) =>
      _mapErrors(
        () => _dio.post<void>(
          '/api/vaults/$vaultId/manifest-signing-key',
          data: request,
        ),
      );

  static Future<T> _mapErrors<T>(Future<T> Function() call) async {
    try {
      return await call();
    } on DioException catch (error) {
      final codes = _codes(error.response?.data);
      final kind = switch (error.response?.statusCode) {
        409 when codes.contains('migration-too-large') =>
          VaultSigningKeyMigrationErrorKind.tooLarge,
        409 when codes.contains('manifest-signing-key-changed') =>
          VaultSigningKeyMigrationErrorKind.changed,
        400 when codes.contains('incomplete-migration') =>
          VaultSigningKeyMigrationErrorKind.changed,
        _ => null,
      };
      if (kind == null) rethrow;
      throw VaultSigningKeyMigrationException(kind);
    }
  }

  static Set<String> _codes(Object? body) {
    final errors = body is Map ? body['errors'] : null;
    final general = errors is Map ? errors['generalErrors'] : null;
    if (general is! List) return const {};
    return {
      for (final value in general.whereType<String>())
        value.replaceFirst('errors.backend.', ''),
    };
  }
}
