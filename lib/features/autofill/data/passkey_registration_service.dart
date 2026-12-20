import 'dart:convert';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../vault/data/services/member_sync_service.dart';
import '../../vault/domain/entities/entry_entity.dart';
import '../../vault/domain/entities/member_index_entry.dart';
import '../../vault/domain/entities/vault_entity.dart';
import '../../vault/domain/entities/vault_plaintext.dart';
import '../domain/autofill_domain.dart';
import 'passkey_credential_source.dart';

/// A WebAuthn registration whose rpId the native request owner has already
/// authorized for the calling origin. `userHandle` and credential IDs are
/// base64url.
final class PasskeyRegistrationRequest {
  const PasskeyRegistrationRequest({
    required this.rpId,
    required this.rpName,
    required this.userHandle,
    required this.username,
    required this.userDisplayName,
    required this.algorithms,
    required this.excludeCredentials,
  });
  final String rpId;
  final String rpName;
  final String userHandle;
  final String username;
  final String userDisplayName;

  /// COSE identifiers of the service's `public-key` parameters, in order.
  final List<int> algorithms;
  final Set<String> excludeCredentials;

  /// The Entry name: the service's own name, else its rpId.
  String get label => rpName.trim().isEmpty ? rpId : rpName.trim();
}

/// The attestation the service receives after the Entry is stored.
final class PasskeyRegistration {
  const PasskeyRegistration({
    required this.vaultId,
    required this.entryId,
    required this.credentialId,
    required this.attestationObject,
    required this.authenticatorData,
    required this.publicKey,
    required this.publicKeyAlgorithm,
  });
  final String vaultId;
  final String entryId;
  final String credentialId;
  final String attestationObject;
  final String authenticatorData;
  final String publicKey;
  final int publicKeyAlgorithm;

  Map<String, Object?> toJson() => {
    'credentialId': credentialId,
    'attestationObject': attestationObject,
    'authenticatorData': authenticatorData,
    'publicKey': publicKey,
    'publicKeyAlgorithm': publicKeyAlgorithm,
  };
}

/// `KeyEntryCreationService.createPasskey`: resolves only once stored.
typedef StorePasskeyEntry = Future<EntryEntity> Function({
  required String vaultId,
  required MemberSecret secret,
  required core.SecretKeyHandle memberPrivateKey,
  bool Function()? isOperationCurrent,
  Future<bool> Function()? validateOperation,
});

enum PasskeyRegistrationFailure { duplicate, unsupportedAlgorithm, invalid }

final class PasskeyRegistrationException implements Exception {
  const PasskeyRegistrationException(this.kind);
  final PasskeyRegistrationFailure kind;
}

/// Saves a passkey a service registers, with the same semantics as the
/// browser extension: one Entry per account, default Vault from the account's
/// login, then the last Vault used this session, then the default Vault.
class PasskeyRegistrationService {
  PasskeyRegistrationService({
    required this._memberIndex,
    required this._passkeys,
    required this._store,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;
  final MemberIndexReader _memberIndex;
  final PasskeyCredentialSource _passkeys;
  final StorePasskeyEntry _store;
  final DateTime Function() _now;

  /// Memory only, cleared on lock: the Vault the last passkey went to.
  String? _lastVaultId;

  // The vector policy of the crypto contract: the runtime uses a passkey, an
  // agent never reads it.
  static const _agentFieldAccess = {
    'memberLabel': AgentFieldAccess.never,
    'agentLabel': AgentFieldAccess.discovery,
    'description': AgentFieldAccess.never,
    'icon': AgentFieldAccess.never,
    'color': AgentFieldAccess.never,
    'entryType': AgentFieldAccess.discovery,
    'passkey.credentialId': AgentFieldAccess.onGrantRuntime,
    'passkey.rpId': AgentFieldAccess.discovery,
    'passkey.rpName': AgentFieldAccess.onGrantRuntime,
    'passkey.userHandle': AgentFieldAccess.onGrantRuntime,
    'passkey.username': AgentFieldAccess.discovery,
    'passkey.userDisplayName': AgentFieldAccess.onGrantRuntime,
    'passkey.algorithm': AgentFieldAccess.onGrantRuntime,
    'passkey.privateKey': AgentFieldAccess.onGrantRuntime,
    'passkey.createdAt': AgentFieldAccess.onGrantRuntime,
    'notes': AgentFieldAccess.never,
  };

  void clear() => _lastVaultId = null;

  /// The Vault preselected in the save screen. Reads metadata only.
  String? defaultVaultId({
    required PasskeyRegistrationRequest request,
    required List<VaultEntity> vaults,
  }) => defaultVaultIdFor(
    request: request,
    vaults: [
      for (final vault in vaults) (id: vault.id, isDefault: vault.isDefault),
    ],
  );

  /// [defaultVaultId] over plain Vault choices, for the iOS provider that
  /// opens Vault metadata itself.
  String? defaultVaultIdFor({
    required PasskeyRegistrationRequest request,
    required List<({String id, bool isDefault})> vaults,
  }) {
    if (vaults.isEmpty) return null;
    final ids = {for (final vault in vaults) vault.id};
    return accountLogin(request: request, vaultIds: ids)?.vaultId ??
        (ids.contains(_lastVaultId) ? _lastVaultId : null) ??
        vaults.where((vault) => vault.isDefault).firstOrNull?.id ??
        vaults.first.id;
  }

  /// The login Entry of the same account on the rpId or a host below it.
  ({String vaultId, String entryId})? accountLogin({
    required PasskeyRegistrationRequest request,
    required Iterable<String> vaultIds,
  }) {
    final account = request.username.trim().toLowerCase();
    if (account.isEmpty) return null;
    final logins = <({String vaultId, MemberIndexEntry entry})>[];
    for (final vaultId in vaultIds) {
      for (final entry in _memberIndex.entries(vaultId)) {
        if (entry.corrupt ||
            entry.state != MemberEntryState.active ||
            entry.entryType != EntryType.credential.toWire() ||
            entry.username?.trim().toLowerCase() != account ||
            !entry.autofillDomains
                .map(normalizeAutoFillDomain)
                .whereType<String>()
                .any(
                  (host) =>
                      host == request.rpId || host.endsWith('.${request.rpId}'),
                )) {
          continue;
        }
        logins.add((vaultId: vaultId, entry: entry));
      }
    }
    logins.sort((a, b) => a.entry.memberLabel.compareTo(b.entry.memberLabel));
    final login = logins.firstOrNull;
    return login == null
        ? null
        : (vaultId: login.vaultId, entryId: login.entry.entryId);
  }

  /// The passkey this account already has, if any; registering is refused.
  Future<PasskeyCandidate?> duplicate({
    required PasskeyRegistrationRequest request,
    required Iterable<String> vaultIds,
    required core.SecretKeyHandle memberPrivateKey,
    required void Function() validateRequest,
  }) => _passkeys.duplicate(
    vaultIds: vaultIds,
    rpId: request.rpId,
    userHandle: request.userHandle,
    excludeCredentials: request.excludeCredentials,
    memberPrivateKey: memberPrivateKey,
    validateRequest: validateRequest,
  );

  /// Creates the key in the shared core and stores the Entry. Returns the
  /// attestation only after the Entry is durably stored; on any failure the
  /// service must not receive a credential.
  Future<PasskeyRegistration> register({
    required PasskeyRegistrationRequest request,
    required String vaultId,
    required Iterable<String> vaultIds,
    required core.SecretKeyHandle memberPrivateKey,
    required void Function() validateRequest,
    bool Function()? isOperationCurrent,
    Future<bool> Function()? validateOperation,
  }) async {
    if (await duplicate(
          request: request,
          vaultIds: vaultIds,
          memberPrivateKey: memberPrivateKey,
          validateRequest: validateRequest,
        ) !=
        null) {
      throw const PasskeyRegistrationException(
        PasskeyRegistrationFailure.duplicate,
      );
    }
    validateRequest();
    Map<String, dynamic>? created;
    Map<String, Object?>? values;
    try {
      try {
        created = jsonDecode(
          core.passkeyCreate(
            inputJson: jsonEncode({
              'rpId': request.rpId,
              'rpName': request.rpName.isEmpty ? null : request.rpName,
              'userHandle': request.userHandle,
              'username': request.username,
              'userDisplayName': request.userDisplayName.isEmpty
                  ? null
                  : request.userDisplayName,
              'algorithms': request.algorithms,
              'createdAt': _now().toUtc().toIso8601String(),
            }),
          ),
        ) as Map<String, dynamic>;
      } on core.PalladinCryptoException catch (error) {
        throw PasskeyRegistrationException(
          error.message == 'unsupported-algorithm'
              ? PasskeyRegistrationFailure.unsupportedAlgorithm
              : PasskeyRegistrationFailure.invalid,
        );
      }
      final content = created['content'] as Map<String, dynamic>;
      values = Map<String, Object?>.of(content)..remove('customFields');
      final secret = MemberSecret(
        entryType: VaultEntryType.passkey,
        memberLabel: request.label,
        agentLabel: request.label,
        description: null,
        icon: null,
        color: null,
        discoverable: true,
        content: PasskeySecretContent(values: values, customFields: const []),
        agentFieldAccess: _agentFieldAccess,
      );
      final entry = await _store(
        vaultId: vaultId,
        secret: secret,
        memberPrivateKey: memberPrivateKey,
        isOperationCurrent: isOperationCurrent,
        validateOperation: validateOperation,
      );
      _lastVaultId = vaultId;
      return PasskeyRegistration(
        vaultId: vaultId,
        entryId: entry.id,
        credentialId: content['credentialId'] as String,
        attestationObject: created['attestationObject'] as String,
        authenticatorData: created['authenticatorData'] as String,
        publicKey: created['publicKey'] as String,
        publicKeyAlgorithm: created['publicKeyAlgorithm'] as int,
      );
    } finally {
      values?.clear();
      (created?['content'] as Map?)?.clear();
      created?.clear();
    }
  }
}
