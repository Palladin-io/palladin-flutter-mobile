import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/di/injection.dart';
import 'package:mobile_palladin/core/utils/secure_clipboard.dart';
import 'package:mobile_palladin/features/approval/presentation/widgets/approve_grant_sheet.dart';
import 'package:mobile_palladin/features/approval/presentation/widgets/grant_methods_selector.dart';
import 'package:mobile_palladin/features/approval/presentation/widgets/regrant_sheet.dart';
import 'package:mobile_palladin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:mobile_palladin/features/grants/domain/entities/grant_method.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/presentation/pages/entry_detail_page.dart';
import 'package:mobile_palladin/features/vault/presentation/pages/entry_share_creation_page.dart';
import 'package:mobile_palladin/features/vault/presentation/pages/import_wizard_page.dart';
import 'package:mobile_palladin/features/vault/presentation/pages/unsupported_entry_page.dart';
import 'package:mobile_palladin/features/vault/presentation/widgets/export_sheet.dart';
import 'package:mobile_palladin/features/vault/presentation/widgets/passkey_danger_zone.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

import '../../design/mobile/activity_adapters.dart';
import '../../design/mobile/bootstrap.dart';
import '../../design/mobile/passkey_adapters.dart';
import '../../design/mobile/settings_adapters.dart';
import '../../design/mobile/vault_adapters.dart';

const _danger = 'Anyone with this key can sign in to this account.';

void main() {
  Future<void> pump(WidgetTester tester, Widget Function() page) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await registerPreviewBootstrap();
    await registerVaultPreview();
    registerActivityPreview();
    await registerSettingsPreview();
    await registerPasskeyPreview();
    addTearDown(getIt.reset);
    await tester.pumpWidget(
      BlocProvider<AuthBloc>.value(
        value: getIt<AuthBloc>(),
        child: MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(builder: (_) => Scaffold(body: page())),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  EntryEntity record(String id) => vaultPreview.records[id]!;
  String keyOf(String id) => vaultPreview.payloads[id]!['privateKey'] as String;

  testWidgets('private key reveals and hides with one tap like a password', (
    tester,
  ) async {
    await pump(
      tester,
      () => EntryDetailPage(entry: record(passkeyRequestEntry)),
    );
    expect(find.text('Standard (ES256)'), findsOneWidget);
    expect(find.text(keyOf(passkeyRequestEntry)), findsNothing);
    expect(find.text(_danger), findsNothing);

    await tester.tap(find.byIcon(Icons.visibility));
    await tester.pumpAndSettle();
    expect(find.text(keyOf(passkeyRequestEntry)), findsOneWidget);
    expect(find.text(_danger), findsOneWidget);

    await tester.tap(find.byIcon(Icons.visibility_off));
    await tester.pumpAndSettle();
    expect(find.text(keyOf(passkeyRequestEntry)), findsNothing);
    expect(find.text(_danger), findsNothing);
  });

  testWidgets('leaving the app hides a revealed private key', (tester) async {
    await pump(
      tester,
      () => EntryDetailPage(entry: record(passkeyRequestEntry)),
    );
    await tester.tap(find.byIcon(Icons.visibility));
    await tester.pumpAndSettle();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.text(keyOf(passkeyRequestEntry)), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.text(keyOf(passkeyRequestEntry)), findsNothing);
    expect(find.text('Standard (ES256)'), findsOneWidget);
  });

  testWidgets('granting a passkey again offers Inject only', (tester) async {
    await pump(
      tester,
      () => Builder(
        builder: (context) => TextButton(
          onPressed: () => RegrantSheet.show(
            context,
            activityPreview.grants.firstWhere(
              (grant) => grant.id == 'grant-passkey-expired',
            ),
          ),
          child: const Text('Open'),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.text('Inject'), findsOneWidget);
    expect(
      tester
          .widget<GrantMethodsSelector>(find.byType(GrantMethodsSelector))
          .value,
      [GrantMethod.inject],
    );
    expect(find.textContaining('without further prompts'), findsOneWidget);
    expect(find.byType(PasskeyDangerZone), findsOneWidget);
  });

  testWidgets('copying a masked private key keeps it masked', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return call.method == 'Clipboard.getData'
            ? <String, dynamic>{'text': copied}
            : null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await pump(
      tester,
      () => EntryDetailPage(entry: record(passkeyPostQuantum)),
    );
    expect(find.text('Post-quantum (ML-DSA-65)'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.content_copy));
    await tester.pumpAndSettle();
    expect(copied, keyOf(passkeyPostQuantum));
    expect(find.text(keyOf(passkeyPostQuantum)), findsNothing);
    await tester.pump(SecureClipboard.defaultClearAfter);
    expect(copied, '');
  });

  testWidgets('editing keeps the key and identity untouched', (tester) async {
    await pump(
      tester,
      () => EntryDetailPage(entry: record(passkeyRequestEntry)),
    );
    await tester.tap(find.byIcon(Icons.edit_outlined));
    await tester.pumpAndSettle();
    // Only name and notes accept text.
    expect(find.byType(TextField), findsNWidgets(2));
    final before = Map.of(vaultPreview.payloads[passkeyRequestEntry]!);
    await tester.enterText(find.byType(TextField).first, 'GitHub renamed');
    await tester.enterText(find.byType(TextField).last, 'New note');
    await tester.pump();
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(record(passkeyRequestEntry).label, 'GitHub renamed');
    expect(record(passkeyRequestEntry).type, EntryType.passkey);
    expect(vaultPreview.payloads[passkeyRequestEntry], {
      ...before,
      'notes': 'New note',
    });
  });

  testWidgets('sharing warns that the key itself is copied', (tester) async {
    await pump(
      tester,
      () => EntryShareCreationPage(entry: record(passkeyWork)),
    );
    expect(find.textContaining('gets a copy of the key'), findsOneWidget);
    expect(find.textContaining('Shares the entire entry'), findsNothing);
    expect(find.text('Passkey · alice@northwind.example'), findsOneWidget);
    expect(find.byType(PasskeyDangerZone), findsOneWidget);
  });

  testWidgets('an Agent request offers Inject only', (tester) async {
    await pump(
      tester,
      () => Builder(
        builder: (context) => TextButton(
          onPressed: () =>
              ApproveGrantSheet.show(context, activityPreview.pending.first),
          child: const Text('Open'),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    final selector = tester.widget<GrantMethodsSelector>(
      find.byType(GrantMethodsSelector),
    );
    expect(selector.value, [GrantMethod.inject]);
    expect(find.text('Inject'), findsOneWidget);
    expect(
      find.textContaining('Passkey · alice-dev', findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining('without further prompts'), findsOneWidget);
    expect(find.byType(PasskeyDangerZone), findsOneWidget);
    await tester.ensureVisible(find.byType(GrantMethodsSelector));
    await tester.tap(find.byType(GrantMethodsSelector));
    await tester.pumpAndSettle();
    expect(find.text('Signs in on the website.'), findsOneWidget);
    expect(find.text('Exec'), findsNothing);
    expect(find.text('Get (plaintext)'), findsNothing);
  });

  testWidgets('import shows an unsupported passkey as skipped', (tester) async {
    await pump(
      tester,
      () => const ImportWizardPage(
        vaultId: 'vault-development',
        vaultName: 'Development',
      ),
    );
    expect(
      find.text('Skipped - unsupported algorithm (RS256)'),
      findsOneWidget,
    );
    expect(find.byType(Checkbox), findsNWidgets(3));
    expect(find.text('Import 3 entries'), findsOneWidget);
  });

  testWidgets('only CSV export mentions omitted passkeys', (tester) async {
    await pump(
      tester,
      () => const ExportSheet(
        vaultId: 'vault-development',
        vaultName: 'Development',
        passkeyCount: 2,
      ),
    );
    expect(find.textContaining('CSV leaves out 2 passkeys'), findsOneWidget);
    await tester.tap(find.text('JSON'));
    await tester.pumpAndSettle();
    expect(find.textContaining('leaves out'), findsNothing);
  });

  testWidgets('an unknown type opens without its secret and can be deleted', (
    tester,
  ) async {
    await pump(
      tester,
      () => Builder(
        builder: (context) => TextButton(
          onPressed: () =>
              EntryDetailPage.push(context, entry: record(unsupportedEntry)),
          child: const Text('Open'),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byType(UnsupportedEntryPage), findsOneWidget);
    expect(find.text('Update the app to open this Entry.'), findsOneWidget);
    expect(find.byIcon(Icons.edit_outlined), findsNothing);
    expect(find.byIcon(Icons.delete_outline), findsOneWidget);
  });
}
