import 'dart:async';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../vault/data/services/member_sync_service.dart';
import '../../vault/data/services/member_sync_session_authority_provider.dart';
import '../domain/autofill_cache_invalidator.dart';
import 'autofill_source_access_service.dart';
import 'passkey_identity_publisher.dart';
import 'provider_device_key_service.dart';

/// Authorizes the canonical ciphertext source after existing Member sync.
/// Does not open Entry secrets or create a second credential database.
final class AutoFillSourcePreparationService
    implements AutoFillPreparedCacheSynchronizer {
  AutoFillSourcePreparationService({
    required this._source,
    required this._metadata,
    required this._authority,
    this._passkeyIdentities,
    this._deviceKey,
  });

  final AutoFillSourceAccessService _source;
  final MemberAutoFillMetadataReader _metadata;
  final MemberSyncSessionAuthorityProvider _authority;
  final PasskeySuggestionPublisher? _passkeyIdentities;
  final ProviderDeviceKeyService? _deviceKey;
  final List<AutoFillSourceMutation> _failedRepairs = [];

  List<String>? _preparedVaultIds;
  void Function()? _validatePrepared;

  /// Reuses RAM indexes, never native authorization. The caller still publishes
  /// through the durable repair gate and native source acknowledgement.
  List<String>? preparedVaultIds() {
    final validate = _validatePrepared;
    if (validate == null) return null;
    try {
      validate();
      return _preparedVaultIds;
    } catch (_) {
      _validatePrepared = null;
      _preparedVaultIds = null;
      return null;
    }
  }

  @override
  Future<void> synchronizePrepared({
    required core.SecretKeyHandle privateKey,
    required Iterable<String> vaultIds,
  }) async {
    _validatePrepared = null;
    _preparedVaultIds = null;
    var ticket = await _source.ticket();
    final validateSession = _source.captureSessionGuard();
    try {
      final authority = await _authority.captureForPreparation();
      _source.validateAuthority(ticket, authority.claims);
      final snapshot = await _metadata.readAutoFillMetadata(
        vaultIds: vaultIds,
        authority: authority.claims,
      );
      await _metadata.revalidateAutoFillMetadata(
        snapshot,
        authority: authority.claims,
      );
      // Metadata waits for in-flight ciphertext commits. Those commits advance
      // the source fence, so publish against their settled epoch, retaining the
      // original session and metadata authority instead of the pre-read epoch.
      validateSession();
      ticket = await _source.ticket();
      validateSession();
      void validate() {
        validateSession();
        authority.validateCurrent();
        _source.validateAuthority(ticket, authority.claims);
        _metadata.validateAutoFillPublication(snapshot);
      }

      validate();
      for (final owner in _failedRepairs) {
        if (_source.ownsMutation(owner)) _source.complete(owner);
      }
      await _source.activate(expected: ticket, validateSource: validate);
      _failedRepairs.clear();
      validate();
      // Optional suggestions never delay or withdraw the source; native
      // rechecks the active session before and after replacing them.
      final passkeyIdentities = _passkeyIdentities;
      if (passkeyIdentities != null) {
        unawaited(
          passkeyIdentities
              .publish(
                privateKey: privateKey,
                vaultIds: List.of(snapshot.vaults.keys),
                ticket: ticket,
                validate: validate,
              )
              .catchError((Object _) {}),
        );
      }
      // Lets the iOS provider save passkeys later without app tokens; a
      // failure only leaves saving unavailable until the next attempt.
      final deviceKey = _deviceKey;
      if (deviceKey != null) {
        unawaited(
          deviceKey
              .ensureEnrolled(
                userId: authority.claims.principalId,
                organizationId: authority.claims.organizationId,
              )
              .catchError((Object _) {}),
        );
      }
      _preparedVaultIds = List.unmodifiable(snapshot.vaults.keys);
      _validatePrepared = _reuseValidator(
        ticket,
        authority,
        MemberAutoFillMetadata(
          readGeneration: snapshot.readGeneration,
          publicationRevision: snapshot.publicationRevision,
          contentRevision: snapshot.contentRevision,
          vaults: Map.unmodifiable({
            for (final vault in snapshot.vaults.entries)
              vault.key: MemberAutoFillVaultMetadata(
                context: vault.value.context,
                sequence: vault.value.sequence,
                entries: const [],
              ),
          }),
        ),
      );
    } catch (_) {
      if (_source.owns(ticket)) {
        _failedRepairs.add(await _source.invalidate());
      }
      rethrow;
    }
  }

  // Separate closure scope retains only value-free fences, never the original
  // snapshot with plaintext labels, usernames and domains after a Vault lock.
  void Function() _reuseValidator(
    AutoFillSourceTicket ticket,
    MemberPreparationAuthority authority,
    MemberAutoFillMetadata stamp,
  ) => () {
    authority.validateCurrent();
    _source.validateAuthority(ticket, authority.claims);
    _metadata.validateAutoFillPublication(stamp);
  };
}
