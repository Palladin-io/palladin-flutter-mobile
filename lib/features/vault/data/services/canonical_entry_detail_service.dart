import 'dart:convert';
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:dio/dio.dart';

import '../../../../core/crypto/envelope/envelope_contract.dart';
import '../../../../core/crypto/key_wrapper/key_wrapper.dart' show WrapperSuite;
import '../../../approval/data/services/script_execution_package_service.dart';

import '../../../autofill/data/autofill_mutation_notifier.dart';
import '../../../autofill/domain/autofill_entry_coordinate.dart';
import '../../domain/entities/totp_config.dart';
import '../../domain/entities/entry_entity.dart';
import '../../domain/entities/agent_visibility_policy.dart'
    hide AgentFieldAccess;
import '../../domain/entities/agent_visibility_policy.dart'
    as visibility
    show AgentFieldAccess;
import '../../domain/entities/member_index_entry.dart';
import '../../domain/entities/vault_plaintext.dart';
import '../../../grants/data/datasources/grants_remote_datasource.dart';
import '../../../grants/data/models/grant_model.dart';
import '../../../grants/domain/entities/grant.dart';
import '../datasources/entry_remote_datasource.dart';
import '../datasources/vault_remote_datasource.dart';
import '../models/entry_v2_contracts.dart';
import '../models/vault_signing_key_migration.dart';
import 'vault_protocol/vault_protocol_aad.dart';
import 'vault_protocol/vault_protocol_bytes.dart';
import 'vault_protocol/vault_protocol_envelope_service.dart';
import 'vault_protocol/vault_protocol_kdf.dart';
import 'vault_protocol/vault_protocol_signature_service.dart';
import 'vault_protocol/vault_signing_key.dart';
import 'vault_signing_key_migration_service.dart';
import '../../../../core/crypto/signature/signature_suite.dart'
    show SignatureSuiteIds;
import 'vault_rotation_crypto_service.dart';
import 'agent_visibility_projector.dart';
import 'entry_revision_floors.dart';
import 'entry_v2_crypto_service.dart';
import 'vault_crypto_service.dart';
import 'vault_plaintext_codec.dart';
import '../../../../core/url/credential_host.dart';
import '../../../../core/crypto/member_key_authority.dart';

enum CanonicalEntryDetailError {
  conflict,
  corrupt,
  forbidden,
  notFound,
  network,

  /// A read-only Entry in the pre-canonical envelope format.
  legacyFormat,

  /// Older than a revision this device has opened; it is not sealed again.
  behind,
}

/// A fully prepared canonical Entry update: the regular update body plus the
/// plaintext and coordinates of the next revision, for a caller that commits
/// it through another endpoint together with dependent material.
final class CanonicalPreparedUpdate {
  const CanonicalPreparedUpdate({
    required this.body,
    required this.secret,
    required this.organizationId,
    required this.revision,
    required this.memberKeyGeneration,
  });

  final Map<String, dynamic> body;
  final MemberSecret secret;
  final String organizationId;
  final int revision;
  final int memberKeyGeneration;
}

/// Commits a [CanonicalPreparedUpdate]; accepted statuses match the regular
/// Entry update (200, 400, 409).
typedef CanonicalUpdateCommitter =
    Future<Response<Map<String, dynamic>>> Function(
      CanonicalPreparedUpdate update,
    );

/// Sequential canonical decrypt session used only by local export.
class CanonicalEntryExportSession {
  CanonicalEntryExportSession._({
    required this._owner,
    required this.vaultId,
    required this.organizationId,
    required this.memberKeyGeneration,
    required core.SecretKeyHandle this._vaultKey,
  });

  final CanonicalEntryDetailService _owner;
  final String vaultId;
  final String organizationId;
  final int memberKeyGeneration;
  core.SecretKeyHandle? _vaultKey;

  Future<CanonicalEntrySnapshot> revealCurrent(
    MemberIndexEntry expected,
  ) async {
    final key = _vaultKey;
    if (key == null) throw StateError('Export session is closed');
    try {
      final entry = await _owner._entries.getCanonicalEntry(
        vaultId,
        expected.entryId,
      );
      if (entry['id'] != expected.entryId ||
          entry['vaultId'] != vaultId ||
          entry['organizationId'] != organizationId ||
          entry['currentRevision'] != expected.revision) {
        throw const FormatException('Entry head scope mismatch');
      }
      return await _open(
        entry: entry,
        wrapper: _owner._map(entry, 'entryKey'),
        secret: _owner._map(entry, 'memberSecret'),
        revision: expected.revision,
      );
    } on DioException catch (error) {
      throw CanonicalEntryDetailException(_owner._classifyDio(error));
    } on FormatException {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    }
  }

  Future<CanonicalEntrySnapshot> revealHistory({
    required MemberIndexEntry expected,
    required Map<String, dynamic> historyItem,
  }) async {
    final key = _vaultKey;
    if (key == null) throw StateError('Export session is closed');
    try {
      final revision = historyItem['revision'];
      if (revision is! String) throw const FormatException('Missing revision');
      final wrapper = _owner._map(historyItem, 'entryKey');
      final secret = _owner._map(historyItem, 'memberSecret');
      for (final value in [wrapper, secret]) {
        if (value['organizationId'] != organizationId ||
            value['vaultId'] != vaultId ||
            value['entryId'] != expected.entryId) {
          throw const FormatException('Historical scope mismatch');
        }
      }
      return await _open(
        entry: <String, dynamic>{
          'id': expected.entryId,
          'vaultId': vaultId,
          'organizationId': organizationId,
        },
        wrapper: wrapper,
        secret: secret,
        revision: revision,
      );
    } on DioException catch (error) {
      throw CanonicalEntryDetailException(_owner._classifyDio(error));
    } on FormatException catch (error) {
      assert(() {
        throw StateError(error.message);
      }());
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    }
  }

  Future<CanonicalEntrySnapshot> _open({
    required Map<String, dynamic> entry,
    required Map<String, dynamic> wrapper,
    required Map<String, dynamic> secret,
    required String revision,
  }) async {
    final vaultKey = _vaultKey!;
    core.SecretKeyHandle? entryDek;
    core.SecretKeyHandle? secretKey;
    Uint8List? plaintext;
    try {
      if (_owner._entryV2 != null && wrapper['descriptor'] is Map) {
        _owner._validateCanonicalEnvelope(
          wrapper,
          entry,
          entry['id'] as String,
        );
        _owner._validateCanonicalEnvelope(
          secret,
          entry,
          entry['id'] as String,
          expectedRevision: revision,
        );
        final canonical = await _owner._entryV2.openMemberSecret(
          entryKey: wrapper,
          memberSecret: secret,
          vaultKey: vaultKey,
          organizationId: entry['organizationId'] as String,
          vaultId: entry['vaultId'] as String,
          entryId: entry['id'] as String,
        );
        final adapted = _owner.adaptCanonicalSecret(canonical);
        return CanonicalEntrySnapshot(
          entry: entry,
          secret: adapted,
          payload: Map<String, dynamic>.from(adapted['content'] as Map),
          canonicalSecret: canonical,
        );
      }
      final wrapperGeneration = _owner._int(wrapper, 'memberKeyGeneration');
      if (wrapperGeneration > memberKeyGeneration) {
        throw const FormatException('Entry key generation is from the future');
      }
      entryDek = await _owner._envelopes.decryptKey(
        profile: VaultAadProfile.entryKeyWrapper,
        envelope: wrapper,
        key: vaultKey,
        expected: VaultEnvelopeExpectations(
          aadContext: wrapper,
          minimumMemberKeyGeneration: wrapperGeneration,
        ),
        kind: 'entry-key',
      );
      final header = _owner._map(secret, 'header');
      if (secret['revision'] != revision ||
          header['memberKeyGeneration'] != wrapperGeneration ||
          header['keyVersion'] != wrapper['keyVersion']) {
        throw const FormatException('MemberSecret revision mismatch');
      }
      secretKey = deriveVaultProjectionKey(
        entryDek,
        VaultKdfContext(
          purpose: VaultKdfPurpose.memberSecret,
          resourceKind: 2,
          organizationId: organizationId,
          vaultId: vaultId,
          entryId: entry['id']! as String,
          keyVersion: _owner._int(header, 'keyVersion'),
          memberKeyGeneration: wrapperGeneration,
        ),
      );
      plaintext = await _owner._envelopes.decrypt(
        profile: VaultAadProfile.memberSecret,
        envelope: secret,
        key: secretKey,
        expected: VaultEnvelopeExpectations(
          aadContext: secret,
          minimumMemberKeyGeneration: wrapperGeneration,
        ),
      );
      final value = _owner._decodeCanonicalObject(plaintext);
      final payload = value['content'];
      if (value['schemaVersion'] != 1 || payload is! Map) {
        throw const FormatException('Malformed MemberSecret');
      }
      _owner._rejectRetiredCreditCardFields(
        entryType: value['entryType'],
        content: Map<String, dynamic>.from(payload),
      );
      return CanonicalEntrySnapshot(
        entry: entry,
        secret: value,
        payload: Map<String, dynamic>.from(payload),
      );
    } finally {
      _owner._dispose([entryDek, secretKey]);
      _owner._wipe([plaintext]);
    }
  }

  void close() {
    _vaultKey?.dispose();
    _vaultKey = null;
  }
}

final class CanonicalEntryDetailException implements Exception {
  const CanonicalEntryDetailException(this.kind);
  final CanonicalEntryDetailError kind;
}

final class CanonicalEntrySnapshot {
  const CanonicalEntrySnapshot({
    required this.entry,
    required this.payload,
    required this.secret,
    this.canonicalSecret,
  });
  final Map<String, dynamic> entry;
  final Map<String, dynamic> payload;
  final Map<String, dynamic> secret;

  /// The authenticated Vault protocol 2 MemberSecret; `null` for a read-only
  /// protocol 1 Entry, which cannot be granted to an Agent.
  final Map<String, dynamic>? canonicalSecret;

  void clear() {
    entry.clear();
    payload.clear();
    secret.clear();
    canonicalSecret?.clear();
  }
}

/// One Script reference target: its authenticated MemberSecret bytes, from
/// which the shared core projects only the referenced fields.
final class CanonicalScriptReference {
  CanonicalScriptReference({
    required this.entryId,
    required this.entryRevision,
    required this.encodedMemberSecret,
  });

  final String entryId;
  final String entryRevision;
  final Uint8List encodedMemberSecret;

  void clear() {
    encodedMemberSecret.fillRange(0, encodedMemberSecret.length, 0);
  }
}

abstract interface class EntryArchiveRestorer {
  Future<void> restoreArchived({
    required String vaultId,
    required MemberIndexEntry archived,
    required core.SecretKeyHandle memberPrivateKey,
  });

  Future<void> restoreRecoverable({
    required String vaultId,
    required MemberIndexEntry entry,
    required core.SecretKeyHandle memberPrivateKey,
  });

  Future<void> purgeDeleted({required String vaultId, required String entryId});
}

/// A locally authenticated historical MemberSecret snapshot.
final class CanonicalEntryHistorySnapshot {
  CanonicalEntryHistorySnapshot({required this.secret, required this.payload});

  final Map<String, dynamic> secret;
  final Map<String, dynamic> payload;

  void clear() {
    payload.clear();
    secret.clear();
  }
}

/// Opens and replaces canonical Entry projections without a legacy fallback.
///
/// Plaintext and key material exist only in method-local memory and are wiped
/// in `finally` paths. The update is one optimistic backend transaction: a
/// new immutable MemberSecret revision and the matching MemberIndex and
/// AgentDiscovery heads either all advance or none do.
class CanonicalEntryDetailService
    implements EntryArchiveRestorer, VaultScriptPackageRebuilder {
  CanonicalEntryDetailService({
    required this._entries,
    required this._vaults,
    required this._keys,
    this._vaultCrypto,
    required this._envelopes,
    required this._grants,
    this._entryV2,
    required this._autoFillMutationNotifier,
    ScriptExecutionPackageService? scriptPackages,
    this._signingKeyMigration,
    this._revisionFloors,
  }) : _scriptPackages = scriptPackages ?? ScriptExecutionPackageService();

  final EntryRemoteDatasource _entries;
  final VaultRemoteDatasource _vaults;
  final VaultRotationCryptoService _keys;
  final VaultCryptoService? _vaultCrypto;
  final VaultEnvelopeCryptography _envelopes;
  final GrantsRemoteDatasource _grants;
  final EntryV2CryptoService? _entryV2;
  final ScriptExecutionPackageService _scriptPackages;
  final AutoFillMutationNotifier _autoFillMutationNotifier;

  /// Required before re-signing Script packages; absent only where this
  /// service never edits Entries.
  final VaultSigningKeyMigrationService? _signingKeyMigration;

  /// Guards MCP servers, whose MemberSecret is sealed again byte for byte.
  final EntryRevisionFloors? _revisionFloors;

  Future<void> _requireNotBehind(EntryEntity expected) async {
    final BigInt? floor;
    try {
      floor = await _revisionFloors?.floorOf(expected.vaultId, expected.id);
    } on StateError {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.behind,
      );
    }
    if (floor != null && BigInt.parse(expected.currentRevision) < floor) {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.behind,
      );
    }
  }

  /// Re-encodes an authenticated in-memory snapshot for inclusion in a
  /// Script execution package. The caller owns and must wipe the returned
  /// plaintext bytes in `finally`.
  Uint8List encodeCanonicalMemberSecret(CanonicalEntrySnapshot snapshot) {
    final type = EntryTypeExtension.fromWire(
      snapshot.secret['entryType'] as int,
    );
    final policy = AgentVisibilityPolicy.fromJson(
      type,
      Map<String, dynamic>.from(
        snapshot.secret['agentVisibilityPolicy'] as Map,
      ),
      content: snapshot.payload,
    );
    final secret = _canonicalSecret(
      vaultId: snapshot.entry['vaultId'] as String,
      type: type,
      label: snapshot.secret['memberLabel'] as String,
      agentLabel:
          snapshot.secret['agentLabel'] as String? ??
          snapshot.secret['memberLabel'] as String,
      description: snapshot.secret['description'] as String? ?? '',
      icon: snapshot.secret['iconReference'] as String? ?? '',
      color: snapshot.secret['color'] as String?,
      content: snapshot.payload,
      policy: policy,
    );
    return VaultPlaintextCodec.encode(
      VaultPlaintextKind.memberSecret,
      secret.toJson(),
    );
  }

  /// Opens the Vault key once for a bounded export. The returned session owns
  /// that key and must be closed in `finally`.
  Future<CanonicalEntryExportSession> beginExportSession({
    required String vaultId,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    core.SecretKeyHandle? vaultKey;
    try {
      final vault = await _vaults.getEncryptedVault(vaultId);
      final member = MemberKeyAuthority.of(memberPrivateKey);
      final organizationId = member.organizationId;
      vaultKey = await _keys.openMemberVaultKey(
        _map(vault, 'memberVaultKey'),
        memberPrivateKey,
        memberKeyVersion: member.keyVersion,
        expectedOrganizationId: organizationId,
        expectedVaultId: vaultId,
      );
      final session = CanonicalEntryExportSession._(
        owner: this,
        vaultId: vaultId,
        organizationId: organizationId,
        memberKeyGeneration: _int(vault, 'memberKeyGeneration'),
        vaultKey: vaultKey,
      );
      vaultKey = null;
      return session;
    } on DioException catch (error) {
      throw CanonicalEntryDetailException(_classifyDio(error));
    } on EnvelopeException {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    } on FormatException {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    } finally {
      vaultKey?.dispose();
    }
  }

  /// Authenticates and decrypts exactly one version selected by the user.
  Future<CanonicalEntryHistorySnapshot> revealHistoryVersion({
    required EntryEntity expected,
    required Map<String, dynamic> historyItem,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    core.SecretKeyHandle? vaultKey;
    core.SecretKeyHandle? entryDek;
    core.SecretKeyHandle? secretKey;
    Uint8List? plaintext;
    try {
      final vault = await _vaults.getEncryptedVault(expected.vaultId);
      final entry = await _entries.getCanonicalEntry(
        expected.vaultId,
        expected.id,
      );
      _validateScope(entry, expected);
      final authority = _validateCanonicalAuthority(vault, entry, expected);
      final secret = _map(historyItem, 'memberSecret');
      final wrapper = _map(historyItem, 'entryKey');
      final historicalKeyVersion = _int(historyItem, 'keyVersion');
      if (_entryV2 != null && wrapper['descriptor'] is Map) {
        _validateCanonicalEnvelope(
          wrapper,
          entry,
          expected.id,
          expectedRevision: historyItem['entryKeyRevision']?.toString(),
          expectedKeyVersion: historicalKeyVersion,
          maximumMemberKeyGeneration: authority.memberKeyGeneration,
          expectedWrappingVaultKeyVersion: authority.vaultKeyVersion,
        );
        final wrapperGeneration = _int(
          _map(wrapper, 'descriptor'),
          'memberKeyGeneration',
        );
        _validateCanonicalEnvelope(
          secret,
          entry,
          expected.id,
          expectedRevision: historyItem['revision']?.toString(),
          expectedKeyVersion: historicalKeyVersion,
          expectedMemberKeyGeneration: wrapperGeneration,
        );
        final member = MemberKeyAuthority.of(memberPrivateKey);
        vaultKey = await _keys.openMemberVaultKey(
          _map(vault, 'memberVaultKey'),
          memberPrivateKey,
          memberKeyVersion: member.keyVersion,
          expectedOrganizationId: member.organizationId,
          expectedVaultId: expected.vaultId,
          expectedVaultKeyVersion: authority.vaultKeyVersion,
          expectedMemberKeyGeneration: authority.memberKeyGeneration,
        );
        final adapted = adaptCanonicalSecret(
          await _entryV2.openMemberSecret(
            entryKey: wrapper,
            memberSecret: secret,
            vaultKey: vaultKey,
            organizationId: authority.organizationId,
            vaultId: expected.vaultId,
            entryId: expected.id,
          ),
        );
        return CanonicalEntryHistorySnapshot(
          secret: adapted,
          payload: Map<String, dynamic>.from(adapted['content'] as Map),
        );
      }
      final header = _map(secret, 'header');
      if (secret['organizationId'] != entry['organizationId'] ||
          secret['vaultId'] != expected.vaultId ||
          secret['entryId'] != expected.id ||
          secret['revision'] != historyItem['revision'] ||
          header['keyVersion'] != historyItem['keyVersion']) {
        throw const FormatException('History version scope mismatch');
      }
      if (wrapper['organizationId'] != entry['organizationId'] ||
          wrapper['vaultId'] != expected.vaultId ||
          wrapper['entryId'] != expected.id ||
          wrapper['keyVersion'] != historyItem['keyVersion']) {
        throw const FormatException('Historical Entry key scope mismatch');
      }
      final wrapperGeneration = _int(wrapper, 'memberKeyGeneration');
      final member = MemberKeyAuthority.of(memberPrivateKey);
      vaultKey = await _keys.openMemberVaultKey(
        _map(vault, 'memberVaultKey'),
        memberPrivateKey,
        memberKeyVersion: member.keyVersion,
        expectedOrganizationId: member.organizationId,
        expectedVaultId: expected.vaultId,
        expectedVaultKeyVersion: authority.vaultKeyVersion,
        expectedMemberKeyGeneration: authority.memberKeyGeneration,
      );
      entryDek = await _envelopes.decryptKey(
        profile: VaultAadProfile.entryKeyWrapper,
        envelope: wrapper,
        key: vaultKey,
        expected: VaultEnvelopeExpectations(
          aadContext: wrapper,
          minimumMemberKeyGeneration: wrapperGeneration,
        ),
        kind: 'entry-key',
      );
      secretKey = deriveVaultProjectionKey(
        entryDek,
        VaultKdfContext(
          purpose: VaultKdfPurpose.memberSecret,
          resourceKind: 2,
          organizationId: entry['organizationId'] as String,
          vaultId: expected.vaultId,
          entryId: expected.id,
          keyVersion: _int(header, 'keyVersion'),
          memberKeyGeneration: _int(header, 'memberKeyGeneration'),
        ),
      );
      plaintext = await _envelopes.decrypt(
        profile: VaultAadProfile.memberSecret,
        envelope: secret,
        key: secretKey,
        expected: VaultEnvelopeExpectations(
          aadContext: secret,
          minimumMemberKeyGeneration: _int(header, 'memberKeyGeneration'),
        ),
      );
      final value = _decodeCanonicalObject(plaintext);
      final content = value['content'];
      if (value['schemaVersion'] != 1 || content is! Map) {
        throw const FormatException('Malformed historical MemberSecret');
      }
      _rejectRetiredCreditCardFields(
        entryType: value['entryType'],
        content: Map<String, dynamic>.from(content),
      );
      return CanonicalEntryHistorySnapshot(
        secret: value,
        payload: Map<String, dynamic>.from(content),
      );
    } on DioException catch (error) {
      throw CanonicalEntryDetailException(_classifyDio(error));
    } on EnvelopeException {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    } on FormatException {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    } finally {
      _dispose([vaultKey, entryDek, secretKey]);
      _wipe([plaintext]);
    }
  }

  Future<CanonicalEntrySnapshot> reveal({
    required EntryEntity expected,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    core.SecretKeyHandle? vaultKey;
    core.SecretKeyHandle? entryDek;
    core.SecretKeyHandle? secretKey;
    Uint8List? plaintext;
    try {
      final vault = await _vaults.getEncryptedVault(expected.vaultId);
      final entry = await _entries.getCanonicalEntry(
        expected.vaultId,
        expected.id,
      );
      _validateScope(entry, expected);
      final authority = _validateCanonicalAuthority(vault, entry, expected);
      final member = MemberKeyAuthority.of(memberPrivateKey);
      vaultKey = await _keys.openMemberVaultKey(
        _map(vault, 'memberVaultKey'),
        memberPrivateKey,
        memberKeyVersion: member.keyVersion,
        expectedOrganizationId: member.organizationId,
        expectedVaultId: expected.vaultId,
        expectedVaultKeyVersion: authority.vaultKeyVersion,
        expectedMemberKeyGeneration: authority.memberKeyGeneration,
      );
      final wrapper = _map(entry, 'entryKey');
      if (_entryV2 != null && wrapper['descriptor'] is Map) {
        final currentKeyVersion = _int(entry, 'currentKeyVersion');
        _validateCanonicalEnvelope(
          wrapper,
          entry,
          expected.id,
          expectedKeyVersion: currentKeyVersion,
          maximumMemberKeyGeneration: authority.memberKeyGeneration,
          expectedWrappingVaultKeyVersion: authority.vaultKeyVersion,
        );
        final wrapperGeneration = _int(
          _map(wrapper, 'descriptor'),
          'memberKeyGeneration',
        );
        _validateCanonicalEnvelope(
          _map(entry, 'memberSecret'),
          entry,
          expected.id,
          expectedRevision: entry['currentRevision']?.toString(),
          expectedKeyVersion: currentKeyVersion,
          expectedMemberKeyGeneration: wrapperGeneration,
        );
        final value = await _entryV2.openMemberSecret(
          entryKey: wrapper,
          memberSecret: _map(entry, 'memberSecret'),
          vaultKey: vaultKey,
          organizationId: authority.organizationId,
          vaultId: expected.vaultId,
          entryId: expected.id,
        );
        final adapted = adaptCanonicalSecret(value);
        final payload = adapted['content'];
        if (payload is! Map) {
          throw const FormatException('Malformed MemberSecret');
        }
        return CanonicalEntrySnapshot(
          entry: entry,
          secret: adapted,
          payload: Map<String, dynamic>.from(payload),
          canonicalSecret: value,
        );
      }
      final wrapperGeneration = _int(wrapper, 'memberKeyGeneration');
      if (wrapperGeneration > authority.memberKeyGeneration) {
        throw const FormatException('Entry key generation is from the future');
      }
      entryDek = await _envelopes.decryptKey(
        profile: VaultAadProfile.entryKeyWrapper,
        envelope: wrapper,
        key: vaultKey,
        expected: VaultEnvelopeExpectations(
          aadContext: wrapper,
          minimumMemberKeyGeneration: wrapperGeneration,
        ),
        kind: 'entry-key',
      );
      final secret = _map(entry, 'memberSecret');
      final header = _map(secret, 'header');
      if (header['keyVersion'] != entry['currentKeyVersion'] ||
          header['memberKeyGeneration'] != wrapperGeneration ||
          secret['revision'] != entry['currentRevision']) {
        throw const FormatException('MemberSecret head mismatch');
      }
      secretKey = deriveVaultProjectionKey(
        entryDek,
        VaultKdfContext(
          purpose: VaultKdfPurpose.memberSecret,
          resourceKind: 2,
          organizationId: entry['organizationId'] as String,
          vaultId: expected.vaultId,
          entryId: expected.id,
          keyVersion: _int(header, 'keyVersion'),
          memberKeyGeneration: _int(header, 'memberKeyGeneration'),
        ),
      );
      plaintext = await _envelopes.decrypt(
        profile: VaultAadProfile.memberSecret,
        envelope: secret,
        key: secretKey,
        expected: VaultEnvelopeExpectations(
          aadContext: secret,
          minimumMemberKeyGeneration: wrapperGeneration,
        ),
      );
      final value = _decodeCanonicalObject(plaintext);
      final payload = value['content'];
      if (value['schemaVersion'] != 1 || payload is! Map) {
        throw const FormatException('Malformed MemberSecret');
      }
      _rejectRetiredCreditCardFields(
        entryType: value['entryType'],
        content: Map<String, dynamic>.from(payload),
      );
      return CanonicalEntrySnapshot(
        entry: entry,
        secret: value,
        payload: Map<String, dynamic>.from(payload),
      );
    } on DioException catch (error) {
      throw CanonicalEntryDetailException(_classifyDio(error));
    } on EnvelopeException {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    } on FormatException {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    } finally {
      _dispose([vaultKey, entryDek, secretKey]);
      _wipe([plaintext]);
    }
  }

  /// Decrypts one canonical MemberSecret of a Script reference target as
  /// bytes; its values are never decoded into immutable Dart Strings.
  Future<CanonicalScriptReference> openScriptReference({
    required EntryEntity expected,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    core.SecretKeyHandle? vaultKey;
    Uint8List? plaintext;
    try {
      final vault = await _vaults.getEncryptedVault(expected.vaultId);
      final entry = await _entries.getCanonicalEntry(
        expected.vaultId,
        expected.id,
      );
      _validateScope(entry, expected);
      final wrapper = _map(entry, 'entryKey');
      final secret = _map(entry, 'memberSecret');
      final entryV2 = _entryV2;
      if (entryV2 == null || wrapper['descriptor'] is! Map) {
        throw const FormatException(
          'Script reference projection requires canonical Vault protocol 2',
        );
      }
      _validateCanonicalEnvelope(wrapper, entry, expected.id);
      _validateCanonicalEnvelope(
        secret,
        entry,
        expected.id,
        expectedRevision: entry['currentRevision']?.toString(),
      );
      final member = MemberKeyAuthority.of(memberPrivateKey);
      vaultKey = await _keys.openMemberVaultKey(
        _map(vault, 'memberVaultKey'),
        memberPrivateKey,
        memberKeyVersion: member.keyVersion,
        expectedOrganizationId: member.organizationId,
        expectedVaultId: expected.vaultId,
      );
      plaintext = await entryV2.openMemberSecretBytes(
        entryKey: wrapper,
        memberSecret: secret,
        vaultKey: vaultKey,
        organizationId: entry['organizationId'] as String,
        vaultId: expected.vaultId,
        entryId: expected.id,
      );
      final reference = CanonicalScriptReference(
        entryId: expected.id,
        entryRevision: entry['currentRevision'] as String,
        encodedMemberSecret: plaintext,
      );
      plaintext = null;
      return reference;
    } on DioException catch (error) {
      throw CanonicalEntryDetailException(_classifyDio(error));
    } on FormatException {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    } finally {
      vaultKey?.dispose();
      _wipe([plaintext]);
    }
  }

  /// Adapts a verified protocol-v2 MemberSecret to the legacy UI payload.
  Map<String, dynamic> adaptCanonicalSecret(Map<String, dynamic> value) {
    if (value['schema'] != MemberSecret.schema ||
        value['content'] is! Map ||
        value['agentFieldAccess'] is! Map) {
      throw const FormatException('Malformed canonical MemberSecret');
    }
    final type = switch (value['entryType']) {
      'key' => EntryType.key.toWire(),
      'credential' => EntryType.credential.toWire(),
      'script' => EntryType.script.toWire(),
      'creditCard' => EntryType.creditCard.toWire(),
      'passkey' => EntryType.passkey.toWire(),
      _ => throw const FormatException('Unknown canonical Entry type'),
    };
    final content = Map<String, dynamic>.from(value['content'] as Map);
    final fieldAccess = value['agentFieldAccess'] as Map;
    final custom = content.remove('customFields');
    content['fields'] = custom is List
        ? custom
              .whereType<Map>()
              .map(
                // Canonical fields use `custom:<uuid>` + `type`; entries written
                // by older mobile builds use a bare id + `kind`.
                (field) => <String, dynamic>{
                  'id': switch (field['id']) {
                    final String id => VaultCustomField.bareId(id),
                    final other => other,
                  },
                  'label': field['label'],
                  'type': VaultCustomField.wireType(field),
                  'value': field['value'],
                  'agentVisible':
                      fieldAccess['custom:${switch (field['id']) {
                        final String id => VaultCustomField.bareId(id),
                        final other => other,
                      }}'] ==
                      AgentFieldAccess.discovery.name,
                },
              )
              .toList(growable: false)
        : const <Map<String, dynamic>>[];
    _rejectRetiredCreditCardFields(entryType: type, content: content);
    final policyFields = <String, dynamic>{};
    for (final field in (value['agentFieldAccess'] as Map).entries) {
      if (field.key is! String) {
        throw const FormatException('Invalid canonical field id');
      }
      final id = switch (field.key as String) {
        'memberLabel' || 'icon' || 'color' || 'entryType' => null,
        'key.value' => 'value',
        'key.url' => 'url',
        'key.notes' => 'notes',
        'credential.notes' => 'notes',
        'script.notes' => 'notes',
        'credential.username' => 'username',
        'credential.password' => 'password',
        'credential.url' => 'url',
        'credential.urlDomain' => 'urlDomain',
        'credential.totp' => 'totp',
        'script.source' => 'script',
        'script.interpreter' => 'interpreter',
        'script.refs' => 'refs',
        'creditCard.cardholderName' => 'cardholderName',
        'creditCard.cardNumber' => 'cardNumber',
        'creditCard.cvv' => 'cvv',
        'creditCard.expiryMonth' => 'expiryMonth',
        'creditCard.expiryYear' => 'expiryYear',
        'creditCard.billingAddress' => 'billingAddress',
        final String id when id.startsWith('custom:') => id.substring(7),
        final String id => id,
      };
      if (id != null) policyFields[id] = field.value;
    }
    return <String, dynamic>{
      'schemaVersion': 1,
      'entryType': type,
      'memberLabel': value['memberLabel'],
      'agentLabel': value['agentLabel'],
      'description': value['description'],
      'iconReference': switch (value['icon']) {
        {'kind': 'glyph', 'value': final String icon} => icon,
        {'kind': 'encryptedAsset', 'assetId': final String id} => 'asset:$id',
        {
          'kind': 'publicAsset',
          'assetId': final String id,
          'revision': final int revision,
          'url': final String url,
        } =>
          'public-asset:$id|$revision|${Uri.encodeComponent(url)}',
        _ => null,
      },
      'color': value['color'],
      'content': content,
      'agentVisibilityPolicy': {
        'discoverable': value['discoverable'],
        'fields': policyFields,
      },
    };
  }

  void _validateCanonicalEnvelope(
    Map<String, dynamic> envelope,
    Map<String, dynamic> entry,
    String entryId, {
    String? expectedRevision,
    int? expectedKeyVersion,
    int? expectedMemberKeyGeneration,
    int? maximumMemberKeyGeneration,
    int? expectedWrappingVaultKeyVersion,
  }) {
    final descriptor = _map(envelope, 'descriptor');
    final scope = _map(descriptor, 'scope');
    final memberKeyGeneration = descriptor['memberKeyGeneration'];
    if (scope['organizationId'] != entry['organizationId'] ||
        scope['vaultId'] != entry['vaultId'] ||
        scope['entryId'] != entryId ||
        (expectedRevision != null &&
            descriptor['resourceRevision'] != expectedRevision) ||
        (expectedKeyVersion != null &&
            descriptor['keyVersion'] != expectedKeyVersion) ||
        (expectedMemberKeyGeneration != null &&
            memberKeyGeneration != expectedMemberKeyGeneration) ||
        (maximumMemberKeyGeneration != null &&
            (memberKeyGeneration is! int ||
                memberKeyGeneration > maximumMemberKeyGeneration))) {
      throw const FormatException('Canonical envelope authority mismatch');
    }
    if (expectedWrappingVaultKeyVersion != null) {
      final binding = _map(descriptor, 'binding');
      if (binding['wrappingVaultKeyVersion'] !=
          expectedWrappingVaultKeyVersion) {
        throw const FormatException(
          'Canonical Entry key Vault binding mismatch',
        );
      }
    }
  }

  ({String organizationId, int memberKeyGeneration, int vaultKeyVersion})
  _validateCanonicalAuthority(
    Map<String, dynamic> vault,
    Map<String, dynamic> entry,
    EntryEntity expected,
  ) {
    final organizationId = vault['organizationId'];
    if (organizationId is! String ||
        entry['organizationId'] != organizationId ||
        entry['vaultId'] != expected.vaultId ||
        entry['id'] != expected.id) {
      throw const FormatException('Canonical Entry authority mismatch');
    }
    if (expected.currentRevision != EntryEntity.unspecifiedRevision &&
        (entry['currentRevision'] != expected.currentRevision ||
            entry['currentKeyVersion'] != expected.currentKeyVersion)) {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.conflict,
      );
    }
    return (
      organizationId: organizationId,
      memberKeyGeneration: _int(vault, 'memberKeyGeneration'),
      vaultKeyVersion: _int(_map(vault, 'currentKeyEpoch'), 'vaultKeyVersion'),
    );
  }

  /// The member VK wrapper scope is self-described, so it is bound to the
  /// request authority before unwrapping and again on the opened result.
  void _requireVaultKeyWrapperDescriptor(
    Map<String, dynamic> vault,
    ({String organizationId, int memberKeyGeneration, int vaultKeyVersion})
    authority,
    String expectedVaultId,
  ) {
    final descriptor = _map(
      _map(_map(vault, 'memberVaultKey'), 'wrappedVaultKey'),
      'descriptor',
    );
    final scope = _map(descriptor, 'scope');
    _requireVaultKeyWrapperScope(
      organizationId: scope['organizationId'],
      vaultId: scope['vaultId'],
      wrappedKeyVersion: descriptor['wrappedKeyVersion'],
      memberKeyGeneration: descriptor['memberKeyGeneration'],
      authority: authority,
      expectedVaultId: expectedVaultId,
    );
  }

  void _requireVaultKeyWrapperScope({
    required Object? organizationId,
    required Object? vaultId,
    required Object? wrappedKeyVersion,
    required Object? memberKeyGeneration,
    required ({
      String organizationId,
      int memberKeyGeneration,
      int vaultKeyVersion,
    })
    authority,
    required String expectedVaultId,
  }) {
    if (organizationId != authority.organizationId ||
        vaultId != expectedVaultId ||
        wrappedKeyVersion != authority.vaultKeyVersion ||
        memberKeyGeneration != authority.memberKeyGeneration) {
      throw const FormatException('Vault key wrapper scope mismatch');
    }
  }

  Future<EntryEntity> update({
    required CanonicalEntrySnapshot snapshot,
    required EntryEntity expected,
    required String label,
    required String description,
    required String icon,
    String? color,
    required EntryType type,
    required Map<String, dynamic> content,
    required core.SecretKeyHandle memberPrivateKey,
    AgentVisibilityPolicy? agentVisibilityPolicy,
    String? agentLabel,
    CanonicalUpdateCommitter? commit,
  }) async {
    // An MCP server's keys, revisions and packages change only through its
    // own endpoint; a generic revision would carry old keys forward.
    if (!type.isGeneric || !expected.type.isGeneric) {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    }
    core.SecretKeyHandle? vaultKey;
    core.SecretKeyHandle? discoveryKey;
    core.SecretKeyHandle? entryDek;
    try {
      if (type == EntryType.creditCard) {
        CreditCardPayload.rejectRetiredDedicatedFields(content);
      }
      if (!snapshot.entry.containsKey('agentDiscoveryRevisionHighWatermark')) {
        final authoritative = await _entries.getCanonicalEntry(
          expected.vaultId,
          expected.id,
        );
        _validateScope(authoritative, expected);
        if (authoritative['currentRevision'] !=
                snapshot.entry['currentRevision'] ||
            authoritative['currentKeyVersion'] !=
                snapshot.entry['currentKeyVersion']) {
          throw const CanonicalEntryDetailException(
            CanonicalEntryDetailError.conflict,
          );
        }
        snapshot.entry
          ..clear()
          ..addAll(authoritative);
      }
      _validateScope(snapshot.entry, expected);
      final vault = await _vaults.getEncryptedVault(expected.vaultId);
      final authority = _validateCanonicalAuthority(
        vault,
        snapshot.entry,
        expected,
      );
      final organizationId = authority.organizationId;
      final generation = authority.memberKeyGeneration;
      final epoch = _map(vault, 'currentKeyEpoch');
      final wrapper = _map(snapshot.entry, 'entryKey');
      final wrapperGeneration = wrapper['descriptor'] is Map
          ? _int(_map(wrapper, 'descriptor'), 'memberKeyGeneration')
          : _int(wrapper, 'memberKeyGeneration');
      if (wrapperGeneration > generation) {
        throw const FormatException('Entry key generation is from the future');
      }
      if (_entryV2 != null && wrapper['descriptor'] is Map) {
        final canonicalVaultCrypto = _vaultCrypto;
        if (canonicalVaultCrypto == null) {
          throw const FormatException('Missing canonical Vault cryptography');
        }
        _validateCanonicalEnvelope(
          wrapper,
          snapshot.entry,
          expected.id,
          expectedKeyVersion: _int(snapshot.entry, 'currentKeyVersion'),
          maximumMemberKeyGeneration: generation,
          expectedWrappingVaultKeyVersion: authority.vaultKeyVersion,
        );
        _requireVaultKeyWrapperDescriptor(vault, authority, expected.vaultId);
        final openedVault = await canonicalVaultCrypto.openVaultProjection(
          json: vault,
          memberPrivateKey: memberPrivateKey,
          memberKeyVersion: MemberKeyAuthority.of(memberPrivateKey).keyVersion,
          organizationId: MemberKeyAuthority.of(
            memberPrivateKey,
          ).organizationId,
          vaultId: expected.vaultId,
        );
        vaultKey = openedVault.vaultKey;
        discoveryKey = openedVault.vaultDiscoveryKey;
        _requireVaultKeyWrapperScope(
          organizationId: openedVault.organizationId,
          vaultId: openedVault.vaultId,
          wrappedKeyVersion: openedVault.wrapper.wrappedKeyVersion,
          memberKeyGeneration: openedVault.wrapper.memberKeyGeneration,
          authority: authority,
          expectedVaultId: expected.vaultId,
        );
        if (discoveryKey == null) {
          throw const FormatException('Missing Vault discovery key');
        }
        return await _updateCanonicalV2(
          snapshot: snapshot,
          expected: expected,
          label: label,
          description: description,
          icon: icon,
          colorOverride: color,
          type: type,
          content: content,
          policyOverride: agentVisibilityPolicy,
          agentLabelOverride: agentLabel,
          organizationId: organizationId,
          generation: generation,
          epoch: epoch,
          vaultKey: vaultKey,
          discoveryKey: discoveryKey,
          wrapper: wrapper,
          memberPrivateKey: memberPrivateKey,
          commit: commit,
        );
      }
      // Entries in the pre-canonical envelope format are read-only: they can
      // be read and exported, and move to the canonical format by export and
      // import into a new Vault.
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.legacyFormat,
      );
    } on CanonicalEntryDetailException {
      rethrow;
    } on DioException catch (error) {
      throw CanonicalEntryDetailException(_classifyDio(error));
    } on FormatException {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    } finally {
      _dispose([vaultKey, discoveryKey, entryDek]);
    }
  }

  Future<EntryEntity> _updateCanonicalV2({
    required CanonicalEntrySnapshot snapshot,
    required EntryEntity expected,
    required String label,
    required String description,
    required String icon,
    required String? colorOverride,
    required EntryType type,
    required Map<String, dynamic> content,
    required AgentVisibilityPolicy? policyOverride,
    required String? agentLabelOverride,
    required String organizationId,
    required int generation,
    required Map<String, dynamic> epoch,
    required core.SecretKeyHandle vaultKey,
    required core.SecretKeyHandle discoveryKey,
    required Map<String, dynamic> wrapper,
    required core.SecretKeyHandle memberPrivateKey,
    CanonicalUpdateCommitter? commit,
  }) async {
    core.SecretKeyHandle? entryDek;
    try {
      final descriptor = _map(wrapper, 'descriptor');
      final wrapperGeneration = _int(descriptor, 'memberKeyGeneration');
      if (wrapperGeneration > generation) {
        throw const FormatException('Entry key generation is from the future');
      }
      entryDek = await _entryV2!.openEntryDek(
        entryKey: wrapper,
        vaultKey: vaultKey,
        organizationId: organizationId,
        vaultId: expected.vaultId,
        entryId: expected.id,
      );
      final previousPolicyValue = snapshot.secret['agentVisibilityPolicy'];
      if (previousPolicyValue is! Map) {
        throw const FormatException('Missing Agent visibility policy');
      }
      final previousType = switch (snapshot.secret['entryType']) {
        final int value => EntryTypeExtension.fromWire(value),
        _ => expected.type,
      };
      final previousPolicy = AgentVisibilityPolicy.fromJson(
        previousType,
        Map<String, dynamic>.from(previousPolicyValue),
        content: snapshot.payload,
      );
      final policy = _policyForUpdatedContent(
        type,
        content,
        _policyForTypeTransition(
          previousType: previousType,
          nextType: type,
          nextContent: content,
          policy: policyOverride ?? previousPolicy,
        ),
        previousContent: snapshot.payload,
      );
      // A non-discoverable canonical Entry carries no Agent label; falling
      // back to the member label would make the MemberSecret invalid.
      final nextAgentLabel = policy.discoverable
          ? agentLabelOverride ??
                snapshot.secret['agentLabel'] as String? ??
                label
          : null;
      final canonicalSecret = _canonicalSecret(
        vaultId: expected.vaultId,
        type: type,
        label: label,
        agentLabel: nextAgentLabel,
        description: description,
        icon: icon,
        color: colorOverride ?? snapshot.secret['color'] as String?,
        content: content,
        policy: policy,
      );
      final previous = snapshot.canonicalSecret;
      final nextDiscovery = VaultPlaintextCodec.agentDiscovery(canonicalSecret);
      final discoveryChanged =
          previous == null ||
          jsonEncode(nextDiscovery) !=
              jsonEncode(VaultPlaintextCodec.agentDiscoveryOfJson(previous));
      final nextRevision = int.parse(
        _increment(snapshot.entry, 'currentRevision'),
      );
      final nextIndexRevision = int.parse(
        _increment(snapshot.entry, 'memberIndexRevision'),
      );
      final nextDiscoveryRevision = int.parse(
        _increment(snapshot.entry, 'agentDiscoveryRevisionHighWatermark'),
      );
      var keyVersion = _int(snapshot.entry, 'currentKeyVersion');
      final rewrap = wrapperGeneration != generation;
      if (rewrap) keyVersion = _incrementInt(keyVersion, 'entryKeyVersion');
      final bundle = await _entryV2.seal(
        organizationId: organizationId,
        vaultId: expected.vaultId,
        entryId: expected.id,
        revision: nextRevision,
        // A new Entry key starts its own wrapper revision history.
        entryKeyRevision: rewrap
            ? 1
            : int.parse(descriptor['resourceRevision'] as String),
        memberIndexRevision: nextIndexRevision,
        agentDiscoveryRevision: nextDiscoveryRevision,
        entryKeyVersion: keyVersion,
        vaultKeyVersion: _int(epoch, 'vaultKeyVersion'),
        vdkVersion: _int(epoch, 'vdkVersion'),
        memberKeyGeneration: generation,
        operation: 2,
        secret: canonicalSecret,
        vaultKey: vaultKey,
        vaultDiscoveryKey: discoveryKey,
        existingEntryDek: entryDek,
      );
      final grantEnvelopes = await _refreshActiveGrants(
        organizationId: organizationId,
        vaultId: expected.vaultId,
        entryId: expected.id,
        entryRevision: nextRevision,
        memberKeyGeneration: generation,
        secret: canonicalSecret,
      );
      final scriptGrantRefresh = await _refreshActiveScriptGrants(
        organizationId: organizationId,
        vaultId: expected.vaultId,
        updatedEntryId: expected.id,
        updatedEntryRevision: nextRevision.toString(),
        updatedEntryRemainsScript: type == EntryType.script,
        updatedSecret: canonicalSecret,
        updatedPayload: content,
        updatedEntry: snapshot.entry,
        memberPrivateKey: memberPrivateKey,
      );
      final body = <String, dynamic>{
        'baseRevision': snapshot.entry['currentRevision'],
        if (rewrap) 'newEntryKey': bundle.entryKey,
        'memberSecret': bundle.memberSecret,
        'memberIndex': bundle.memberIndex,
        'agentDiscoveryChanged': discoveryChanged,
        if (discoveryChanged) 'agentDiscovery': bundle.agentDiscovery,
        'deliveryPolicy': type.deliveryPolicyWire(),
        'grantEnvelopes': grantEnvelopes,
        'scriptGrantPackages': scriptGrantRefresh.packages,
        'revokedScriptGrantIds': scriptGrantRefresh.revokedGrantIds,
      };
      final response = await _commitAutoFillAwareMutation(
        () => commit == null
            ? _entries.updateCanonicalEntry(expected.vaultId, expected.id, body)
            : commit(
                CanonicalPreparedUpdate(
                  body: body,
                  secret: canonicalSecret,
                  organizationId: organizationId,
                  revision: nextRevision,
                  memberKeyGeneration: generation,
                ),
              ),
        coordinate: AutoFillEntryCoordinate(
          vaultId: expected.vaultId,
          entryId: expected.id,
        ),
      );
      if (response.statusCode == 409) {
        throw const CanonicalEntryDetailException(
          CanonicalEntryDetailError.conflict,
        );
      }
      if (response.statusCode != 200) {
        throw const CanonicalEntryDetailException(
          CanonicalEntryDetailError.corrupt,
        );
      }
      return EntryEntity(
        id: expected.id,
        vaultId: expected.vaultId,
        label: label,
        description: description.isEmpty ? null : description,
        icon: icon.isEmpty ? null : icon,
        type: type,
        username: content['username'] as String?,
        createdAt: expected.createdAt,
        updatedAt: DateTime.now().toUtc(),
        currentRevision: nextRevision.toString(),
        currentKeyVersion: keyVersion,
      );
    } finally {
      entryDek?.dispose();
    }
  }

  Future<void> deleteEntry({
    required EntryEntity expected,
    required core.SecretKeyHandle memberPrivateKey,
    required bool Function() isSessionCurrent,
  }) async {
    CanonicalEntrySnapshot? snapshot;
    OpenedVaultProjection? opened;
    try {
      if (!isSessionCurrent()) {
        throw const CanonicalEntryDetailException(
          CanonicalEntryDetailError.forbidden,
        );
      }
      snapshot = await reveal(
        expected: expected,
        memberPrivateKey: memberPrivateKey,
      );
      final vault = await _vaults.getEncryptedVault(expected.vaultId);
      final authority = _validateCanonicalAuthority(
        vault,
        snapshot.entry,
        expected,
      );
      final entryCrypto = _entryV2;
      if (entryCrypto == null) {
        throw const FormatException('Entry lifecycle requires current crypto');
      }
      opened = await _openVaultForLifecycle(
        vault: vault,
        authority: authority,
        vaultId: expected.vaultId,
        memberPrivateKey: memberPrivateKey,
      );
      final policy = AgentVisibilityPolicy.fromJson(
        expected.type,
        Map<String, dynamic>.from(
          snapshot.secret['agentVisibilityPolicy'] as Map,
        ),
        content: snapshot.payload,
      );
      final secret = _canonicalSecret(
        vaultId: expected.vaultId,
        type: expected.type,
        label: snapshot.secret['memberLabel'] as String,
        agentLabel: snapshot.secret['agentLabel'] as String?,
        description: snapshot.secret['description'] as String? ?? '',
        icon: snapshot.secret['iconReference'] as String? ?? '',
        color: snapshot.secret['color'] as String?,
        content: snapshot.payload,
        policy: policy,
      );
      final bundle = await entryCrypto.seal(
        organizationId: opened.organizationId,
        vaultId: expected.vaultId,
        entryId: expected.id,
        revision: int.parse(_increment(snapshot.entry, 'currentRevision')),
        entryKeyRevision: 1,
        memberIndexRevision: int.parse(
          _increment(snapshot.entry, 'currentRevision'),
        ),
        entryKeyVersion: _incrementInt(
          _int(snapshot.entry, 'currentKeyVersion'),
          'entryKeyVersion',
        ),
        vaultKeyVersion: opened.epoch.vaultKeyVersion,
        vdkVersion: opened.epoch.vdkVersion,
        memberKeyGeneration: opened.memberKeyGeneration,
        operation: 5,
        secret: secret,
        vaultKey: opened.vaultKey,
        vaultDiscoveryKey:
            opened.vaultDiscoveryKey ??
            (throw const FormatException('Missing Discovery key')),
      );
      await _commitDeletion(
        expected: expected,
        baseRevision: snapshot.entry['currentRevision'],
        bundle: bundle,
        isSessionCurrent: isSessionCurrent,
      );
    } on DioException catch (error) {
      throw CanonicalEntryDetailException(_classifyDio(error));
    } on FormatException {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    } finally {
      snapshot?.clear();
      _dispose([opened?.vaultKey, opened?.vaultDiscoveryKey]);
    }
  }

  /// Moves an MCP server, or an Entry of a type this app does not know, to
  /// Recently Deleted without reading its secret, so it can be restored
  /// unchanged.
  Future<void> deleteOpaqueEntry({
    required EntryEntity expected,
    required core.SecretKeyHandle memberPrivateKey,
    required bool Function() isSessionCurrent,
  }) async {
    OpenedVaultProjection? opened;
    try {
      if (!isSessionCurrent()) {
        throw const CanonicalEntryDetailException(
          CanonicalEntryDetailError.forbidden,
        );
      }
      await _requireNotBehind(expected);
      final head = await _openOpaqueHead(expected, memberPrivateKey);
      opened = head.vault;
      final entry = head.entry;
      final bundle = await head.crypto.resealOpaqueForDeletion(
        organizationId: opened.organizationId,
        vaultId: expected.vaultId,
        entryId: expected.id,
        revision: int.parse(_increment(entry, 'currentRevision')),
        entryKeyVersion: _incrementInt(
          _int(entry, 'currentKeyVersion'),
          'entryKeyVersion',
        ),
        vaultKeyVersion: opened.epoch.vaultKeyVersion,
        memberKeyGeneration: opened.memberKeyGeneration,
        entryKey: _map(entry, 'entryKey'),
        memberIndex: _map(entry, 'memberIndex'),
        memberSecret: _map(entry, 'memberSecret'),
        vaultKey: opened.vaultKey,
      );
      await _commitDeletion(
        expected: expected,
        baseRevision: entry['currentRevision'],
        bundle: bundle,
        isSessionCurrent: isSessionCurrent,
      );
    } on DioException catch (error) {
      throw CanonicalEntryDetailException(_classifyDio(error));
    } on EnvelopeException {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    } on FormatException {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    } finally {
      _dispose([opened?.vaultKey, opened?.vaultDiscoveryKey]);
    }
  }

  /// The authoritative head of [expected] with every envelope bound to it, and
  /// the opened Vault, whose keys the caller disposes. The secret stays sealed.
  Future<
    ({
      Map<String, dynamic> entry,
      OpenedVaultProjection vault,
      EntryV2CryptoService crypto,
    })
  >
  _openOpaqueHead(
    EntryEntity expected,
    core.SecretKeyHandle memberPrivateKey,
  ) async {
    final vault = await _vaults.getEncryptedVault(expected.vaultId);
    final entry = await _entries.getCanonicalEntry(
      expected.vaultId,
      expected.id,
    );
    final authority = _validateCanonicalAuthority(vault, entry, expected);
    final crypto = _entryV2;
    if (crypto == null) {
      throw const FormatException('Entry lifecycle requires current crypto');
    }
    final entryKey = _map(entry, 'entryKey');
    final keyVersion = _int(entry, 'currentKeyVersion');
    _validateCanonicalEnvelope(
      entryKey,
      entry,
      expected.id,
      expectedKeyVersion: keyVersion,
      maximumMemberKeyGeneration: authority.memberKeyGeneration,
      expectedWrappingVaultKeyVersion: authority.vaultKeyVersion,
    );
    final wrapperGeneration = _int(
      _map(entryKey, 'descriptor'),
      'memberKeyGeneration',
    );
    for (final (envelope, revision) in [
      (_map(entry, 'memberIndex'), entry['memberIndexRevision']),
      (_map(entry, 'memberSecret'), entry['currentRevision']),
    ]) {
      _validateCanonicalEnvelope(
        envelope,
        entry,
        expected.id,
        expectedRevision: '$revision',
        expectedKeyVersion: keyVersion,
        expectedMemberKeyGeneration: wrapperGeneration,
      );
    }
    return (
      entry: entry,
      crypto: crypto,
      vault: await _openVaultForLifecycle(
        vault: vault,
        authority: authority,
        vaultId: expected.vaultId,
        memberPrivateKey: memberPrivateKey,
      ),
    );
  }

  /// The caller owns and must dispose the opened keys.
  Future<OpenedVaultProjection> _openVaultForLifecycle({
    required Map<String, dynamic> vault,
    required ({
      String organizationId,
      int memberKeyGeneration,
      int vaultKeyVersion,
    })
    authority,
    required String vaultId,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    final vaultCrypto = _vaultCrypto;
    if (vaultCrypto == null) {
      throw const FormatException('Entry lifecycle requires current crypto');
    }
    _requireVaultKeyWrapperDescriptor(vault, authority, vaultId);
    final member = MemberKeyAuthority.of(memberPrivateKey);
    final opened = await vaultCrypto.openVaultProjection(
      json: vault,
      memberPrivateKey: memberPrivateKey,
      memberKeyVersion: member.keyVersion,
      organizationId: member.organizationId,
      vaultId: vaultId,
    );
    try {
      _requireVaultKeyWrapperScope(
        organizationId: opened.organizationId,
        vaultId: opened.vaultId,
        wrappedKeyVersion: opened.wrapper.wrappedKeyVersion,
        memberKeyGeneration: opened.wrapper.memberKeyGeneration,
        authority: authority,
        expectedVaultId: vaultId,
      );
      return opened;
    } catch (_) {
      _dispose([opened.vaultKey, opened.vaultDiscoveryKey]);
      rethrow;
    }
  }

  Future<void> _commitDeletion({
    required EntryEntity expected,
    required Object? baseRevision,
    required EntryEnvelopeBundleModel bundle,
    required bool Function() isSessionCurrent,
  }) async {
    final request = <String, dynamic>{
      'baseRevision': baseRevision,
      'newEntryKey': bundle.entryKey,
      'memberSecret': bundle.memberSecret,
      'memberIndex': bundle.memberIndex,
    };
    final response = await _commitAutoFillAwareMutation(
      () {
        // Check after native cache invalidation and before every transport retry.
        if (!isSessionCurrent()) {
          throw const CanonicalEntryDetailException(
            CanonicalEntryDetailError.forbidden,
          );
        }
        return _entries.deleteEntry(
          expected.vaultId,
          expected.id,
          request,
          isSessionCurrent: isSessionCurrent,
        );
      },
      attempts: 2,
      coordinate: AutoFillEntryCoordinate(
        vaultId: expected.vaultId,
        entryId: expected.id,
      ),
    );
    if (response.statusCode == 409) {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.conflict,
      );
    }
    if (response.statusCode != 200) {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    }
  }

  /// Restores one Archived Entry by appending an immutable Restored revision.
  ///
  /// The prepared encrypted request is retained for one transport retry so an
  /// ambiguous connection failure repeats byte-identical envelopes. No local
  /// MemberIndex head is fabricated; callers reconcile the committed head via
  /// the subsequent member delta.
  @override
  Future<void> restoreArchived({
    required String vaultId,
    required MemberIndexEntry archived,
    required core.SecretKeyHandle memberPrivateKey,
  }) => restoreRecoverable(
    vaultId: vaultId,
    entry: archived,
    memberPrivateKey: memberPrivateKey,
  );

  @override
  Future<void> restoreRecoverable({
    required String vaultId,
    required MemberIndexEntry entry,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    if ((entry.state != MemberEntryState.archived &&
            entry.state != MemberEntryState.deleted) ||
        entry.corrupt ||
        entry.type == EntryType.unsupported) {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    }
    final archived = entry;
    final expected = EntryEntity(
      id: archived.entryId,
      vaultId: vaultId,
      label: archived.memberLabel,
      icon: archived.iconReference,
      type: EntryTypeExtension.fromWire(archived.entryType),
      createdAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
      lifecycleState: MemberEntryState.archived,
      currentRevision: archived.revision,
      currentKeyVersion: archived.currentKeyVersion,
    );
    if (expected.type == EntryType.mcp) {
      return _restoreMcp(expected, archived.state, memberPrivateKey);
    }
    CanonicalEntrySnapshot? snapshot;
    core.SecretKeyHandle? vaultKey;
    core.SecretKeyHandle? discoveryKey;
    core.SecretKeyHandle? entryDek;
    try {
      snapshot = await reveal(
        expected: expected,
        memberPrivateKey: memberPrivateKey,
      );
      _requireLifecycleState(snapshot.entry, entry.state);
      final vault = await _vaults.getEncryptedVault(vaultId);
      final organizationId = snapshot.entry['organizationId'];
      if (organizationId is! String ||
          vault['organizationId'] != organizationId) {
        throw const FormatException('Vault organization mismatch');
      }
      final generation = _int(vault, 'memberKeyGeneration');
      final epoch = _map(vault, 'currentKeyEpoch');
      final wrapper = _map(snapshot.entry, 'entryKey');
      final wrapperGeneration = wrapper['descriptor'] is Map
          ? _int(_map(wrapper, 'descriptor'), 'memberKeyGeneration')
          : _int(wrapper, 'memberKeyGeneration');
      if (wrapperGeneration > generation) {
        throw const FormatException('Entry key generation is from the future');
      }
      final member = MemberKeyAuthority.of(memberPrivateKey);
      vaultKey = await _keys.openMemberVaultKey(
        _map(vault, 'memberVaultKey'),
        memberPrivateKey,
        memberKeyVersion: member.keyVersion,
        expectedOrganizationId: member.organizationId,
        expectedVaultId: vaultId,
      );
      if (_entryV2 != null && wrapper['descriptor'] is Map) {
        discoveryKey = VaultCryptoService.openVaultDiscoveryKey(
          envelope: _map(vault, 'discoveryKey'),
          vaultKey: vaultKey,
          organizationId: organizationId,
          vaultId: vaultId,
          vdkVersion: _int(epoch, 'vdkVersion'),
        );
        await _restoreCanonicalV2(
          snapshot: snapshot,
          archived: archived,
          vaultId: vaultId,
          organizationId: organizationId,
          generation: generation,
          epoch: epoch,
          vaultKey: vaultKey,
          discoveryKey: discoveryKey,
          wrapper: wrapper,
        );
        return;
      }
      // Entries in the pre-canonical envelope format are read-only: they can
      // be read and exported, and move to the canonical format by export and
      // import into a new Vault.
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.legacyFormat,
      );
    } on CanonicalEntryDetailException {
      rethrow;
    } on DioException catch (error) {
      throw CanonicalEntryDetailException(_classifyDio(error));
    } on EnvelopeException {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    } on FormatException {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    } finally {
      snapshot?.clear();
      _dispose([vaultKey, discoveryKey, entryDek]);
    }
  }

  void _requireLifecycleState(
    Map<String, dynamic> entry,
    MemberEntryState expected,
  ) {
    final name = expected.name;
    final code = switch (expected) {
      MemberEntryState.active => 1,
      MemberEntryState.archived => 2,
      MemberEntryState.deleted => 3,
      MemberEntryState.unknown => -1,
    };
    final state = entry['state'];
    if (state != code &&
        state != name &&
        state != '${name[0].toUpperCase()}${name.substring(1)}') {
      throw const FormatException('Entry lifecycle state mismatch');
    }
  }

  /// The next revision of the MCP server [expected], exactly the revision the
  /// member sees, with its MemberSecret derived by [next]. Returns the body of
  /// the Entry update and the new MemberSecret, which the caller wipes.
  Future<({Map<String, dynamic> body, Uint8List secret, String revision})>
  prepareMcpUpdate({
    required EntryEntity expected,
    required core.SecretKeyHandle memberPrivateKey,
    required Uint8List Function(Uint8List current) next,
  }) async {
    if (expected.type != EntryType.mcp) {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    }
    OpenedVaultProjection? opened;
    try {
      await _requireNotBehind(expected);
      final head = await _openOpaqueHead(expected, memberPrivateKey);
      opened = head.vault;
      final entry = head.entry;
      _requireLifecycleState(entry, MemberEntryState.active);
      final descriptor = _map(_map(entry, 'entryKey'), 'descriptor');
      final rewrap =
          _int(descriptor, 'memberKeyGeneration') != opened.memberKeyGeneration;
      final keyVersion = _int(entry, 'currentKeyVersion');
      final revision = _increment(entry, 'currentRevision');
      final sealed = await head.crypto.resealMcp(
        organizationId: opened.organizationId,
        vaultId: expected.vaultId,
        entryId: expected.id,
        revision: int.parse(revision),
        entryKeyRevision:
            int.parse(descriptor['resourceRevision'] as String) +
            (rewrap ? 1 : 0),
        memberIndexRevision: int.parse(
          _increment(entry, 'memberIndexRevision'),
        ),
        agentDiscoveryRevision: int.parse(
          _increment(entry, 'agentDiscoveryRevisionHighWatermark'),
        ),
        entryKeyVersion: rewrap
            ? _incrementInt(keyVersion, 'entryKeyVersion')
            : keyVersion,
        vaultKeyVersion: opened.epoch.vaultKeyVersion,
        vdkVersion: opened.epoch.vdkVersion,
        memberKeyGeneration: opened.memberKeyGeneration,
        entryKey: _map(entry, 'entryKey'),
        memberIndex: _map(entry, 'memberIndex'),
        memberSecret: _map(entry, 'memberSecret'),
        vaultKey: opened.vaultKey,
        vaultDiscoveryKey:
            opened.vaultDiscoveryKey ??
            (throw const FormatException('Missing Discovery key')),
        operation: 2,
        next: next,
      );
      return (
        body: <String, dynamic>{
          'vaultId': expected.vaultId,
          'entryId': expected.id,
          'baseRevision': entry['currentRevision'],
          if (rewrap) 'newEntryKey': sealed.bundle.entryKey,
          'memberSecret': sealed.bundle.memberSecret,
          'memberIndex': sealed.bundle.memberIndex,
          'agentDiscoveryChanged': sealed.discoveryChanged,
          if (sealed.discoveryChanged)
            'agentDiscovery': sealed.bundle.agentDiscovery,
          'deliveryPolicy': EntryType.mcp.deliveryPolicyWire(),
          'grantEnvelopes': const <Object>[],
          'scriptGrantPackages': const <Object>[],
          'revokedScriptGrantIds': const <Object>[],
        },
        secret: sealed.secret,
        revision: revision,
      );
    } on EnvelopeException {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    } on FormatException {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    } finally {
      _dispose([opened?.vaultKey, opened?.vaultDiscoveryKey]);
    }
  }

  /// Restores an MCP server from exactly the revision the Member sees in the
  /// local index, with its MCP keys unchanged.
  Future<void> _restoreMcp(
    EntryEntity expected,
    MemberEntryState state,
    core.SecretKeyHandle memberPrivateKey,
  ) async {
    OpenedVaultProjection? opened;
    try {
      await _requireNotBehind(expected);
      final head = await _openOpaqueHead(expected, memberPrivateKey);
      opened = head.vault;
      final entry = head.entry;
      _requireLifecycleState(entry, state);
      final descriptor = _map(_map(entry, 'entryKey'), 'descriptor');
      final rewrap =
          _int(descriptor, 'memberKeyGeneration') != opened.memberKeyGeneration;
      final keyVersion = _int(entry, 'currentKeyVersion');
      final bundle = await head.crypto.resealMcpForRestore(
        organizationId: opened.organizationId,
        vaultId: expected.vaultId,
        entryId: expected.id,
        revision: int.parse(_increment(entry, 'currentRevision')),
        entryKeyRevision:
            int.parse(descriptor['resourceRevision'] as String) +
            (rewrap ? 1 : 0),
        memberIndexRevision: int.parse(
          _increment(entry, 'memberIndexRevision'),
        ),
        agentDiscoveryRevision: int.parse(
          _increment(entry, 'agentDiscoveryRevisionHighWatermark'),
        ),
        entryKeyVersion: rewrap
            ? _incrementInt(keyVersion, 'entryKeyVersion')
            : keyVersion,
        vaultKeyVersion: opened.epoch.vaultKeyVersion,
        vdkVersion: opened.epoch.vdkVersion,
        memberKeyGeneration: opened.memberKeyGeneration,
        entryKey: _map(entry, 'entryKey'),
        memberIndex: _map(entry, 'memberIndex'),
        memberSecret: _map(entry, 'memberSecret'),
        vaultKey: opened.vaultKey,
        vaultDiscoveryKey:
            opened.vaultDiscoveryKey ??
            (throw const FormatException('Missing Discovery key')),
      );
      await _commitRestore(expected.vaultId, expected.id, {
        'baseRevision': entry['currentRevision'],
        if (rewrap) 'newEntryKey': bundle.entryKey,
        'memberSecret': bundle.memberSecret,
        'memberIndex': bundle.memberIndex,
        'agentDiscovery': bundle.agentDiscovery,
        'grantEnvelopes': const <Object>[],
      });
    } on DioException catch (error) {
      throw CanonicalEntryDetailException(_classifyDio(error));
    } on EnvelopeException {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    } on FormatException {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    } finally {
      _dispose([opened?.vaultKey, opened?.vaultDiscoveryKey]);
    }
  }

  Future<void> _restoreCanonicalV2({
    required CanonicalEntrySnapshot snapshot,
    required MemberIndexEntry archived,
    required String vaultId,
    required String organizationId,
    required int generation,
    required Map<String, dynamic> epoch,
    required core.SecretKeyHandle vaultKey,
    required core.SecretKeyHandle discoveryKey,
    required Map<String, dynamic> wrapper,
  }) async {
    core.SecretKeyHandle? entryDek;
    try {
      final descriptor = _map(wrapper, 'descriptor');
      final wrapperGeneration = _int(descriptor, 'memberKeyGeneration');
      if (wrapperGeneration > generation) {
        throw const FormatException('Entry key generation is from the future');
      }
      entryDek = await _entryV2!.openEntryDek(
        entryKey: wrapper,
        vaultKey: vaultKey,
        organizationId: organizationId,
        vaultId: vaultId,
        entryId: archived.entryId,
      );
      final type = EntryTypeExtension.fromWire(archived.entryType);
      final policyValue = snapshot.secret['agentVisibilityPolicy'];
      if (policyValue is! Map) {
        throw const FormatException('Missing Agent visibility policy');
      }
      final policy = AgentVisibilityPolicy.fromJson(
        type,
        Map<String, dynamic>.from(policyValue),
        content: snapshot.payload,
      );
      final secret = _canonicalSecret(
        vaultId: vaultId,
        type: type,
        label: archived.memberLabel,
        agentLabel: policy.discoverable
            ? snapshot.secret['agentLabel'] as String? ?? archived.memberLabel
            : null,
        description: snapshot.secret['description'] as String? ?? '',
        icon: archived.iconReference ?? '',
        color: snapshot.secret['color'] as String?,
        content: snapshot.payload,
        policy: policy,
      );
      final nextRevision = int.parse(
        _increment(snapshot.entry, 'currentRevision'),
      );
      final nextIndexRevision = int.parse(
        _increment(snapshot.entry, 'memberIndexRevision'),
      );
      final nextDiscoveryRevision = int.parse(
        _increment(snapshot.entry, 'agentDiscoveryRevisionHighWatermark'),
      );
      var keyVersion = _int(snapshot.entry, 'currentKeyVersion');
      final rewrap = wrapperGeneration != generation;
      if (rewrap) keyVersion = _incrementInt(keyVersion, 'entryKeyVersion');
      final bundle = await _entryV2.seal(
        organizationId: organizationId,
        vaultId: vaultId,
        entryId: archived.entryId,
        revision: nextRevision,
        // A new Entry key starts its own wrapper revision history.
        entryKeyRevision: rewrap
            ? 1
            : int.parse(descriptor['resourceRevision'] as String),
        memberIndexRevision: nextIndexRevision,
        agentDiscoveryRevision: nextDiscoveryRevision,
        entryKeyVersion: keyVersion,
        vaultKeyVersion: _int(epoch, 'vaultKeyVersion'),
        vdkVersion: _int(epoch, 'vdkVersion'),
        memberKeyGeneration: generation,
        operation: 4,
        secret: secret,
        vaultKey: vaultKey,
        vaultDiscoveryKey: discoveryKey,
        existingEntryDek: entryDek,
      );
      final grants = await _refreshActiveGrants(
        organizationId: organizationId,
        vaultId: vaultId,
        entryId: archived.entryId,
        entryRevision: nextRevision,
        memberKeyGeneration: generation,
        secret: secret,
      );
      await _commitRestore(vaultId, archived.entryId, {
        'baseRevision': snapshot.entry['currentRevision'],
        if (rewrap) 'newEntryKey': bundle.entryKey,
        'memberSecret': bundle.memberSecret,
        'memberIndex': bundle.memberIndex,
        'agentDiscovery': bundle.agentDiscovery,
        'grantEnvelopes': grants,
      });
    } finally {
      entryDek?.dispose();
    }
  }

  Future<void> _commitRestore(
    String vaultId,
    String entryId,
    Map<String, dynamic> request,
  ) async {
    final response = await _commitAutoFillAwareMutation(
      () => _entries.restoreCanonicalEntry(vaultId, entryId, request),
      attempts: 2,
      coordinate: AutoFillEntryCoordinate(vaultId: vaultId, entryId: entryId),
    );
    if (response.statusCode == 409) {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.conflict,
      );
    }
    if (response.statusCode != 200) {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    }
  }

  @override
  Future<void> purgeDeleted({
    required String vaultId,
    required String entryId,
  }) async {
    try {
      final response = await _commitAutoFillAwareMutation(
        () => _entries.destroyEntry(vaultId, entryId),
        attempts: 2,
        coordinate: AutoFillEntryCoordinate(vaultId: vaultId, entryId: entryId),
      );
      if (response.statusCode == 204 || response.statusCode == 404) return;
      if (response.statusCode == 409) {
        throw const CanonicalEntryDetailException(
          CanonicalEntryDetailError.conflict,
        );
      }
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    } on DioException catch (error) {
      throw CanonicalEntryDetailException(_classifyDio(error));
    }
  }

  MemberSecret _canonicalSecret({
    required String vaultId,
    required EntryType type,
    required String label,
    required String? agentLabel,
    required String description,
    required String icon,
    String? color,
    required Map<String, dynamic> content,
    required AgentVisibilityPolicy policy,
  }) {
    if (type == EntryType.script) {
      final execution = content['execution'];
      final refs = content['refs'];
      if (execution is! Map || refs is! List || refs.length > 64) {
        throw const FormatException('Malformed Script execution metadata');
      }
      ScriptExecutionMetadata.fromJson(Map<String, dynamic>.from(execution));
      final environments = <String>{};
      for (final raw in refs) {
        if (raw is! Map ||
            raw['vaultId'] != vaultId ||
            raw['entryId'] is! String ||
            raw['fieldId'] is! String ||
            !isScriptReferenceFieldId(raw['fieldId'] as String) ||
            raw['env'] is! String ||
            !isAllowedScriptReferenceEnvironment(raw['env'] as String) ||
            !environments.add((raw['env'] as String).toUpperCase())) {
          throw const FormatException('Invalid Script reference');
        }
      }
    }
    final custom = (content['fields'] as List? ?? const [])
        .whereType<Map>()
        .map(
          (field) => VaultCustomField(
            id: VaultCustomField.bareId(field['id'] as String),
            label: field['label'] as String? ?? '',
            kind: field['type'] as String,
            value: field['value'],
          ),
        )
        .toList(growable: false);
    final body = switch (type) {
      EntryType.key => KeySecretContent(
        value: content['value'] as String,
        url: content['url'] as String?,
        notes: content['notes'] as String?,
        customFields: custom,
      ),
      EntryType.credential => CredentialSecretContent(
        username: content['username'] as String,
        password: content['password'] as String,
        url: content['url'] as String?,
        urlDomain: _domain(content['url'] as String? ?? ''),
        totp: switch (content['totp']) {
          null => null,
          final Map config => CredentialSecretContent.canonicalTotp(config),
          final String uri => CredentialSecretContent.canonicalTotp(
            TotpConfig.parseUri(uri)?.toJson() ??
                (throw const FormatException(
                  'Invalid native TOTP configuration',
                )),
          ),
          _ => throw const FormatException('Invalid native TOTP configuration'),
        },
        notes: content['notes'] as String?,
        customFields: custom,
      ),
      EntryType.script => ScriptSecretContent(
        source: content['script'] as String,
        interpreter: content['interpreter'] as String,
        refs: (content['refs'] as List)
            .map((value) => Map<String, Object?>.from(value as Map))
            .toList(),
        execution: content['execution'] is Map
            ? Map<String, Object?>.from(content['execution'] as Map)
            : null,
        notes: content['notes'] as String?,
        customFields: custom,
      ),
      EntryType.creditCard => CreditCardSecretContent(
        cardholderName: content['cardholderName'] as String,
        cardNumber: content['cardNumber'] as String,
        cvv: content['cvv'] as String?,
        expiryMonth: content['expiryMonth'] as String,
        expiryYear: content['expiryYear'] as String,
        billingAddress: content['billingAddress'] as String?,
        notes: content['notes'] as String?,
        customFields: custom,
      ),
      EntryType.passkey => PasskeySecretContent(
        values: Map<String, Object?>.from(content)..remove('fields'),
        customFields: custom,
      ),
      EntryType.mcp || EntryType.unsupported => throw const FormatException(
        'Unsupported Entry type',
      ),
    };
    String? canonicalId(String id) => switch ((type, id)) {
      (EntryType.key, 'value') => 'key.value',
      (EntryType.key, 'url') when content['url'] != null => 'key.url',
      (EntryType.key, 'url') => null,
      (EntryType.key, 'notes') => 'notes',
      (EntryType.credential, 'username') => 'credential.username',
      (EntryType.credential, 'password') => 'credential.password',
      (EntryType.credential, 'url') => 'credential.url',
      (EntryType.credential, 'urlDomain') => 'credential.urlDomain',
      (EntryType.credential, 'totp') => 'credential.totp',
      (EntryType.script, 'script') => 'script.source',
      (EntryType.script, 'interpreter') => 'script.interpreter',
      (EntryType.script, 'refs') => 'script.refs',
      (EntryType.creditCard, final value)
          when const {
            'cardholderName',
            'cardNumber',
            'expiryMonth',
            'expiryYear',
            'billingAddress',
          }.contains(value) =>
        'creditCard.$value',
      (_, final value) when custom.any((field) => field.id == value) =>
        'custom:$value',
      _ => id,
    };
    final access = <String, AgentFieldAccess>{
      'memberLabel': AgentFieldAccess.never,
      'icon': AgentFieldAccess.never,
      'color': AgentFieldAccess.never,
      'entryType': policy.discoverable
          ? AgentFieldAccess.discovery
          : AgentFieldAccess.never,
      'agentLabel': policy.discoverable
          ? AgentFieldAccess.discovery
          : AgentFieldAccess.never,
      'description': AgentFieldAccess.never,
    };
    for (final item in policy.fields.entries) {
      final id = canonicalId(item.key);
      if (id != null) {
        access[id] = AgentFieldAccess.values.byName(item.value.wireName);
      }
    }
    access.remove('cvv');
    access.remove('creditCard.cvv');
    if (type == EntryType.creditCard && content['cvv'] != null) {
      access['creditCard.cvv'] = AgentFieldAccess.never;
    }
    for (final id in body.fieldValues().keys) {
      access.putIfAbsent(
        id,
        () => id == 'credential.totp'
            ? AgentFieldAccess.onGrantDerived
            : id.startsWith('script.') && id != 'script.interpreter'
            ? AgentFieldAccess.onGrantRuntime
            : type == EntryType.passkey
            ? AgentFieldAccess.never
            : AgentFieldAccess.onGrantValue,
      );
    }
    for (final field in custom) {
      access.putIfAbsent(field.fieldId, () => AgentFieldAccess.never);
    }
    // Editing can remove fields while the form still carries their previous
    // policy. Retain policy only for the new schema; never change the access
    // mode of a surviving field or the owner's retained grant selection.
    final currentFieldIds = {
      'memberLabel',
      'agentLabel',
      'description',
      'icon',
      'color',
      'entryType',
      ...body.fieldValues().keys,
      ...custom.map((field) => field.fieldId),
    };
    access.removeWhere((id, _) => !currentFieldIds.contains(id));
    return MemberSecret(
      entryType: VaultEntryType.values[type.index],
      memberLabel: label,
      agentLabel: agentLabel,
      description: description.isEmpty ? null : description,
      icon: VaultPlaintextIcon.fromReference(icon),
      color: color,
      discoverable: policy.discoverable,
      content: body,
      agentFieldAccess: access,
    );
  }

  String? _domain(String raw) => boundaryCredentialHost(raw);

  /// Re-seals every active GRANULAR grant on this Entry to the published
  /// suite of its Agent key; a recipient still on a read-only suite fails the
  /// whole edit with [KeyMigrationPendingException] instead of being skipped.
  Future<List<Map<String, dynamic>>> _refreshActiveGrants({
    required String organizationId,
    required String vaultId,
    required String entryId,
    required int entryRevision,
    required int memberKeyGeneration,
    required MemberSecret secret,
  }) async {
    final active = <GrantModel>[];
    String? cursor;
    final seen = <String>{};
    do {
      final page = await _grants.listGrants(
        vaultId,
        status: 'active',
        cursor: cursor,
        pageSize: 100,
      );
      active.addAll(page.grants);
      if (active.length > 1000) {
        throw const FormatException('Active grant refresh exceeds limit');
      }
      cursor = page.nextCursor;
      if (cursor != null && !seen.add(cursor)) {
        throw const FormatException('Repeated active grant cursor');
      }
    } while (cursor != null);
    final result = <Map<String, dynamic>>[];
    final canonical = secret.toJson();
    for (final model in active) {
      final grant = model.toEntity();
      if (grant.scope != GrantScope.granular) continue;
      final scopes = grant.entryScopes
          .where((scope) => scope.entryId == entryId)
          .toList();
      if (scopes.isEmpty) continue;
      final agentId = grant.agentId;
      final publicKey = grant.agentPublicKey;
      final recipientKeyVersion = grant.recipientAgentKeyVersion;
      if (scopes.length != 1 ||
          agentId == null ||
          publicKey == null ||
          publicKey.isEmpty ||
          recipientKeyVersion == null) {
        throw const FormatException('Incomplete active grant metadata');
      }
      final entryV2 =
          _entryV2 ??
          (throw const FormatException('Missing canonical grant cryptography'));
      final scope = scopes.single;
      final entryType = secret.entryType;
      final allowed = AgentVisibilityProjector.grantableFieldIds(
        canonical,
      ).map((id) => _canonicalGrantFieldId(entryType, id)).toSet();
      final fields =
          (scope.fieldSelectionMode == 'all'
                  ? allowed
                  : scope.fieldSelectionMode == 'selected'
                  ? scope.selectedFieldIds ?? scope.fieldIds
                  : scope.fieldIds)
              .map((id) => _canonicalGrantFieldId(entryType, id))
              .where(allowed.contains)
              .toList()
            ..sort();
      if (fields.isEmpty) {
        throw const FormatException('Entry has no grantable fields');
      }
      final remaining = grant.queryLimit == null
          ? null
          : grant.queryLimit! - (grant.queryCount ?? 0);
      if (remaining != null && remaining <= 0) {
        throw const FormatException('Active grant has no remaining uses');
      }
      final agentKeySuite = _agentKeySuite(grant.agentKeySuiteId);
      final recipient = VaultProtocolBytes.base64Decode(
        publicKey,
        maximumBytes: agentKeySuite.publicKeyBytes,
      );
      try {
        final envelope = entryV2.sealGrant(
          organizationId: organizationId,
          vaultId: vaultId,
          entryId: entryId,
          grantId: grant.id,
          agentId: agentId,
          entryRevision: entryRevision,
          memberKeyGeneration: memberKeyGeneration,
          agentPublicKey: recipient,
          agentKeySuite: agentKeySuite,
          recipientKeyVersion: recipientKeyVersion,
          approvedMethods: _methodBits(grant.methods),
          deliveryPolicy: EntryType.values
              .byName(entryType.name)
              .deliveryPolicyCode(),
          secret: canonical,
          approvedFieldIds: fields,
          grantEnvelopeRevision: int.parse(
            _incrementValue(
              scope.grantEnvelopeRevision,
              'grantEnvelopeRevision',
            ),
          ),
          grantKeyVersion: _incrementInt(
            scope.grantKeyVersion,
            'grantKeyVersion',
          ),
          expiresAt: grant.expiresAt,
          remainingUses: remaining,
        );
        final envelopeFieldIds = (envelope['fieldIds']! as List).cast<String>();
        if (envelopeFieldIds.length != fields.length ||
            envelopeFieldIds.indexed.any(
              (item) => item.$2 != fields[item.$1],
            )) {
          throw const FormatException('Grant field projection drift');
        }
        result.add(Map<String, dynamic>.from(envelope));
      } finally {
        recipient.fillRange(0, recipient.length, 0);
      }
    }
    return result;
  }

  Future<({List<Map<String, dynamic>> packages, List<String> revokedGrantIds})>
  _refreshActiveScriptGrants({
    required String organizationId,
    required String vaultId,
    required String updatedEntryId,
    required String updatedEntryRevision,
    required bool updatedEntryRemainsScript,
    required MemberSecret updatedSecret,
    required Map<String, dynamic> updatedPayload,
    required Map<String, dynamic> updatedEntry,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    final active = <GrantModel>[];
    final seen = <String>{};
    String? cursor;
    do {
      final page = await _grants.listGrants(
        vaultId,
        status: 'active',
        cursor: cursor,
        pageSize: 100,
      );
      active.addAll(page.grants);
      if (active.length > 1000) {
        throw const FormatException('Active grant refresh exceeds limit');
      }
      cursor = page.nextCursor;
      if (cursor != null && !seen.add(cursor)) {
        throw const FormatException('Repeated active grant cursor');
      }
    } while (cursor != null);

    final affected = active
        .map((model) => model.toEntity())
        .where(
          (grant) =>
              grant.scope == GrantScope.scriptExecution &&
              grant.scriptScopes.any(
                (scope) => scope.entryId == updatedEntryId,
              ),
        )
        .toList(growable: false);
    if (affected.isEmpty) {
      return (
        packages: const <Map<String, dynamic>>[],
        revokedGrantIds: const <String>[],
      );
    }

    final revokedGrantIds = affected
        .where(
          (grant) =>
              !updatedEntryRemainsScript && grant.entryId == updatedEntryId,
        )
        .map((grant) => grant.id)
        .toList(growable: false);
    final refreshable = affected
        .where((grant) => !revokedGrantIds.contains(grant.id))
        .toList(growable: false);
    if (refreshable.isEmpty) {
      return (
        packages: const <Map<String, dynamic>>[],
        revokedGrantIds: revokedGrantIds,
      );
    }

    final loaded = await _vaults.getEncryptedVault(vaultId);
    final migration = _signingKeyMigration;
    final vault = migration == null
        ? await _requireHybridWithoutMigration(loaded)
        : await migration.requireHybridSigningKey(
            organizationId: organizationId,
            vaultId: vaultId,
            memberPrivateKey: memberPrivateKey,
            vault: loaded,
          );
    if (!identical(vault, loaded)) {
      // The migration rebuilt every package under the new key; refresh from
      // the migrated grants.
      return _refreshActiveScriptGrants(
        organizationId: organizationId,
        vaultId: vaultId,
        updatedEntryId: updatedEntryId,
        updatedEntryRevision: updatedEntryRevision,
        updatedEntryRemainsScript: updatedEntryRemainsScript,
        updatedSecret: updatedSecret,
        updatedPayload: updatedPayload,
        updatedEntry: updatedEntry,
        memberPrivateKey: memberPrivateKey,
      );
    }
    final opened = <String, CanonicalEntrySnapshot>{};
    final projections = <CanonicalScriptReference>[];
    final encoded = <Uint8List>[];
    final recipientKeys = <Uint8List>[];
    core.SecretKeyHandle? vaultKey;
    VaultSigner? signer;
    try {
      final vaultOrganizationId = vault['organizationId'];
      final memberKeyGeneration = vault['memberKeyGeneration'];
      final epochValue = vault['currentKeyEpoch'];
      if (vaultOrganizationId != organizationId ||
          memberKeyGeneration is! int ||
          epochValue is! Map) {
        throw const FormatException('Malformed encrypted Vault key context');
      }
      final epoch = Map<String, dynamic>.from(epochValue);
      final vaultKeyVersion = epoch['vaultKeyVersion'];
      if (vaultKeyVersion is! int) {
        throw const FormatException('Malformed encrypted Vault key epoch');
      }
      final member = MemberKeyAuthority.of(memberPrivateKey);
      vaultKey = await _keys.openMemberVaultKey(
        Map<String, dynamic>.from(vault['memberVaultKey'] as Map),
        memberPrivateKey,
        memberKeyVersion: member.keyVersion,
        expectedOrganizationId: member.organizationId,
        expectedVaultId: vaultId,
        expectedVaultKeyVersion: vaultKeyVersion,
        expectedMemberKeyGeneration: memberKeyGeneration,
      );
      signer = await _keys.openVaultSigner(vault: vault, vaultKey: vaultKey);
      Future<CanonicalEntrySnapshot> revealEntry(String entryId) async {
        final cached = opened[entryId];
        if (cached != null) return cached;
        final value = await reveal(
          expected: EntryEntity(
            id: entryId,
            vaultId: vaultId,
            label: '',
            type: EntryType.key,
            createdAt: DateTime.fromMillisecondsSinceEpoch(0),
            updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
          ),
          memberPrivateKey: memberPrivateKey,
        );
        opened[entryId] = value;
        return value;
      }

      final updatedEntryMap = <String, dynamic>{
        ...updatedEntry,
        'organizationId': organizationId,
        'vaultId': vaultId,
        'id': updatedEntryId,
        'currentRevision': updatedEntryRevision,
      };
      final result = <Map<String, dynamic>>[];
      for (final grant in refreshable) {
        final scriptEntryId = grant.entryId;
        final publicKey = grant.agentPublicKey;
        final recipientVersion = grant.recipientAgentKeyVersion;
        final agentId = grant.agentId;
        final accessEpoch = grant.agentAccessEpoch;
        final packageRevision = int.tryParse(grant.scriptPackageRevision ?? '');
        if (scriptEntryId == null ||
            publicKey == null ||
            recipientVersion == null ||
            agentId == null ||
            accessEpoch == null ||
            packageRevision == null) {
          throw const FormatException('Incomplete Script grant metadata');
        }
        final Map<String, dynamic> scriptEntry;
        final Map<String, dynamic> scriptPayload;
        if (scriptEntryId == updatedEntryId) {
          scriptEntry = updatedEntryMap;
          scriptPayload = updatedPayload;
        } else {
          final scriptSnapshot = await revealEntry(scriptEntryId);
          if (scriptSnapshot.secret['entryType'] != EntryType.script.toWire()) {
            throw const FormatException('Script grant parent is not a Script');
          }
          scriptEntry = scriptSnapshot.entry;
          scriptPayload = scriptSnapshot.payload;
        }

        final referenceInputs = <ScriptExecutionPackageEntryInput>[];
        final fieldIdsByEntry = <String, Set<String>>{};
        for (final reference in ScriptRef.listFromPayload(scriptPayload)) {
          fieldIdsByEntry
              .putIfAbsent(reference.entryId, () => <String>{})
              .add(reference.field);
        }
        final referenceIds = fieldIdsByEntry.keys.toList()..sort();
        for (final referenceId in referenceIds) {
          if (referenceId == updatedEntryId) {
            final bytes = VaultPlaintextCodec.encode(
              VaultPlaintextKind.memberSecret,
              updatedSecret.toJson(),
            );
            encoded.add(bytes);
            referenceInputs.add(
              ScriptExecutionPackageEntryInput(
                entryId: referenceId,
                entryRevision: updatedEntryRevision,
                encodedMemberSecret: bytes,
              ),
            );
          } else {
            final reference = await openScriptReference(
              expected: EntryEntity(
                id: referenceId,
                vaultId: vaultId,
                label: '',
                type: EntryType.key,
                createdAt: DateTime.fromMillisecondsSinceEpoch(0),
                updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
              ),
              memberPrivateKey: memberPrivateKey,
            );
            projections.add(reference);
            referenceInputs.add(
              ScriptExecutionPackageEntryInput(
                entryId: referenceId,
                entryRevision: reference.entryRevision,
                encodedMemberSecret: reference.encodedMemberSecret,
              ),
            );
          }
        }
        final agentKeySuite = _agentKeySuite(grant.agentKeySuiteId);
        final recipientKey = VaultProtocolBytes.base64Decode(
          publicKey,
          maximumBytes: agentKeySuite.publicKeyBytes,
        );
        recipientKeys.add(recipientKey);
        result.add(
          await _scriptPackages.seal(
            grantId: grant.id,
            packageRevision: packageRevision + 1,
            agentId: agentId,
            agentAccessEpoch: accessEpoch,
            agentPublicKey: recipientKey,
            agentKeySuite: agentKeySuite,
            recipientAgentKeyVersion: recipientVersion,
            signer: signer,
            scriptEntry: scriptEntry,
            scriptPayload: scriptPayload,
            referencedEntries: referenceInputs,
          ),
        );
      }
      return (packages: result, revokedGrantIds: revokedGrantIds);
    } finally {
      vaultKey?.dispose();
      signer?.dispose();
      for (final snapshot in opened.values) {
        snapshot.clear();
      }
      for (final projection in projections) {
        projection.clear();
      }
      for (final bytes in encoded) {
        bytes.fillRange(0, bytes.length, 0);
      }
      for (final key in recipientKeys) {
        key.fillRange(0, key.length, 0);
      }
    }
  }

  /// Without the migration service an Ed25519 Vault is never re-signed.
  Future<Map<String, dynamic>> _requireHybridWithoutMigration(
    Map<String, dynamic> vault,
  ) async {
    final publication = vaultSigningPublication(
      vault['vaultManifestSigningPublicKey'],
      await _keys.signatureSuites(),
    );
    if (publication.signatureSuiteId == SignatureSuiteIds.ed25519) {
      throw StateError('Vault signing key migration is unavailable');
    }
    return vault;
  }

  /// Rebuilds Script packages for a new Vault signing key as in-place
  /// refreshes: the same grant, Agent recipient key, Script revision and
  /// scope revisions as the current package, `packageRevision + 1` and a
  /// fresh package DEK. A Script or referenced Entry whose current revision
  /// differs from the package scope fails instead of widening the grant.
  @override
  Future<List<Map<String, Object?>>> rebuildScriptPackagesForSigningKey({
    required String organizationId,
    required String vaultId,
    required List<VaultSigningKeyMigrationScriptGrant> grants,
    required VaultSigner signer,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    final result = <Map<String, Object?>>[];
    for (final grant in grants) {
      final package = grant.scriptExecutionPackage;
      final scriptEntryId = package['scriptEntryId'];
      final scriptRevision = package['scriptRevision'];
      final packageRevision = int.tryParse('${package['packageRevision']}');
      final accessEpoch = package['agentAccessEpoch'];
      final scopes = package['scopes'];
      if (package['organizationId'] != organizationId ||
          package['vaultId'] != vaultId ||
          package['grantId'] != grant.grantId ||
          package['agentId'] != grant.agentId ||
          scriptEntryId is! String ||
          scriptRevision is! String ||
          packageRevision == null ||
          accessEpoch is! int ||
          scopes is! List) {
        throw const FormatException('Malformed Script execution package');
      }
      final scopeRevisions = <String, Object?>{
        for (final scope in scopes.whereType<Map>())
          scope['entryId'] as String: scope['entryRevision'],
      };
      CanonicalEntrySnapshot? script;
      final projections = <CanonicalScriptReference>[];
      Uint8List? recipientKey;
      try {
        script = await reveal(
          expected: EntryEntity(
            id: scriptEntryId,
            vaultId: vaultId,
            label: '',
            type: EntryType.script,
            createdAt: DateTime.fromMillisecondsSinceEpoch(0),
            updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
          ),
          memberPrivateKey: memberPrivateKey,
        );
        if (script.secret['entryType'] != EntryType.script.toWire() ||
            script.entry['currentRevision'] != scriptRevision ||
            scopeRevisions[scriptEntryId] != scriptRevision) {
          throw const FormatException('Script package is not current');
        }
        final fieldIdsByEntry = <String, Set<String>>{};
        for (final reference in ScriptRef.listFromPayload(script.payload)) {
          fieldIdsByEntry
              .putIfAbsent(reference.entryId, () => <String>{})
              .add(reference.field);
        }
        if (scopeRevisions.length != fieldIdsByEntry.length + 1) {
          throw const FormatException('Script package is not current');
        }
        final inputs = <ScriptExecutionPackageEntryInput>[];
        for (final entryId in fieldIdsByEntry.keys.toList()..sort()) {
          final projection = await openScriptReference(
            expected: EntryEntity(
              id: entryId,
              vaultId: vaultId,
              label: '',
              type: EntryType.key,
              createdAt: DateTime.fromMillisecondsSinceEpoch(0),
              updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
            ),
            memberPrivateKey: memberPrivateKey,
          );
          projections.add(projection);
          if (scopeRevisions[entryId] != projection.entryRevision) {
            throw const FormatException('Script package is not current');
          }
          inputs.add(
            ScriptExecutionPackageEntryInput(
              entryId: projection.entryId,
              entryRevision: projection.entryRevision,
              encodedMemberSecret: projection.encodedMemberSecret,
            ),
          );
        }
        final agentKeySuite = _agentKeySuite(grant.keySuiteId);
        recipientKey = VaultProtocolBytes.base64Decode(
          grant.publicKey,
          maximumBytes: agentKeySuite.publicKeyBytes,
        );
        result.add(
          await _scriptPackages.seal(
            grantId: grant.grantId,
            packageRevision: packageRevision + 1,
            agentId: grant.agentId,
            agentAccessEpoch: accessEpoch,
            agentPublicKey: recipientKey,
            agentKeySuite: agentKeySuite,
            recipientAgentKeyVersion: grant.recipientKeyVersion,
            signer: signer,
            scriptEntry: script.entry,
            scriptPayload: script.payload,
            referencedEntries: inputs,
          ),
        );
      } finally {
        script?.clear();
        for (final projection in projections) {
          projection.clear();
        }
        recipientKey?.fillRange(0, recipientKey.length, 0);
      }
    }
    return result;
  }

  String _canonicalGrantFieldId(VaultEntryType type, String id) => switch ((
    type,
    id,
  )) {
    (VaultEntryType.key, 'value') => 'key.value',
    (VaultEntryType.key, 'url') => 'key.url',
    (VaultEntryType.key, 'notes') => 'key.notes',
    (VaultEntryType.credential, 'username') => 'credential.username',
    (VaultEntryType.credential, 'password') => 'credential.password',
    (VaultEntryType.credential, 'url') => 'credential.url',
    (VaultEntryType.credential, 'urlDomain') => 'credential.urlDomain',
    (VaultEntryType.credential, 'totp') => 'credential.totp',
    (VaultEntryType.script, 'script') => 'script.source',
    (VaultEntryType.script, 'interpreter') => 'script.interpreter',
    (VaultEntryType.script, 'refs') => 'script.refs',
    (VaultEntryType.creditCard, final value)
        when const {
          'cardholderName',
          'cardNumber',
          'expiryMonth',
          'expiryYear',
          'billingAddress',
        }.contains(value) =>
      'creditCard.$value',
    (_, final value)
        when value == 'notes' ||
            value == 'description' ||
            value == 'agentLabel' ||
            value.contains('.') =>
      value,
    (_, final value) => value.startsWith('custom:') ? value : 'custom:$value',
  };

  int _methodBits(List<GrantMethod> methods) {
    var bits = 0;
    for (final method in methods) {
      bits |= switch (method) {
        GrantMethod.get => 1,
        GrantMethod.exec => 2,
        GrantMethod.inject => 4,
      };
    }
    if (bits == 0) throw const FormatException('Active grant has no methods');
    return bits;
  }

  String _incrementValue(String? raw, String name) {
    if (raw == null || !RegExp(r'^[1-9][0-9]*$').hasMatch(raw)) {
      throw FormatException('$name invalid');
    }
    final value = BigInt.parse(raw);
    if (value >= (BigInt.one << 64) - BigInt.one) {
      throw FormatException('$name overflow');
    }
    return (value + BigInt.one).toString();
  }

  int _incrementInt(int? raw, String name) {
    if (raw == null || raw < 1 || raw >= 0xffffffff) {
      throw FormatException('$name invalid');
    }
    return raw + 1;
  }

  void _validateScope(Map<String, dynamic> value, EntryEntity expected) {
    if (value['vaultId'] != expected.vaultId || value['id'] != expected.id) {
      throw const FormatException('Entry scope mismatch');
    }
    if (!expected.type.isGeneric) {
      throw const FormatException('Unsupported Entry type');
    }
    _map(value, 'entryKey');
    _map(value, 'memberSecret');
  }

  Map<String, dynamic> _decodeCanonicalObject(Uint8List bytes) {
    final text = utf8.decode(bytes, allowMalformed: false);
    final decoded = jsonDecode(text);
    if (decoded is! Map || canonicalizeVaultJson(decoded) != text) {
      throw const FormatException('Non-canonical JSON');
    }
    return Map<String, dynamic>.from(decoded);
  }

  String _increment(Map<String, dynamic> value, String key) {
    final raw = value[key];
    if (raw is! String || !RegExp(r'^(0|[1-9][0-9]*)$').hasMatch(raw)) {
      throw FormatException('$key must be a canonical integer string');
    }
    final parsed = BigInt.parse(raw);
    final maximum = (BigInt.one << 64) - BigInt.one;
    if (parsed >= maximum) throw FormatException('$key overflow');
    return (parsed + BigInt.one).toString();
  }

  int _int(Map<String, dynamic> value, String key) {
    final result = value[key];
    if (result is! int || result < 0) throw FormatException('$key invalid');
    return result;
  }

  Map<String, dynamic> _map(Map<String, dynamic> value, String key) {
    final nested = value[key];
    if (nested is! Map) throw FormatException('$key must be an object');
    return Map<String, dynamic>.from(nested);
  }

  void _rejectRetiredCreditCardFields({
    required Object? entryType,
    required Map<String, dynamic> content,
  }) {
    if (entryType == EntryType.creditCard.toWire() ||
        entryType == 'CREDIT_CARD' ||
        entryType == 'creditCard') {
      CreditCardPayload.rejectRetiredDedicatedFields(content);
    }
  }

  AgentVisibilityPolicy _policyForUpdatedContent(
    EntryType type,
    Map<String, dynamic> content,
    AgentVisibilityPolicy policy, {
    required Map<String, dynamic> previousContent,
  }) {
    final previousFields =
        previousContent['fields'] ?? previousContent['customFields'];
    final previousIds = previousFields is List
        ? previousFields.whereType<Map>().map((field) => field['id']).toSet()
        : <Object?>{};
    final fields = Map<String, visibility.AgentFieldAccess>.from(policy.fields);
    if (type == EntryType.credential &&
        previousContent['totp'] != null &&
        !fields.containsKey('totp') &&
        !fields.containsKey('credential.totp')) {
      // Normalizing an existing native configuration must not grant access.
      fields['totp'] = visibility.AgentFieldAccess.never;
    }
    final customFields = <String, visibility.AgentFieldAccess>{};
    final rawCustomFields = content['fields'];
    if (rawCustomFields is List) {
      for (final rawField in rawCustomFields.whereType<Map>()) {
        final id = rawField['id'];
        if (id is! String) continue;
        customFields[id] = switch (rawField['type']) {
          'totp' => visibility.AgentFieldAccess.onGrantDerived,
          'text' || 'multiline' || 'concealed'
              when type == EntryType.creditCard ||
                  type == EntryType.script ||
                  type == EntryType.passkey =>
            visibility.AgentFieldAccess.onGrantRuntime,
          'text' ||
          'multiline' ||
          'concealed' => visibility.AgentFieldAccess.onGrantValue,
          _ => visibility.AgentFieldAccess.never,
        };
      }
    }
    // Newly added identities get the same access as at creation. Missing policy
    // on an existing field remains private, and an owner's explicit restriction
    // survives replacement.
    for (final entry in customFields.entries) {
      if (!previousIds.contains(entry.key)) {
        fields.putIfAbsent(entry.key, () => entry.value);
      }
    }
    if (type != EntryType.creditCard) return policy.copyWith(fields: fields);
    fields.removeWhere(
      (id, _) =>
          !const {
            'memberLabel',
            'agentLabel',
            'description',
            'icon',
            'color',
            'entryType',
            'notes',
            'cardholderName',
            'cardNumber',
            'expiryMonth',
            'expiryYear',
            'billingAddress',
          }.contains(id) &&
          !customFields.containsKey(id),
    );
    for (final field in const ['billingAddress']) {
      final value = content[field];
      fields[field] = value is String && value.isNotEmpty
          ? visibility.AgentFieldAccess.onGrantRuntime
          : visibility.AgentFieldAccess.never;
    }
    return policy.copyWith(fields: fields);
  }

  AgentVisibilityPolicy _policyForTypeTransition({
    required EntryType previousType,
    required EntryType nextType,
    required Map<String, dynamic> nextContent,
    required AgentVisibilityPolicy policy,
  }) {
    if (previousType == nextType) return policy;
    return AgentVisibilityPolicy(
      discoverable: policy.discoverable,
      fields: {
        for (final field in policy.fields.entries)
          if (AgentVisibilityPolicy.allowedFor(
            nextType,
            field.key,
            nextContent,
          ).contains(field.value))
            field.key: field.value,
      },
    );
  }

  CanonicalEntryDetailError _classifyDio(DioException error) {
    if (error.response == null) return CanonicalEntryDetailError.network;
    return switch (error.response?.statusCode) {
      403 => CanonicalEntryDetailError.forbidden,
      404 => CanonicalEntryDetailError.notFound,
      409 => CanonicalEntryDetailError.conflict,
      _ => CanonicalEntryDetailError.corrupt,
    };
  }

  Future<Response<T>> _commitAutoFillAwareMutation<T>(
    Future<Response<T>> Function() operation, {
    int attempts = 1,
    required AutoFillEntryCoordinate coordinate,
  }) async {
    // An AutoFill provider must never retain a pre-mutation password while a
    // canonical transition may already have committed. A concrete HTTP
    // response is definitive and permits an authoritative rebuild; a final
    // transport failure is ambiguous and intentionally leaves the cache empty.
    late final AutoFillMutationLease mutation;
    try {
      mutation = await _autoFillMutationNotifier.beginMutation(
        scope: {coordinate},
      );
    } catch (_) {
      // Native cache invalidation is a retryable local infrastructure
      // failure. The remote transition has not started, but callers still
      // require this service's typed error contract to clear pending UI state.
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.network,
      );
    }
    for (var attempt = 0; attempt < attempts; attempt += 1) {
      try {
        final response = await operation();
        await mutation.complete();
        return response;
      } on DioException catch (error) {
        if (error.response != null) {
          await mutation.complete();
          rethrow;
        }
        if (attempt + 1 == attempts) {
          await mutation.leaveAmbiguous();
          rethrow;
        }
      } catch (_) {
        await mutation.leaveAmbiguous();
        rethrow;
      }
    }
    throw StateError('Canonical mutation attempt budget exhausted');
  }

  void _dispose(Iterable<core.SecretKeyHandle?> keys) {
    for (final key in keys) {
      key?.dispose();
    }
  }

  void _wipe(Iterable<Uint8List?> values) {
    for (final value in values) {
      value?.fillRange(0, value.length, 0);
    }
  }
}

/// A grant without `agentKeySuiteId` predates suite publication and is legacy;
/// sealing to it then fails with `key-migration-pending`.
WrapperSuite _agentKeySuite(String? keySuiteId) => keySuiteId == null
    ? WrapperSuite.x25519SealedBoxV1
    : WrapperSuite.tryParse(keySuiteId) ??
          (throw const FormatException('Unknown Agent key suite'));
