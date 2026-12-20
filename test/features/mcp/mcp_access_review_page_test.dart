import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/di/injection.dart';
import 'package:mobile_palladin/core/theme/app_theme.dart';
import 'package:mobile_palladin/features/mcp/domain/entities/mcp_server.dart';
import 'package:mobile_palladin/features/mcp/domain/repositories/mcp_repository.dart';
import 'package:mobile_palladin/features/mcp/presentation/pages/mcp_access_review_page.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';
import 'package:mocktail/mocktail.dart';

import '../../support/mcp_page_harness.dart';
import '../../support/mcp_server_fixture.dart';
import '../../support/supplied_text_finder.dart';

void main() {
  late MockMcpRepository repository;
  McpAccessReviewResult? result;

  final request = McpAccessRequest(
    grantId: 'grant',
    agentId: 'agent',
    agentName: 'Codex',
    reason: 'Weekly report',
    requestedScope: const McpGrantScope(McpScopeKind.readOnly),
    server: testMcpServer(
      tools: [
        testMcpTool('query-run'),
        testMcpTool('export', access: McpToolAccess.write),
      ],
    ),
    approval: 'grant',
  );

  setUp(() {
    result = null;
    repository = MockMcpRepository();
    registerFallbackValue(const McpGrantScope(McpScopeKind.all));
    registerFallbackValue(request);
    getIt.registerSingleton<McpRepository>(repository);
    addTearDown(getIt.reset);
    when(
      () => repository.accessRequest('vault', 'entry', 'grant'),
    ).thenAnswer((_) async => request);
  });

  Future<void> open(WidgetTester tester) async {
    tester.view
      ..physicalSize = const Size(390, 1400)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => result = await McpAccessReviewPage.push(
              context,
              vaultId: 'vault',
              entryId: 'entry',
              grantId: 'grant',
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  testWidgets('shows who asks for what and approves a narrower scope', (
    tester,
  ) async {
    when(
      () => repository.approveAccess(
        any(),
        any(),
        expiresAt: any(named: 'expiresAt'),
        queryLimit: any(named: 'queryLimit'),
      ),
    ).thenAnswer((_) async {});
    await open(tester);
    for (final text in [
      'Codex',
      'PostHog',
      'mcp.posthog.example',
      'Weekly report',
    ]) {
      expect(findText(text), findsWidgets, reason: text);
    }
    // A read-only request offers only read-only or a selection of its tools.
    await tester.tap(findText('Read only').last);
    await tester.pumpAndSettle();
    expect(findText('All tools'), findsNothing);
    expect(findText('Read & write'), findsNothing);
    await tester.tap(findText('Read only').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Approve'));
    await tester.pumpAndSettle();
    final scope =
        verify(
              () => repository.approveAccess(
                request,
                captureAny(),
                expiresAt: any(named: 'expiresAt'),
                queryLimit: any(named: 'queryLimit'),
              ),
            ).captured.single
            as McpGrantScope;
    expect(scope.kind, McpScopeKind.readOnly);
    expect(result, McpAccessReviewResult.approved);
  });

  testWidgets('Deny returns to the existing deny flow', (tester) async {
    await open(tester);
    await tester.tap(find.text('Deny'));
    await tester.pumpAndSettle();
    expect(result, McpAccessReviewResult.deny);
    verifyNever(
      () => repository.approveAccess(
        any(),
        any(),
        expiresAt: any(named: 'expiresAt'),
        queryLimit: any(named: 'queryLimit'),
      ),
    );
  });
}
