import 'dart:async';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/agents/data/repositories/agent_pairing_repository.dart';
import 'package:mobile_palladin/features/agents/domain/entities/agent_key_protection.dart';
import 'package:mobile_palladin/features/agents/domain/entities/agent_pairing.dart';
import 'package:mobile_palladin/features/agents/presentation/bloc/agent_pairing_cubit.dart';

const _id = '0f1e2d3c-4b5a-4968-8778-a6b5c4d3e2f1';

/// Records every request and answers from [responses] keyed by the path
/// suffix after the pairing id.
class _Server {
  _Server(this.responses);

  final Map<String, Object> responses;
  final requests = <RequestOptions>[];

  late final dio = Dio()
    ..interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) {
          requests.add(options);
          final action = options.path.split('/$_id/').last;
          final response = responses[action];
          if (response is int) {
            handler.reject(
              DioException(
                requestOptions: options,
                type: DioExceptionType.badResponse,
                response: Response(
                  requestOptions: options,
                  statusCode: response,
                ),
              ),
            );
            return;
          }
          handler.resolve(
            Response(requestOptions: options, statusCode: 200, data: response),
          );
        },
      ),
    );

  List<String> get actions =>
      requests.map((r) => r.path.split('/$_id/').last).toList();
}

Map<String, Object?> _claim({
  String? displayName = 'Build bot',
  DateTime? expiresAt,
  List<Map<String, String>> apiKeys = const [
    {'apiKeyId': 'key-1', 'name': 'CI', 'keyHint': 'pl_••••ab12'},
  ],
}) => {
  'pairingId': _id,
  'hostname': 'studio-mac',
  'ip': '192.0.2.14',
  'displayName': displayName,
  'reservedDisplayName': null,
  'type': 'claudeCode',
  'publicKeyHint': 'MCowBQYD…Ed3k=',
  'expiresAt': (expiresAt ?? DateTime.utc(2030)).toIso8601String(),
  'canCreateApiKey': true,
  'apiKeys': apiKeys,
  'keyProtection': 'convenience',
  'futureField': {'ignored': true},
};

AgentPairingCubit _cubit(
  _Server server, {
  bool canReadApiKeys = true,
  DateTime Function()? now,
  Future<void> Function()? provisionDiscovery,
}) => AgentPairingCubit(
  repository: AgentPairingRepository(server.dio),
  pairingId: _id,
  canReadApiKeys: canReadApiKeys,
  languageCode: 'en',
  now: now ?? () => DateTime.utc(2029),
  random: Random(1),
  provisionDiscovery: provisionDiscovery,
);

void main() {
  group('AgentPairingRepository', () {
    test('posts the canonical paths with the pairing id in the body', () async {
      final server = _Server({
        'claim': _claim(),
        'display-name/reserve': '',
        'approve': {'agentId': 'agent-1'},
        'approve-with-new-key': {'agentId': 'agent-2'},
        'reject': '',
      });
      final repository = AgentPairingRepository(server.dio);

      final claim = await repository.claim(_id.toUpperCase());
      await repository.reserveDisplayName(_id, 'Build bot');
      final existing = await repository.approveWithExistingKey(
        _id,
        displayName: 'Build bot',
        apiKeyId: 'key-1',
      );
      final created = await repository.approveWithNewKey(
        _id,
        displayName: 'Build bot',
        newApiKeyName: 'Bot key',
        type: 'codex',
        iconKey: 'terminal',
      );
      await repository.reject(_id);

      expect(server.requests.map((r) => r.path), [
        '/api/agent-pairings/$_id/claim',
        '/api/agent-pairings/$_id/display-name/reserve',
        '/api/agent-pairings/$_id/approve',
        '/api/agent-pairings/$_id/approve-with-new-key',
        '/api/agent-pairings/$_id/reject',
      ]);
      expect(server.requests.every((r) => r.data['pairingId'] == _id), isTrue);
      expect(server.requests[2].data, {
        'pairingId': _id,
        'displayName': 'Build bot',
        'apiKeyId': 'key-1',
      });
      expect(server.requests[3].data, {
        'pairingId': _id,
        'displayName': 'Build bot',
        'newApiKeyName': 'Bot key',
        'type': 'codex',
        'iconKey': 'terminal',
      });
      expect((existing, created), ('agent-1', 'agent-2'));
      expect(claim.keyProtection, AgentKeyProtection.convenience);
      expect(claim.apiKeys.single.keyHint, 'pl_••••ab12');
    });

    for (final hostile in [
      '../agents/1',
      '$_id/../../vaults',
      '${_id}x',
      '%2e%2e',
      '',
    ]) {
      test('rejects "$hostile" before any request', () async {
        final server = _Server({});
        await expectLater(
          AgentPairingRepository(server.dio).claim(hostile),
          throwsA(
            isA<AgentPairingException>().having(
              (e) => e.kind,
              'kind',
              AgentPairingErrorKind.invalidPairingId,
            ),
          ),
        );
        expect(server.requests, isEmpty);
      });
    }

    test('maps 404 and 409 to typed failures', () async {
      final server = _Server({'claim': 404, 'display-name/reserve': 409});
      final repository = AgentPairingRepository(server.dio);
      await expectLater(
        repository.claim(_id),
        throwsA(
          isA<AgentPairingException>().having(
            (e) => e.kind,
            'kind',
            AgentPairingErrorKind.notFound,
          ),
        ),
      );
      await expectLater(
        repository.reserveDisplayName(_id, 'Taken'),
        throwsA(
          isA<AgentPairingException>().having(
            (e) => e.kind,
            'kind',
            AgentPairingErrorKind.nameConflict,
          ),
        ),
      );
    });
  });

  group('AgentPairingCubit', () {
    test('approves with an existing key after reserving the name', () async {
      final server = _Server({
        'claim': _claim(),
        'display-name/reserve': '',
        'approve': {'agentId': 'agent-1'},
      });
      final cubit = _cubit(server);
      addTearDown(cubit.close);

      await cubit.load();
      expect(cubit.state, isA<AgentPairingReady>());
      await cubit.approve(
        displayName: '  Build bot ',
        key: const ExistingPairingKey('key-1'),
      );

      expect(server.actions, ['claim', 'display-name/reserve', 'approve']);
      expect(server.requests[1].data['displayName'], 'Build bot');
      final state = cubit.state as AgentPairingFinished;
      expect(
        (state.outcome, state.agentId),
        (AgentPairingOutcome.approved, 'agent-1'),
      );
    });

    test('member without ReadApiKey claims and approves with a new key, '
        'reserving a suggested name first', () async {
      final server = _Server({
        'claim-for-new-key': _claim(displayName: null, apiKeys: const []),
        'display-name/reserve': '',
        'approve-with-new-key': {'agentId': 'agent-2'},
      });
      final cubit = _cubit(server, canReadApiKeys: false);
      addTearDown(cubit.close);

      await cubit.load();
      final ready = cubit.state as AgentPairingReady;
      expect(ready.initialDisplayName, isNotEmpty);
      await cubit.approve(
        displayName: ready.initialDisplayName,
        key: const NewPairingKey(' Bot key '),
      );

      expect(server.actions, [
        'claim-for-new-key',
        'display-name/reserve',
        'display-name/reserve',
        'approve-with-new-key',
      ]);
      expect(server.requests.last.data['newApiKeyName'], 'Bot key');
      expect(
        (cubit.state as AgentPairingFinished).outcome,
        AgentPairingOutcome.approved,
      );
    });

    for (final (label, declared, chosen, sent) in [
      ('unchanged declared type is not sent', 'claudeCode', 'claudeCode', null),
      ('blank type keeps the declared type', 'claudeCode', '  ', null),
      ('changed type is sent trimmed', 'claudeCode', ' codex ', 'codex'),
      ('type is sent when none was declared', null, 'other', 'other'),
    ]) {
      test(label, () async {
        final server = _Server({
          'claim': {..._claim(), 'type': declared},
          'display-name/reserve': '',
          'approve': {'agentId': 'agent-1'},
        });
        final cubit = _cubit(server);
        addTearDown(cubit.close);

        await cubit.load();
        await cubit.approve(
          displayName: 'Build bot',
          key: const ExistingPairingKey('key-1'),
          type: chosen,
        );

        final body = server.requests.last.data as Map;
        expect(body['type'], sent);
        expect(body.containsKey('type'), sent != null);
      });
    }

    test(
      'provisions Discovery after approval while the action stays busy',
      () async {
        final server = _Server({
          'claim': _claim(),
          'display-name/reserve': '',
          'approve': {'agentId': 'agent-1'},
        });
        final provisioning = Completer<void>();
        final cubit = _cubit(
          server,
          provisionDiscovery: () => provisioning.future,
        );
        addTearDown(cubit.close);

        await cubit.load();
        final approval = cubit.approve(
          displayName: 'Build bot',
          key: const ExistingPairingKey('key-1'),
        );
        await pumpEventQueue();
        expect(server.actions.last, 'approve');
        expect(
          (cubit.state as AgentPairingReady).action,
          AgentPairingAction.approving,
        );

        provisioning.complete();
        await approval;
        expect(
          (cubit.state as AgentPairingFinished).outcome,
          AgentPairingOutcome.approved,
        );
      },
    );

    test('a Discovery failure never undoes an approved Agent', () async {
      final server = _Server({
        'claim': _claim(),
        'display-name/reserve': '',
        'approve': {'agentId': 'agent-1'},
      });
      final cubit = _cubit(
        server,
        provisionDiscovery: () async => throw StateError('offline'),
      );
      addTearDown(cubit.close);

      await cubit.load();
      await cubit.approve(
        displayName: 'Build bot',
        key: const ExistingPairingKey('key-1'),
      );

      final state = cubit.state as AgentPairingFinished;
      expect(
        (state.outcome, state.agentId),
        (AgentPairingOutcome.approved, 'agent-1'),
      );
    });

    test('a failed approval never provisions Discovery', () async {
      var provisioned = false;
      final cubit = _cubit(
        _Server({
          'claim': _claim(),
          'display-name/reserve': '',
          'approve': 500,
        }),
        provisionDiscovery: () async => provisioned = true,
      );
      addTearDown(cubit.close);

      await cubit.load();
      await cubit.approve(
        displayName: 'Build bot',
        key: const ExistingPairingKey('key-1'),
      );

      expect(provisioned, isFalse);
      expect(cubit.state, isA<AgentPairingReady>());
    });

    test('a taken name keeps the form open with a conflict', () async {
      final server = _Server({'claim': _claim(), 'display-name/reserve': 409});
      final cubit = _cubit(server);
      addTearDown(cubit.close);

      await cubit.load();
      await cubit.approve(
        displayName: 'Taken',
        key: const ExistingPairingKey('key-1'),
      );

      final state = cubit.state as AgentPairingReady;
      expect((state.nameConflict, state.action), (true, null));
      expect(server.actions, isNot(contains('approve')));
    });

    test('rejects the request', () async {
      final server = _Server({'claim': _claim(), 'reject': ''});
      final cubit = _cubit(server);
      addTearDown(cubit.close);

      await cubit.load();
      await cubit.reject();

      expect(
        (cubit.state as AgentPairingFinished).outcome,
        AgentPairingOutcome.rejected,
      );
    });

    test('404 on claim is an unavailable request', () async {
      final cubit = _cubit(_Server({'claim': 404}));
      addTearDown(cubit.close);

      await cubit.load();

      expect((cubit.state as AgentPairingLoadFailed).unavailable, isTrue);
    });

    test('an already expired claim is terminal', () async {
      final cubit = _cubit(
        _Server({'claim': _claim(expiresAt: DateTime.utc(2028))}),
      );
      addTearDown(cubit.close);

      await cubit.load();

      expect(
        (cubit.state as AgentPairingFinished).outcome,
        AgentPairingOutcome.expired,
      );
    });

    for (final (action, responses) in [
      ('reserve', {'display-name/reserve': 404}),
      ('approve', {'display-name/reserve': '', 'approve': 404}),
      ('reject', {'reject': 404}),
    ]) {
      test(
        '404 from $action before the deadline is terminal unavailability',
        () async {
          final cubit = _cubit(_Server({'claim': _claim(), ...responses}));
          addTearDown(cubit.close);

          await cubit.load();
          if (action == 'reject') {
            await cubit.reject();
          } else {
            await cubit.approve(
              displayName: 'Build bot',
              key: const ExistingPairingKey('key-1'),
            );
          }

          expect((cubit.state as AgentPairingLoadFailed).unavailable, isTrue);
        },
      );
    }

    test('404 after the deadline during approval reports expiry', () async {
      var now = DateTime.utc(2029);
      final server = _Server({
        'claim': _claim(expiresAt: DateTime.utc(2029, 1, 1, 0, 10)),
        'display-name/reserve': '',
        'approve': 404,
      });
      final cubit = _cubit(server, now: () => now);
      addTearDown(cubit.close);

      await cubit.load();
      now = DateTime.utc(2029, 1, 1, 0, 11);
      await cubit.approve(
        displayName: 'Build bot',
        key: const ExistingPairingKey('key-1'),
      );

      expect(
        (cubit.state as AgentPairingFinished).outcome,
        AgentPairingOutcome.expired,
      );
    });
  });
}
