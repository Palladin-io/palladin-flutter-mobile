import 'dart:io';

import 'package:dio/dio.dart';

import '../../../../core/permissions.dart';
import '../../../../core/utils/app_logger.dart';
import '../../domain/entities/agent.dart';
import '../../domain/exceptions/agents_exceptions.dart';
import '../../domain/repositories/agents_repository.dart';
import '../datasources/agents_remote_data_source.dart';

/// Concrete implementation of [AgentsRepository].
///
/// Wraps [AgentsRemoteDataSource] and translates DioExceptions into
/// typed [AgentsException]s with semantic [AgentsErrorKind] values so the
/// presentation layer can render localized error messages.
class AgentsRepositoryImpl implements AgentsRepository {
  AgentsRepositoryImpl(this._dataSource, {required this.permissions});

  final AgentsRemoteDataSource _dataSource;

  /// The caller's current permissions; Agent administration lists every
  /// agent, everyone else their own and guarded agents.
  final Future<int> Function() permissions;

  @override
  Future<List<Agent>> listAgents() async {
    try {
      AppLogger.d('Agents', 'GET /api/agents');
      final models = await _dataSource.listAgents(
        all: (await permissions() & Permissions.agentManage) != 0,
      );
      return models.map((m) => m.toEntity()).toList(growable: false);
    } on DioException catch (e, s) {
      AppLogger.e('Agents', 'listAgents failed', error: e, stackTrace: s);
      throw AgentsException(agentsErrorKindOf(e));
    }
  }

  @override
  Future<Agent> getAgent(String agentId) async {
    try {
      AppLogger.d('Agents', 'GET /api/agents/$agentId');
      final model = await _dataSource.getAgent(agentId);
      return model.toEntity();
    } on DioException catch (e, s) {
      AppLogger.e('Agents', 'getAgent failed', error: e, stackTrace: s);
      throw AgentsException(agentsErrorKindOf(e));
    }
  }

  @override
  Future<void> approveAgent(
    String agentId, {
    String? name,
    String? type,
    String? iconKey,
    String? iconColor,
  }) async {
    try {
      AppLogger.d('Agents', 'PATCH /api/agents/$agentId/approve');
      await _dataSource.approveAgent(
        agentId,
        name: name,
        type: type,
        iconKey: iconKey,
        iconColor: iconColor,
      );
    } on DioException catch (e, s) {
      AppLogger.e('Agents', 'approveAgent failed', error: e, stackTrace: s);
      throw AgentsException(agentsErrorKindOf(e));
    }
  }

  @override
  Future<void> deactivateAgent(String agentId) async {
    try {
      AppLogger.d('Agents', 'POST /api/agents/$agentId/deactivate');
      await _dataSource.deactivateAgent(agentId);
    } on DioException catch (e, s) {
      AppLogger.e('Agents', 'deactivateAgent failed', error: e, stackTrace: s);
      throw AgentsException(agentsErrorKindOf(e));
    }
  }

  @override
  Future<void> reactivateAgent(String agentId) async {
    try {
      AppLogger.d('Agents', 'POST /api/agents/$agentId/reactivate');
      await _dataSource.reactivateAgent(agentId);
    } on DioException catch (e, s) {
      AppLogger.e('Agents', 'reactivateAgent failed', error: e, stackTrace: s);
      throw AgentsException(agentsErrorKindOf(e));
    }
  }

  @override
  Future<void> updateAgent(
    String agentId, {
    String? name,
    String? description,
    String? type,
    String? iconKey,
    String? iconColor,
  }) async {
    try {
      AppLogger.d('Agents', 'PATCH /api/agents/$agentId');
      await _dataSource.updateAgent(
        agentId,
        name: name,
        description: description,
        type: type,
        iconKey: iconKey,
        iconColor: iconColor,
      );
    } on DioException catch (e, s) {
      AppLogger.e('Agents', 'updateAgent failed', error: e, stackTrace: s);
      throw AgentsException(agentsErrorKindOf(e));
    }
  }
}

/// Maps a [DioException] to a typed [AgentsErrorKind].
AgentsErrorKind agentsErrorKindOf(DioException e) {
  if (e.type == DioExceptionType.connectionTimeout ||
      e.type == DioExceptionType.sendTimeout ||
      e.type == DioExceptionType.receiveTimeout ||
      e.type == DioExceptionType.connectionError ||
      e.error is SocketException) {
    return AgentsErrorKind.networkError;
  }

  return switch (e.response?.statusCode) {
    404 => AgentsErrorKind.notFound,
    403 => AgentsErrorKind.forbidden,
    400 => AgentsErrorKind.validation,
    409 => AgentsErrorKind.conflict,
    _ => AgentsErrorKind.unknown,
  };
}
