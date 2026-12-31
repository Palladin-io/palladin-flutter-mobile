import 'dart:async';
import 'dart:convert';

import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:dio/dio.dart';

import '../../../../autofill/data/autofill_mutation_notifier.dart';
import '../../../domain/entities/entry_share.dart';
import '../../../domain/entities/entry_share_copy.dart';
import '../../../domain/entities/entry_share_list.dart';
import '../../../domain/entities/vault_plaintext.dart';
import '../../../domain/entities/vault_entity.dart';
import '../../datasources/entry_share_copy_datasource.dart';
import '../../models/entry_v2_contracts.dart';
import '../entry_v2_crypto_service.dart';
import '../vault_crypto_service.dart';
import 'entry_share_copy_projection_service.dart';
import 'entry_share_copy_vault_authority.dart';
import '../../../../../core/crypto/member_key_authority.dart';

final class PreparedEntryShareCopy {
  PreparedEntryShareCopy._(
    this.vaultId,
    this.entryId,
    this.owner,
    this._encodedBody,
  );
  final String vaultId, entryId;
  final EntrySharingSession owner;
  String? _encodedBody;
  bool get isDisposed => _encodedBody == null;
  void dispose() => _encodedBody = null;
}

final class PreparedEntryShareDefaultVault {
  PreparedEntryShareDefaultVault._(this.owner, this._encodedBody);
  final EntrySharingSession owner;
  String? _encodedBody;
  bool get isDisposed => _encodedBody == null;
  void dispose() => _encodedBody = null;
}

class EntryShareCopyService {
  EntryShareCopyService({
    required this._remote,
    required this._vaultCrypto,
    required this._entryCrypto,
    required this._autoFill,
  });

  final EntryShareCopyDatasource _remote;
  final VaultCryptoService _vaultCrypto;
  final EntryV2CryptoService _entryCrypto;
  final AutoFillMutationNotifier _autoFill;

  Future<PreparedEntryShareDefaultVault> prepareDefaultVault({
    required EntrySharingSession owner,
    required core.SecretKeyHandle memberPrivateKey,
    required String name,
    required Future<bool> Function() validateOwner,
    required CancelToken cancelToken,
  }) async {
    CreatedVaultBundle? bundle;
    void wipe() {
      bundle?.dispose();
    }

    unawaited(cancelToken.whenCancel.then((_) => wipe()));
    try {
      await _requireCurrent(validateOwner, cancelToken);
      final context = await _remote.memberContext(owner, cancelToken);
      await _requireCurrent(validateOwner, cancelToken);
      // Bind the recipient wrapper to the captured session, not to its own descriptor.
      if (context.memberId != owner.principalId ||
          memberPrivateKey.isDisposed) {
        throw const EntryShareCopyException(
          EntryShareCopyError.invalidAuthority,
        );
      }
      final vaultId = await _remote.vaultChallenge(owner, cancelToken);
      await _requireCurrent(validateOwner, cancelToken);
      bundle = await _vaultCrypto.createVaultBundle(
        organizationId: owner.organizationId,
        memberId: owner.principalId,
        memberKeyVersion: context.keyVersion,
        vaultId: vaultId,
        memberPrivateKey: memberPrivateKey,
        name: name.trim(),
        grantMode: GrantMode.granular,
      );
      await _requireCurrent(validateOwner, cancelToken);
      return PreparedEntryShareDefaultVault._(
        owner,
        jsonEncode(bundle.request.toJson()),
      );
    } on EntryShareCopyException {
      rethrow;
    } catch (_) {
      throw const EntryShareCopyException(EntryShareCopyError.encryption);
    } finally {
      wipe();
    }
  }

  Future<bool> commitDefaultVault(
    PreparedEntryShareDefaultVault vault, {
    required Future<bool> Function() validateOwner,
    required CancelToken cancelToken,
  }) async {
    await _requireCurrent(validateOwner, cancelToken);
    final body = vault._encodedBody;
    if (body == null) {
      throw const EntryShareCopyException(EntryShareCopyError.cancelled);
    }
    try {
      await _remote.createDefaultVault(body, vault.owner, cancelToken);
      vault.dispose();
      await _requireCurrent(validateOwner, cancelToken);
      return true;
    } on EntryShareCopyException catch (error) {
      final status = error.statusCode;
      if (status != null &&
          status >= 400 &&
          status < 500 &&
          status != 408 &&
          status != 429) {
        vault.dispose();
      }
      if (status == 409) {
        await _requireCurrent(validateOwner, cancelToken);
        return false;
      }
      rethrow;
    }
  }

  Future<EntryShareCopyDestinations> destinations({
    required EntrySharingSession owner,
    required core.SecretKeyHandle memberPrivateKey,
    required Future<bool> Function() validateOwner,
    required CancelToken cancelToken,
  }) async {
    final result = <EntryShareCopyDestination>[];
    final ownedKeys = <core.SecretKeyHandle>[];
    void wipe() {
      for (final owned in ownedKeys) {
        owned.dispose();
      }
      ownedKeys.clear();
    }

    unawaited(
      cancelToken.whenCancel.then((_) {
        wipe();
        result.clear();
      }),
    );
    var offset = 0, unavailable = 0;
    try {
      while (true) {
        await _requireCurrent(validateOwner, cancelToken);
        final page = await _remote.vaults(offset, owner, cancelToken);
        await _requireCurrent(validateOwner, cancelToken);
        final vaults = page['vaults'] as List;
        final total = page['total'] as int;
        // Bound both server-declared total and actual work, including changing pages.
        if (total > 2000 ||
            offset + vaults.length > 2000 ||
            vaults.length > 50 ||
            vaults.isEmpty && offset < total) {
          throw const EntryShareCopyException(EntryShareCopyError.request);
        }
        for (final raw in vaults) {
          await _requireCurrent(validateOwner, cancelToken);
          OpenedVaultProjection? opened;
          try {
            final vault = raw as Map<String, dynamic>;
            EntryShareCopyVaultAuthority.readSummary(vault, owner);
            opened = await _vaultCrypto.openVaultProjection(
              json: vault,
              memberPrivateKey: memberPrivateKey,
              memberKeyVersion: MemberKeyAuthority.of(
                memberPrivateKey,
              ).keyVersion,
              organizationId: MemberKeyAuthority.of(
                memberPrivateKey,
              ).organizationId,
              vaultId: vault['id'] as String,
            );
            ownedKeys.add(opened.vaultKey);
            final discoveryKey = opened.vaultDiscoveryKey;
            if (discoveryKey != null) ownedKeys.add(discoveryKey);
            await _requireCurrent(validateOwner, cancelToken);
            final id = vault['id'] as String;
            if (!result.any((item) => item.id == id)) {
              result.add(
                EntryShareCopyDestination(id: id, name: opened.metadata.name),
              );
            }
          } on EntryShareCopyException catch (error) {
            if (error.kind == EntryShareCopyError.cancelled) rethrow;
            unavailable++;
          } catch (_) {
            unavailable++;
          } finally {
            opened?.dispose();
            ownedKeys.remove(opened?.vaultKey);
            ownedKeys.remove(opened?.vaultDiscoveryKey);
          }
          await _requireCurrent(validateOwner, cancelToken);
        }
        offset += vaults.length;
        if (offset >= total) break;
      }
      return EntryShareCopyDestinations(result, unavailable);
    } on EntryShareCopyException {
      rethrow;
    } catch (_) {
      throw const EntryShareCopyException(EntryShareCopyError.request);
    } finally {
      wipe();
    }
  }

  Future<PreparedEntryShareCopy> prepare({
    required EntryShareSnapshot snapshot,
    required String vaultId,
    required EntrySharingSession owner,
    required core.SecretKeyHandle memberPrivateKey,
    required Future<bool> Function() validateOwner,
    required CancelToken cancelToken,
    String? title,
    Map<String, String> completedFields = const {},
  }) async {
    final ownedKeys = <core.SecretKeyHandle>[];
    void wipe() {
      for (final key in ownedKeys) {
        key.dispose();
      }
      ownedKeys.clear();
    }

    unawaited(cancelToken.whenCancel.then((_) => wipe()));
    try {
      if (memberPrivateKey.isDisposed) {
        throw const EntryShareCopyException(
          EntryShareCopyError.invalidAuthority,
        );
      }
      final secret = const EntryShareCopyProjectionService().project(
        snapshot: snapshot,
        title: title,
        completedFields: completedFields,
      );
      await _requireCurrent(validateOwner, cancelToken);
      final vault = await _remote.vault(vaultId, owner, cancelToken);
      await _requireCurrent(validateOwner, cancelToken);
      // Request/session and top-level epoch are independent of encrypted descriptors.
      final authority = EntryShareCopyVaultAuthority.read(
        vault,
        vaultId,
        owner,
      );
      final opened = await _vaultCrypto.openVaultProjection(
        json: vault,
        memberPrivateKey: memberPrivateKey,
        memberKeyVersion: MemberKeyAuthority.of(memberPrivateKey).keyVersion,
        organizationId: MemberKeyAuthority.of(memberPrivateKey).organizationId,
        vaultId: vaultId,
      );
      ownedKeys.add(opened.vaultKey);
      final vdk = opened.vaultDiscoveryKey;
      if (vdk != null) ownedKeys.add(vdk);
      await _requireCurrent(validateOwner, cancelToken);
      if (vdk == null) {
        throw const EntryShareCopyException(
          EntryShareCopyError.invalidAuthority,
        );
      }
      final entryId = await _remote.challenge(vaultId, owner, cancelToken);
      await _requireCurrent(validateOwner, cancelToken);
      final envelopes = await _entryCrypto.seal(
        organizationId: owner.organizationId,
        vaultId: vaultId,
        entryId: entryId,
        revision: 1,
        vaultKeyVersion: authority.vaultKeyVersion,
        vdkVersion: authority.vdkVersion,
        memberKeyGeneration: authority.memberKeyGeneration,
        operation: 1,
        secret: secret,
        vaultKey: opened.vaultKey,
        vaultDiscoveryKey: vdk,
      );
      await _requireCurrent(validateOwner, cancelToken);
      return PreparedEntryShareCopy._(
        vaultId,
        entryId,
        owner,
        jsonEncode(
          CreateEntryV2Request(
            vaultId: vaultId,
            entryId: entryId,
            envelopes: envelopes,
            deliveryPolicy: switch (secret.entryType) {
              VaultEntryType.script => 'execOnly',
              VaultEntryType.creditCard ||
              VaultEntryType.passkey ||
              VaultEntryType.bankAccount => 'injectOnly',
              _ => 'standard',
            },
          ).toJson(),
        ),
      );
    } on EntryShareCopyInputException {
      rethrow;
    } on EntryShareCopyException {
      rethrow;
    } catch (_) {
      throw const EntryShareCopyException(EntryShareCopyError.encryption);
    } finally {
      wipe();
    }
  }

  Future<void> commit(
    PreparedEntryShareCopy copy, {
    required Future<bool> Function() validateOwner,
    required CancelToken cancelToken,
  }) async {
    AutoFillMutationLease? lease;
    bool committed = false;
    try {
      await _requireCurrent(validateOwner, cancelToken);
      if (copy.isDisposed) {
        throw const EntryShareCopyException(EntryShareCopyError.cancelled);
      }
      lease = await _autoFill.beginMutation();
      await _requireCurrent(validateOwner, cancelToken);
      final body = copy._encodedBody;
      if (body == null) {
        throw const EntryShareCopyException(EntryShareCopyError.cancelled);
      }
      await _remote.create(copy.vaultId, body, copy.owner, cancelToken);
      committed = true;
      copy.dispose();
      await _requireCurrent(validateOwner, cancelToken);
    } on EntryShareCopyException {
      rethrow;
    } catch (_) {
      throw const EntryShareCopyException(EntryShareCopyError.request);
    } finally {
      try {
        if (committed) {
          await lease?.complete();
        } else {
          await lease?.leaveAmbiguous();
        }
      } catch (_) {
        // A cache rebuild failure cannot undo a confirmed create or authorize a second Entry.
      }
    }
  }

  Future<void> _requireCurrent(
    Future<bool> Function() validateOwner,
    CancelToken token,
  ) async {
    if (token.isCancelled || !await validateOwner() || token.isCancelled) {
      throw const EntryShareCopyException(EntryShareCopyError.cancelled);
    }
  }

  void close() => _remote.close();
}
