import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/widgets/app_toggle.dart';
import 'package:mobile_palladin/features/mcp/domain/entities/mcp_server.dart';
import 'package:mobile_palladin/features/submissions/domain/entities/submission_review.dart';
import 'package:mobile_palladin/features/submissions/presentation/widgets/mcp_submission_review_body.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_entity.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

import '../../support/mcp_server_fixture.dart';
import '../../support/supplied_text_finder.dart';

void main() {
  final vault = VaultEntity(
    id: 'vault',
    name: 'Work',
    grantMode: GrantMode.granular,
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
    entryCount: 0,
    activeGrantCount: 0,
    memberCount: 1,
  );
  final review = SubmissionReview(
    submissionId: 'submission',
    agentId: 'agent',
    agentName: 'Codex',
    kind: SubmissionKind.newEntry,
    entryType: SubmissionEntryType.mcp,
    createdAt: DateTime(2026, 12, 18),
    canCreate: false,
    replacesSecret: false,
    label: 'Analytics',
  );
  McpSubmission server({
    McpAuthKind auth = McpAuthKind.oauth,
    String? account = 'alice@example.com',
    bool agentReady = true,
  }) => McpSubmission(
    host: 'mcp.example.com',
    address: 'https://mcp.example.com/mcp',
    authKind: auth,
    account: account,
    signInHost: null,
    keyHeader: auth == McpAuthKind.apiKey ? 'X-Api-Key' : null,
    extraHeaderNames: const [],
    tools: [testMcpTool('query-run')],
    skippedToolCount: 0,
    agentCanReceiveAccess: agentReady,
  );

  Future<List<McpSubmissionGrant?>> pump(
    WidgetTester tester,
    McpSubmission server, {
    bool canApprove = true,
  }) async {
    final approvals = <McpSubmissionGrant?>[];
    tester.view
      ..physicalSize = const Size(1170, 2532)
      ..devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: McpSubmissionReviewBody(
            review: review,
            server: server,
            vault: vault,
            onChooseVault: () {},
            busy: false,
            canApprove: canApprove,
            canGrant: canApprove && server.agentCanReceiveAccess,
            onApprove: approvals.add,
            onDeny: () {},
          ),
        ),
      ),
    );
    return approvals;
  }

  testWidgets('approves with the default access to all tools', (tester) async {
    final approvals = await pump(tester, server());
    expect(findText('mcp.example.com'), findsOneWidget);
    expect(find.textContaining('Provided by the agent'), findsOneWidget);
    expect(find.textContaining('may have seen this API key'), findsNothing);
    await tester.tap(find.text('Approve'));
    expect(approvals.single!.scope.kind, McpScopeKind.all);
    expect(approvals.single!.expiresAt, isNull);
  });

  testWidgets('access switched off creates only the server', (tester) async {
    final approvals = await pump(tester, server(auth: McpAuthKind.apiKey));
    expect(find.textContaining('may have seen this API key'), findsOneWidget);
    await tester.tap(find.byType(AppToggle));
    await tester.pump();

    await tester.tap(find.text('Approve'));
    expect(approvals, [null]);
  });

  testWidgets('an Agent without a usable key gets no access', (tester) async {
    final approvals = await pump(tester, server(agentReady: false));
    expect(tester.widget<AppToggle>(find.byType(AppToggle)).onChanged, isNull);
    await tester.tap(find.text('Approve'));
    expect(approvals, [null]);
  });

  testWidgets('an unnamed account shows as unknown', (tester) async {
    await pump(tester, server(account: null));
    expect(find.text('Unknown account'), findsOneWidget);
  });

  testWidgets('without both permissions nothing can be approved', (
    tester,
  ) async {
    final approvals = await pump(tester, server(), canApprove: false);
    await tester.tap(find.text('Approve'));
    expect(approvals, isEmpty);
  });
}
