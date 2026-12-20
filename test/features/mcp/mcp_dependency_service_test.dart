import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/mcp/data/services/mcp_dependency_service.dart';
import 'package:mobile_palladin/features/mcp/domain/entities/mcp_dependencies.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/presentation/widgets/confirm_entry_delete.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';
import 'package:mocktail/mocktail.dart';

import '../../support/supplied_text_finder.dart';
import '../../support/mcp_fixture.dart';

void main() {
  late McpReaderHarness harness;
  late FakeMcpRemote remote;
  late McpDependencyService service;

  setUp(() {
    harness = McpReaderHarness();
    remote = FakeMcpRemote();
    service = McpDependencyService(
      remote: remote,
      reader: harness.reader,
      index: harness.index,
    );
  });

  EntryEntity entry(EntryType type, String id) => EntryEntity(
    id: id,
    vaultId: mcpVaultId,
    label: 'Entry',
    type: type,
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
  );

  group('a Key', () {
    test('names the servers the backend reports', () async {
      remote.dependentServerIds = [mcpEntryId, mcpIds['otherId']!];
      final found = await service.of(entry(EntryType.key, mcpKeyEntryId));
      expect(found!.serverNames, ['PostHog', '3a5e0000…0000af']);
      expect(found.unchecked, isFalse);
    });

    test('used by no server gives no warning', () async {
      expect(
        (await service.of(entry(EntryType.key, mcpKeyEntryId)))!.isEmpty,
        isTrue,
      );
    });

    test('that cannot be checked says so', () async {
      remote.dependentServerIds = DioException(
        requestOptions: RequestOptions(),
      );
      final found = await service.of(entry(EntryType.key, mcpKeyEntryId));
      expect(found!.unchecked, isTrue);
    });
  });

  group('a Credential', () {
    final signIn = mcpIds['signInEntryId']!;

    test('names the servers whose Agents sign in with it', () async {
      final found = await service.of(entry(EntryType.credential, signIn));
      expect(found!.serverNames, ['PostHog']);
      expect(found.unchecked, isFalse);
      expect(harness.opened.single.every((byte) => byte == 0), isTrue);
    });

    test('used by no server gives no warning', () async {
      final other = entry(EntryType.credential, mcpIds['otherId']!);
      expect((await service.of(other))!.isEmpty, isTrue);
    });

    test('says so when a server cannot be opened', () async {
      when(
        () => harness.entries.openSecretBytes(
          expected: any(named: 'expected'),
          memberPrivateKey: any(named: 'memberPrivateKey'),
        ),
      ).thenThrow(StateError('locked cache'));
      final found = await service.of(entry(EntryType.credential, signIn));
      expect(found!.serverNames, isEmpty);
      expect(found.unchecked, isTrue);
    });
  });

  test('other Entries are not checked', () async {
    expect(await service.of(entry(EntryType.script, 'script')), isNull);
  });

  testWidgets('the delete dialog lists the servers', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (built) {
            context = built;
            return const SizedBox();
          },
        ),
      ),
    );
    final answer = confirmEntryDelete(
      context,
      type: EntryType.credential,
      mcpDependencies: const McpDependencies(
        serverNames: ['PostHog'],
        unchecked: true,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      findText('Agents can no longer sign in to these MCP servers'),
      findsOneWidget,
    );
    expect(findText('PostHog'), findsOneWidget);
    expect(findText('Some MCP servers could not be checked.'), findsOneWidget);
    await tester.tap(findText('Cancel'));
    await tester.pumpAndSettle();
    expect(await answer, isFalse);
  });
}
