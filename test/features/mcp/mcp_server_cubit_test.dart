import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/grants/domain/entities/grant.dart';
import 'package:mobile_palladin/features/grants/domain/repositories/grants_repository.dart';
import 'package:mobile_palladin/features/mcp/domain/entities/mcp_server.dart';
import 'package:mobile_palladin/features/mcp/domain/exceptions/mcp_exceptions.dart';
import 'package:mobile_palladin/features/mcp/domain/repositories/mcp_repository.dart';
import 'package:mobile_palladin/features/mcp/presentation/cubit/mcp_server_cubit.dart';
import 'package:mocktail/mocktail.dart';

import '../../support/mcp_server_fixture.dart';

class _Repository extends Mock implements McpRepository {}

class _Grants extends Mock implements GrantsRepository {}

Grant _grant(
  String agent, {
  GrantScope scope = GrantScope.mcpAccess,
  String? entryId = 'entry',
  McpGrantScope? mcpScope,
  bool calls = false,
}) => Grant(
  id: agent,
  vaultId: 'vault',
  agentId: agent,
  agentName: agent,
  entryId: entryId,
  status: GrantStatus.active,
  scope: scope,
  mcpScope: mcpScope,
  allowsMcpCalls: calls,
  createdAt: DateTime(2026),
  canRevoke: true,
  canGrantAgain: false,
);

void main() {
  late _Repository repository;
  late StreamController<String> updates;
  late McpServerCubit cubit;

  setUpAll(() => registerFallbackValue(testMcpServer()));

  setUp(() {
    repository = _Repository();
    updates = StreamController<String>.broadcast(sync: true);
  });

  void serve(McpServer server) => when(
    () => repository.server('vault', 'entry'),
  ).thenAnswer((_) async => server);

  Future<void> start() async {
    cubit = McpServerCubit(
      repository: repository,
      vaultId: 'vault',
      entryId: 'entry',
      indexUpdates: updates.stream,
    );
    addTearDown(cubit.close);
    await pumpEventQueue();
  }

  Future<void> turnReconnectOff() =>
      cubit.changeSetting(McpSetting.agentsCanReconnect, enabled: false);

  test('a setting shows at once, then the saved server', () async {
    serve(testMcpServer());
    await start();
    final saved = Completer<void>();
    when(
      () => repository.setAgentsCanReconnect(any(), enabled: false),
    ).thenAnswer((_) => saved.future);

    final change = turnReconnectOff();
    var state = cubit.state as McpServerLoaded;
    expect(state.busy, isTrue);
    expect(state.isOn(McpSetting.agentsCanReconnect), isFalse);
    expect(state.isOn(McpSetting.autoApproveToolChanges), isTrue);

    // The next write needs the new revision, so it has to wait.
    await cubit.changeSetting(
      McpSetting.autoApproveToolChanges,
      enabled: false,
    );
    verifyNever(
      () => repository.setAutoApproveToolChanges(
        any(),
        enabled: any(named: 'enabled'),
      ),
    );

    serve(testMcpServer(agentsCanReconnect: false));
    saved.complete();
    await change;
    state = cubit.state as McpServerLoaded;
    expect(state.busy, isFalse);
    expect(state.error, isNull);
    expect(state.isOn(McpSetting.agentsCanReconnect), isFalse);
  });

  for (final kind in [McpErrorKind.networkError, McpErrorKind.changed]) {
    test('a failed setting returns to its value after $kind', () async {
      serve(testMcpServer());
      await start();
      when(
        () => repository.setAgentsCanReconnect(any(), enabled: false),
      ).thenThrow(McpException(kind));
      for (final tick in [1, 2]) {
        await turnReconnectOff();
        final state = cubit.state as McpServerLoaded;
        expect(state.isOn(McpSetting.agentsCanReconnect), isTrue);
        expect(state.error, kind);
        expect(state.errorTick, tick);
      }
    });
  }

  test('lock forgets the server and drops answers on their way', () async {
    serve(testMcpServer());
    await start();
    final late = Completer<McpServer>();
    when(
      () => repository.server('vault', 'entry'),
    ).thenAnswer((_) => late.future);
    updates.add('vault');
    cubit.lock();
    expect(cubit.state, isA<McpServerLocked>());
    late.complete(testMcpServer());
    await pumpEventQueue();
    expect(cubit.state, isA<McpServerLocked>());
    updates.add('vault');
    await pumpEventQueue();
    expect(cubit.state, isA<McpServerLocked>());

    serve(testMcpServer());
    await cubit.load();
    expect(cubit.state, isA<McpServerLoaded>());
  });

  test('a sync of this Vault reads the server again', () async {
    serve(testMcpServer());
    await start();
    updates.add('other');
    updates.add('vault');
    await pumpEventQueue();
    verify(() => repository.server('vault', 'entry')).called(2);
  });

  test('a server that does not open can be retried', () async {
    when(
      () => repository.server('vault', 'entry'),
    ).thenThrow(const McpException(McpErrorKind.unverified));
    await start();
    expect((cubit.state as McpServerFailed).kind, McpErrorKind.unverified);
    serve(testMcpServer());
    await cubit.load();
    expect(cubit.state, isA<McpServerLoaded>());
  });

  test('a changed tool lists the Agents whose access covers it', () async {
    serve(testMcpServer());
    final grants = _Grants();
    when(
      () => grants.listOrgGrants(
        vaultId: 'vault',
        status: 'active',
        cursor: any(named: 'cursor'),
        pageSize: any(named: 'pageSize'),
      ),
    ).thenAnswer(
      (_) async => GrantListPage(
        grants: [
          _grant(
            'Reader',
            mcpScope: const McpGrantScope(McpScopeKind.readOnly),
          ),
          _grant(
            'Picked',
            mcpScope: const McpGrantScope(
              McpScopeKind.selected,
              tools: ['export'],
            ),
          ),
          _grant(
            'Other server',
            entryId: 'other',
            mcpScope: const McpGrantScope(McpScopeKind.all),
          ),
          _grant('Vault', scope: GrantScope.full, entryId: null, calls: true),
          _grant('No calls', scope: GrantScope.full, entryId: null),
        ],
      ),
    );
    cubit = McpServerCubit(
      repository: repository,
      vaultId: 'vault',
      entryId: 'entry',
      indexUpdates: updates.stream,
      grants: grants,
    );
    addTearDown(cubit.close);
    final before = testMcpTool('query-run');

    expect(
      await cubit.agentsUsing(
        McpToolChange(
          kind: McpCatalogChangeKind.changed,
          tool: testMcpTool('query-run', access: McpToolAccess.write),
          before: before,
        ),
      ),
      ['Reader', 'Vault'],
    );
  });
}
