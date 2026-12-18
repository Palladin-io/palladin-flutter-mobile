import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/permissions.dart';
import 'package:mobile_palladin/features/mcp/domain/entities/mcp_server.dart';
import 'package:mobile_palladin/features/mcp/domain/exceptions/mcp_exceptions.dart';
import 'package:mobile_palladin/features/mcp/presentation/widgets/mcp_tool_browser.dart';
import 'package:mobile_palladin/features/mcp/presentation/widgets/mcp_tool_row.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';
import 'package:mocktail/mocktail.dart';

import '../../support/supplied_text_finder.dart';
import '../../support/mcp_page_harness.dart';
import '../../support/mcp_server_fixture.dart';

void main() {
  final queryRun = testMcpTool('query-run');
  final deleteAll = testMcpTool(
    'delete-all',
    access: McpToolAccess.destructive,
    serverAccess: McpToolAccess.unknown,
    description: 'Deletes everything.',
  );

  Future<void> openTools(
    WidgetTester tester,
    McpPageHarness harness,
    McpServer server,
  ) async {
    when(
      () => harness.repository.server('vault', 'entry'),
    ).thenAnswer((_) async => server);
    await harness.open(tester);
    await tester.tap(find.widgetWithText(Tab, 'Tools'));
    await tester.pumpAndSettle();
  }

  Finder inRow(String tool, String text) => find.descendant(
    of: find.ancestor(of: findText(tool), matching: find.byType(McpToolRow)),
    matching: findText(text),
  );

  testWidgets('lists name, description, class and marks', (tester) async {
    final harness = McpPageHarness();
    await openTools(
      tester,
      harness,
      testMcpServer(
        skippedToolCount: 2,
        tools: [
          queryRun,
          testMcpTool('sync', access: McpToolAccess.unknown),
          testMcpTool(
            'export',
            access: McpToolAccess.write,
            description: 'Exports…',
            descriptionReduced: true,
          ),
          testMcpTool('fresh', recentChange: McpToolRecentChange.added),
          testMcpTool('moved', recentChange: McpToolRecentChange.changed),
        ],
      ),
    );
    expect(inRow('query-run', 'Read'), findsOneWidget);
    expect(inRow('query-run', 'Runs a query.'), findsOneWidget);
    expect(inRow('sync', 'Unknown'), findsOneWidget);
    expect(inRow('export', 'Write'), findsOneWidget);
    expect(
      inRow('export', 'Shortened description, not verified'),
      findsOneWidget,
    );
    expect(inRow('fresh', 'New'), findsOneWidget);
    expect(inRow('moved', 'Changed'), findsOneWidget);
    expect(findText('2 tools skipped'), findsOneWidget);
    // Recently touched tools come first, and five tools need no search.
    expect(
      tester.getTopLeft(findText('fresh')).dy,
      lessThan(tester.getTopLeft(findText('query-run')).dy),
    );
    expect(findText('Search tools'), findsNothing);
  });

  testWidgets('a tool name cannot reorder the text around it', (tester) async {
    final harness = McpPageHarness();
    await openTools(
      tester,
      harness,
      testMcpServer(
        tools: [testMcpTool('run\u202Eppa.raenil', description: 'x\u202Ey')],
      ),
    );
    expect(find.text('\u2068runppa.raenil\u2069'), findsOneWidget);
    expect(find.text('\u2068xy\u2069'), findsOneWidget);
    expect(find.textContaining('\u202E'), findsNothing);
  });

  testWidgets('a checklist shows the class of a recent tool', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: CustomScrollView(
            slivers: [
              McpToolBrowser(
                selection: const [],
                onSelectionChanged: (_) {},
                tools: [
                  queryRun,
                  testMcpTool(
                    'moved',
                    access: McpToolAccess.destructive,
                    recentChange: McpToolRecentChange.changed,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    expect(inRow('moved', 'Destructive'), findsOneWidget);
    expect(findText('Changed'), findsNothing);
    expect(
      tester.getTopLeft(findText('query-run')).dy,
      lessThan(tester.getTopLeft(findText('moved')).dy),
    );
  });

  testWidgets('a class is chosen, saved and returned to the server label', (
    tester,
  ) async {
    final harness = McpPageHarness();
    final server = testMcpServer(tools: [queryRun, deleteAll]);
    when(
      () => harness.repository.classifyTool(any(), any(), any()),
    ).thenAnswer((_) async {});
    await openTools(tester, harness, server);

    await tester.tap(findText('query-run'));
    await tester.pumpAndSettle();
    expect(findText('Classification'), findsOneWidget);
    expect(findText('Server label'), findsNothing);
    await tester.tap(findText('Write').last);
    await tester.pumpAndSettle();
    verify(
      () => harness.repository.classifyTool(
        server,
        queryRun,
        McpToolClassification.write,
      ),
    ).called(1);

    await tester.tap(findText('delete-all'));
    await tester.pumpAndSettle();
    await tester.tap(findText('Server label'));
    await tester.pumpAndSettle();
    verify(
      () => harness.repository.classifyTool(server, deleteAll, null),
    ).called(1);

    // The class already set by hand changes nothing.
    await tester.tap(findText('delete-all'));
    await tester.pumpAndSettle();
    await tester.tap(findText('Destructive').last);
    await tester.pumpAndSettle();
    verifyNever(
      () => harness.repository.classifyTool(
        any(),
        any(),
        McpToolClassification.destructive,
      ),
    );
  });

  testWidgets('the write names the server the sheet was opened from', (
    tester,
  ) async {
    final harness = McpPageHarness();
    final shown = testMcpServer(tools: [queryRun]);
    when(
      () => harness.repository.classifyTool(any(), any(), any()),
    ).thenThrow(const McpException(McpErrorKind.changed));
    await openTools(tester, harness, shown);
    await tester.tap(findText('query-run'));
    await tester.pumpAndSettle();

    // Another member replaces the policy while the sheet is open.
    when(
      () => harness.repository.server('vault', 'entry'),
    ).thenAnswer((_) async => testMcpServer(tools: [queryRun, deleteAll]));
    harness.updates.add('vault');
    await tester.pumpAndSettle();
    await tester.tap(findText('Destructive').last);
    await tester.pumpAndSettle();

    final used =
        verify(
              () => harness.repository.classifyTool(captureAny(), any(), any()),
            ).captured.single
            as McpServer;
    expect(used, same(shown));
    expect(inRow('query-run', 'Read'), findsOneWidget);
    expect(
      findText('This server changed. Check it and try again.'),
      findsOneWidget,
    );
  });

  for (final permission in [Permissions.vaultManage, Permissions.grantManage]) {
    testWidgets('classifying needs both permissions ($permission)', (
      tester,
    ) async {
      final harness = McpPageHarness(permissions: permission);
      await openTools(tester, harness, testMcpServer(tools: [queryRun]));
      await tester.tap(findText('query-run'));
      await tester.pumpAndSettle();
      expect(findText('Classification'), findsNothing);
    });
  }

  testWidgets('an unverified catalog shows no tool', (tester) async {
    final harness = McpPageHarness();
    await openTools(tester, harness, testMcpServer(tools: null));
    expect(findText('This server could not be verified.'), findsOneWidget);
    expect(findText('Retry'), findsOneWidget);
  });

  testWidgets('a long catalog builds rows lazily and can be searched', (
    tester,
  ) async {
    final harness = McpPageHarness();
    await openTools(
      tester,
      harness,
      testMcpServer(
        tools: [
          for (var i = 0; i < 1000; i++)
            testMcpTool(
              'tool-$i',
              access: i.isEven ? McpToolAccess.read : McpToolAccess.write,
              description: 'Text ' * 1600,
            ),
        ],
      ),
    );
    expect(findText('1000 of 1000'), findsOneWidget);
    expect(find.byType(McpToolRow).evaluate().length, lessThan(5));

    await tester.enterText(find.byType(TextField), 'TOOL-77');
    await tester.pumpAndSettle();
    expect(findText('11 of 1000'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.tune));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilterChip, 'Write'));
    await tester.pumpAndSettle();
    expect(findText('6 of 1000'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'nothing');
    await tester.pumpAndSettle();
    expect(findText('No matching tools'), findsOneWidget);
  });

  group('a pending catalog change', () {
    McpServer withChange() => testMcpServer(
      tools: [queryRun],
      catalogChange: McpCatalogChange(
        changeId: 'change',
        tools: [
          McpToolChange(
            kind: McpCatalogChangeKind.changed,
            tool: testMcpTool('query-run', description: 'Runs any query.'),
            before: queryRun,
          ),
          McpToolChange(
            kind: McpCatalogChangeKind.added,
            tool: testMcpTool('export', access: McpToolAccess.write),
          ),
        ],
      ),
    );

    testWidgets('is approved from the Tools tab', (tester) async {
      final harness = McpPageHarness();
      final server = withChange();
      when(
        () => harness.repository.decideCatalogChange(
          any(),
          approve: any(named: 'approve'),
        ),
      ).thenAnswer((_) async {});
      await openTools(tester, harness, server);
      expect(findText('Pending catalog change'), findsOneWidget);
      expect(inRow('export', 'Added'), findsOneWidget);
      await tester.tap(findText('query-run').first);
      await tester.pumpAndSettle();
      expect(findText('Runs a query.'), findsWidgets);
      expect(findText('Runs any query.'), findsWidgets);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();
      await tester.tap(findText('Approve change'));
      await tester.pumpAndSettle();
      verify(
        () => harness.repository.decideCatalogChange(server, approve: true),
      ).called(1);
      expect(findText('Catalog change approved'), findsOneWidget);
    });

    for (final permission in [
      Permissions.vaultManage,
      Permissions.grantManage,
    ]) {
      testWidgets('cannot be decided without both permissions ($permission)', (
        tester,
      ) async {
        final harness = McpPageHarness(permissions: permission);
        await openTools(tester, harness, withChange());
        expect(findText('Pending catalog change'), findsOneWidget);
        expect(findText('Approve change'), findsNothing);
        expect(findText('Reject'), findsNothing);
      });
    }
  });
}
