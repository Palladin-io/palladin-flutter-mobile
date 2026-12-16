import 'package:palladin_crypto/palladin_crypto.dart' as core;
import '../../../../core/utils/app_logger.dart';
import '../../../vault/data/services/member_entry_list_service.dart';
import '../../../vault/domain/entities/member_index_entry.dart';
import '../../domain/entities/grant.dart';
import '../models/grant_model.dart';

typedef GrantEntryLabelTarget = ({
  GrantScope scope,
  String grantId,
  String vaultId,
  String entryId,
});

/// Resolves Grant Entry labels from the unlocked, runtime-only MemberIndex.
final class GrantEntryLabelResolver {
  GrantEntryLabelResolver({required MemberEntryListLoader entries})
    : _load = entries.load;

  static const _maxConcurrentVaultLoads = 4;

  final Future<List<MemberIndexEntry>> Function({
    required String vaultId,
    required core.SecretKeyHandle memberPrivateKey,
  })
  _load;

  static GrantEntryLabelTarget? targetFor(GrantModel grant) {
    final entryId = grant.entryId;
    if ((grant.type != GrantScope.granular &&
            grant.type != GrantScope.mcpAccess) ||
        entryId == null ||
        entryId.isEmpty) {
      return null;
    }
    return (
      scope: grant.type,
      grantId: grant.id,
      vaultId: grant.vaultId,
      entryId: entryId,
    );
  }

  Future<Map<GrantEntryLabelTarget, String>> resolve({
    required List<GrantModel> grants,
    required core.SecretKeyHandle memberPrivateKey,
    required bool Function() isSessionCurrent,
  }) async {
    final grantsByVault = <String, List<GrantModel>>{};
    for (final grant in grants) {
      final target = targetFor(grant);
      if (target == null) continue;
      (grantsByVault[grant.vaultId] ??= []).add(grant);
    }

    final vaults = grantsByVault.entries.toList(growable: false);
    final resolved = <GrantEntryLabelTarget, String>{};
    var nextVaultIndex = 0;
    var invalidated = false;

    Future<void> resolveVaults() async {
      while (true) {
        if (invalidated || !isSessionCurrent()) {
          invalidated = true;
          throw const _GrantEntryLabelResolutionInvalidated();
        }
        final vaultIndex = nextVaultIndex;
        if (vaultIndex >= vaults.length) return;
        nextVaultIndex++;
        final vault = vaults[vaultIndex];
        try {
          final index = await _load(
            vaultId: vault.key,
            memberPrivateKey: memberPrivateKey,
          );
          if (!isSessionCurrent()) {
            throw const _GrantEntryLabelResolutionInvalidated();
          }
          final labels = {
            for (final entry in index)
              if (!entry.corrupt && entry.memberLabel.trim().isNotEmpty)
                entry.entryId: entry.memberLabel.trim(),
          };
          for (final grant in vault.value) {
            final target = targetFor(grant)!;
            final label = labels[target.entryId];
            if (label != null) resolved[target] = label;
          }
        } on _GrantEntryLabelResolutionInvalidated {
          invalidated = true;
          rethrow;
        } catch (_) {
          if (!isSessionCurrent()) {
            invalidated = true;
            throw const _GrantEntryLabelResolutionInvalidated();
          }
          AppLogger.w('Grants', 'Local Grant Entry label resolution failed');
        }
      }
    }

    final workerCount = vaults.length < _maxConcurrentVaultLoads
        ? vaults.length
        : _maxConcurrentVaultLoads;
    await Future.wait(List.generate(workerCount, (_) => resolveVaults()));
    return Map.unmodifiable(resolved);
  }
}

final class _GrantEntryLabelResolutionInvalidated implements Exception {
  const _GrantEntryLabelResolutionInvalidated();
}
