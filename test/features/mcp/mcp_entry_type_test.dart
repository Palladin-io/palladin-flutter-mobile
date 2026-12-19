import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/mcp/domain/entities/mcp_server.dart';
import 'package:mobile_palladin/features/mcp/domain/repositories/mcp_repository.dart';
import 'package:mobile_palladin/features/mcp/presentation/cubit/mcp_server_states_cubit.dart';
import 'package:mobile_palladin/features/vault/data/import/import_json.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_plaintext_codec.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_plaintext.dart';
import 'package:mobile_palladin/features/vault/presentation/widgets/entry_list_card.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

import 'package:mocktail/mocktail.dart';

import '../../support/supplied_text_finder.dart';
import '../../support/vector_helpers.dart';

class _Repository extends Mock implements McpRepository {}

void main() {
  test('the MCP type keeps its wire value and stays out of shared flows', () {
    expect(EntryTypeExtension.fromWire(5), EntryType.mcp);
    expect(EntryTypeExtension.parse('mcp'), EntryType.mcp);
    expect(EntryType.mcp.toWire(), 5);
    expect(EntryType.mcp.deliveryPolicyWire(), 'callOnly');
    expect(EntryType.mcp.isGeneric, isFalse);
    expect(EntryTypeExtension.fromWire(6), EntryType.unsupported);
  });

  test('the type enums share their order', () {
    expect(
      [for (final type in EntryType.values) type.name],
      [for (final type in VaultEntryType.values) type.name],
    );
  });

  test('a MemberIndex names the server by its host', () {
    final fixture = readJsonFixture('test/fixtures/mcp-access-v1/fixture.json');
    final indexes = (fixture['entry'] as Map)['memberIndexes'] as Map;
    for (final index in indexes.values.cast<Map<String, dynamic>>()) {
      if (index['entryType'] != 'mcp') continue;
      final parsed = MemberIndex.fromJson(
        VaultPlaintextCodec.parse(
          VaultPlaintextKind.memberIndex,
          canonicalVaultJson(index),
        ),
      );
      expect(parsed.entryType, VaultEntryType.mcp);
      expect(parsed.urlDomain, 'mcp.example.com');
      expect(parsed.username, isNull);
    }
  });

  test('a Palladin export with an MCP server is not read as a login', () {
    final parsed = ImportJsonParser.parsePalladin({
      'vaults': [
        {
          'name': 'Work',
          'entries': [
            {'type': 'mcp', 'name': 'PostHog'},
          ],
        },
      ],
    });
    expect(parsed.entries.single.unsupportedType, isTrue);
  });

  for (final icon in [null, 'builtin:unknown']) {
    testWidgets('a list row shows name, host and the server glyph ($icon)', (
      tester,
    ) async {
      var opened = 0;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: EntryListCard(
              compact: true,
              entry: EntryEntity(
                id: 'entry',
                vaultId: 'vault',
                label: 'PostHog',
                urlDomain: 'mcp.posthog.example',
                icon: icon,
                type: EntryType.mcp,
                createdAt: DateTime.utc(2026),
                updatedAt: DateTime.utc(2026),
              ),
              vaultName: 'Work',
              isExpanded: false,
              payload: null,
              revealedFields: const {},
              onToggleReveal: () {},
              onToggleFieldReveal: (_, _) {},
              onCopy: (_) {},
              onEdit: () => opened++,
            ),
          ),
        ),
      );
      expect(findText('PostHog'), findsOneWidget);
      // The name may come from an Agent, so it is isolated.
      expect(find.text('\u2068PostHog\u2069'), findsOneWidget);
      expect(findText('mcp.posthog.example'), findsOneWidget);
      // A host is never cut, so a look-alike cannot pass for a known one.
      expect(
        tester.widget<Text>(findText('mcp.posthog.example')).maxLines,
        isNull,
      );
      expect(findText('Work'), findsNothing);
      expect(find.byIcon(Icons.dns), findsOneWidget);
      await tester.tap(findText('PostHog'));
      expect(opened, 1);
    });
  }

  for (final (attention, label) in [
    (McpServerAttention.catalogChange, 'Catalog change'),
    (McpServerAttention.reconnectRequired, 'Reconnect'),
    (null, null),
  ]) {
    testWidgets('a list row badge: $label', (tester) async {
      final repository = _Repository();
      when(() => repository.attention()).thenAnswer(
        (_) async => {
          'entry': ?attention,
          'other': McpServerAttention.catalogChange,
        },
      );
      final states = McpServerStatesCubit(repository: repository);
      addTearDown(states.close);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: EntryListCard(
              compact: true,
              entry: EntryEntity(
                id: 'entry',
                vaultId: 'vault',
                label: 'PostHog',
                type: EntryType.mcp,
                createdAt: DateTime.utc(2026),
                updatedAt: DateTime.utc(2026),
              ),
              isExpanded: false,
              payload: null,
              revealedFields: const {},
              onToggleReveal: () {},
              onToggleFieldReveal: (_, _) {},
              onCopy: (_) {},
              onEdit: () {},
              mcpStates: states,
            ),
          ),
        ),
      );
      await tester.pump();
      expect(
        find.text('Catalog change'),
        label == 'Catalog change' ? findsOneWidget : findsNothing,
      );
      expect(
        find.text('Reconnect'),
        label == 'Reconnect' ? findsOneWidget : findsNothing,
      );
    });
  }
}
