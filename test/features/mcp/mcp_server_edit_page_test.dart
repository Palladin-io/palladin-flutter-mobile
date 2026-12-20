import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:mobile_palladin/features/mcp/domain/entities/mcp_server.dart';
import 'package:mobile_palladin/features/mcp/domain/exceptions/mcp_exceptions.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mocktail/mocktail.dart';

import '../../support/mcp_page_harness.dart';
import '../../support/mcp_server_fixture.dart';

void main() {
  setUpAll(() {
    registerFallbackValue(testMcpServer());
    registerFallbackValue(testMcpEntry());
    registerFallbackValue(const McpServerEdit(name: '', description: ''));
  });

  final key = testMcpEntry(
    id: 'key',
    label: 'Metrics key',
    type: EntryType.key,
  );

  McpPageHarness serve({
    McpAuthKind auth = McpAuthKind.apiKey,
    List<String> headers = const ['X-Region'],
  }) {
    final harness = McpPageHarness();
    final server = testMcpServer(authKind: auth);
    when(
      () => harness.repository.server('vault', 'entry'),
    ).thenAnswer((_) async => server);
    when(() => harness.repository.connection(any())).thenAnswer(
      (_) async => McpServerConnection(
        url: 'https://mcp.posthog.example/mcp',
        authKind: auth,
        headerName: auth == McpAuthKind.apiKey ? 'X-Api-Key' : null,
        keyEntryId: auth == McpAuthKind.apiKey ? 'key' : null,
        extraHeaderNames: headers,
      ),
    );
    when(() => harness.repository.keyEntries('vault')).thenReturn([key]);
    when(
      () => harness.repository.updateServer(any(), any()),
    ).thenAnswer((_) async => McpPreviousSession.none);
    when(() => harness.repository.cancelEditSignIn()).thenReturn(null);
    return harness;
  }

  Future<void> openEdit(WidgetTester tester, McpPageHarness harness) async {
    await harness.open(tester);
    await tester.tap(find.byTooltip('Edit'));
    await tester.pumpAndSettle();
  }

  McpServerEdit saved(McpPageHarness harness) =>
      verify(
            () => harness.repository.updateServer(any(), captureAny()),
          ).captured.single
          as McpServerEdit;

  testWidgets('another host asks about the key and the headers first', (
    tester,
  ) async {
    final harness = serve();
    await openEdit(tester, harness);
    await tester.enterText(
      find.widgetWithText(TextField, 'https://mcp.posthog.example/mcp'),
      'https://eu.posthog.example/mcp',
    );
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.textContaining('The API key will be sent'), findsOneWidget);
    expect(find.textContaining('New host: eu.posthog.example'), findsOneWidget);
    // No choice yet: the sheet's Save does nothing.
    await tester.tap(find.text('Save').last);
    await tester.pumpAndSettle();
    verifyNever(() => harness.repository.updateServer(any(), any()));

    await tester.tap(find.text('Remove'));
    await tester.pump();
    await tester.tap(find.text('Save').last);
    await tester.pumpAndSettle();
    final edit = saved(harness);
    expect(edit.extraHeaders, McpExtraHeadersChoice.remove);
    expect(edit.keyConnection!.url, 'https://eu.posthog.example/mcp');
  });

  testWidgets('a new name keeps the connection without a question', (
    tester,
  ) async {
    final harness = serve(auth: McpAuthKind.oauth);
    await openEdit(tester, harness);
    await tester.enterText(
      find.widgetWithText(TextField, 'PostHog'),
      'Metrics',
    );
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final edit = saved(harness);
    expect(edit.name, 'Metrics');
    expect(edit.keyConnection, isNull);
    expect(edit.icon, isNull);
  });

  testWidgets('a refused save keeps what was entered', (tester) async {
    final harness = serve(auth: McpAuthKind.oauth);
    when(
      () => harness.repository.updateServer(any(), any()),
    ).thenThrow(const McpException(McpErrorKind.changed));
    await openEdit(tester, harness);
    await tester.enterText(
      find.widgetWithText(TextField, 'PostHog'),
      'Metrics',
    );
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(TextField, 'Metrics'), findsOneWidget);
    expect(find.byType(SnackBar), findsOneWidget);
  });

  testWidgets('a session that may remain is reported after the save', (
    tester,
  ) async {
    final harness = serve(auth: McpAuthKind.oauth);
    when(
      () => harness.repository.updateServer(any(), any()),
    ).thenAnswer((_) async => McpPreviousSession.mayRemain);
    await openEdit(tester, harness);
    await tester.tap(find.text('OAuth').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('API key').last);
    await tester.pumpAndSettle();
    // Name, description, address, header.
    await tester.enterText(find.byType(TextField).at(3), 'X-Api-Key');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saved(harness).keyConnection!.keyEntryId, 'key');
    expect(find.textContaining('End the previous session'), findsOneWidget);
  });

  testWidgets('a new OAuth address saves only after its own sign-in', (
    tester,
  ) async {
    final harness = serve(auth: McpAuthKind.oauth, headers: const []);
    when(() => harness.repository.signInForEdit(any(), any())).thenAnswer(
      (_) async => const McpSignInAccount(
        signInHost: 'auth.eu.posthog.example',
        account: 'synthetic@example.invalid',
      ),
    );
    await openEdit(tester, harness);
    await tester.enterText(
      find.widgetWithText(TextField, 'https://mcp.posthog.example/mcp'),
      'https://eu.posthog.example/mcp',
    );
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    verifyNever(() => harness.repository.updateServer(any(), any()));

    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    verify(
      () => harness.repository.signInForEdit(
        any(),
        'https://eu.posthog.example/mcp',
      ),
    ).called(1);
    expect(find.text('auth.eu.posthog.example'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    final edit = saved(harness);
    expect(edit.oauthUrl, 'https://eu.posthog.example/mcp');
    expect(edit.keyConnection, isNull);
  });

  testWidgets('changing the address again needs another sign-in', (
    tester,
  ) async {
    final harness = serve(auth: McpAuthKind.oauth, headers: const []);
    when(() => harness.repository.signInForEdit(any(), any())).thenAnswer(
      (_) async => const McpSignInAccount(
        signInHost: 'auth.eu.posthog.example',
        account: null,
      ),
    );
    await openEdit(tester, harness);
    final url = find.widgetWithText(
      TextField,
      'https://mcp.posthog.example/mcp',
    );
    await tester.enterText(url, 'https://eu.posthog.example/mcp');
    await tester.pump();
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'https://eu.posthog.example/mcp'),
      'https://us.posthog.example/mcp',
    );
    await tester.pump();
    expect(find.text('Sign in'), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    verifyNever(() => harness.repository.updateServer(any(), any()));
  });

  testWidgets('a lock ends an unsaved sign-in even with a sheet open', (
    tester,
  ) async {
    final harness = serve(auth: McpAuthKind.oauth, headers: const []);
    await openEdit(tester, harness);
    showModalBottomSheet<void>(
      context: tester.element(find.text('Save')),
      useRootNavigator: true,
      builder: (_) => const Text('Sheet'),
    );
    await tester.pumpAndSettle();
    harness.authStates.add(
      const AuthAuthenticated(
        userId: 'user',
        isOnboarded: true,
        isVaultLocked: true,
      ),
    );
    await tester.pump();
    verify(
      () => harness.repository.cancelEditSignIn(),
    ).called(greaterThanOrEqualTo(1));
  });
}
