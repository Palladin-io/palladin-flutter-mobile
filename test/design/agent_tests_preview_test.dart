import 'dart:typed_data';

import '../support/vector_helpers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/di/injection.dart';
import 'package:mobile_palladin/core/theme/app_theme.dart';
import 'package:mobile_palladin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:mobile_palladin/features/shell/presentation/pages/app_shell.dart';
import 'package:mobile_palladin/features/vault/data/services/agent_tests_vault_seeder.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/domain/entities/member_index_entry.dart';
import 'package:mobile_palladin/features/vault/presentation/pages/entry_detail_page.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';
import '../../design/mobile/activity_adapters.dart';
import '../../design/mobile/bootstrap.dart';
import '../../design/mobile/settings_adapters.dart';
import '../../design/mobile/vault_adapters.dart';

List<EntryEntity> _agentTestEntries(String vaultId) => vaultPreview
    .records
    .values
    .where(
      (e) =>
          e.vaultId == vaultId && e.lifecycleState == MemberEntryState.active,
    )
    .toList();

void main() {
  tearDown(getIt.reset);

  test(
    'partial preview is repaired and a complete Vault is unchanged',
    () async {
      await registerVaultPreview(agentTests: 'partial');
      final vaultId = AgentTestsVaultSeeder.findVaultId(
        vaultPreview.vaults.values,
      )!;
      expect(_agentTestEntries(vaultId).map((e) => e.label), ['Test login']);

      final seeder = getIt<AgentTestsVaultSeeder>();
      expect(
        await seeder.ensure(
          memberPrivateKey: testMemberPrivateKeyFrom(Uint8List(32)),
          existingVaultId: vaultId,
        ),
        vaultId,
      );
      final repaired = _agentTestEntries(vaultId);
      expect(repaired.map((e) => e.label), ['Test login', 'Test API key']);
      final key = repaired.firstWhere((e) => e.type == EntryType.key);
      expect(
        vaultPreview.payloads[key.id]!['value'],
        'owl-exec-abcdefghjkmnpqrs23456789',
      );

      final count = vaultPreview.records.length;
      await seeder.ensure(
        memberPrivateKey: testMemberPrivateKeyFrom(Uint8List(32)),
        existingVaultId: vaultId,
      );
      expect(vaultPreview.records.length, count);
    },
  );

  for (final brightness in Brightness.values) {
    testWidgets('preview Entry details show the spec values ($brightness)', (
      tester,
    ) async {
      await registerPreviewBootstrap();
      await registerVaultPreview(agentTests: 'complete');
      registerActivityPreview();
      await registerSettingsPreview();
      final vaultId = AgentTestsVaultSeeder.findVaultId(
        vaultPreview.vaults.values,
      )!;
      final entries = _agentTestEntries(vaultId);
      final navigator = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        BlocProvider<AuthBloc>.value(
          value: getIt<AuthBloc>(),
          child: MaterialApp(
            theme: brightness == Brightness.light
                ? AppTheme.light()
                : AppTheme.dark(),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: AppShellScope(
              openSettingsDrawer: () {},
              setBottomNavHidden: (_) {},
              setFab: (_, _) {},
              clearFab: (_) {},
              child: Navigator(
                key: navigator,
                onGenerateRoute: (_) => MaterialPageRoute(
                  builder: (context) => Column(
                    children: [
                      for (final entry in entries)
                        TextButton(
                          onPressed: () =>
                              EntryDetailPage.push(context, entry: entry),
                          child: Text('Open ${entry.label}'),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      for (final (label, value) in [
        ('Test login', 'wise-heron-82'),
        ('Test API key', 'dd13640e3e66'),
      ]) {
        await tester.tap(find.text('Open $label'));
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text(value),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text(value), findsOneWidget);
        navigator.currentState!.pop();
        await tester.pumpAndSettle();
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
