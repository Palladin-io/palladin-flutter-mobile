import 'dart:async';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../core/crypto/member_key_authority.dart';
import '../../vault/data/services/entry_v2_crypto_service.dart';
import '../../vault/data/services/key_entry_creation_service.dart';
import '../../vault/data/services/vault_crypto_service.dart';
import '../../vault/domain/entities/entry_entity.dart';
import '../../vault/domain/entities/vault_plaintext.dart';
import '../domain/autofill_domain.dart';
import 'autofill_request_controller.dart';
import 'credential_provider_client.dart';
import 'passkey_credential_source.dart';
import 'passkey_registration_service.dart';
import '../../vault/data/services/member_sync_service.dart';

/// One OS passkey registration as the iOS extension's native side reports
/// it. The OS has already verified that the caller may use `rpId`.
final class PasskeyRegistrationProviderRequest {
  PasskeyRegistrationProviderRequest._(
    this.id,
    this.registration,
    this._remaining,
  ) : _elapsed = Stopwatch()..start();

  final String id;
  final PasskeyRegistrationRequest registration;
  final Duration _remaining;
  final Stopwatch _elapsed;
  bool get expired => _elapsed.elapsed >= _remaining;

  static PasskeyRegistrationProviderRequest parse(Map<dynamic, dynamic> raw) {
    final id = raw['id'];
    final remaining = raw['remainingMs'];
    final registration = raw['registration'];
    if (raw['mode'] != 'PASSKEY_REGISTRATION' ||
        id is! String ||
        id.isEmpty ||
        remaining is! int ||
        remaining <= 0 ||
        registration is! Map) {
      throw const AutoFillRequestInvalidated();
    }
    final rpId = registration['rpId'];
    final userHandle = registration['userHandle'];
    final username = registration['username'];
    final algorithms = registration['algorithms'];
    final exclude = registration['excludeCredentials'];
    if (rpId is! String ||
        normalizeAutoFillDomain(rpId) != rpId ||
        userHandle is! String ||
        userHandle.isEmpty ||
        username is! String ||
        algorithms is! List ||
        algorithms.isEmpty ||
        algorithms.any((value) => value is! int) ||
        exclude is! List ||
        exclude.any((value) => value is! String || value.isEmpty)) {
      throw const AutoFillRequestInvalidated();
    }
    return PasskeyRegistrationProviderRequest._(
      id,
      PasskeyRegistrationRequest(
        rpId: rpId,
        // iOS does not report the relying party's display name.
        rpName: '',
        userHandle: userHandle,
        username: username,
        userDisplayName: username,
        algorithms: List.unmodifiable(algorithms.cast<int>()),
        excludeCredentials: Set.unmodifiable(exclude.cast<String>()),
      ),
      Duration(milliseconds: remaining),
    );
  }
}

/// One freshly unlocked passkey registration in the iOS extension. Rows are
/// the Vaults the passkey may go to, default first; choosing one is the user
/// verification. The service receives the attestation only after the Entry
/// is stored.
final class PasskeyRegistrationExtensionSession {
  PasskeyRegistrationExtensionSession({
    required this.request,
    required MemberIndexReader memberIndex,
    required PasskeyCredentialSource passkeys,
    required this._client,
    required Iterable<String> vaultIds,
    required this._privateKey,
    required this._validateNative,
    required this._completeNative,
    required this._clearRuntime,
    VaultCryptoService? vaultCrypto,
    EntryV2CryptoService? entryCrypto,
  }) : _vaultIds = List.unmodifiable(vaultIds),
       _vaultCrypto = vaultCrypto ?? VaultCryptoService(),
       _entryCrypto = entryCrypto ?? EntryV2CryptoService() {
    _registrations = PasskeyRegistrationService(
      memberIndex: memberIndex,
      passkeys: passkeys,
      store: _store,
    );
    if (_privateKey.isDisposed) {
      close();
      throw const AutoFillRequestInvalidated();
    }
    _expiry = Timer.periodic(const Duration(seconds: 1), (_) {
      if (request.expired) close();
    });
  }

  final PasskeyRegistrationProviderRequest request;
  late final PasskeyRegistrationService _registrations;
  final CredentialProviderClient _client;
  final List<String> _vaultIds;
  final core.SecretKeyHandle _privateKey;
  final Future<bool> Function() _validateNative;
  final Future<void> Function(Map<String, Object?>) _completeNative;
  final void Function() _clearRuntime;
  final VaultCryptoService _vaultCrypto;
  final EntryV2CryptoService _entryCrypto;
  final Map<String, String> _selections = {};
  Timer? _expiry;
  bool _closed = false;
  bool _busy = false;

  void _validate() {
    if (_closed || request.expired) throw const AutoFillRequestInvalidated();
  }

  Future<void> _validateSource() async {
    _validate();
    if (!await _validateNative()) throw const AutoFillRequestInvalidated();
    _validate();
  }

  /// Refuses an account that already has a passkey, then lists the Vaults by
  /// their encrypted names, opened locally.
  Future<List<Map<String, Object?>>> candidates() async {
    try {
      _validate();
      if (_busy || _selections.isNotEmpty) {
        throw const AutoFillRequestInvalidated();
      }
      _busy = true;
      await _validateSource();
      if (await _registrations.duplicate(
            request: request.registration,
            vaultIds: _vaultIds,
            memberPrivateKey: _privateKey,
            validateRequest: _validate,
          ) !=
          null) {
        throw const PasskeyRegistrationException(
          PasskeyRegistrationFailure.duplicate,
        );
      }
      final vaults = <({String id, String name, bool isDefault})>[];
      for (final vaultId in _vaultIds) {
        final json = await _client.getEncryptedVault(vaultId);
        _validate();
        final authority = MemberKeyAuthority.of(_privateKey);
        final opened = await _vaultCrypto.openVaultProjection(
          json: json,
          memberPrivateKey: _privateKey,
          memberKeyVersion: authority.keyVersion,
          organizationId: authority.organizationId,
          vaultId: vaultId,
        );
        try {
          vaults.add((
            id: vaultId,
            name: opened.metadata.name,
            isDefault: json['isDefault'] == true,
          ));
        } finally {
          opened.dispose();
        }
      }
      await _validateSource();
      final preferred = _registrations.defaultVaultIdFor(
        request: request.registration,
        vaults: [
          for (final vault in vaults)
            (id: vault.id, isDefault: vault.isDefault),
        ],
      );
      vaults.sort(
        (a, b) => a.id == preferred
            ? -1
            : b.id == preferred
            ? 1
            : a.name.compareTo(b.name),
      );
      final rows = <Map<String, Object?>>[];
      for (var index = 0; index < vaults.length; index++) {
        final id = '${request.id}/$index';
        _selections[id] = vaults[index].id;
        rows.add({
          'selectionId': id,
          'label': vaults[index].name,
          'username': request.registration.username,
          'domains': [request.registration.rpId],
        });
      }
      return rows;
    } catch (_) {
      close();
      rethrow;
    } finally {
      _busy = false;
    }
  }

  Future<void> select({required String selectionId}) async {
    try {
      _validate();
      final vaultId = _selections[selectionId];
      if (_busy || vaultId == null) throw const AutoFillRequestInvalidated();
      _busy = true;
      await _validateSource();
      final registration = await _registrations.register(
        request: request.registration,
        vaultId: vaultId,
        vaultIds: _vaultIds,
        memberPrivateKey: _privateKey,
        validateRequest: _validate,
        isOperationCurrent: () => !_closed && !request.expired,
      );
      await _validateSource();
      final authority = MemberKeyAuthority.of(_privateKey);
      await _completeNative({
        'requestId': request.id,
        'selectionId': selectionId,
        'organizationId': authority.organizationId,
        'credentialId': registration.credentialId,
        'attestationObject': registration.attestationObject,
      });
    } finally {
      close();
    }
  }

  /// Stores over the provider's narrow routes; resolves only once the server
  /// accepted the Entry.
  Future<EntryEntity> _store({
    required String vaultId,
    required MemberSecret secret,
    required core.SecretKeyHandle memberPrivateKey,
    bool Function()? isOperationCurrent,
    Future<bool> Function()? validateOperation,
  }) async {
    void requireCurrent() {
      _validate();
      if (!identical(memberPrivateKey, _privateKey)) {
        throw const AutoFillRequestInvalidated();
      }
    }

    requireCurrent();
    final vault = await _client.getEncryptedVault(vaultId);
    requireCurrent();
    final entryId = await _client.issueCreationChallenge(vaultId);
    requireCurrent();
    final body = await sealCanonicalCreate(
      vaultCrypto: _vaultCrypto,
      entryCrypto: _entryCrypto,
      vaultJson: vault,
      vaultId: vaultId,
      entryId: entryId,
      secret: secret,
      type: EntryType.passkey,
      memberPrivateKey: memberPrivateKey,
      requireCurrent: requireCurrent,
    );
    await _validateSource();
    await _client.createPasskeyEntry(vaultId, body);
    final now = DateTime.now().toUtc();
    return EntryEntity(
      id: entryId,
      vaultId: vaultId,
      label: secret.memberLabel,
      type: EntryType.passkey,
      createdAt: now,
      updatedAt: now,
    );
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _expiry?.cancel();
    _selections.clear();
    _client.close();
    _clearRuntime();
  }
}
