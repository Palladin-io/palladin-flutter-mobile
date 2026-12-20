import 'package:dio/dio.dart';

import '../models/mcp_server_model.dart';

/// Member endpoints of MCP servers. DioExceptions surface raw.
class McpRemoteDatasource {
  const McpRemoteDatasource(this._dio);

  final Dio _dio;

  static String _path(String vaultId, String entryId) =>
      '/api/vaults/$vaultId/mcp-servers/$entryId';

  Future<McpServerModel> server(String vaultId, String entryId) async {
    final response = await _dio.get<Map<String, dynamic>>(
      _path(vaultId, entryId),
    );
    return McpServerModel.fromJson(response.data!);
  }

  /// The client metadata document of this deployment, or null.
  Future<String?> oauthClientMetadataUrl() async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/api/mcp-oauth-client',
    );
    return response.data?['clientMetadataUrl'] as String?;
  }

  /// Creates a server, its Key Entry and its first documents.
  Future<void> createServer(String vaultId, Map<String, Object?> body) =>
      _dio.post<void>('/api/vaults/$vaultId/mcp-servers', data: body);

  /// One page of the server states in the member's Vaults.
  Future<({List<Map<String, dynamic>> items, bool hasMore})> servers({
    ({String vaultId, String entryId})? after,
  }) async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/api/mcp-servers',
      queryParameters: {
        if (after != null) 'afterVaultId': after.vaultId,
        if (after != null) 'afterEntryId': after.entryId,
      },
    );
    final data = response.data!;
    return (
      items: (data['items'] as List).cast<Map<String, dynamic>>(),
      hasMore: data['hasMore'] as bool,
    );
  }

  Future<void> updatePolicy(
    String vaultId,
    String entryId,
    Map<String, Object?> update,
  ) => _dio.put<void>('${_path(vaultId, entryId)}/policy', data: update);

  Future<void> changeGrantScope(
    String vaultId,
    String entryId,
    String grantId,
    Map<String, Object?> change,
  ) => _dio.put<void>(
    '${_path(vaultId, entryId)}/grants/$grantId/scope',
    data: change,
  );

  /// The MCP servers whose API key is this Key Entry.
  Future<List<String>> dependentServers(String vaultId, String entryId) async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/api/vaults/$vaultId/entries/$entryId/mcp-dependents',
    );
    return (response.data!['mcpEntryIds'] as List).cast<String>();
  }

  Future<List<McpDependentGrantModel>> dependentGrants(
    String vaultId,
    String entryId,
  ) async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/api/vaults/$vaultId/entries/$entryId/mcp-dependents',
    );
    return [
      for (final grant in response.data!['grants'] as List)
        McpDependentGrantModel.fromJson(grant as Map<String, dynamic>),
    ];
  }

  /// A refresh lease with the stored token state.
  /// A reconnect lease also stops everyone else from refreshing the tokens.
  Future<Map<String, dynamic>> takeLease(
    String vaultId,
    String entryId, {
    bool reconnect = false,
  }) async => (await _dio.post<Map<String, dynamic>>(
    '${_path(vaultId, entryId)}/refresh-lease',
    data: {if (reconnect) 'purpose': 'reconnect'},
  )).data!;

  /// The next revision of a server, its Key Entry and fresh grant packages.
  Future<void> updateServer(
    String vaultId,
    String entryId,
    Map<String, Object?> update,
  ) => _dio.put<void>(_path(vaultId, entryId), data: update);

  /// The tokens of a new sign-in, under a reconnect lease.
  Future<void> storeReconnection(
    String vaultId,
    String entryId, {
    required String leaseToken,
    required String? expectedStateRevision,
    required Map<String, Object?> tokenState,
  }) => _dio.put<void>(
    '${_path(vaultId, entryId)}/reconnection',
    data: {
      'leaseToken': leaseToken,
      'expectedStateRevision': expectedStateRevision,
      'tokenState': tokenState,
    },
  );

  Future<void> rotateStateKey(
    String vaultId,
    String entryId,
    Map<String, Object?> rotation,
  ) => _dio.post<void>(
    '${_path(vaultId, entryId)}/state-key-rotation',
    data: rotation,
  );

  /// A grant as the API returns it, with its encrypted reason unchanged.
  Future<Map<String, dynamic>> grant(String vaultId, String grantId) async =>
      (await _dio.get<Map<String, dynamic>>(
        '/api/vaults/$vaultId/grants/$grantId',
      )).data!;

  Future<void> approveGrant(
    String vaultId,
    String entryId,
    String grantId,
    Map<String, Object?> approval,
  ) => _dio.put<void>(
    '${_path(vaultId, entryId)}/grants/$grantId/approve',
    data: approval,
  );

  Future<void> approveCatalogChange(
    String vaultId,
    String entryId,
    String changeId,
    Map<String, Object?> decision,
  ) => _dio.post<void>(
    '${_path(vaultId, entryId)}/catalog-changes/$changeId/approve',
    data: decision,
  );

  Future<void> rejectCatalogChange(
    String vaultId,
    String entryId,
    String changeId,
  ) => _dio.post<void>(
    '${_path(vaultId, entryId)}/catalog-changes/$changeId/reject',
    data: const <String, Object?>{},
  );

  Future<void> publishCatalog(
    String vaultId,
    String entryId,
    Map<String, Object?> publication,
  ) => _dio.put<void>('${_path(vaultId, entryId)}/catalog', data: publication);
}
