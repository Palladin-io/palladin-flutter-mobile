// Offline, fictional browser-pairing fixtures for the mobile preview.
import 'package:dio/dio.dart';
import 'package:mobile_palladin/core/di/injection.dart';
import 'package:mobile_palladin/core/permissions.dart';
import 'package:mobile_palladin/features/agents/data/repositories/agent_pairing_repository.dart';
import 'package:mobile_palladin/features/agents/domain/entities/agent.dart';
import 'package:mobile_palladin/features/agents/domain/entities/agent_key_protection.dart';

import 'activity_adapters.dart';
import 'bootstrap.dart' show previewViewer;

/// `?pairing=<name>` opens the approval sheet for one fixture.
const previewPairingIds = {
  'hardened': '10000000-0000-4000-8000-0000000000a1',
  'convenience': '10000000-0000-4000-8000-0000000000a2',
  'new-key': '10000000-0000-4000-8000-0000000000a3',
  'expired': '10000000-0000-4000-8000-0000000000a4',
  'unavailable': '10000000-0000-4000-8000-0000000000a5',
};

/// Runs after a pairing created an active Agent.
void Function(String agentId)? previewAgentPaired;

void registerPairingPreview() {
  final dio = Dio()..interceptors.add(_PairingFixtures());
  getIt.registerSingleton<AgentPairingRepository>(AgentPairingRepository(dio));
}

class _PairingFixtures extends Interceptor {
  final _completed = <String>{};

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    final segments = Uri.parse(options.path).pathSegments;
    final id = segments.length > 2 ? segments[2] : '';
    final action = segments.skip(3).join('/');
    final fixture = previewPairingIds.entries
        .where((e) => e.value == id)
        .map((e) => e.key)
        .firstOrNull;
    Response<Object?> reply([Object? data, int status = 200]) =>
        Response(requestOptions: options, statusCode: status, data: data);
    if (fixture == null ||
        fixture == 'unavailable' ||
        _completed.contains(id)) {
      handler.reject(
        DioException(
          requestOptions: options,
          response: reply(null, 404),
          type: DioExceptionType.badResponse,
        ),
      );
      return;
    }
    final body = options.data as Map<String, dynamic>;
    switch (action) {
      case 'claim' || 'claim-for-new-key':
        handler.resolve(reply(_claim(fixture, id)));
      case 'display-name/reserve':
        handler.resolve(reply());
      case 'approve' || 'approve-with-new-key':
        // Long enough to see the busy action.
        await Future<void>.delayed(const Duration(milliseconds: 1200));
        _completed.add(id);
        handler.resolve(reply({'agentId': _activate(fixture, body)}));
      case 'reject':
        _completed.add(id);
        handler.resolve(reply());
      default:
        handler.reject(DioException(requestOptions: options));
    }
  }

  Map<String, Object?> _claim(String fixture, String id) => {
    'pairingId': id,
    'hostname': fixture == 'convenience' ? 'sandbox-runner' : 'studio-mac',
    'ip': fixture == 'convenience' ? '198.51.100.24' : '192.0.2.14',
    'displayName': fixture == 'new-key' ? null : 'Release assistant',
    'reservedDisplayName': null,
    'type': _declaredType(fixture),
    'publicKeyHint': 'MCowBQYD…Ed3k=',
    'expiresAt': DateTime.now()
        .add(
          fixture == 'expired'
              ? const Duration(minutes: -1)
              : const Duration(minutes: 10),
        )
        .toUtc()
        .toIso8601String(),
    'canCreateApiKey': true,
    'apiKeys': fixture == 'new-key'
        ? const []
        : const [
            {
              'apiKeyId': 'preview-key-ci',
              'name': 'CI pipeline',
              'keyHint': 'pl_••••7Q2c',
            },
            {
              'apiKeyId': 'preview-key-dev',
              'name': 'Developer laptop',
              'keyHint': 'pl_••••K9wm',
            },
          ],
    'keyProtection': fixture == 'convenience' ? 'convenience' : 'hardened',
  };

  String _activate(String fixture, Map<String, dynamic> body) {
    final agentId = 'agent-paired-$fixture';
    activityPreview.agents.add(
      Agent(
        agentId: agentId,
        name: body['displayName'] as String,
        type: body['type'] as String? ?? _declaredType(fixture),
        iconKey: body['iconKey'] as String?,
        // Without Agent administration the Agent waits for an administrator.
        status: (previewViewer.permissions & Permissions.agentManage) != 0
            ? AgentStatus.active
            : AgentStatus.pending,
        publicKeyPrefix: 'MCowBQYD',
        publicKeySuffix: 'Ed3k=',
        createdAt: DateTime.now(),
        enrolledAt: DateTime.now(),
        enrolledByName: previewViewer.name,
        keyProtection: fixture == 'convenience'
            ? AgentKeyProtection.convenience
            : AgentKeyProtection.hardened,
      ),
    );
    previewAgentPaired?.call(agentId);
    return agentId;
  }

  // `new-key` declares no type, so the editor starts empty.
  static String? _declaredType(String fixture) => switch (fixture) {
    'convenience' => 'other',
    'new-key' => null,
    _ => 'claudeCode',
  };
}
