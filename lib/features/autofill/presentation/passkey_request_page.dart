import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/widgets/app_bar_title.dart';
import '../../../core/widgets/app_screen.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../vault/domain/entities/entry_entity.dart';
import '../../vault/domain/entities/vault_entity.dart';
import '../data/android_passkey_request.dart';
import '../data/autofill_request_controller.dart';
import '../data/autofill_request_session.dart';
import '../data/autofill_source_access_service.dart';
import '../data/passkey_credential_source.dart';
import '../data/passkey_registration_service.dart';
import 'passkey_picker_page.dart';
import 'passkey_save_page.dart';

/// Android: one Credential Manager passkey request on the already unlocked
/// app session. A click on a passkey signs in; saving stores the Entry before
/// the service receives its credential. Anything else hands the request back.
class PasskeyRequestPage extends StatefulWidget {
  const PasskeyRequestPage({
    super.key,
    required this.controller,
    required this.passkeys,
    required this.registrations,
    required this.access,
    required this.prepare,
    required this.vaults,
  });

  final AutoFillRequestController controller;
  final PasskeyCredentialSource passkeys;
  final PasskeyRegistrationService registrations;
  final AutoFillSourceAccessService access;
  final Future<AutoFillRequestSession> Function() prepare;

  /// The Vaults a new Entry may go to, from the unlocked session.
  final Future<List<VaultEntity>> Function() vaults;

  @override
  State<PasskeyRequestPage> createState() => _PasskeyRequestPageState();
}

class _PasskeyRequestPageState extends State<PasskeyRequestPage> {
  late final AndroidPasskeyRequest _request =
      widget.controller.request!.passkey!;
  AutoFillRequestSession? _session;
  List<PasskeyCandidate>? _candidates;
  List<VaultEntity>? _vaults;
  String? _defaultVaultId;
  bool _done = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  void _guard() {
    widget.controller.captureGuard()();
    _session?.validateCurrent();
  }

  Future<void> _load() async {
    try {
      final session = await widget.prepare();
      session.validateCurrent();
      _session = session;
      if (_request.create) {
        final registration = _request.registration!;
        // One passkey per account: the service keeps the one already stored.
        if (await widget.registrations.duplicate(
              request: registration,
              vaultIds: session.vaultIds,
              memberPrivateKey: session.privateKey,
              validateRequest: _guard,
            ) !=
            null) {
          return await _handBack();
        }
        final vaults = await widget.vaults();
        _guard();
        if (vaults.isEmpty) return await _handBack();
        if (mounted) {
          setState(() {
            _vaults = vaults;
            _defaultVaultId = widget.registrations.defaultVaultId(
              request: registration,
              vaults: vaults,
            );
          });
        }
      } else {
        final candidates = await widget.passkeys.candidates(
          vaultIds: session.vaultIds,
          rpId: _request.rpId,
          validateRequest: _guard,
        );
        if (candidates.isEmpty) return await _handBack();
        final selected = _request.selected;
        if (selected != null) {
          // Chosen in the system sheet; the unlocked session plus that choice
          // is the user verification.
          final chosen = candidates
              .where(
                (c) =>
                    c.vaultId == selected.vaultId &&
                    c.entryId == selected.entryId,
              )
              .firstOrNull;
          if (chosen == null) return await _handBack();
          return await _sign(chosen);
        }
        if (mounted) setState(() => _candidates = candidates);
      }
    } catch (_) {
      await _handBack();
    }
  }

  Future<void> _sign(PasskeyCandidate candidate) async {
    final session = _session;
    if (_done || session == null) return;
    _done = true;
    try {
      final ticket = await widget.access.ticket();
      await widget.controller.validatePasskey(ticket);
      final data = _request.clientData();
      final assertion = await widget.passkeys.sign(
        candidate: candidate,
        rpId: _request.rpId,
        clientDataHash: _request.clientDataHash(data),
        allowCredentials: _request.allowCredentials,
        memberPrivateKey: session.privateKey,
        validateRequest: _guard,
      );
      await widget.controller.completePasskey(
        vaultId: candidate.vaultId,
        entryId: candidate.entryId,
        notAfter: assertion.accessContext.notAfter,
        response: _request.assertionResponse(assertion, data),
        source: ticket,
      );
      _close();
    } catch (_) {
      await _handBack();
    }
  }

  Future<void> _save(VaultEntity vault) async {
    final session = _session;
    if (_done || session == null) return;
    _done = true;
    try {
      final ticket = await widget.access.ticket();
      await widget.controller.validatePasskey(ticket);
      await widget.controller.beginPasskeyRegistration();
      final registration = await widget.registrations.register(
        request: _request.registration!,
        vaultId: vault.id,
        vaultIds: session.vaultIds,
        memberPrivateKey: session.privateKey,
        validateRequest: _guard,
        isOperationCurrent: () {
          try {
            _guard();
            return mounted;
          } catch (_) {
            return false;
          }
        },
      );
      await widget.controller.completePasskey(
        vaultId: registration.vaultId,
        entryId: registration.entryId,
        notAfter: DateTime.now().add(const Duration(minutes: 1)),
        response: _request.registrationResponse(
          registration,
          _request.clientData(),
        ),
        source: ticket,
      );
      _close();
    } catch (_) {
      await _handBack();
    }
  }

  Future<void> _handBack() async {
    _done = true;
    await widget.controller.cancel();
    _close();
  }

  void _close() {
    if (mounted) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final vaults = _vaults;
    if (vaults != null) {
      return PasskeySavePage(
        rpId: _request.rpId,
        username: _request.registration!.username,
        vaults: vaults,
        initialVault: vaults.where((v) => v.id == _defaultVaultId).firstOrNull,
        onSave: _save,
      );
    }
    final candidates = _candidates;
    if (candidates != null) {
      return PasskeyPickerPage(
        passkeys: [
          for (final candidate in candidates)
            EntryEntity(
              id: candidate.entryId,
              vaultId: candidate.vaultId,
              label: candidate.label,
              icon: candidate.icon,
              type: EntryType.passkey,
              urlDomain: candidate.rpId,
              username: candidate.username,
              createdAt: DateTime.fromMillisecondsSinceEpoch(0),
              updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
            ),
        ],
        onSelect: (entry) => _sign(
          candidates.firstWhere(
            (c) => c.vaultId == entry.vaultId && c.entryId == entry.id,
          ),
        ),
      );
    }
    return AppScreen.appBar(
      appBar: AppBar(
        titleSpacing: 0,
        centerTitle: false,
        title: AppBarTitle(
          title: _request.create
              ? l10n.passkeySaveTitle
              : l10n.passkeySignInTitle,
        ),
      ),
      body: const SizedBox.shrink(),
    );
  }
}
