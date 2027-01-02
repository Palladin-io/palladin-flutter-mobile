import 'dart:io';

import 'package:dio/dio.dart';

import '../../domain/entities/agent_key_protection.dart';
import '../../domain/entities/agent_pairing.dart';

/// Browser-pairing approval endpoints (`/api/agent-pairings/{id}/…`).
///
/// Existing-key and new-key variants require different API-key permissions,
/// so they stay separate methods instead of one call branched by a flag.
class AgentPairingRepository {
  AgentPairingRepository(this._dio);

  final Dio _dio;

  static final RegExp _pairingId = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
    caseSensitive: false,
  );

  static bool isPairingId(String value) => _pairingId.hasMatch(value);

  /// Claims with the member's readable API keys (requires ReadApiKey).
  Future<AgentPairingClaim> claim(String pairingId) =>
      _claim(pairingId, 'claim');

  /// Claims for a member who can only create a new key (WriteApiKey).
  Future<AgentPairingClaim> claimForNewKey(String pairingId) =>
      _claim(pairingId, 'claim-for-new-key');

  Future<void> reserveDisplayName(String pairingId, String displayName) =>
      _post(pairingId, 'display-name/reserve', {'displayName': displayName});

  /// Activates the Agent bound to an existing API key; returns its id. A
  /// null [type] keeps the type the runtime declared at pairing. The new
  /// Agent sees every Vault of its owner except [hiddenVaultIds].
  Future<String> approveWithExistingKey(
    String pairingId, {
    required String displayName,
    required String apiKeyId,
    String? type,
    String? iconKey,
    Set<String> hiddenVaultIds = const {},
  }) => _approve(pairingId, 'approve', {
    'displayName': displayName,
    'apiKeyId': apiKeyId,
    'type': ?type,
    'iconKey': ?iconKey,
    if (hiddenVaultIds.isNotEmpty) 'hiddenVaultIds': [...hiddenVaultIds],
  });

  /// Activates the Agent with a newly created API key; returns its id.
  Future<String> approveWithNewKey(
    String pairingId, {
    required String displayName,
    required String newApiKeyName,
    String? type,
    String? iconKey,
    Set<String> hiddenVaultIds = const {},
  }) => _approve(pairingId, 'approve-with-new-key', {
    'displayName': displayName,
    'newApiKeyName': newApiKeyName,
    'type': ?type,
    'iconKey': ?iconKey,
    if (hiddenVaultIds.isNotEmpty) 'hiddenVaultIds': [...hiddenVaultIds],
  });

  Future<void> reject(String pairingId) => _post(pairingId, 'reject', {});

  Future<AgentPairingClaim> _claim(String pairingId, String action) async =>
      _claimFromJson(await _post(pairingId, action, {}) ?? const {});

  Future<String> _approve(
    String pairingId,
    String action,
    Map<String, Object> input,
  ) async => (await _post(pairingId, action, input))?['agentId'] as String;

  Future<Map<String, dynamic>?> _post(
    String pairingId,
    String action,
    Map<String, Object> input,
  ) async {
    // The pairing id arrives from an external link: validate before
    // interpolation so it can never retarget an authenticated POST.
    if (!isPairingId(pairingId)) {
      throw const AgentPairingException(AgentPairingErrorKind.invalidPairingId);
    }
    final id = pairingId.toLowerCase();
    try {
      final response = await _dio.post<Object?>(
        '/api/agent-pairings/$id/$action',
        data: {'pairingId': id, ...input},
      );
      // Reserve and reject answer without a JSON body.
      final data = response.data;
      return data is Map<String, dynamic> ? data : null;
    } on DioException catch (e) {
      throw AgentPairingException(_classify(e));
    }
  }

  AgentPairingErrorKind _classify(DioException e) {
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.connectionError ||
        e.error is SocketException) {
      return AgentPairingErrorKind.networkError;
    }
    return switch (e.response?.statusCode) {
      404 => AgentPairingErrorKind.notFound,
      409 => AgentPairingErrorKind.nameConflict,
      403 => AgentPairingErrorKind.forbidden,
      400 => AgentPairingErrorKind.validation,
      _ => AgentPairingErrorKind.unknown,
    };
  }

  static AgentPairingClaim _claimFromJson(Map<String, dynamic> json) =>
      AgentPairingClaim(
        pairingId: json['pairingId'] as String,
        hostname: json['hostname'] as String?,
        ip: json['ip'] as String?,
        displayName: json['displayName'] as String?,
        reservedDisplayName: json['reservedDisplayName'] as String?,
        type: json['type'] as String?,
        publicKeyHint: json['publicKeyHint'] as String,
        expiresAt: DateTime.parse(json['expiresAt'] as String),
        canCreateApiKey: json['canCreateApiKey'] as bool,
        apiKeys: [
          for (final raw in json['apiKeys'] as List? ?? const [])
            AgentPairingApiKey(
              apiKeyId: (raw as Map)['apiKeyId'] as String,
              name: raw['name'] as String,
              keyHint: raw['keyHint'] as String,
            ),
        ],
        keyProtection: AgentKeyProtection.fromWire(json['keyProtection']),
      );
}
