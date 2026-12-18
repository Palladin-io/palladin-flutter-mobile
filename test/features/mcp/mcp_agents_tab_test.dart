import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/permissions.dart';
import 'package:mobile_palladin/features/grants/domain/entities/grant.dart';
import 'package:mobile_palladin/features/grants/domain/repositories/grants_repository.dart';
import 'package:mobile_palladin/features/grants/presentation/widgets/org_grant_card.dart';
import 'package:mobile_palladin/features/mcp/domain/entities/mcp_server.dart';
import 'package:mobile_palladin/features/mcp/domain/exceptions/mcp_exceptions.dart';
import 'package:mocktail/mocktail.dart';

import '../../support/supplied_text_finder.dart';
import '../../support/mcp_page_harness.dart';
import '../../support/mcp_server_fixture.dart';

Grant _grant({
  String id = 'grant',
  String agentName = 'Wise Owl',
  GrantScope type = GrantScope.mcpAccess,
  GrantStatus status = GrantStatus.active,
  McpGrantScope? scope = const McpGrantScope(McpScopeKind.readOnly),
  bool allowsMcpCalls = true,
}) => Grant(
  id: id,
  vaultId: 'vault',
  agentId: 'agent',
  agentName: agentName,
  vaultName: 'Work',
  entryId: type == GrantScope.full ? null : 'entry',
  entryLabel: type == GrantScope.full ? null : 'PostHog',
  status: status,
  scope: type,
  mcpScope: scope,
  mcpPackageRevision: '1',
  allowsMcpCalls: allowsMcpCalls,
  createdAt: DateTime.now(),
  expiresAt: DateTime(2027, 1, 2),
  canRevoke: status == GrantStatus.active,
  canGrantAgain: status != GrantStatus.active,
);

void main() {
  setUpAll(() {
    registerFallbackValue(_grant());
    registerFallbackValue(const McpGrantScope(McpScopeKind.all));
  });

  final tools = [
    testMcpTool('query-run'),
    testMcpTool('sync', access: McpToolAccess.unknown),
    testMcpTool('delete-all', access: McpToolAccess.destructive),
  ];
  final server = testMcpServer(tools: tools);

  void serveGrants(
    McpPageHarness harness,
    List<Grant> own, [
    List<Grant> vaultWide = const [],
  ]) {
    when(
      () => harness.grants.listOrgGrants(
        agentId: null,
        vaultId: null,
        entryId: 'entry',
        pageSize: any(named: 'pageSize'),
      ),
    ).thenAnswer((_) async => GrantListPage(grants: own));
    when(
      () => harness.grants.listOrgGrants(
        vaultId: 'vault',
        status: 'active',
        cursor: null,
        pageSize: any(named: 'pageSize'),
      ),
    ).thenAnswer((_) async => GrantListPage(grants: vaultWide));
  }

  Future<void> openAgents(WidgetTester tester, McpPageHarness harness) async {
    when(
      () => harness.repository.server('vault', 'entry'),
    ).thenAnswer((_) async => server);
    await harness.open(tester);
    await tester.tap(find.widgetWithText(Tab, 'Agents'));
    await tester.pumpAndSettle();
  }

  Finder inCard(String agent, String text) => find.descendant(
    of: find.ancestor(of: findText(agent), matching: find.byType(OrgGrantCard)),
    matching: findText(text),
  );

  testWidgets('a card shows expiry, scope and the selected tools', (
    tester,
  ) async {
    final harness = McpPageHarness();
    serveGrants(
      harness,
      [
        _grant(),
        _grant(
          id: 'selected',
          agentName: 'Build Bot',
          scope: const McpGrantScope.selected(['query-run', 'sync']),
        ),
        _grant(id: 'sealed', agentName: 'Research', scope: null),
      ],
      [
        _grant(
          id: 'full',
          agentName: 'Atlas',
          type: GrantScope.full,
          scope: null,
        ),
        _grant(
          id: 'full-without-call',
          agentName: 'Reader',
          type: GrantScope.full,
          scope: null,
          allowsMcpCalls: false,
        ),
      ],
    );
    await openAgents(tester, harness);

    expect(inCard('Wise Owl', 'Read only'), findsOneWidget);
    expect(inCard('Wise Owl', 'Until 2027-01-02'), findsOneWidget);
    expect(inCard('Build Bot', '2 selected · query-run, sync'), findsOneWidget);
    expect(inCard('Atlas', 'All tools'), findsOneWidget);
    expect(inCard('Atlas', 'Change scope'), findsNothing);
    expect(findText('Reader'), findsNothing);
    // A scope this member cannot open is not guessed and cannot be changed.
    expect(inCard('Research', 'Scope'), findsNothing);
    expect(inCard('Research', 'Change scope'), findsNothing);
  });

  testWidgets('a scope is changed for the server that was shown', (
    tester,
  ) async {
    final harness = McpPageHarness();
    final grant = _grant();
    serveGrants(harness, [grant]);
    when(
      () => harness.repository.changeGrantScope(any(), any(), any()),
    ).thenAnswer((_) async {});
    await openAgents(tester, harness);

    await tester.tap(findText('Change scope'));
    await tester.pumpAndSettle();
    expect(findText('1 of 3 tools'), findsOneWidget);
    // The sheet names the server and its full host.
    expect(findText('Server'), findsOneWidget);
    expect(findText('mcp.posthog.example'), findsOneWidget);
    // Nothing to save yet.
    await tester.tap(findText('Save'));
    await tester.pumpAndSettle();
    expect(findText('1 of 3 tools'), findsOneWidget);

    await tester.tap(findText('Read only').last);
    await tester.pumpAndSettle();
    await tester.tap(findText('Read & write').last);
    await tester.pumpAndSettle();
    expect(findText('2 of 3 tools'), findsOneWidget);
    expect(findText('Includes 1 unmarked tool'), findsOneWidget);

    await tester.tap(findText('Read & write').last);
    await tester.pumpAndSettle();
    await tester.tap(findText('Selected tools').last);
    await tester.pumpAndSettle();
    expect(findText('2 selected · 3 of 3'), findsOneWidget);
    await tester.tap(findText('sync'));
    await tester.pump();
    await tester.tap(findText('query-run'));
    await tester.pumpAndSettle();
    expect(findText('Select at least one tool.'), findsOneWidget);
    await tester.tap(findText('delete-all'));
    await tester.pumpAndSettle();
    serveGrants(harness, [
      _grant(scope: const McpGrantScope.selected(['delete-all'])),
    ]);
    await tester.tap(findText('Save'));
    await tester.pumpAndSettle();

    final call = verify(
      () => harness.repository.changeGrantScope(server, grant, captureAny()),
    ).captured.single;
    expect((call as McpGrantScope).tools, ['delete-all']);
    expect(inCard('Wise Owl', '1 selected · delete-all'), findsOneWidget);
  });

  testWidgets('a scope changed earlier is refused and shown', (tester) async {
    final harness = McpPageHarness();
    serveGrants(harness, [_grant()]);
    when(
      () => harness.repository.changeGrantScope(any(), any(), any()),
    ).thenThrow(const McpException(McpErrorKind.changed));
    await openAgents(tester, harness);
    await tester.tap(findText('Change scope'));
    await tester.pumpAndSettle();
    await tester.tap(findText('Read only').last);
    await tester.pumpAndSettle();
    await tester.tap(findText('Read & write').last);
    await tester.pumpAndSettle();
    serveGrants(harness, [
      _grant(scope: const McpGrantScope(McpScopeKind.all)),
    ]);
    await tester.tap(findText('Save'));
    await tester.pumpAndSettle();
    expect(inCard('Wise Owl', 'All tools'), findsOneWidget);
    expect(
      findText('This access changed. Check it and try again.'),
      findsOneWidget,
    );
  });

  testWidgets('tools that do not verify leave the scope as it is', (
    tester,
  ) async {
    final harness = McpPageHarness();
    serveGrants(harness, [_grant()]);
    await openAgents(tester, harness);
    when(
      () => harness.repository.server('vault', 'entry'),
    ).thenAnswer((_) async => testMcpServer(tools: null));
    await tester.tap(findText('Change scope'));
    await tester.pumpAndSettle();
    expect(findText('Save'), findsNothing);
    expect(find.byType(SnackBar), findsOneWidget);
  });

  testWidgets('revoking asks first and ended access has no new grant', (
    tester,
  ) async {
    final harness = McpPageHarness();
    serveGrants(harness, [_grant()]);
    when(
      () => harness.grants.revokeGrant('vault', 'grant'),
    ).thenAnswer((_) async {});
    when(
      () => harness.repository.noteRevoked(any(), any(), any()),
    ).thenAnswer((_) async {});
    when(
      () => harness.repository.rotateStateKey(any(), any()),
    ).thenAnswer((_) async {});
    await openAgents(tester, harness);
    await tester.tap(findText('Revoke grant'));
    await tester.pumpAndSettle();
    verifyNever(() => harness.grants.revokeGrant(any(), any()));
    serveGrants(harness, [_grant(status: GrantStatus.revoked, scope: null)]);
    await tester.tap(findText('Revoke grant').last);
    await tester.pumpAndSettle();
    // Recorded before the revoke goes out, so no reseal here includes it.
    // Recorded first; the state key changes right after the revoke.
    verifyInOrder([
      () => harness.repository.noteRevoked('vault', 'entry', 'grant'),
      () => harness.grants.revokeGrant('vault', 'grant'),
      () => harness.repository.rotateStateKey('vault', 'entry'),
    ]);
    verifyNever(() => harness.repository.forgetRevoked(any(), any(), any()));
    expect(inCard('Wise Owl', 'Revoked'), findsOneWidget);
    expect(findText('Change scope'), findsNothing);
    expect(findText('Grant again'), findsNothing);
  });

  testWidgets('a member who may not manage access sees no action', (
    tester,
  ) async {
    final harness = McpPageHarness(permissions: Permissions.vaultManage);
    serveGrants(harness, [_grant()]);
    await openAgents(tester, harness);
    expect(inCard('Wise Owl', 'Read only'), findsOneWidget);
    expect(findText('Change scope'), findsNothing);
    expect(findText('Revoke grant'), findsNothing);
  });

  testWidgets('a new Agent key names the Agent and asks to revoke first', (
    tester,
  ) async {
    final harness = McpPageHarness();
    serveGrants(harness, [_grant()]);
    when(
      () => harness.repository.changeGrantScope(any(), any(), any()),
    ).thenThrow(const McpException(McpErrorKind.recipientChanged));
    await openAgents(tester, harness);
    await tester.tap(findText('Change scope'));
    await tester.pumpAndSettle();
    await tester.tap(findText('Read only').last);
    await tester.pumpAndSettle();
    await tester.tap(findText('Read & write').last);
    await tester.pumpAndSettle();
    await tester.tap(findText('Save'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        '\u2068Wise Owl\u2069 now uses a different key. Revoke its access '
        'first, then grant it again.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('without VaultManage access is revoked but not changed', (
    tester,
  ) async {
    final harness = McpPageHarness(permissions: Permissions.grantManage);
    serveGrants(harness, [_grant()]);
    await openAgents(tester, harness);
    expect(findText('Change scope'), findsNothing);
    expect(findText('Revoke grant'), findsOneWidget);
  });

  testWidgets('access is renewed once per server revision', (tester) async {
    final harness = McpPageHarness();
    serveGrants(harness, [_grant()]);
    when(
      () => harness.repository.repairGrants(any()),
    ).thenAnswer((_) async => const McpRepair(repaired: {'grant'}));
    await openAgents(tester, harness);
    harness.updates.add('vault');
    await tester.pumpAndSettle();
    verify(() => harness.repository.repairGrants(server)).called(1);
    expect(inCard('Wise Owl', 'Read only'), findsOneWidget);
  });

  testWidgets('access for an unapproved Agent key asks for a revoke', (
    tester,
  ) async {
    final harness = McpPageHarness();
    serveGrants(harness, [_grant()]);
    when(
      () => harness.repository.repairGrants(any()),
    ).thenAnswer((_) async => const McpRepair(keyChanged: {'grant'}));
    await openAgents(tester, harness);
    expect(
      inCard('Wise Owl', 'Not approved. Revoke access, then grant it again.'),
      findsOneWidget,
    );
  });

  testWidgets('a rotation that does not commit says the access did not end', (
    tester,
  ) async {
    final harness = McpPageHarness();
    serveGrants(harness, [_grant()]);
    when(
      () => harness.grants.revokeGrant('vault', 'grant'),
    ).thenAnswer((_) async {});
    when(
      () => harness.repository.noteRevoked(any(), any(), any()),
    ).thenAnswer((_) async {});
    when(
      () => harness.repository.rotateStateKey(any(), any()),
    ).thenThrow(const McpException(McpErrorKind.accessNotEnded));
    await openAgents(tester, harness);
    await tester.tap(findText('Revoke grant'));
    await tester.pumpAndSettle();
    await tester.tap(findText('Revoke grant').last);
    await tester.pumpAndSettle();
    expect(findText('The access could not be fully ended.'), findsOneWidget);
    // The grant stays recorded, so no reseal here includes it.
    verifyNever(() => harness.repository.forgetRevoked(any(), any(), any()));
  });
}
