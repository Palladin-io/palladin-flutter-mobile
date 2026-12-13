import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'dart:async';

import '../../domain/entities/vault_entity.dart';
import 'member_entry_list_service.dart';

abstract interface class MemberVaultListLoader {
  Future<List<VaultEntity>> loadForMemberIndex(
    core.SecretKeyHandle memberPrivateKey, {
    bool ensureFresh = false,
  });
}

/// Builds every unlocked MemberIndex once and shares concurrent consumers such
/// as Dashboard search and AutoFill without retaining the Member private key.
abstract interface class MemberIndexPreparer {
  Future<List<VaultEntity>> prepare(
    core.SecretKeyHandle memberPrivateKey, {
    bool ensureFresh = false,
  });

  void lock();
}

final class MemberIndexPreparationService implements MemberIndexPreparer {
  MemberIndexPreparationService({
    required this._vaults,
    required this._entries,
  });

  final MemberVaultListLoader _vaults;
  final MemberEntryListLoader _entries;
  Future<List<VaultEntity>>? _running;
  Completer<List<VaultEntity>>? _freshnessCompleter;
  core.SecretKeyHandle? _queuedPrivateKey;
  int _generation = 0;

  @override
  Future<List<VaultEntity>> prepare(
    core.SecretKeyHandle memberPrivateKey, {
    bool ensureFresh = false,
  }) {
    if (memberPrivateKey.isDisposed) {
      return Future.error(
        const FormatException('Member private key must be 32 bytes'),
      );
    }
    final active = _running;
    if (active != null) {
      if (!ensureFresh) return active;
      _queuedPrivateKey = memberPrivateKey;
      return (_freshnessCompleter ??= Completer<List<VaultEntity>>()).future;
    }

    return _start(memberPrivateKey, ensureFresh: ensureFresh);
  }

  Future<List<VaultEntity>> _start(
    core.SecretKeyHandle memberPrivateKey, {
    required bool ensureFresh,
  }) {
    final generation = _generation;
    final preparation = (() async {
      final vaults = await _vaults.loadForMemberIndex(
        memberPrivateKey,
        ensureFresh: ensureFresh,
      );
      _requireCurrent(generation);
      // Independent Vault requests may overlap, but bound open keys and
      // decrypt work.
      const batchSize = 4;
      for (var offset = 0; offset < vaults.length; offset += batchSize) {
        _requireCurrent(generation);
        await Future.wait([
          for (final vault in vaults.skip(offset).take(batchSize))
            _entries.load(
              vaultId: vault.id,
              memberPrivateKey: memberPrivateKey,
            ),
        ]);
        _requireCurrent(generation);
      }
      return List<VaultEntity>.unmodifiable(vaults);
    })();
    late final Future<List<VaultEntity>> operation;
    operation = preparation.whenComplete(() {
      if (!identical(_running, operation)) return;
      _running = null;
      final queuedKey = _queuedPrivateKey;
      final freshness = _freshnessCompleter;
      _queuedPrivateKey = null;
      _freshnessCompleter = null;
      if (queuedKey != null && freshness != null) {
        unawaited(_completeFreshPreparation(queuedKey, freshness));
      }
    });
    _running = operation;
    return operation;
  }

  Future<void> _completeFreshPreparation(
    core.SecretKeyHandle memberPrivateKey,
    Completer<List<VaultEntity>> completer,
  ) async {
    try {
      completer.complete(await _start(memberPrivateKey, ensureFresh: true));
    } catch (error, stackTrace) {
      completer.completeError(error, stackTrace);
    }
  }

  @override
  void lock() {
    _generation++;
    _running = null;
    _queuedPrivateKey = null;
    final freshness = _freshnessCompleter;
    _freshnessCompleter = null;
    if (freshness != null && !freshness.isCompleted) {
      freshness.completeError(const _MemberIndexPreparationInvalidated());
    }
    _entries.lock();
  }

  void _requireCurrent(int generation) {
    if (generation != _generation) {
      throw const _MemberIndexPreparationInvalidated();
    }
  }
}

final class _MemberIndexPreparationInvalidated implements Exception {
  const _MemberIndexPreparationInvalidated();
}
