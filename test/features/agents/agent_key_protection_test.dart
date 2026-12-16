import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/agents/data/models/agent_model.dart';
import 'package:mobile_palladin/features/agents/domain/entities/agent_key_protection.dart';
import 'package:mobile_palladin/core/widgets/sheet_action_buttons.dart';
import 'package:mobile_palladin/features/agents/presentation/widgets/agent_key_protection_row.dart';
import 'package:mobile_palladin/features/agents/presentation/widgets/approve_agent_sheet.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

Map<String, dynamic> _agent(Object? keyProtection) => {
  'agentId': 'agent-1',
  'name': 'Grok Bot',
  'status': 2,
  'accessEpoch': 1,
  'createdAt': '2026-11-28T10:00:00Z',
  'keyProtection': ?keyProtection,
};

void main() {
  test('parses only the known key protection tiers', () {
    expect(
      AgentKeyProtection.fromWire('hardened'),
      AgentKeyProtection.hardened,
    );
    expect(
      AgentKeyProtection.fromWire('convenience'),
      AgentKeyProtection.convenience,
    );
    expect(AgentKeyProtection.fromWire('future-tier'), isNull);
    expect(AgentKeyProtection.fromWire(null), isNull);
  });

  test('an unknown tier never rejects the Agent', () {
    expect(
      AgentModel.fromJson(_agent('convenience')).toEntity().keyProtection,
      AgentKeyProtection.convenience,
    );
    expect(
      AgentModel.fromJson(_agent('future-tier')).toEntity().keyProtection,
      isNull,
    );
    expect(AgentModel.fromJson(_agent(null)).toEntity().keyProtection, isNull);
  });

  testWidgets('a tap explains what the tier means and what it depends on', (
    tester,
  ) async {
    late AppLocalizations l10n;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        locale: const Locale('pl'),
        home: Scaffold(
          body: Builder(
            builder: (context) {
              l10n = AppLocalizations.of(context)!;
              final text = agentKeyProtectionText(
                l10n,
                AgentKeyProtection.convenience,
              );
              return AgentKeyProtectionHint(
                hint: text.hint,
                child: Text(text.value),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Podstawowa'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Poziom zależy od możliwości tego systemu'),
      findsOneWidget,
    );
  });

  for (final level in AgentKeyProtection.values) {
    testWidgets(
      'agent approval explains only the ${level.name} level above the shared footer',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: ApproveAgentSheet(
                agentId: 'a1',
                initialName: 'Grok Bot',
                keyProtection: level,
              ),
            ),
          ),
        );
        expect(find.textContaining('Information'), findsOneWidget);
        final hardened = find.textContaining('Hardened: ', findRichText: true);
        final convenience = find.textContaining(
          'Convenience: ',
          findRichText: true,
        );
        expect(
          hardened,
          level == AgentKeyProtection.hardened ? findsOneWidget : findsNothing,
        );
        expect(
          convenience,
          level == AgentKeyProtection.convenience
              ? findsOneWidget
              : findsNothing,
        );
        expect(find.byType(SheetActionButtons), findsOneWidget);
      },
    );
  }

  testWidgets(
    'agent approval without a declared level shows no information zone',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: const Scaffold(
            body: ApproveAgentSheet(agentId: 'a1', initialName: 'Grok Bot'),
          ),
        ),
      );
      expect(find.textContaining('Information'), findsNothing);
    },
  );
}
