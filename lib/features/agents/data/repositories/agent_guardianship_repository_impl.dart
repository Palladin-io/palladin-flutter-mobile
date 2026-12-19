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
  Future<AgentVaultHidden> hideVault(String agentId, String vaultId) =>
      _call('hideVault', () => _remote.hideVault(agentId, vaultId));

  @override
  Future<void> addGuardians(String agentId, List<String> userIds) =>
      _call('addGuardians', () => _remote.addGuardians(agentId, userIds));

  @override
  Future<void> removeGuardian(String agentId, String userId) =>
      _call('removeGuardian', () => _remote.removeGuardian(agentId, userId));

  @override
  Future<void> handOver(String agentId, String newOwnerId) =>
      _call('handOver', () => _remote.handOver(agentId, newOwnerId));

  @override
  Future<int> reassign(String agentId, String newOwnerId) =>
      _call('reassign', () => _remote.reassign(agentId, newOwnerId));
}
