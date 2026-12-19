import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/permissions.dart';
import 'package:mobile_palladin/features/agents/data/datasources/agent_guardianship_remote_data_source.dart';
import 'package:mobile_palladin/features/agents/data/datasources/agents_remote_data_source.dart';
import 'package:mobile_palladin/features/agents/data/repositories/agent_guardianship_repository_impl.dart';
import 'package:mobile_palladin/features/agents/data/repositories/agents_repository_impl.dart';
import 'package:mobile_palladin/features/agents/domain/entities/agent_guardianship.dart';
import 'package:mobile_palladin/features/agents/domain/exceptions/agents_exceptions.dart';

/// Records every request and answers with [reply] for its path.
Dio _dio(
  List<RequestOptions> requests,
  Object? Function(RequestOptions options) reply, {
  int status = 200,
}) => Dio(BaseOptions(baseUrl: 'https://api.example.test'))
  ..interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        requests.add(options);
        final response = Response<Object?>(
          requestOptions: options,
          statusCode: status,
          data: reply(options),
        );
        if (status >= 400) {
          handler.reject(
            DioException.badResponse(
              statusCode: status,
              requestOptions: options,
              response: response,
            ),
          );
        } else {
          handler.resolve(response);
        }
      },
    ),
  );

const _agent = {
  'agentId': 'agent-1',
  'name': 'Deploy',
  'status': 'active',
  'accessEpoch': 1,
  'createdAt': '2026-12-19T10:00:00Z',
  'ownerId': 'user-ania',
  'ownerName': 'Ania',
  'guardians': [
    {'userId': 'user-piotr', 'displayName': 'Piotr'},
  ],
  'viewerRole': 'guardian',
};

void main() {
  test(
    'lists own and guarded Agents unless the caller administers them',
    () async {
      final requests = <RequestOptions>[];
      final dio = _dio(
        requests,
        (_) => {
          'items': [_agent],
        },
      );
      var permissions = Permissions.agentOwn;
      final repository = AgentsRepositoryImpl(
        AgentsRemoteDataSource(dio),
        permissions: () async => permissions,
      );

      final agents = await repository.listAgents();
      permissions |= Permissions.agentManage;
      await repository.listAgents();

      expect(requests.map((r) => r.queryParameters['scope']), ['mine', 'all']);
      final agent = agents.single;
      expect(agent.ownerId, 'user-ania');
      expect(agent.ownerName, 'Ania');
      expect(agent.guardians.single.userId, 'user-piotr');
      expect(agent.viewerRole, AgentViewerRole.guardian);
    },
  );

  test('reads guardianship and ignores unknown roles', () async {
    final requests = <RequestOptions>[];
    final remote = AgentGuardianshipRemoteDataSource(
      _dio(
        requests,
        (_) => {
          'agentId': 'agent-1',
          'agentStatus': 'active',
          'ownerId': null,
          'guardianIds': ['user-piotr'],
          'viewerRole': 'auditor',
          'myVaults': [
            {
              'vaultId': 'vault-a',
              'visible': true,
              'shownByMe': false,
              'shownBy': ['user-piotr'],
            },
          ],
          'otherVaults': [
            {'shownBy': 'user-piotr', 'vaultCount': 2},
          ],
        },
      ),
    );

    final snapshot = await remote.guardianship('agent-1');

    expect(requests.single.path, '/api/agents/agent-1/guardianship');
    expect(snapshot.ownerId, isNull);
    expect(snapshot.viewerRole, isNull);
    expect(snapshot.myVaults.single.shownBy, ['user-piotr']);
    expect(snapshot.otherVaults.single.vaultCount, 2);
  });

  test('uses the guardianship mutation contracts', () async {
    final requests = <RequestOptions>[];
    final remote = AgentGuardianshipRemoteDataSource(
      _dio(
        requests,
        (options) => switch (options.path) {
          '/api/agents/agent-1/visible-vaults/vault-a'
              when options.method == 'DELETE' =>
            {
              'visible': false,
              'revokedGrantCount': 2,
              'rotationRequired': true,
            },
          '/api/agents/agent-1/owner/reassign' => {'revokedGrantCount': 3},
          _ => null,
        },
      ),
    );

    await remote.showVault('agent-1', 'vault-a');
    final hidden = await remote.hideVault('agent-1', 'vault-a');
    await remote.addGuardians('agent-1', ['user-marta'], {'vault-a'});
    await remote.removeGuardian('agent-1', 'user-marta');
    await remote.handOver('agent-1', 'user-marta', const {});
    final revoked = await remote.reassign('agent-1', 'user-ania');

    expect(
      [for (final r in requests) '${r.method} ${r.path}'],
      [
        'PUT /api/agents/agent-1/visible-vaults/vault-a',
        'DELETE /api/agents/agent-1/visible-vaults/vault-a',
        'POST /api/agents/agent-1/guardians',
        'DELETE /api/agents/agent-1/guardians/user-marta',
        'POST /api/agents/agent-1/owner/hand-over',
        'POST /api/agents/agent-1/owner/reassign',
      ],
    );
    expect(requests[2].data, {
      'userIds': ['user-marta'],
      'hiddenVaultIds': ['vault-a'],
    });
    expect(requests[4].data, {'newOwnerId': 'user-marta'});
    expect(hidden.revokedGrantCount, 2);
    expect(hidden.rotationRequired, isTrue);
    expect(revoked, 3);
  });

  test('reads previews, visibility, candidates and member removal', () async {
    final requests = <RequestOptions>[];
    const preview = {
      'revokedGrantCount': 3,
      'revokedGrants': [
        {'grantId': 'grant-1', 'vaultId': 'vault-a', 'entryId': 'entry-1'},
        {'grantId': 'grant-2', 'vaultId': 'vault-a', 'entryId': null},
      ],
      'foreignVaultCount': 1,
    };
    final remote = AgentGuardianshipRemoteDataSource(
      _dio(
        requests,
        (options) => switch (options.path) {
          '/api/agents/agent-1/owner/reassign/preview' => {
            ...preview,
            'newOwnerVaultCount': 2,
          },
          '/api/vaults/vault-a/agent-visibility' => {
            'items': [
              {
                'agentId': 'agent-1',
                'visible': true,
                'shownByMe': false,
                'shownBy': ['user-piotr'],
              },
            ],
          },
          '/api/agents/agent-1/guardian-candidates' => [
            {'userId': 'user-marta', 'displayName': 'Marta'},
          ],
          '/api/vault-memberships/user-kamil/removal-preflight' => {
            ...preview,
            'memberId': 'user-kamil',
            'vaultCount': 4,
            'deletedVaultCount': 1,
            'ownedAgents': [
              {
                'agentId': 'agent-1',
                'name': 'Deploy',
                'status': 'active',
                'revokedGrantCount': 3,
              },
            ],
            'ownerCandidates': [
              {'userId': 'user-marta', 'displayName': 'Marta'},
            ],
          },
          _ => preview,
        },
      ),
    );

    final hide = await remote.hidePreview('agent-1', 'vault-a');
    await remote.guardianRemovalPreview('agent-1', 'user-piotr');
    await remote.addGuardiansPreview('agent-1', ['user-marta'], const {});
    await remote.handOverPreview('agent-1', 'user-marta', {'vault-a'});
    final reassign = await remote.reassignPreview('agent-1', 'user-marta');
    final visibility = await remote.agentVisibility('vault-a');
    final candidates = await remote.candidates('agent-1', owner: true);
    final removal = await remote.memberRemovalPreflight('user-kamil', {
      'agent-1': 'user-marta',
    });
    await remote.removeMember('user-kamil', {'agent-1': 'user-marta'});

    expect(
      [for (final r in requests) '${r.method} ${r.path}'],
      [
        'GET /api/agents/agent-1/visible-vaults/vault-a/hide-preview',
        'GET /api/agents/agent-1/guardians/user-piotr/removal-preview',
        'POST /api/agents/agent-1/guardians/preview',
        'POST /api/agents/agent-1/owner/hand-over/preview',
        'POST /api/agents/agent-1/owner/reassign/preview',
        'GET /api/vaults/vault-a/agent-visibility',
        'GET /api/agents/agent-1/guardian-candidates',
        'POST /api/vault-memberships/user-kamil/removal-preflight',
        'DELETE /api/organization/members/user-kamil',
      ],
    );
    expect(requests[2].data, {
      'userIds': ['user-marta'],
    });
    expect(requests[3].data, {
      'newOwnerId': 'user-marta',
      'hiddenVaultIds': ['vault-a'],
    });
    expect(requests[6].queryParameters, {'purpose': 'owner'});
    const reassignment = {
      'agentOwnerReassignments': [
        {'agentId': 'agent-1', 'newOwnerId': 'user-marta'},
      ],
    };
    expect(requests[7].data, reassignment);
    expect(requests[8].data, reassignment);
    expect(hide.revokedGrantCount, 3);
    expect(hide.revokedGrants.last.entryId, isNull);
    expect(hide.foreignVaultCount, 1);
    expect(reassign.newOwnerVaultCount, 2);
    expect(visibility.single.visibility.shownBy, ['user-piotr']);
    expect(candidates.single.displayName, 'Marta');
    expect(removal.deletedVaultCount, 1);
    expect(removal.ownedAgents.single.revokedGrantCount, 3);
    expect(removal.ownerCandidates.single.userId, 'user-marta');
  });

  test('a state conflict surfaces as a typed error', () async {
    final repository = AgentGuardianshipRepositoryImpl(
      AgentGuardianshipRemoteDataSource(
        _dio(<RequestOptions>[], (_) => null, status: 409),
      ),
    );

    await expectLater(
      repository.handOver('agent-1', 'user-marta', const {}),
      throwsA(
        isA<AgentsException>().having(
          (e) => e.kind,
          'kind',
          AgentsErrorKind.conflict,
        ),
      ),
    );
  });
}
