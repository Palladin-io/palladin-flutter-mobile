import 'dart:async';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_palladin/core/router/app_router.dart';
import 'package:mobile_palladin/features/approval/presentation/widgets/approve_grant_sheet.dart';
import 'package:mobile_palladin/features/approval/presentation/widgets/regrant_sheet.dart';
import 'package:mobile_palladin/features/autofill/presentation/passkey_picker_page.dart';
import 'package:mobile_palladin/features/autofill/presentation/passkey_save_page.dart';
import 'package:mobile_palladin/features/vault/presentation/pages/entry_share_creation_page.dart';
import 'package:mobile_palladin/features/vault/presentation/pages/import_wizard_page.dart';
import 'package:mobile_palladin/features/vault/presentation/passkey_subtitle.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';

import 'activity_adapters.dart';
import 'ios_provider_preview.dart';
import 'passkey_adapters.dart';
import 'preview_driver.dart';
import 'vault_adapters.dart';

/// False while the driver walks to the requested state, so the frame does not
/// show the screens in between.
final passkeyStateReady = ValueNotifier<bool>(true);

/// `?state=<name>` opens one passkey mockup state; see `passkeys.html`.
void openPasskeyState(GoRouter router, String? state) {
  if (state == null) return;
  router.go(switch (state) {
    'inbox' || 'approve' || 'approve-login' || 'methods' => '/inbox',
    'vault' ||
    'export' ||
    'export-cxf' => AppRoutes.vaultDetail('vault-development'),
    _ => '/entries',
  });
  passkeyStateReady.value = false;
  WidgetsBinding.instance.addPostFrameCallback((_) async {
    try {
      await _open(router, state);
      // Let the last route or sheet transition settle.
      await Future<void>.delayed(const Duration(milliseconds: 350));
    } finally {
      passkeyStateReady.value = true;
    }
  });
}

Future<void> _open(GoRouter router, String state) async {
  BuildContext? context() => router.routerDelegate.navigatorKey.currentContext;
  final root = context();
  if (root == null) return;
  final l10n = AppLocalizations.of(root)!;
  final navigator = Navigator.of(root, rootNavigator: true);
  void push(Widget page) =>
      navigator.push(MaterialPageRoute<void>(builder: (_) => page));
  // Through the list, like a person would, so the shell navigation stays.
  Future<void> detail(String id) => PreviewDriver.tapText(
    id == passkeyRequestEntry
        ? passkeySubtitle(l10n, 'alice-dev')
        : vaultPreview.records[id]!.label,
  );
  final github = vaultPreview.records[passkeyRequestEntry]!;
  final matching = [github, vaultPreview.records[passkeyWork]!];
  final vaults = vaultPreview.vaults.values.toList();
  final development = vaultPreview.vaults['vault-development']!;

  switch (state) {
    case 'filter':
      await PreviewDriver.tapIcon(Icons.tune);
      await PreviewDriver.tapText(l10n.entryFilterPasskeys);
    case 'detail' || 'key-hidden':
      await detail(passkeyRequestEntry);
    case 'detail-pq':
      await detail(passkeyPostQuantum);
    case 'key-revealed':
      await detail(passkeyRequestEntry);
      await PreviewDriver.tapIcon(Icons.visibility);
    case 'key-copied':
      await detail(passkeyRequestEntry);
      // The confirmation is short; show the screen before copying.
      passkeyStateReady.value = true;
      await PreviewDriver.tapIcon(Icons.content_copy, first: true);
    case 'edit':
      await detail(passkeyRequestEntry);
      await PreviewDriver.tapIcon(Icons.edit_outlined);
    case 'agents':
      await detail(passkeyRequestEntry);
      await PreviewDriver.tapText(l10n.vaultTabAgents, first: true);
    case 'grant':
      await detail(passkeyRequestEntry);
      await PreviewDriver.tapText(l10n.vaultTabAgents, first: true);
      await PreviewDriver.tapIcon(Icons.add);
    case 'share':
      push(EntryShareCreationPage(entry: github, vault: development));
    case 'approve':
      unawaited(ApproveGrantSheet.show(root, activityPreview.pending.first));
    // The same sheets for an ordinary login Entry, to compare side by side.
    case 'approve-login':
      unawaited(ApproveGrantSheet.show(root, activityPreview.pending[1]));
    case 'grant-login':
      await PreviewDriver.tapText('Notion');
      await PreviewDriver.tapText(l10n.vaultTabAgents, first: true);
      await PreviewDriver.tapIcon(Icons.add);
    case 'regrant-login':
      unawaited(
        RegrantSheet.show(
          root,
          activityPreview.grants.firstWhere(
            (grant) => grant.id == 'grant-expired',
          ),
        ),
      );
    case 'methods':
      unawaited(ApproveGrantSheet.show(root, activityPreview.pending.first));
      await PreviewDriver.tapText('Inject');
    case 'regrant':
      unawaited(
        RegrantSheet.show(
          root,
          activityPreview.grants.firstWhere(
            (grant) => grant.id == 'grant-passkey-expired',
          ),
        ),
      );
    case 'import':
      push(
        ImportWizardPage(vaultId: development.id, vaultName: development.name),
      );
    case 'export':
      await PreviewDriver.tapIcon(Icons.more_vert);
      await PreviewDriver.tapText(l10n.vaultActionExport);
    case 'export-cxf':
      await PreviewDriver.tapIcon(Icons.more_vert);
      await PreviewDriver.tapText(l10n.vaultActionExport);
      await PreviewDriver.tapText(l10n.exportFormatCxf);
    case 'unsupported-detail':
      await detail(unsupportedEntry);
    case 'android-save':
      push(
        PasskeySavePage(
          rpId: github.urlDomain!,
          username: github.username!,
          vaults: vaults,
          initialVault: development,
          onSave: (_) async => navigator.pop(),
        ),
      );
    case 'android-signin':
      push(
        PasskeyPickerPage(passkeys: matching, onSelect: (_) => navigator.pop()),
      );
    case 'ios-save':
      push(
        IosPasskeySavePreview(
          rpId: github.urlDomain!,
          username: github.username!,
          vaults: vaults,
          initialVault: development,
        ),
      );
    case 'ios-signin':
      push(IosPasskeyPickerPreview(passkeys: matching));
  }
}
