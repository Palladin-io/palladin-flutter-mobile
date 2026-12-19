import 'package:dio/dio.dart';

import '../../domain/entities/agent_guardianship.dart';

/// REST boundary for an Agent's owner, guardians and visible Vaults.
///
/// Every path segment is an opaque server id; Vault names are decrypted
/// locally and person names come from the member directory.
class AgentGuardianshipRemoteDataSource {
  AgentGuardianshipRemoteDataSource(this._dio);

  final Dio _dio;

  String _agent(String agentId) =>
      '/api/agents/${Uri.encodeComponent(agentId)}';

  Future<AgentGuardianshipSnapshot> guardianship(String agentId) async {
    final response = await _dio.get<Map<String, dynamic>>(
      '${_agent(agentId)}/guardianship',
    );
    return _snapshot(response.data ?? const {});
  }

  Future<void> showVault(String agentId, String vaultId) => _dio.put<void>(
    '${_agent(agentId)}/visible-vaults/${Uri.encodeComponent(vaultId)}',
  );

  Future<AgentVaultHidden> hideVault(String agentId, String vaultId) async {
    final response = await _dio.delete<Map<String, dynamic>>(
      '${_agent(agentId)}/visible-vaults/${Uri.encodeComponent(vaultId)}',
    );
    final data = response.data ?? const {};
    return AgentVaultHidden(
      visible: data['visible'] as bool? ?? false,
      revokedGrantCount: (data['revokedGrantCount'] as num?)?.toInt() ?? 0,
      rotationRequired: data['rotationRequired'] as bool? ?? false,
    );
  }

  Future<void> addGuardians(String agentId, List<String> userIds) => _dio
      .post<void>('${_agent(agentId)}/guardians', data: {'userIds': userIds});

  Future<void> removeGuardian(String agentId, String userId) =>
      _dio.delete<void>(
        '${_agent(agentId)}/guardians/${Uri.encodeComponent(userId)}',
      );

  /// The owner passes the Agent on and stays its guardian.
  Future<void> handOver(String agentId, String newOwnerId) => _dio.post<void>(
    '${_agent(agentId)}/owner/hand-over',
    data: {'newOwnerId': newOwnerId},
  );

  /// Agent administration replaces the owner, who leaves the Agent.
  Future<int> reassign(String agentId, String newOwnerId) async {
    final response = await _dio.post<Map<String, dynamic>>(
      '${_agent(agentId)}/owner/reassign',
      data: {'newOwnerId': newOwnerId},
    );
    return (response.data?['revokedGrantCount'] as num?)?.toInt() ?? 0;
  }

  static AgentGuardianshipSnapshot _snapshot(Map<String, dynamic> data) =>
      AgentGuardianshipSnapshot(
        agentId: data['agentId'] as String? ?? '',
        ownerId: data['ownerId'] as String?,
        guardianIds: [
          for (final id in data['guardianIds'] as List<dynamic>? ?? const [])
            if (id is String) id,
        ],
        viewerRole: AgentViewerRole.parse(data['viewerRole'] as String?),
        myVaults: [
          for (final raw in data['myVaults'] as List<dynamic>? ?? const [])
            if (raw is Map && raw['vaultId'] is String)
              AgentVaultVisibility(
                vaultId: raw['vaultId'] as String,
                visible: raw['visible'] as bool? ?? false,
                shownByMe: raw['shownByMe'] as bool? ?? false,
                shownBy: [
                  for (final id in raw['shownBy'] as List<dynamic>? ?? const [])
                    if (id is String) id,
                ],
              ),
        ],
        otherVaults: [
          for (final raw in data['otherVaults'] as List<dynamic>? ?? const [])
            if (raw is Map && raw['shownBy'] is String)
              AgentOtherVaults(
                shownBy: raw['shownBy'] as String,
                vaultCount: (raw['vaultCount'] as num?)?.toInt() ?? 0,
              ),
        ],
      );
}
