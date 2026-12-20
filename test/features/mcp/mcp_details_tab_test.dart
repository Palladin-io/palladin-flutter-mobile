import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/permissions.dart';
import 'package:mobile_palladin/core/widgets/app_toggle.dart';
import 'package:mobile_palladin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:mobile_palladin/features/mcp/domain/entities/mcp_server.dart';
import 'package:mobile_palladin/features/mcp/domain/exceptions/mcp_exceptions.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mocktail/mocktail.dart';

import '../../support/supplied_text_finder.dart';
import '../../support/mcp_page_harness.dart';
import '../../support/mcp_server_fixture.dart';

void main() {
  void serve(McpPageHarness harness, McpServer server) => when(
    () => harness.repository.server('vault', 'entry'),
  ).thenAnswer((_) async => server);

  Finder toggle(String label) => find.descendant(
    of: find.ancestor(of: findText(label), matching: find.byType(Row)).first,
    matching: find.byType(AppToggle),
  );

  testWidgets('shows host, sign-in, state and linked entry', (tester) async {
    final harness = McpPageHarness();
    serve(
      harness,
      testMcpServer(
        address: 'https://mcp.posthog.example/mcp?project=…',
        extraHeaderNames: const ['X-Region', 'X-Team'],
        signInHost: 'auth.posthog.example',
        status: McpConnectionStatus.reconnectRequired,
        autoRefresh: false,
        tools: [testMcpTool('query-run')],
        signInEntry: McpLinkedEntry(
          entryId: 'login',
          entry: testMcpEntry(
            id: 'login',
            label: 'PostHog login',
            type: EntryType.credential,
          ),
        ),
      ),
    );
    await harness.open(tester);

    for (final text in [
      'PostHog',
      'https://mcp.posthog.example/mcp?project=…',
      'Sign-in host',
      'auth.posthog.example',
      'X-Region, X-Team',
      'OAuth',
      'PostHog login',
      'Reconnect required',
      'Manual',
      '1 tool',
    ]) {
      expect(findText(text), findsOneWidget, reason: text);
    }
    // Only the Host row: the app bar would cut a long host.
    expect(findText('mcp.posthog.example'), findsOneWidget);
    expect(findText('Sharing'), findsNothing);
    expect(find.byIcon(Icons.share_outlined), findsNothing);
  });

  testWidgets('a key that cannot be opened is named by its short id', (
    tester,
  ) async {
    final harness = McpPageHarness();
    serve(
      harness,
      testMcpServer(
        authKind: McpAuthKind.apiKey,
        autoRefresh: null,
        tools: null,
        keyEntry: const McpLinkedEntry(
          entryId: '3a5e0000-0000-4000-8000-0000000000a0',
        ),
      ),
    );
    await harness.open(tester);
    expect(findText('3a5e0000…0000a0'), findsOneWidget);
    expect(find.byTooltip('View Entry'), findsNothing);
    // An API key is not renewed by signing in.
    expect(findText('Agents can reconnect'), findsNothing);
    expect(findText('Auto-approve tool changes'), findsOneWidget);
  });

  testWidgets('a failed setting returns and says why', (tester) async {
    final harness = McpPageHarness();
    serve(harness, testMcpServer());
    when(
      () => harness.repository.setAutoApproveToolChanges(
        any(),
        enabled: any(named: 'enabled'),
      ),
    ).thenThrow(const McpException(McpErrorKind.changed));
    await harness.open(tester);

    await tester.tap(toggle('Auto-approve tool changes'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<AppToggle>(toggle('Auto-approve tool changes')).value,
      isTrue,
    );
    expect(
      findText('This server changed. Check it and try again.'),
      findsOneWidget,
    );
  });

  for (final (permission, canDelete) in [
    (Permissions.vaultManage, true),
    (Permissions.grantManage, false),
  ]) {
    testWidgets('settings need both permissions ($permission)', (tester) async {
      final harness = McpPageHarness(permissions: permission);
      serve(harness, testMcpServer());
      await harness.open(tester);
      expect(
        tester.widget<AppToggle>(toggle('Agents can reconnect')).onChanged,
        isNull,
      );
      expect(
        find.byIcon(Icons.delete_outline),
        canDelete ? findsOneWidget : findsNothing,
      );
    });
  }

  testWidgets('Delete asks first', (tester) async {
    final harness = McpPageHarness();
    serve(harness, testMcpServer());
    when(
      () => harness.edit.deleteEntry(vaultId: 'vault', entryId: 'entry'),
    ).thenAnswer((_) async {});
    await harness.open(tester);
    await tester.tap(find.byIcon(Icons.delete_outline));
    await tester.pumpAndSettle();
    verifyNever(
      () => harness.edit.deleteEntry(vaultId: 'vault', entryId: 'entry'),
    );
    await tester.tap(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(TextButton).last,
      ),
    );
    await tester.pumpAndSettle();
    verify(
      () => harness.edit.deleteEntry(vaultId: 'vault', entryId: 'entry'),
    ).called(1);
  });

  testWidgets('a lock removes the server and an unlock opens it again', (
    tester,
  ) async {
    final harness = McpPageHarness();
    serve(harness, testMcpServer(description: 'Product analytics'));
    await harness.open(tester);
    expect(findText('Product analytics'), findsOneWidget);

    harness.authStates.add(
      const AuthAuthenticated(userId: 'user', isOnboarded: true),
    );
    await tester.pump();
    await tester.pump();
    expect(findText('Product analytics'), findsNothing);

    harness.authStates.add(harness.unlocked);
    await tester.pumpAndSettle();
    expect(findText('Product analytics'), findsOneWidget);
  });

  testWidgets('a server that does not open offers Retry in Polish', (
    tester,
  ) async {
    final harness = McpPageHarness();
    when(
      () => harness.repository.server('vault', 'entry'),
    ).thenThrow(const McpException(McpErrorKind.unverified));
    await harness.open(tester, locale: const Locale('pl'));
    expect(
      findText('Nie udało się zweryfikować tego serwera.'),
      findsOneWidget,
    );
    serve(harness, testMcpServer());
    await tester.tap(find.byType(TextButton).last);
    await tester.pumpAndSettle();
    expect(
      findText('Automatycznie zatwierdzaj zmiany narzędzi'),
      findsOneWidget,
    );
  });

  testWidgets('an older server is shown with a warning and cannot change', (
    tester,
  ) async {
    final harness = McpPageHarness();
    serve(harness, testMcpServer(behind: true, tools: [testMcpTool('run')]));
    await harness.open(tester);
    expect(findText('Older data'), findsOneWidget);
    expect(
      tester.widget<AppToggle>(toggle('Agents can reconnect')).onChanged,
      isNull,
    );
    expect(findText('Delete Entry'), findsNothing);
  });

  testWidgets('a long host and tool name are shown whole', (tester) async {
    const host =
        'mcp.linear.app.account-security-check.customer-data.eu-central-1.'
        'support-portal.example';
    final tool = 'linear_issue_search_${'x' * 60}_delete_everything';
    final entry = testMcpEntry(host: host);
    final harness = McpPageHarness();
    serve(harness, testMcpServer(entry: entry, tools: [testMcpTool(tool)]));
    await harness.open(tester, entry: entry);
    for (final text in findText(host).evaluate()) {
      expect((text.widget as Text).maxLines, isNull);
    }
    expect(findText(host), findsOneWidget);
    await tester.tap(find.widgetWithText(Tab, 'Tools'));
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(findText(tool)).maxLines, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('an ended access whose rotation fails can be tried again', (
    tester,
  ) async {
    final harness = McpPageHarness();
    serve(harness, testMcpServer(stateKeyRotationRequired: true));
    var calls = 0;
    when(() => harness.repository.rotateStateKey('vault', 'entry')).thenAnswer((
      _,
    ) async {
      calls++;
      if (calls == 1) throw const McpException(McpErrorKind.accessNotEnded);
    });
    await harness.open(tester);
    expect(findText('The access could not be fully ended.'), findsOneWidget);
    await tester.tap(findText('Retry'));
    await tester.pumpAndSettle();
    expect(calls, 2);
    expect(findText('The access could not be fully ended.'), findsNothing);
  });
}
