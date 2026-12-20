import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../core/crypto/envelope/envelope_contract.dart';
import '../models/member_sync_models.dart';
import '../../domain/entities/entry_entity.dart';
import 'canonical_entry_detail_service.dart';
import 'entry_v2_crypto_service.dart';
import 'member_sync_service.dart';
import 'member_sync_session_authority_provider.dart';
import 'vault_rotation_crypto_service.dart';
import '../../../../core/crypto/member_key_authority.dart';

/// A canonical plaintext snapshot paired with the independently authenticated
/// finite access context that authorized its local ciphertext generation.
final class LocalCurrentEntryReveal {
  const LocalCurrentEntryReveal({
    required this.snapshot,
    required this.accessContext,
  });

  final CanonicalEntrySnapshot snapshot;
  final MemberOfflineAccessContext accessContext;

  /// Clears all mutable plaintext maps owned by this reveal.
  void clear() => snapshot.clear();
}

/// Opens one complete local current Entry without invoking any Entry endpoint.
/// All plaintext and raw keys remain method-local and are wiped by the caller
/// snapshot lifecycle and the `finally` block below.
class LocalCurrentEntryService {
  const LocalCurrentEntryService({
    required this._reader,
    required this._authorityProvider,
    required this._vaultKeys,
    required this._entryCrypto,
    required this._canonicalAdapter,
  });

  final LocalMemberEntryReader _reader;
  final MemberSyncSessionAuthorityProvider _authorityProvider;
  final VaultRotationCryptoService _vaultKeys;
  final EntryV2CryptoService _entryCrypto;
  final CanonicalEntryDetailService _canonicalAdapter;

  Future<CanonicalEntrySnapshot> reveal({
    required EntryEntity expected,
    required core.SecretKeyHandle memberPrivateKey,
  }) async => (await _reveal(
    vaultId: expected.vaultId,
    entryId: expected.id,
    memberPrivateKey: memberPrivateKey,
    expected: expected,
  )).snapshot;

  /// Opens by stable coordinates for shared reveal/copy/TOTP actions.
  Future<CanonicalEntrySnapshot> revealCurrent({
    required String vaultId,
    required String entryId,
    required core.SecretKeyHandle memberPrivateKey,
  }) async => (await _reveal(
    vaultId: vaultId,
    entryId: entryId,
    memberPrivateKey: memberPrivateKey,
  )).snapshot;

  /// Opens the current Entry together with the cache-independent access
  /// authority required by native AutoFill manifest construction.
  Future<LocalCurrentEntryReveal> revealCurrentWithAuthority({
    required String vaultId,
    required String entryId,
    required core.SecretKeyHandle memberPrivateKey,
  }) => _reveal(
    vaultId: vaultId,
    entryId: entryId,
    memberPrivateKey: memberPrivateKey,
  );

  Future<LocalCurrentEntryReveal> revealPreparedWithAuthority({
    required String vaultId,
    required String entryId,
    required core.SecretKeyHandle memberPrivateKey,
    required MemberPreparationAuthority authority,
  }) => _reveal(
    vaultId: vaultId,
    entryId: entryId,
    memberPrivateKey: memberPrivateKey,
    preparationAuthority: authority,
  );

  Future<LocalCurrentEntryReveal> _reveal({
    required String vaultId,
    required String entryId,
    required core.SecretKeyHandle memberPrivateKey,
    EntryEntity? expected,
    MemberPreparationAuthority? preparationAuthority,
  }) async {
    core.SecretKeyHandle? vaultKey;
    Map<String, dynamic>? canonical;
    Map<String, dynamic>? adaptedSecret;
    Map<String, dynamic>? adaptedPayload;
    var returningSnapshot = false;
    try {
      if (expected?.type.isGeneric == false) {
        throw const FormatException('Entry type has its own read flow');
      }
      preparationAuthority?.requireProvider(_authorityProvider);
      final authority =
          preparationAuthority?.claims ?? await _authorityProvider.current();
      final material = await _readActive(
        vaultId: vaultId,
        entryId: entryId,
        authority: authority,
        expected: expected,
        onRead: preparationAuthority?.validateCurrent,
      );
      final item = material.item;
      vaultKey = await _openVaultKey(
        vaultId,
        material,
        authority,
        memberPrivateKey,
      );
      preparationAuthority?.validateCurrent();
      canonical = await _entryCrypto.openMemberSecret(
        entryKey: item.entryKey!,
        memberSecret: item.memberSecret!,
        vaultKey: vaultKey,
        organizationId: authority.organizationId,
        vaultId: vaultId,
        entryId: entryId,
      );
      preparationAuthority?.validateCurrent();
      adaptedSecret = _canonicalAdapter.adaptCanonicalSecret(canonical);
      final payload = adaptedSecret['content'];
      if (payload is! Map) {
        throw const FormatException('Malformed local MemberSecret');
      }
      adaptedPayload = Map<String, dynamic>.from(payload);
      await _reader.revalidateCurrent(
        vaultId: vaultId,
        entryId: entryId,
        material: material,
        authority: authority,
        allowCompletedRenewal: preparationAuthority != null,
      );
      preparationAuthority?.validateCurrent();
      returningSnapshot = true;
      return LocalCurrentEntryReveal(
        snapshot: CanonicalEntrySnapshot(
          entry: <String, dynamic>{
            'id': item.entryId,
            'organizationId': authority.organizationId,
            'vaultId': vaultId,
            'state': item.state,
            'updatedAt': item.updatedAt?.toIso8601String(),
            'currentRevision': item.currentRevision,
            'memberIndexRevision': item.memberIndexRevision,
            'currentKeyVersion': item.currentKeyVersion,
            'entryKey': item.entryKey,
            'memberSecret': item.memberSecret,
          },
          secret: adaptedSecret,
          canonicalSecret: canonical,
          payload: adaptedPayload,
        ),
        accessContext: material.accessContext,
      );
    } on CanonicalEntryDetailException {
      rethrow;
    } on FormatException {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    } on EnvelopeException {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    } on LocalMemberEntryReadInvalidatedException {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.conflict,
      );
    } finally {
      if (!returningSnapshot) {
        adaptedPayload?.clear();
        adaptedSecret?.clear();
        canonical?.clear();
      }
      vaultKey?.dispose();
    }
  }

  /// Opens the current MemberSecret as bytes, only at exactly the revision and
  /// key version of [expected]. The caller wipes the returned buffer.
  Future<Uint8List> openSecretBytes({
    required EntryEntity expected,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    core.SecretKeyHandle? vaultKey;
    Uint8List? bytes;
    try {
      final authority = await _authorityProvider.current();
      final material = await _readActive(
        vaultId: expected.vaultId,
        entryId: expected.id,
        authority: authority,
        expected: expected,
      );
      vaultKey = await _openVaultKey(
        expected.vaultId,
        material,
        authority,
        memberPrivateKey,
      );
      bytes = await _entryCrypto.openMemberSecretBytes(
        entryKey: material.item.entryKey!,
        memberSecret: material.item.memberSecret!,
        vaultKey: vaultKey,
        organizationId: authority.organizationId,
        vaultId: expected.vaultId,
        entryId: expected.id,
      );
      await _reader.revalidateCurrent(
        vaultId: expected.vaultId,
        entryId: expected.id,
        material: material,
        authority: authority,
      );
      final result = bytes;
      bytes = null;
      return result;
    } on LocalMemberEntryReadInvalidatedException {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.conflict,
      );
    } on FormatException {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    } on EnvelopeException {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.corrupt,
      );
    } finally {
      bytes?.fillRange(0, bytes.length, 0);
      vaultKey?.dispose();
    }
  }

  Future<LocalMemberEntryMaterial> _readActive({
    required String vaultId,
    required String entryId,
    required MemberSyncSessionAuthority authority,
    EntryEntity? expected,
    void Function()? onRead,
  }) async {
    final material = await _reader.readCurrent(
      vaultId: vaultId,
      entryId: entryId,
      authority: authority,
    );
    onRead?.call();
    if (material == null) {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.notFound,
      );
    }
    final item = material.item;
    if ((expected != null &&
            (item.currentRevision != expected.currentRevision ||
                item.currentKeyVersion != expected.currentKeyVersion)) ||
        item.state != 'active') {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.conflict,
      );
    }
    return material;
  }

  Future<core.SecretKeyHandle> _openVaultKey(
    String vaultId,
    LocalMemberEntryMaterial material,
    MemberSyncSessionAuthority authority,
    core.SecretKeyHandle memberPrivateKey,
  ) => _vaultKeys.openMemberVaultKey(
    material.memberVaultKey,
    memberPrivateKey,
    memberKeyVersion: MemberKeyAuthority.of(memberPrivateKey).keyVersion,
    expectedOrganizationId: authority.organizationId,
    expectedVaultId: vaultId,
    expectedVaultKeyVersion: material.accessContext.vaultKeyVersion,
    expectedMemberKeyGeneration: material.accessContext.memberKeyGeneration,
  );
}
