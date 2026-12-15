// Fictional passkey fixtures. Key values are obvious placeholders; nothing is
// generated, signed, encrypted or sent.
import 'package:mobile_palladin/core/di/injection.dart';
import 'package:mobile_palladin/features/vault/data/import/import_models.dart';
import 'package:mobile_palladin/features/vault/data/services/member_sync_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/domain/entities/passkey_payload.dart';
import 'package:mobile_palladin/features/vault/domain/repositories/entry_repository.dart';
import 'package:mobile_palladin/features/vault/domain/services/secret_reveal_authorizer.dart';
import 'package:mobile_palladin/features/vault/presentation/cubit/import_wizard_cubit.dart';

import 'activity_adapters.dart';
import 'asset_adapters.dart';
import 'preview_params.dart';
import 'vault_adapters.dart';

const passkeyPostQuantum = 'entry-passkey-nordlys';
const unsupportedEntry = 'entry-unsupported';

/// The only password the preview rejects, so `state=key-wrong` is reachable.
const wrongPreviewPassword = 'wrong';

final bool _polish = previewParams['lang'] == 'pl';

Future<void> registerPasskeyPreview({
  Future<bool> Function()? biometricPrompt,
}) async {
  void passkey(
    String id,
    String vaultId,
    String label,
    String rpId,
    String username,
    PasskeySignature signature,
    DateTime createdAt, {
    String? notes,
  }) => vaultPreview.put(
    id: id,
    vaultId: vaultId,
    label: label,
    type: EntryType.passkey,
    // The logo a website icon lookup would attach; none exists for Nordlys.
    icon: previewPublicAssets[rpId]?.reference,
    createdAt: createdAt,
    payload: PasskeyPayload(
      rpId: rpId,
      username: username,
      signature: signature,
      privateKey: List.filled(
        signature.postQuantum ? 8 : 5,
        'PREVIEW-ONLY-NOT-A-KEY',
      ).join('/'),
      notes: notes,
    ).toJson(),
  );
  passkey(
    passkeyRequestEntry,
    'vault-development',
    'GitHub',
    'github.com',
    'alice-dev',
    PasskeySignature.es256,
    DateTime.utc(2026, 11, 24, 10),
    notes: _polish ? 'Konto do projektów open source' : 'Open source account',
  );
  passkey(
    passkeyWork,
    'vault-development',
    _polish ? 'GitHub (praca)' : 'GitHub (work)',
    'github.com',
    'alice@northwind.example',
    PasskeySignature.es256,
    DateTime.utc(2026, 12, 2, 10),
  );
  passkey(
    passkeyPostQuantum,
    'vault-personal',
    'Nordlys Bank',
    'nordlys.example',
    'alice@example.com',
    PasskeySignature.mlDsa65,
    DateTime.utc(2026, 12, 9, 10),
  );
  vaultPreview.put(
    id: unsupportedEntry,
    vaultId: 'vault-development',
    label: _polish ? 'Firmowy VPN' : 'Company VPN',
    type: EntryType.key,
    unsupportedType: true,
    payload: const {},
  );
  activityPreview.addPasskeyRequest();
  getIt.allowReassignment = true;
  getIt.registerSingleton<SecretRevealAuthorizer>(
    PreviewRevealAuthorizer(biometricPrompt),
  );
  getIt.registerSingleton<MemberIndexReader>(vaultPreview);
  getIt.registerFactoryParam<ImportWizardCubit, String, void>(
    (vaultId, _) => PreviewImportWizard(
      repository: getIt<EntryRepository>(),
      vaultId: vaultId,
    ),
  );
}

/// Accepts any password except [wrongPreviewPassword].
class PreviewRevealAuthorizer implements SecretRevealAuthorizer {
  PreviewRevealAuthorizer(this._biometricPrompt);

  /// Null means the device has no enrolled biometrics.
  final Future<bool> Function()? _biometricPrompt;

  @override
  Future<bool> biometricAvailable() async => _biometricPrompt != null;
  @override
  Future<bool> authorizeBiometric() async =>
      await _biometricPrompt?.call() ?? false;
  @override
  Future<bool> authorizePassword(String password) async =>
      password != wrongPreviewPassword;
}

/// Starts on the preview step, as if a Bitwarden JSON file was just parsed.
class PreviewImportWizard extends ImportWizardCubit {
  PreviewImportWizard({required super.repository, required super.vaultId}) {
    emit(
      ImportWizardPreview(
        format: ImportFormat.bitwardenJson,
        skippedCount: 0,
        conflictStrategy: ImportConflictStrategy.rename,
        items: [
          _login('Figma', 'alice@example.com', 'figma.com'),
          _passkey('GitHub', 'alice-dev', 'github.com', 'ES256'),
          _passkey(
            'Nordlys Bank',
            'alice@example.com',
            'nordlys.example',
            'ES256',
          ),
          _passkey(
            'Fjord Travel',
            'alice@example.com',
            'fjord.example',
            'RS256',
            supported: false,
          ),
        ],
      ),
    );
  }

  static ImportPreviewItem _login(String name, String user, String host) =>
      ImportPreviewItem(
        parsed: ParsedEntry(
          name: name,
          username: user,
          password: 'PREVIEW-ONLY',
          urlDomain: host,
        ),
      );

  static ImportPreviewItem _passkey(
    String name,
    String user,
    String host,
    String algorithm, {
    bool supported = true,
  }) => ImportPreviewItem(
    parsed: ParsedEntry(
      name: name,
      username: user,
      urlDomain: host,
      passkey: ParsedPasskey(algorithm: algorithm, supported: supported),
    ),
  );
}
