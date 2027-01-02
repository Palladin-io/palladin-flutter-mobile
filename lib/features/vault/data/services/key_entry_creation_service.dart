import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:dio/dio.dart';

import '../../../../core/crypto/vault_session_store.dart';
import '../../../autofill/data/autofill_mutation_notifier.dart';
import '../../domain/entities/entry_entity.dart';
import '../../domain/entities/sign_in_method.dart';
import '../../domain/entities/vault_plaintext.dart';
import '../../domain/exceptions/entry_exceptions.dart';
import '../datasources/entry_remote_datasource.dart';
import '../datasources/vault_remote_datasource.dart';
import '../models/entry_v2_contracts.dart';
import 'entry_v2_crypto_service.dart';
import 'grant_totp_source.dart';
import 'new_entry_field_access.dart';
import 'vault_crypto_service.dart';
import '../../../../core/url/credential_host.dart';
import '../../../../core/crypto/member_key_authority.dart';

/// Canonical Entry creation used by the Add Entry flow; the offline design
/// preview substitutes an in-memory fixture.
abstract interface class CanonicalEntryCreator {
  Future<EntryEntity> create({
    required String vaultId,
    required String label,
    required String description,
    required String icon,
    required Map<String, dynamic> content,
    required core.SecretKeyHandle memberPrivateKey,
    bool discoverDescription = false,
  });

  Future<EntryEntity> createCredential({
    required String vaultId,
    required String label,
    required String description,
    required String icon,
    required Map<String, dynamic> content,
    required core.SecretKeyHandle memberPrivateKey,
    required bool exposeUsername,
    required bool exposeDomain,
    bool discoverDescription = false,
    Map<String, bool> signInDiscovery = const {},
  });

  Future<EntryEntity> createScript({
    required String vaultId,
    required String label,
    required String description,
    required String icon,
    required Map<String, dynamic> content,
    required core.SecretKeyHandle memberPrivateKey,
    bool discoverDescription = false,
  });

  Future<EntryEntity> createCreditCard({
    required String vaultId,
    required String label,
    required String description,
    required String icon,
    required Map<String, dynamic> content,
    required core.SecretKeyHandle memberPrivateKey,
    bool discoverDescription = false,
  });

  Future<EntryEntity> createBankAccount({
    required String vaultId,
    required String label,
    required String description,
    required String icon,
    required Map<String, dynamic> content,
    required core.SecretKeyHandle memberPrivateKey,
  });
}

/// Creates one canonical Key revision without exposing plaintext to the server.
final class KeyEntryCreationService implements CanonicalEntryCreator {
  KeyEntryCreationService({
    required this._sessions,
    required this._entries,
    required this._vaults,
    required this._vaultCrypto,
    required this._entryCrypto,
    required this._autoFillMutationNotifier,
  });

  final VaultSessionStore _sessions;
  final EntryRemoteDatasource _entries;
  final VaultRemoteDatasource _vaults;
  final VaultCryptoService _vaultCrypto;
  final EntryV2CryptoService _entryCrypto;
  final AutoFillMutationNotifier _autoFillMutationNotifier;

  @override
  Future<EntryEntity> create({
    required String vaultId,
    required String label,
    required String description,
    required String icon,
    required Map<String, dynamic> content,
    required core.SecretKeyHandle memberPrivateKey,
    bool discoverDescription = false,
  }) => _create(
    vaultId: vaultId,
    label: label,
    description: description,
    icon: icon,
    content: content,
    memberPrivateKey: memberPrivateKey,
    type: EntryType.key,
    exposeUsername: false,
    exposeDomain: false,
    discoverDescription: discoverDescription,
  );

  @override
  Future<EntryEntity> createCredential({
    required String vaultId,
    required String label,
    required String description,
    required String icon,
    required Map<String, dynamic> content,
    required core.SecretKeyHandle memberPrivateKey,
    required bool exposeUsername,
    required bool exposeDomain,
    bool discoverDescription = false,
    Map<String, bool> signInDiscovery = const {},
    bool Function()? isOperationCurrent,
    Future<bool> Function()? validateOperation,
  }) => _create(
    vaultId: vaultId,
    label: label,
    description: description,
    icon: icon,
    content: content,
    memberPrivateKey: memberPrivateKey,
    type: EntryType.credential,
    signInDiscovery: signInDiscovery,
    exposeUsername: exposeUsername,
    exposeDomain: exposeDomain,
    discoverDescription: discoverDescription,
    isOperationCurrent: isOperationCurrent,
    validateOperation: validateOperation,
  );

  @override
  Future<EntryEntity> createScript({
    required String vaultId,
    required String label,
    required String description,
    required String icon,
    required Map<String, dynamic> content,
    required core.SecretKeyHandle memberPrivateKey,
    bool discoverDescription = false,
  }) => _create(
    vaultId: vaultId,
    label: label,
    description: description,
    icon: icon,
    content: content,
    memberPrivateKey: memberPrivateKey,
    type: EntryType.script,
    exposeUsername: false,
    exposeDomain: false,
    discoverDescription: discoverDescription,
  );

  @override
  Future<EntryEntity> createCreditCard({
    required String vaultId,
    required String label,
    required String description,
    required String icon,
    required Map<String, dynamic> content,
    required core.SecretKeyHandle memberPrivateKey,
    bool discoverDescription = false,
  }) => _create(
    vaultId: vaultId,
    label: label,
    description: description,
    icon: icon,
    content: content,
    memberPrivateKey: memberPrivateKey,
    type: EntryType.creditCard,
    exposeUsername: false,
    exposeDomain: false,
    discoverDescription: discoverDescription,
  );

  @override
  Future<EntryEntity> createBankAccount({
    required String vaultId,
    required String label,
    required String description,
    required String icon,
    required Map<String, dynamic> content,
    required core.SecretKeyHandle memberPrivateKey,
  }) => _create(
    vaultId: vaultId,
    label: label,
    description: description,
    icon: icon,
    content: content,
    memberPrivateKey: memberPrivateKey,
    type: EntryType.bankAccount,
    exposeUsername: false,
    exposeDomain: false,
    discoverDescription: false,
  );

  /// Stores a passkey a provider registration produced through the shared
  /// core. The Entry must be stored before the service gets its credential.
  Future<EntryEntity> createPasskey({
    required String vaultId,
    required MemberSecret secret,
    required core.SecretKeyHandle memberPrivateKey,
    bool Function()? isOperationCurrent,
    Future<bool> Function()? validateOperation,
  }) {
    if (secret.entryType != VaultEntryType.passkey) {
      throw const FormatException('Entry content type mismatch');
    }
    return _create(
      vaultId: vaultId,
      label: secret.memberLabel,
      description: '',
      icon: '',
      content: const {},
      memberPrivateKey: memberPrivateKey,
      type: EntryType.passkey,
      exposeUsername: false,
      exposeDomain: false,
      discoverDescription: false,
      passkeySecret: secret,
      isOperationCurrent: isOperationCurrent,
      validateOperation: validateOperation,
    );
  }

  Future<EntryEntity> _create({
    required String vaultId,
    required String label,
    required String description,
    required String icon,
    required Map<String, dynamic> content,
    required core.SecretKeyHandle memberPrivateKey,
    required EntryType type,
    required bool exposeUsername,
    required bool exposeDomain,
    required bool discoverDescription,
    Map<String, bool> signInDiscovery = const {},
    MemberSecret? passkeySecret,
    bool Function()? isOperationCurrent,
    Future<bool> Function()? validateOperation,
  }) async {
    final generation = _sessions.memberKeySessionGeneration;
    bool isSessionCurrent() =>
        generation == _sessions.memberKeySessionGeneration &&
        (isOperationCurrent?.call() ?? true);
    void requireSession() {
      if (!isSessionCurrent()) throw StateError('Unlock session changed');
    }

    requireSession();
    if (passkeySecret == null) _validateContent(type, content, vaultId);
    final sessionPrivateKey = _sessions.memberPrivateKey();
    if (!identical(sessionPrivateKey, memberPrivateKey)) {
      throw StateError('Unlock session changed');
    }
    final vault = await _vaults.getEncryptedVault(vaultId);
    requireSession();
    final entryId = await _entries.issueCreationChallenge(vaultId);
    requireSession();
    final secret =
        passkeySecret ??
        _memberSecret(
          type,
          label,
          description,
          icon,
          content,
          signInDiscovery: signInDiscovery,
          exposeUsername: exposeUsername,
          exposeDomain: exposeDomain,
          discoverDescription: discoverDescription,
        );
    final request = await sealCanonicalCreate(
      vaultCrypto: _vaultCrypto,
      entryCrypto: _entryCrypto,
      vaultJson: vault,
      vaultId: vaultId,
      entryId: entryId,
      secret: secret,
      type: type,
      memberPrivateKey: sessionPrivateKey,
      requireCurrent: requireSession,
    );
    await _commitCanonicalCreate(
      vaultId,
      request,
      isSessionCurrent,
      validateOperation,
    );
    requireSession();
    final now = DateTime.now().toUtc();
    return EntryEntity(
      id: entryId,
      vaultId: vaultId,
      label: label,
      description: description.isEmpty ? null : description,
      icon: icon.isEmpty ? null : icon,
      type: type,
      createdAt: now,
      updatedAt: now,
    );
  }

  Future<void> _commitCanonicalCreate(
    String vaultId,
    Map<String, dynamic> request,
    bool Function() isSessionCurrent,
    Future<bool> Function()? validateOperation,
  ) async {
    // Clear the old provider cache before the server can advance the Entry.
    // If both attempts fail without an HTTP response, the outcome is
    // ambiguous and AutoFill intentionally remains empty until the next
    // authoritative synchronization.
    late final AutoFillMutationLease mutation;
    try {
      mutation = await _autoFillMutationNotifier.beginMutation();
    } catch (_) {
      // The remote transition has not started. Preserve the typed retryable
      // contract used by CreateEntryCubit without exposing platform details.
      throw const EntryException(EntryErrorKind.networkError);
    }
    for (var attempt = 0; attempt < 2; attempt += 1) {
      try {
        if (!isSessionCurrent()) throw StateError('Unlock session changed');
        if (validateOperation != null && !await validateOperation()) {
          throw StateError('Save request changed');
        }
        if (!isSessionCurrent()) throw StateError('Unlock session changed');
        await _entries.createCanonicalEntry(
          vaultId,
          request,
          isSessionCurrent: isSessionCurrent,
          canDispatch: validateOperation,
        );
        await mutation.complete();
        return;
      } on DioException catch (error) {
        if (CancelToken.isCancel(error)) {
          await mutation.leaveAmbiguous();
          rethrow;
        }
        if (error.response != null) {
          // A concrete HTTP rejection did not leave an ambiguous mutation.
          await mutation.complete();
          rethrow;
        }
        if (attempt == 1) {
          await mutation.leaveAmbiguous();
          rethrow;
        }
        // Retry the byte-identical immutable transition. The backend
        // recognizes an exact-create retry after a lost 201 response.
      } catch (_) {
        await mutation.leaveAmbiguous();
        rethrow;
      }
    }
  }

  MemberSecret _memberSecret(
    EntryType type,
    String label,
    String description,
    String icon,
    Map<String, dynamic> raw, {
    required bool exposeUsername,
    required bool exposeDomain,
    required bool discoverDescription,
    Map<String, bool> signInDiscovery = const {},
  }) {
    final custom = (raw['fields'] as List? ?? const [])
        .whereType<Map>()
        .map(
          (field) => VaultCustomField(
            id: field['id'] as String,
            label: field['label'] as String? ?? '',
            kind: field['type'] as String,
            value: field['value'],
          ),
        )
        .toList(growable: false);
    final content = switch (type) {
      EntryType.key => KeySecretContent(
        value: raw['value'] as String,
        url: raw['url'] as String?,
        notes: raw['notes'] as String?,
        customFields: custom,
      ),
      EntryType.credential => CredentialSecretContent(
        username: raw['username'] as String,
        password: raw['password'] as String,
        url: raw['url'] as String?,
        urlDomain: _domain(raw['url'] as String? ?? ''),
        totp: null,
        notes: raw['notes'] as String?,
        customFields: custom,
      ),
      EntryType.script => ScriptSecretContent(
        source: raw['script'] as String,
        interpreter: raw['interpreter'] as String,
        refs: (raw['refs'] as List)
            .map((value) => Map<String, Object?>.from(value as Map))
            .toList(),
        execution: raw['execution'] is Map
            ? Map<String, Object?>.from(raw['execution'] as Map)
            : null,
        notes: raw['notes'] as String?,
        customFields: custom,
      ),
      EntryType.creditCard => CreditCardSecretContent(
        cardholderName: raw['cardholderName'] as String,
        cardNumber: raw['cardNumber'] as String,
        cvv: raw['cvv'] as String?,
        expiryMonth: raw['expiryMonth'] as String,
        expiryYear: raw['expiryYear'] as String,
        billingAddress: raw['billingAddress'] as String?,
        notes: raw['notes'] as String?,
        customFields: custom,
      ),
      EntryType.bankAccount => BankAccountSecretContent(
        iban: raw['iban'] as String,
        accountHolder: raw['accountHolder'] as String?,
        bankName: raw['bankName'] as String?,
        bic: raw['bic'] as String?,
        notes: raw['notes'] as String?,
        customFields: custom,
      ),
      // A passkey comes from a registration or an import, never from a form.
      EntryType.passkey || EntryType.unsupported => throw const FormatException(
        'Unsupported Entry type',
      ),
    };
    final fields = newEntryFieldAccess(
      VaultEntryType.values[type.index],
      content,
      discoverDescription: discoverDescription,
      exposeUsername: exposeUsername,
      exposeDomain: exposeDomain,
      discoverableCustomFieldIds: {
        for (final field
            in (raw['fields'] as List? ?? const []).whereType<Map>())
          if (field['agentVisible'] == true) 'custom:${field['id']}',
      },
    );
    for (final field in custom) {
      if (field.kind == SignInMethodField.collectionType &&
          SignInMethodField.allowsDiscovery(
            credential: type == EntryType.credential,
            value: field.value,
          )) {
        fields[field.fieldId] = signInDiscovery[field.id] == true
            ? AgentFieldAccess.discovery
            : AgentFieldAccess.never;
      }
    }
    final discoverable = type != EntryType.bankAccount;
    return MemberSecret(
      entryType: VaultEntryType.values[type.index],
      memberLabel: label,
      agentLabel: discoverable ? label : null,
      description: description.isEmpty ? null : description,
      icon: VaultPlaintextIcon.fromReference(icon),
      color: null,
      discoverable: discoverable,
      content: content,
      agentFieldAccess: fields,
    );
  }

  void _validateContent(
    EntryType type,
    Map<String, dynamic> content,
    String vaultId,
  ) {
    final acceptedType = switch (type) {
      EntryType.key => const {0, 'KEY'},
      EntryType.credential => const {1, 'CREDENTIAL'},
      EntryType.script => const {2, 'SCRIPT'},
      EntryType.creditCard => const {3, 'CREDIT_CARD'},
      EntryType.bankAccount => const {7, 'BANK_ACCOUNT'},
      EntryType.passkey || EntryType.unsupported => const <Object>{},
    };
    if (!acceptedType.contains(content['type'])) {
      throw const FormatException('Entry content type mismatch');
    }
    if (type == EntryType.credential &&
        (content['username'] is! String || content['password'] is! String)) {
      throw const FormatException('Malformed Credential content');
    }
    if (type == EntryType.creditCard &&
        (content['cardholderName'] is! String ||
            content['cardNumber'] is! String ||
            content['expiryMonth'] is! String ||
            content['expiryYear'] is! String)) {
      throw const FormatException('Malformed Credit Card content');
    }
    if (type == EntryType.bankAccount && content['iban'] is! String) {
      throw const FormatException('Malformed bank account content');
    }
    if (type == EntryType.creditCard) {
      CreditCardPayload.rejectRetiredDedicatedFields(content);
    }
    if (type == EntryType.script) {
      if (content['script'] is! String ||
          (content['script'] as String).trim().isEmpty ||
          content['interpreter'] is! String ||
          content['refs'] is! List) {
        throw const FormatException('Malformed Script content');
      }
      if ((content['refs'] as List).length > 64) {
        throw const FormatException('Too many Script references');
      }
      final execution = content['execution'];
      if (execution is! Map) {
        throw const FormatException('Missing Script execution metadata');
      }
      ScriptExecutionMetadata.fromJson(Map<String, dynamic>.from(execution));
      final environments = <String>{};
      for (final value in content['refs'] as List) {
        if (value is! Map ||
            value['env'] is! String ||
            value['entryId'] is! String ||
            value['fieldId'] is! String ||
            !isScriptReferenceFieldId(value['fieldId'] as String) ||
            (value['vaultId'] != null && value['vaultId'] != vaultId)) {
          throw const FormatException('Invalid Script reference scope');
        }
        final env = value['env'] as String;
        if (!isAllowedScriptReferenceEnvironment(env) ||
            !environments.add(env.toUpperCase())) {
          throw const FormatException('Invalid Script reference');
        }
      }
    }
    final fields = content['fields'];
    if (fields is List) {
      for (final field in fields) {
        if (field is! Map) throw const FormatException('Malformed field');
        if (field['type'] == 'totp') _validateTotp(field['value']);
      }
    } else if (fields != null) {
      throw const FormatException('Malformed fields');
    }
  }

  /// Accepts an otpauth URI or a native configuration map. A map must satisfy
  /// the Grant payload v2 TOTP contract, so a saved Entry stays grantable.
  void _validateTotp(Object? value) {
    if (value is String) return;
    if (value is! Map) throw const FormatException('Malformed TOTP');
    try {
      GrantTotpSource.fromMemberValue(value);
    } on FormatException {
      throw const FormatException('Malformed TOTP');
    }
  }

  String? _domain(String raw) => boundaryCredentialHost(raw);
}

/// Opens the Vault key from its encrypted projection and seals one new
/// canonical Entry revision for the server-issued [entryId]. Shared by the app
/// and the iOS Credential Provider, which reach the same contract over
/// different authenticated routes.
Future<Map<String, dynamic>> sealCanonicalCreate({
  required VaultCryptoService vaultCrypto,
  required EntryV2CryptoService entryCrypto,
  required Map<String, dynamic> vaultJson,
  required String vaultId,
  required String entryId,
  required MemberSecret secret,
  required EntryType type,
  required core.SecretKeyHandle memberPrivateKey,
  required void Function() requireCurrent,
}) async {
  final authority = MemberKeyAuthority.of(memberPrivateKey);
  final opened = await vaultCrypto.openVaultProjection(
    json: vaultJson,
    memberPrivateKey: memberPrivateKey,
    memberKeyVersion: authority.keyVersion,
    organizationId: authority.organizationId,
    vaultId: vaultId,
  );
  try {
    requireCurrent();
    final discoveryKey = opened.vaultDiscoveryKey;
    if (discoveryKey == null) {
      throw const FormatException('Vault discovery key is missing');
    }
    final envelopes = await entryCrypto.seal(
      organizationId: opened.organizationId,
      vaultId: opened.vaultId,
      entryId: entryId,
      revision: 1,
      vaultKeyVersion: opened.epoch.vaultKeyVersion,
      vdkVersion: opened.epoch.vdkVersion,
      memberKeyGeneration: opened.memberKeyGeneration,
      operation: 1,
      secret: secret,
      vaultKey: opened.vaultKey,
      vaultDiscoveryKey: discoveryKey,
    );
    requireCurrent();
    return CreateEntryV2Request(
      vaultId: vaultId,
      entryId: entryId,
      envelopes: envelopes,
      deliveryPolicy: type.deliveryPolicyWire(),
    ).toJson();
  } finally {
    opened.dispose();
  }
}
