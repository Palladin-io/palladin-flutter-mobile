import 'dart:async';
import 'dart:typed_data';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../core/crypto/member_key_authority.dart';
import '../../../../core/crypto/vault_session_store.dart';
import '../../../vault/data/services/canonical_entry_detail_service.dart';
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

/// Opens MCP servers and their Key Entries from the verified local cache, and
/// only at a revision that is not older than one seen earlier in this session.
/// The server therefore cannot pair an old address with a current key.
class McpEntryReader {
  McpEntryReader({
    required this._index,
    required this._entries,
    required this._sessions,
    required Stream<String> indexUpdates,
  }) {
    // Process-wide singleton, so the subscription is never cancelled.
    indexUpdates.listen((vaultId) {
      for (final entry in _index.entries(vaultId)) {
        if (entry.type == EntryType.mcp || entry.type == EntryType.key) {
          _advance('entry:$vaultId:${entry.entryId}', entry.revision);
        }
      }
    });
  }

  final MemberIndexReader _index;
  final LocalCurrentEntryService _entries;
  final VaultSessionStore _sessions;

  int? _floorGeneration;
  final _floors = <String, BigInt>{};

  McpSession session() {
    try {
      return McpSession._(_sessions);
    } on StateError {
      throw const McpException(McpErrorKind.locked);
    }
  }

  /// Records [revision] as seen; false when a newer one was seen before.
  bool _advance(String key, String revision) {
    final generation = _sessions.memberKeySessionGeneration;
    if (generation != _floorGeneration) {
      _floorGeneration = generation;
      _floors.clear();
    }
    final value = BigInt.parse(revision);
    final floor = _floors[key];
    if (floor != null && value < floor) return false;
    _floors[key] = value;
    return true;
  }

  /// Refuses a token state older than one already served in this session.
  void requireFreshState(EntryEntity server, String? stateRevision) {
    if (stateRevision != null &&
        !_advance('state:${server.vaultId}:${server.id}', stateRevision)) {
      throw const McpException(McpErrorKind.unverified);
    }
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

  /// Runs [run] with the MemberSecret bytes of exactly [shown] and wipes them.
  Future<T> withSecret<T>(
    McpSession session,
    EntryEntity shown,
    FutureOr<T> Function(Uint8List secret) run,
  ) async {
    final current = find(shown.vaultId, shown.id);
    if (current == null) throw const McpException(McpErrorKind.notFound);
    if (!_advance(
      'entry:${shown.vaultId}:${shown.id}',
      current.currentRevision,
    )) {
      throw const McpException(McpErrorKind.unverified);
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
    FutureOr<T> Function(McpServerMaterial server) run,
  ) => withSecret(session, shown, (secret) async {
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
