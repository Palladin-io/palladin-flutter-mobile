import 'package:palladin_crypto/palladin_crypto.dart' as core;
import '../entities/recent_entry_entity.dart';
import '../entities/search_result_entity.dart';

/// Runtime-only search over already decrypted Vault v2 projections.
abstract interface class LocalSearchRepository {
  /// Loads and decrypts the current Vault/Entry search projections in memory.
  /// The private key is never retained by the repository.
  Future<void> prepare(core.SecretKeyHandle memberPrivateKey);

  List<SearchResultEntity> search(String query, {int limit = 10});

  List<RecentEntryEntity> recentEntries({int limit = 5});
}
