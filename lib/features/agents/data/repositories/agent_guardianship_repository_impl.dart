import 'package:dio/dio.dart';

import '../../../../core/utils/app_logger.dart';
import '../../domain/entities/agent_guardianship.dart';
import '../../domain/exceptions/agents_exceptions.dart';
import '../../domain/repositories/agent_guardianship_repository.dart';
import '../datasources/agent_guardianship_remote_data_source.dart';
import 'agents_repository_impl.dart';

class AgentGuardianshipRepositoryImpl implements AgentGuardianshipRepository {
  AgentGuardianshipRepositoryImpl(this._remote);

  final AgentGuardianshipRemoteDataSource _remote;

  Future<T> _call<T>(String operation, Future<T> Function() request) async {
    try {
      return await request();
    } on DioException catch (e, s) {
      AppLogger.e(
        'AgentGuardians',
        '$operation failed',
        error: e,
        stackTrace: s,
      );
      throw AgentsException(agentsErrorKindOf(e));
    }
  }

  @override
  Future<AgentGuardianshipSnapshot> guardianship(String agentId) =>
      _call('guardianship', () => _remote.guardianship(agentId));

  @override
  Future<void> showVault(String agentId, String vaultId) =>
      _call('showVault', () => _remote.showVault(agentId, vaultId));

  @override
  Future<RevocationPreview> hidePreview(String agentId, String vaultId) =>
      _call('hidePreview', () => _remote.hidePreview(agentId, vaultId));

  @override
  Future<AgentVaultHidden> hideVault(String agentId, String vaultId) =>
      _call('hideVault', () => _remote.hideVault(agentId, vaultId));

  @override
  Future<RevocationPreview> addGuardiansPreview(
    String agentId,
    List<String> userIds,
    Set<String> hiddenVaultIds,
  ) => _call(
    'addGuardiansPreview',
    () => _remote.addGuardiansPreview(agentId, userIds, hiddenVaultIds),
  );

  @override
  Future<void> addGuardians(
    String agentId,
    List<String> userIds,
    Set<String> hiddenVaultIds,
  ) => _call(
    'addGuardians',
    () => _remote.addGuardians(agentId, userIds, hiddenVaultIds),
  );

  @override
  Future<RevocationPreview> guardianRemovalPreview(
    String agentId,
    String userId,
  ) => _call(
    'guardianRemovalPreview',
    () => _remote.guardianRemovalPreview(agentId, userId),
  );

  @override
  Future<int> removeGuardian(String agentId, String userId) =>
      _call('removeGuardian', () => _remote.removeGuardian(agentId, userId));

  @override
  Future<RevocationPreview> handOverPreview(
    String agentId,
    String newOwnerId,
    Set<String> hiddenVaultIds,
  ) => _call(
    'handOverPreview',
    () => _remote.handOverPreview(agentId, newOwnerId, hiddenVaultIds),
  );

  @override
  Future<void> handOver(
    String agentId,
    String newOwnerId,
    Set<String> hiddenVaultIds,
  ) => _call(
    'handOver',
    () => _remote.handOver(agentId, newOwnerId, hiddenVaultIds),
  );

  @override
  Future<RevocationPreview> reassignPreview(
    String agentId,
    String newOwnerId,
  ) => _call(
    'reassignPreview',
    () => _remote.reassignPreview(agentId, newOwnerId),
  );

  @override
  Future<int> reassign(String agentId, String newOwnerId) =>
      _call('reassign', () => _remote.reassign(agentId, newOwnerId));

  @override
  Future<List<({String agentId, AgentVaultVisibility visibility})>>
  agentVisibility(String vaultId) =>
      _call('agentVisibility', () => _remote.agentVisibility(vaultId));

  @override
  Future<List<({String userId, String displayName})>> candidates(
    String agentId, {
    required bool owner,
  }) => _call('candidates', () => _remote.candidates(agentId, owner: owner));

  @override
  Future<MemberRemovalPreflight> memberRemovalPreflight(
    String memberId,
    Map<String, String> successors,
  ) => _call(
    'memberRemovalPreflight',
    () => _remote.memberRemovalPreflight(memberId, successors),
  );

  @override
  Future<void> removeMember(String memberId, Map<String, String> successors) =>
      _call('removeMember', () => _remote.removeMember(memberId, successors));
}
