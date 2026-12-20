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

  /// Atomic: the [hiddenVaultIds] stop being shown in the same change.
  Future<void> addGuardians(
    String agentId,
    List<String> userIds,
    Set<String> hiddenVaultIds,
  ) => _dio.post<void>(
    '${_agent(agentId)}/guardians',
    data: _withHidden({'userIds': userIds}, hiddenVaultIds),
  );

  /// Returns the grants revoked by Vaults nobody shows any more.
  Future<int> removeGuardian(String agentId, String userId) async {
    final response = await _dio.delete<Map<String, dynamic>>(
      '${_agent(agentId)}/guardians/${Uri.encodeComponent(userId)}',
    );
    return (response.data?['revokedGrantCount'] as num?)?.toInt() ?? 0;
  }

  /// The owner passes the Agent on and stays its guardian.
  Future<void> handOver(
    String agentId,
    String newOwnerId,
    Set<String> hiddenVaultIds,
  ) => _dio.post<void>(
    '${_agent(agentId)}/owner/hand-over',
    data: _withHidden({'newOwnerId': newOwnerId}, hiddenVaultIds),
  );

  /// Agent administration replaces the owner, who leaves the Agent.
  Future<int> reassign(String agentId, String newOwnerId) async {
    final response = await _dio.post<Map<String, dynamic>>(
      '${_agent(agentId)}/owner/reassign',
      data: {'newOwnerId': newOwnerId},
    );
    return (response.data?['revokedGrantCount'] as num?)?.toInt() ?? 0;
  }

  Future<RevocationPreview> hidePreview(String agentId, String vaultId) async =>
      _revocation(
        (await _dio.get<Map<String, dynamic>>(
          '${_agent(agentId)}/visible-vaults/'
          '${Uri.encodeComponent(vaultId)}/hide-preview',
        )).data,
      );

  Future<RevocationPreview> guardianRemovalPreview(
    String agentId,
    String userId,
  ) async => _revocation(
    (await _dio.get<Map<String, dynamic>>(
      '${_agent(agentId)}/guardians/${Uri.encodeComponent(userId)}'
      '/removal-preview',
    )).data,
  );

  Future<RevocationPreview> addGuardiansPreview(
    String agentId,
    List<String> userIds,
    Set<String> hiddenVaultIds,
  ) async => _revocation(
    (await _dio.post<Map<String, dynamic>>(
      '${_agent(agentId)}/guardians/preview',
      data: _withHidden({'userIds': userIds}, hiddenVaultIds),
    )).data,
  );

  Future<RevocationPreview> handOverPreview(
    String agentId,
    String newOwnerId,
    Set<String> hiddenVaultIds,
  ) async => _revocation(
    (await _dio.post<Map<String, dynamic>>(
      '${_agent(agentId)}/owner/hand-over/preview',
      data: _withHidden({'newOwnerId': newOwnerId}, hiddenVaultIds),
    )).data,
  );

  Future<RevocationPreview> reassignPreview(
    String agentId,
    String newOwnerId,
  ) async => _revocation(
    (await _dio.post<Map<String, dynamic>>(
      '${_agent(agentId)}/owner/reassign/preview',
      data: {'newOwnerId': newOwnerId},
    )).data,
  );

  /// Agents the caller owns or guards and how they see [vaultId].
  Future<List<({String agentId, AgentVaultVisibility visibility})>>
  agentVisibility(String vaultId) async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/api/vaults/${Uri.encodeComponent(vaultId)}/agent-visibility',
    );
    return [
      for (final raw in response.data?['items'] as List<dynamic>? ?? const [])
        if (raw is Map && raw['agentId'] is String)
          (
            agentId: raw['agentId'] as String,
            visibility: AgentVaultVisibility(
              vaultId: vaultId,
              visible: raw['visible'] as bool? ?? false,
              shownByMe: raw['shownByMe'] as bool? ?? false,
              shownBy: _ids(raw['shownBy']),
            ),
          ),
    ];
  }

  /// Members who may become a guardian, or with [owner] the next owner.
  Future<List<({String userId, String displayName})>> candidates(
    String agentId, {
    required bool owner,
  }) async {
    final response = await _dio.get<List<dynamic>>(
      '${_agent(agentId)}/guardian-candidates',
      queryParameters: {'purpose': owner ? 'owner' : 'guardian'},
    );
    return _people(response.data);
  }

  Future<MemberRemovalPreflight> memberRemovalPreflight(
    String memberId,
    Map<String, String> successors,
  ) async {
    final response = await _dio.post<Map<String, dynamic>>(
      '/api/vault-memberships/${Uri.encodeComponent(memberId)}'
      '/removal-preflight',
      data: {'agentOwnerReassignments': _reassignments(successors)},
    );
    final data = response.data ?? const <String, dynamic>{};
    return MemberRemovalPreflight(
      vaultCount: (data['vaultCount'] as num?)?.toInt() ?? 0,
      deletedVaultCount: (data['deletedVaultCount'] as num?)?.toInt() ?? 0,
      ownedAgents: [
        for (final raw in data['ownedAgents'] as List<dynamic>? ?? const [])
          if (raw is Map && raw['agentId'] is String)
            OwnedAgentRemoval(
              agentId: raw['agentId'] as String,
              name: raw['name'] as String?,
              status: raw['status'] as String? ?? '',
              revokedGrantCount:
                  (raw['revokedGrantCount'] as num?)?.toInt() ?? 0,
            ),
      ],
      revocation: _revocation(data),
      ownerCandidates: _people(data['ownerCandidates']),
    );
  }

  /// Agents without a successor are deactivated; deactivated ones deleted.
  Future<void> removeMember(String memberId, Map<String, String> successors) =>
      _dio.delete<void>(
        '/api/organization/members/${Uri.encodeComponent(memberId)}',
        data: {'agentOwnerReassignments': _reassignments(successors)},
      );

  static List<Map<String, String>> _reassignments(
    Map<String, String> successors,
  ) => [
    for (final MapEntry(key: agentId, value: newOwnerId) in successors.entries)
      {'agentId': agentId, 'newOwnerId': newOwnerId},
  ];

  static Map<String, dynamic> _withHidden(
    Map<String, dynamic> body,
    Set<String> hiddenVaultIds,
  ) => {
    ...body,
    if (hiddenVaultIds.isNotEmpty) 'hiddenVaultIds': [...hiddenVaultIds],
  };

  static List<String> _ids(Object? raw) => [
    for (final id in raw as List<dynamic>? ?? const [])
      if (id is String) id,
  ];

  static List<({String userId, String displayName})> _people(Object? raw) => [
    for (final item in raw as List<dynamic>? ?? const [])
      if (item is Map && item['userId'] is String)
        (
          userId: item['userId'] as String,
          displayName: item['displayName'] as String? ?? '',
        ),
  ];

  static RevocationPreview _revocation(
    Map<String, dynamic>? data,
  ) => RevocationPreview(
    revokedGrantCount: (data?['revokedGrantCount'] as num?)?.toInt() ?? 0,
    revokedGrants: [
      for (final raw in data?['revokedGrants'] as List<dynamic>? ?? const [])
        if (raw is Map && raw['grantId'] is String && raw['vaultId'] is String)
          RevokedGrantRef(
            grantId: raw['grantId'] as String,
            vaultId: raw['vaultId'] as String,
            entryId: raw['entryId'] as String?,
          ),
    ],
    foreignVaultCount: (data?['foreignVaultCount'] as num?)?.toInt() ?? 0,
    newOwnerVaultCount: (data?['newOwnerVaultCount'] as num?)?.toInt(),
  );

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
                shownBy: _ids(raw['shownBy']),
                activeGrantCount:
                    (raw['activeGrantCount'] as num?)?.toInt() ?? 0,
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
