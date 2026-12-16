import 'dart:convert';

import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../domain/entities/entry_entity.dart';
import '../../domain/entities/member_index_entry.dart';
import 'member_sync_cache.dart';

enum MemberSearchIndexErrorKind { invalidIndex }

final class MemberSearchIndexException implements Exception {
  const MemberSearchIndexException();
  MemberSearchIndexErrorKind get kind =>
      MemberSearchIndexErrorKind.invalidIndex;
}

/// Unlocked metadata and the core's authenticated reusable ciphertext; never
/// retains keys.
final class MemberSearchIndexBundle {
  MemberSearchIndexBundle._(this._index)
    : encoded = _index.encoded,
      entries = List.unmodifiable(
        (jsonDecode(_index.rowsJson()) as List).map(
          (row) => _decodeEntry(row as Map<String, dynamic>),
        ),
      );

  MemberSearchIndexBundle._rebound(
    this._index,
    MemberSearchIndexBundle previous,
  ) : encoded = _index.encoded,
      entries = previous.entries;

  final core.MemberSearchIndex _index;
  final String encoded;
  final List<MemberIndexEntry> entries;
}

/// Local ciphertext format (`palladin.mobile.member-search-index.v1`) of the
/// shared core, independent of the server's Entry envelopes. The caller
/// supplies authenticated stream state, never state from this file.
base class MemberSearchIndexCodec {
  const MemberSearchIndexCodec();

  /// The caller must independently establish unchanged stream content.
  /// Reuses authenticated chunks without traversing metadata or hashing them.
  Future<MemberSearchIndexBundle?> rebind({
    required MemberSearchIndexBundle previous,
    required MemberSyncCacheState state,
    required core.SecretKeyHandle vaultKey,
  }) async {
    final rebound = _guard(
      () => core.rebindMemberSearchIndex(
        previous: previous._index,
        stream: _stream(state),
        vaultKey: vaultKey,
      ),
    );
    if (rebound == null) return null;
    if (rebound.encoded == previous.encoded) {
      rebound.dispose();
      return previous;
    }
    return MemberSearchIndexBundle._rebound(rebound, previous);
  }

  Future<MemberSearchIndexBundle> seal({
    required List<MemberIndexEntry> entries,
    required MemberSyncCacheState state,
    required core.SecretKeyHandle vaultKey,
    MemberSearchIndexBundle? previous,
  }) async {
    final rowsJson = jsonEncode(entries.map(_encodeEntry).toList());
    return MemberSearchIndexBundle._(
      _guard(
        () => previous == null
            ? core.sealMemberSearchIndex(
                rowsJson: rowsJson,
                stream: _stream(state),
                vaultKey: vaultKey,
              )
            : core.resealMemberSearchIndex(
                rowsJson: rowsJson,
                stream: _stream(state),
                vaultKey: vaultKey,
                previous: previous._index,
              ),
      ),
    );
  }

  Future<MemberSearchIndexBundle> open({
    required String encoded,
    required MemberSyncCacheState state,
    required core.SecretKeyHandle vaultKey,
  }) async => _guard(
    () => MemberSearchIndexBundle._(
      core.openMemberSearchIndex(
        encoded: encoded,
        stream: _stream(state),
        vaultKey: vaultKey,
      ),
    ),
  );

  static core.MemberSearchIndexStream _stream(MemberSyncCacheState state) {
    final accessContext = state.accessContext.toJson();
    final scope = Map<String, dynamic>.from(accessContext)
      ..remove('issuedAt')
      ..remove('notAfter')
      // Rebuilds rows cached as unsupported once an update knows more types.
      ..['entryTypes'] = EntryType.values.length;
    return core.MemberSearchIndexStream(
      scope: jsonEncode(scope),
      sequence: state.sequence,
      accessContext: jsonEncode(accessContext),
    );
  }

  static T _guard<T>(T Function() operation) {
    try {
      return operation();
    } on MemberSearchIndexException {
      rethrow;
    } on Object {
      throw const MemberSearchIndexException();
    }
  }

  static Map<String, dynamic> _encodeEntry(MemberIndexEntry e) => {
    'entryId': e.entryId,
    'entryType': e.entryType,
    'memberLabel': e.memberLabel,
    'searchFields': e.searchFields,
    'revision': e.revision,
    'currentKeyVersion': e.currentKeyVersion,
    'state': e.state.name,
    'autofillDomains': e.autofillDomains,
    'iconReference': e.iconReference,
    'username': e.username,
    'corrupt': e.corrupt,
  };
}

MemberIndexEntry _decodeEntry(Map<String, dynamic> e) => MemberIndexEntry(
  entryId: e['entryId'] as String,
  entryType: e['entryType'] as int,
  memberLabel: e['memberLabel'] as String,
  searchFields: List<String>.unmodifiable(e['searchFields'] as List),
  revision: e['revision'] as String,
  currentKeyVersion: e['currentKeyVersion'] as int,
  state: MemberEntryState.values.byName(e['state'] as String),
  autofillDomains: List<String>.unmodifiable(e['autofillDomains'] as List),
  iconReference: e['iconReference'] as String?,
  username: e['username'] as String?,
  corrupt: e['corrupt'] as bool,
);
