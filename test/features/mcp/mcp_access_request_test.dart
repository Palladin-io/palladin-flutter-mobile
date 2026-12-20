import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/mcp/data/repositories/mcp_repository_impl.dart';
import 'package:mobile_palladin/features/mcp/domain/entities/mcp_server.dart';
import 'package:mobile_palladin/features/mcp/domain/exceptions/mcp_exceptions.dart';

import '../../support/mcp_fixture.dart';

Matcher failsWith(McpErrorKind kind) =>
    throwsA(isA<McpException>().having((e) => e.kind, 'kind', kind));

void main() {
  late McpReaderHarness harness;
  late FakeMcpRemote remote;
  final grantId = mcpIds['otherId']!;

  McpRepositoryImpl repository({String? currentAgentId}) => McpRepositoryImpl(
    editing: mcpEditing(harness, remote),
    rotation: MockRotation(),
    revoked: MemoryRevisionFloors(),
    crypto: hostMcpCrypto,
    remote: remote,
    reader: harness.reader,
    grants: mcpGrantService(harness, remote, currentAgentId: currentAgentId),
    canRepairGrants: () async => true,
  );

  setUp(() {
    harness = McpReaderHarness();
    remote = FakeMcpRemote();
    remote.grants[grantId] = mcpAccessRequestJson();
  });

  Future<McpAccessRequest> open([McpRepositoryImpl? repo]) =>
      (repo ?? repository()).accessRequest(mcpVaultId, mcpEntryId, grantId);

  test('opens the reason and the scope the Agent asked for', () async {
    final request = await open();
    expect(request.reason, 'Weekly report');
    expect(request.requestedScope.kind, McpScopeKind.readWrite);
    expect(request.agentName, 'Codex');
    expect(request.unknownTools, isEmpty);
  });

  test('names requested tools the catalog does not offer', () async {
    remote.grants[grantId] = mcpAccessRequestJson(
      scope: {
        'kind': 'selected',
        'tools': ['query-run', 'zz_unknown'],
      },
    );
    expect((await open()).unknownTools, ['zz_unknown']);
  });

  test('approval seals a new decision for the approved Agent key', () async {
    final repo = repository();
    final request = await open(repo);
    await repo.approveAccess(
      request,
      const McpGrantScope(McpScopeKind.readOnly),
      expiresAt: DateTime.utc(2027, 1, 2, 3, 4, 5, 678),
    );
    final (id, approval) = remote.approvals.single;
    expect(id, grantId);
    expect(approval['expiresAt'], '2027-01-02T03:04:05Z');
    expect(approval['queryLimit'], isNull);
    final package = approval['package'] as Map;
    expect(package['packageRevision'], '1');
    expect(package['scopeKind'], 'readOnly');
    expect(package['grantId'], grantId);
    final copy = openMcpDocument('mcpGrantScope', approval['memberScope'], {
      'grantId': grantId,
      'packageRevision': '1',
    });
    expect(copy['kind'], 'readOnly');
    expect(copy['expiresAt'], '2027-01-02T03:04:05Z');
    expect((copy['recipient'] as Map)['agentKeyVersion'], 2);
  });

  test('an Agent that is not current is not trusted', () async {
    await expectLater(
      open(repository(currentAgentId: mcpIds['grantId'])),
      failsWith(McpErrorKind.unverified),
    );
  });

  test('a reason sealed for another request does not open', () async {
    remote.grants[grantId] = mcpAccessRequestJson(
      sealedForGrant: mcpIds['grantId'],
    );
    await expectLater(open(), failsWith(McpErrorKind.unverified));
  });

  test('a grant of another type or state is refused', () async {
    for (final change in [
      {'type': 'granular'},
      {'status': 'active'},
      {'mcpEntryId': mcpIds['keyEntryId']},
    ]) {
      remote.grants[grantId] = {...mcpAccessRequestJson(), ...change};
      await expectLater(open(), failsWith(McpErrorKind.changed));
    }
  });

  test('no new access while an ended access waits for rotation', () async {
    remote.body['stateKeyRotationRequired'] = true;
    final repo = repository();
    final request = await open(repo);
    await expectLater(
      repo.approveAccess(request, const McpGrantScope(McpScopeKind.readOnly)),
      failsWith(McpErrorKind.rotationPending),
    );
    expect(remote.approvals, isEmpty);
  });
}
