import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/audit/domain/entities/audit_log_entry.dart';
import 'package:mobile_palladin/features/audit/domain/entities/mcp_call_details.dart';
import 'package:mobile_palladin/features/audit/presentation/widgets/audit_log_row.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

const _arguments = '{\n  "command": "posthog query run"\n}';

AuditLogEntry _call({
  AuditEventType type = AuditEventType.mcpToolCalled,
  McpCallDetails? details,
}) => AuditLogEntry(
  id: 'call',
  eventType: type,
  rawEventType: type.wire,
  actorType: AuditActorType.agent,
  agentId: 'agent-1',
  agentName: 'Claude Code',
  vaultId: 'vault-1',
  entryId: 'entry-1',
  metadata: const {'grantId': 'g-1', 'toolRef': 'AAECAwQFBgcICQoLDA0ODw'},
  mcpCallDetails: details,
  createdAt: DateTime.now(),
);

Future<void> _pump(WidgetTester tester, AuditLogEntry entry) =>
    tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: SingleChildScrollView(
            child: AuditLogRow(entry: entry, agentNames: const {}),
          ),
        ),
      ),
    );

bool _richTextContains(WidgetTester tester, String text) => tester
    .widgetList<RichText>(find.byType(RichText))
    .any((widget) => widget.text.toPlainText().contains(text));

void main() {
  testWidgets('the opened call names its tool and expands its arguments', (
    tester,
  ) async {
    await _pump(
      tester,
      _call(
        details: const OpenedMcpCallDetails(
          tool: 'exec',
          arguments: _arguments,
          truncated: true,
        ),
      ),
    );

    expect(
      _richTextContains(tester, 'Claude Code called \u2068exec\u2069'),
      isTrue,
    );
    expect(find.text('Tool called'), findsOneWidget);
    expect(_richTextContains(tester, 'posthog query run'), isFalse);

    await tester.tap(find.text('Call details'));
    await tester.pumpAndSettle();

    expect(find.text('\u2068$_arguments\u2069'), findsOneWidget);
    expect(find.text('Truncated'), findsOneWidget);
  });

  testWidgets('a call whose details fail verification shows no plaintext', (
    tester,
  ) async {
    await _pump(
      tester,
      _call(
        type: AuditEventType.mcpToolDenied,
        details: const UnavailableMcpCallDetails(),
      ),
    );

    expect(find.text('Tool call blocked'), findsOneWidget);
    expect(_richTextContains(tester, 'AAECAwQF…DA0ODw'), isTrue);

    await tester.tap(find.text('Call details'));
    await tester.pumpAndSettle();

    expect(find.text('Details unavailable'), findsOneWidget);
  });

  testWidgets('a call without an envelope has no details chip', (tester) async {
    await _pump(tester, _call(type: AuditEventType.mcpToolFailed));

    expect(find.text('Tool call failed'), findsOneWidget);
    expect(find.text('Call details'), findsNothing);
  });
}
