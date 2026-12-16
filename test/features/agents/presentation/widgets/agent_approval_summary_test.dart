import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/widgets/approve_action_button.dart';
import 'package:mobile_palladin/features/agents/domain/entities/agent.dart';
import 'package:mobile_palladin/features/agents/domain/entities/agent_key_protection.dart';
import 'package:mobile_palladin/features/agents/presentation/widgets/agent_approval_summary.dart';
import 'package:mobile_palladin/features/agents/presentation/widgets/approve_agent_sheet.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

void main() {
  testWidgets('pending Agent sheet shows last-seen data and live identity', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ApproveAgentSheet(
            agentId: 'a1',
            agent: Agent(
              agentId: 'a1',
              name: 'Bot',
              status: AgentStatus.pending,
              publicKeyPrefix: 'MCowBQYD',
              publicKeySuffix: 'Ed3k=',
              createdAt: DateTime.utc(2026),
              lastHostname: 'studio-mac',
              lastIp: '192.0.2.14',
              keyProtection: AgentKeyProtection.hardened,
            ),
            initialName: 'Bot',
          ),
        ),
      ),
    );
    final summary = find.byType(AgentApprovalSummary);
    for (final text in [
      'Last Hostname',
      'studio-mac',
      'Last IP',
      '192.0.2.14',
      'Hardened',
    ]) {
      expect(
        find.descendant(of: summary, matching: find.text(text)),
        findsOneWidget,
      );
    }

    await tester.ensureVisible(find.byType(TextField).first);
    await tester.enterText(find.byType(TextField).first, 'Review bot');
    await tester.pump();
    expect(
      find.descendant(of: summary, matching: find.text('Review bot')),
      findsOneWidget,
    );
  });

  for (final (locale, cancel, connect) in [
    ('en', 'Cancel', 'Connect'),
    ('pl', 'Anuluj', 'Połącz'),
  ]) {
    testWidgets('footer pairs equal text-only actions, $locale', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          locale: Locale(locale),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(body: ApproveAgentSheet(agentId: 'a1')),
        ),
      );
      final cancelButton = find.widgetWithText(OutlinedButton, cancel);
      final connectButton = find.widgetWithText(ApproveActionButton, connect);
      expect(tester.getSize(cancelButton), tester.getSize(connectButton));
      expect(
        tester.getTopLeft(cancelButton).dy,
        tester.getTopLeft(connectButton).dy,
      );
      expect(
        find.descendant(of: connectButton, matching: find.byType(Icon)),
        findsNothing,
      );
    });
  }
}
