import 'dart:async';
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../core/crypto/member_key_authority.dart';
import '../../../../core/crypto/vault_session_store.dart';
import '../../../vault/data/services/canonical_entry_detail_service.dart';
import '../../../vault/data/services/entry_revision_floors.dart';
import '../../../vault/data/services/local_current_entry_service.dart';
import '../../../vault/data/services/member_sync_service.dart';
import '../../../vault/domain/entities/entry_entity.dart';
import '../../../vault/domain/entities/member_index_entry.dart';
import '../../domain/exceptions/mcp_exceptions.dart';
import 'mcp_server_material.dart';

/// One unlocked session an MCP operation belongs to.
final class McpSession {
  McpSession._(this._sessions)
    : _generation = _sessions.memberKeySessionGeneration,
      memberPrivateKey = _sessions.memberPrivateKey();

  final VaultSessionStore _sessions;
  final int _generation;

  /// Borrowed; never dispose it.
  final core.SecretKeyHandle memberPrivateKey;

  late final String organizationId = MemberKeyAuthority.of(
    memberPrivateKey,
  ).organizationId;

  /// Called right before a result is shown or sent, so nothing prepared before
  /// a lock or an account switch is used after it.
  void requireCurrent() {
    if (_sessions.memberKeySessionGeneration != _generation) {
      throw const McpException(McpErrorKind.locked);
    }
  }
}

/// Opens MCP servers and their Key Entries from the verified local cache.
/// Anything sealed from them needs a revision not older than the persisted
/// floor, so the server cannot pair an old address with a current key, not
/// even after a lock or a restart.
class McpEntryReader {
  McpEntryReader({
    required this._index,
    required this._entries,
    required this._sessions,
    required this._floors,
    required Stream<String> indexUpdates,
  }) {
    // Process-wide singleton, so the subscription is never cancelled. Index
    // rows come from decrypted envelopes, never from a bare response field.
    indexUpdates.listen((vaultId) async {
      final revisions = {
        for (final entry in _index.entries(vaultId))
          if (!entry.corrupt &&
              (entry.type == EntryType.mcp || entry.type == EntryType.key))
            entry.entryId: entry.revision,
      };
      try {
        await _floors.raise(vaultId, revisions);
      } on Object {
        // A floor left lower lets an older revision through only until a seal:
        // every seal raises it from the opened secret and fails if it cannot.
      }
    });
  }

  final MemberIndexReader _index;
  final LocalCurrentEntryService _entries;
  final VaultSessionStore _sessions;
  final EntryRevisionFloors _floors;

  int? _seenGeneration;
  final _seen = <String, BigInt>{};

  McpSession session() {
    try {
      return McpSession._(_sessions);
    } on StateError {
      throw const McpException(McpErrorKind.locked);
    }
  }

  /// Records a document revision as seen in this session; false when a newer
  /// one was seen before.
  bool _advance(String key, String revision) {
    final generation = _sessions.memberKeySessionGeneration;
    if (generation != _seenGeneration) {
      _seenGeneration = generation;
      _seen.clear();
    }
    final value = BigInt.parse(revision);
    final floor = _seen[key];
    if (floor != null && value < floor) return false;
    _seen[key] = value;
    return true;
  }

  /// Refuses a token state, policy or catalog older than one already served
  /// in this session; a change would otherwise seal the old one forward.
  void requireFreshDocuments(
    EntryEntity server, {
    String? stateRevision,
    required String policyRevision,
    String? catalogRevision,
  }) {
    for (final (kind, revision) in [
      ('state', stateRevision),
      ('policy', policyRevision),
      ('catalog', catalogRevision),
    ]) {
      if (revision != null &&
          !_advance('$kind:${server.vaultId}:${server.id}', revision)) {
        throw const McpException(McpErrorKind.unverified);
      }
    }
  }

  /// Waits for the sync of [vaultId] that is in progress.
  Future<void> waitForCurrent(String vaultId) => _index.waitForCurrent(vaultId);

  /// Whether [entry] is older than a revision this device has opened.
  Future<bool> isBehind(EntryEntity entry) async {
    final BigInt? floor;
    try {
      floor = await _floors.floorOf(entry.vaultId, entry.id);
    } on StateError {
      throw const McpException(McpErrorKind.unverified);
    }
    return floor != null && BigInt.parse(entry.currentRevision) < floor;
  }

  /// The active Entry as the local index shows it, or null when a member
  /// cannot open it.
  EntryEntity? find(String vaultId, String entryId) {
    for (final entry in _index.entries(vaultId)) {
      if (entry.entryId != entryId) continue;
      return entry.corrupt || entry.state != MemberEntryState.active
          ? null
          : entry.toEntity(vaultId);
    }
    return null;
  }

  /// The active Key Entries of [vaultId] a server may use.
  List<EntryEntity> keyEntries(String vaultId) => [
    for (final entry in _index.entries(vaultId))
      if (!entry.corrupt && entry.state == MemberEntryState.active)
        if (entry.toEntity(vaultId) case final key
            when key.type == EntryType.key)
          key,
  ];

  /// Runs [run] with the MemberSecret bytes of exactly [shown] and wipes them.
  /// Only a read may pass [readOnly] to open a revision below the floor.
  Future<T> withSecret<T>(
    McpSession session,
    EntryEntity shown,
    FutureOr<T> Function(Uint8List secret) run, {
    bool readOnly = false,
  }) async {
    final current = find(shown.vaultId, shown.id);
    if (current == null) throw const McpException(McpErrorKind.notFound);
    if (!readOnly && await isBehind(current)) {
      throw const McpException(McpErrorKind.behind);
    }
    if (current.currentRevision != shown.currentRevision ||
        current.currentKeyVersion != shown.currentKeyVersion) {
      throw const McpException(McpErrorKind.changed);
    }
    final Uint8List secret;
    try {
      secret = await _entries.openSecretBytes(
        expected: shown,
        memberPrivateKey: session.memberPrivateKey,
      );
    } on CanonicalEntryDetailException catch (error) {
      throw McpException(switch (error.kind) {
        CanonicalEntryDetailError.conflict => McpErrorKind.changed,
        CanonicalEntryDetailError.notFound => McpErrorKind.notFound,
        _ => McpErrorKind.unverified,
      });
    }
    try {
      session.requireCurrent();
      await _floors.raise(shown.vaultId, {shown.id: shown.currentRevision});
      return await run(secret);
    } finally {
      secret.fillRange(0, secret.length, 0);
    }
  }

  /// Runs [run] with the keys of exactly the server revision [shown] and frees
  /// them afterwards.
  Future<T> withServer<T>(
    McpSession session,
    EntryEntity shown,
    FutureOr<T> Function(McpServerMaterial server) run, {
    bool readOnly = false,
  }) => withSecret(session, shown, readOnly: readOnly, (secret) async {
    final material = McpServerMaterial.open(
      secret,
      scope: {
        'organizationId': session.organizationId,
        'vaultId': shown.vaultId,
        'entryId': shown.id,
      },
    );
    try {
      return await run(material);
    } finally {
      material.dispose();
    }
  });
}
