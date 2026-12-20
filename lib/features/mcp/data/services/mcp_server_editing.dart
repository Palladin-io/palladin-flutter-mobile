import 'dart:typed_data';

import '../../../vault/data/services/canonical_entry_detail_service.dart';
import '../../../vault/data/services/entry_revision_floors.dart';
import '../../../vault/data/services/vault_plaintext_codec.dart';
import '../../../vault/domain/entities/entry_entity.dart';
import '../../domain/entities/mcp_server.dart';
import '../../domain/exceptions/mcp_exceptions.dart';
import '../datasources/mcp_remote_datasource.dart';
import '../upstream/mcp_oauth_client.dart';
import 'mcp_crypto_service.dart';
import 'mcp_edit_sign_in.dart';
import 'mcp_entry_reader.dart';
import 'mcp_grant_service.dart';
import 'mcp_server_edit_secret.dart';
import 'mcp_server_material.dart';
import 'mcp_session_revoker.dart';

/// Saves a member's change of a server: the next MemberSecret with the same
/// keys, fresh packages for every grant, and a reset of the stored connection
/// when the address or sign-in changes. An OAuth session that the reset ends
/// is revoked only after the save, at the issuer that created it.
class McpServerEditing {
  McpServerEditing({
    required this._remote,
    required this._reader,
    required this._grants,
    required this._canonical,
    required this._floors,
    required this._revoked,
    required this.signIn,
    McpSessionRevoker? revoker,
    this._crypto = const McpCryptoService(),
  }) : _revoker = revoker ?? McpSessionRevoker();

  final McpRemoteDatasource _remote;
  final McpEntryReader _reader;
  final McpGrantService _grants;
  final CanonicalEntryDetailService _canonical;
  final EntryRevisionFloors _floors;
  final RevokedMcpGrants _revoked;

  /// The new sign-in an OAuth address change or a switch to OAuth needs.
  final McpEditSignIn signIn;
  final McpSessionRevoker _revoker;
  final McpCryptoService _crypto;

  /// The connection of the revision the member sees, for the edit form.
  Future<McpServerConnection> connection(EntryEntity entry) => _reader
      .withSecret(_reader.session(), entry, readOnly: true, _connectionOf);

  Future<McpPreviousSession> save(McpServer server, McpServerEdit edit) async {
    final entry = server.entry;
    final signedIn = switch (edit.oauthUrl) {
      final url? => signIn.take(entry.id, url),
      null => null,
    };
    try {
      return await _save(server, edit, signedIn);
    } catch (_) {
      // A refused save keeps the old connection; the new tokens end.
      if (signedIn != null && signedIn.tokenState.isNotEmpty) {
        await signIn.discard(signedIn);
      }
      rethrow;
    }
  }

  Future<McpPreviousSession> _save(
    McpServer server,
    McpServerEdit edit,
    McpSignedIn? signedIn,
  ) async {
    if (server.behind) throw const McpException(McpErrorKind.behind);
    final entry = server.entry;
    final session = _reader.session();
    final excluded = await _revoked.revokedOn(entry.vaultId, entry.id);
    final oauth = signedIn == null
        ? null
        : <String, Object?>{
            'kind': 'oauth',
            'issuer': signedIn.issuer,
            'resource': signedIn.resource,
            'scopes': signedIn.scopes,
            'preRegisteredClient': null,
            'subject': signedIn.subject,
            'accountLabel': signedIn.accountLabel,
          };
    return _reader.withSecret(session, entry, (currentSecret) async {
      final current = McpServerMaterial.open(
        currentSecret,
        scope: {
          'organizationId': session.organizationId,
          'vaultId': entry.vaultId,
          'entryId': entry.id,
        },
      );
      Map<String, dynamic>? tokens;
      try {
        final opened = _parse(currentSecret);
        final McpServerConnection before, after;
        final Object? preRegisteredClient;
        try {
          before = mcpServerConnection(opened);
          preRegisteredClient =
              ((opened['content'] as Map)['auth']
                  as Map)['preRegisteredClient'];
          // Decided before anything is sealed or sent.
          after = mcpServerConnection(
            editedMcpServerSecret(opened, edit, oauth: oauth),
          );
        } finally {
          opened.clear();
        }
        // A new sign-in always replaces the stored session.
        final reset = signedIn != null || mcpConnectionChanged(before, after);
        final issuer = current.issuer;
        ({Map<String, dynamic> tokens, bool leased})? previous;
        await _commit(
          server,
          session,
          current: current,
          edit: edit,
          oauth: oauth,
          keyEntry: _seenKey(server, edit, after.keyEntryId),
          reset: reset,
          excluded: excluded,
          // Only once everything is sealed: no API ends a lease except the
          // save itself, so a failure before it must not hold one.
          beforeSend: () async {
            if (!reset || issuer == null) return;
            previous = await _previousTokens(server, current);
            tokens = previous?.tokens;
          },
          afterSave: signedIn == null
              ? null
              : (next) async {
                  // Not stored: the server waits for a reconnect and nobody
                  // keeps these tokens.
                  if (!await _storeSignIn(server, session, next, signedIn)) {
                    await signIn.discard(signedIn);
                  }
                },
        );
        final ended = previous;
        if (ended == null || issuer == null) return McpPreviousSession.none;
        final revoked = await _revoker.revoke(
          issuer: issuer,
          tokens: ended.tokens,
          client: preRegisteredClient is Map<String, dynamic>
              ? preRegisteredClient
              : null,
        );
        // State read without the lease may be older than the session.
        return revoked && ended.leased
            ? McpPreviousSession.revoked
            : McpPreviousSession.mayRemain;
      } finally {
        tokens?.clear();
        current.dispose();
      }
    });
  }

  Future<void> _commit(
    McpServer server,
    McpSession session, {
    required McpServerMaterial current,
    required McpServerEdit edit,
    required Map<String, Object?>? oauth,
    required EntryEntity? keyEntry,
    required bool reset,
    required Set<String> excluded,
    required Future<void> Function() beforeSend,
    Future<void> Function(Uint8List nextSecret)? afterSave,
  }) async {
    final entry = server.entry;
    final prepared = await _canonical.prepareMcpUpdate(
      expected: entry,
      memberPrivateKey: session.memberPrivateKey,
      next: (bytes) {
        final opened = _parse(bytes);
        try {
          return VaultPlaintextCodec.encode(
            VaultPlaintextKind.memberSecret,
            editedMcpServerSecret(opened, edit, oauth: oauth),
          );
        } finally {
          opened.clear();
        }
      },
    );
    try {
      Future<List<Map<String, Object?>>> seal(McpPackageSecret? key) =>
          _grants.sealNextRevisionPackages(
            session,
            server,
            current: current,
            nextSecret: prepared.secret,
            nextRevision: prepared.revision,
            key: key,
            excluded: excluded,
          );
      final packages = keyEntry == null
          ? await seal(null)
          : await _withKey(session, keyEntry, seal);
      session.requireCurrent();
      await beforeSend();
      session.requireCurrent();
      await _remote.updateServer(entry.vaultId, entry.id, {
        'update': {...prepared.body, 'mcpGrantPackages': packages},
        'keyEntryId': ?keyEntry?.id,
        'resetConnection': reset,
      });
      // The edit is saved: nothing after it may skip ending the old session.
      try {
        await _floors.raise(entry.vaultId, {entry.id: prepared.revision});
      } catch (_) {}
      try {
        await afterSave?.call(prepared.secret);
      } catch (_) {}
    } finally {
      prepared.secret.fillRange(0, prepared.secret.length, 0);
    }
  }

  /// Stores the tokens of a new sign-in under a reconnect lease, sealed for
  /// the revision just saved. False leaves the server to a later reconnect.
  Future<bool> _storeSignIn(
    McpServer server,
    McpSession session,
    Uint8List nextSecret,
    McpSignedIn signedIn,
  ) async {
    final entry = server.entry;
    McpServerMaterial? material;
    try {
      material = McpServerMaterial.open(
        nextSecret,
        scope: {
          'organizationId': session.organizationId,
          'vaultId': entry.vaultId,
          'entryId': entry.id,
        },
      );
      session.requireCurrent();
      final lease = await _remote.takeLease(
        entry.vaultId,
        entry.id,
        reconnect: true,
      );
      final revision = lease['stateRevision'] as String?;
      final sealed = _crypto.sealTokenState(
        material,
        stateRevision: McpCryptoService.nextRevision(revision ?? '0'),
        tokenState: signedIn.tokenState,
      );
      session.requireCurrent();
      await _remote.storeReconnection(
        entry.vaultId,
        entry.id,
        leaseToken: lease['leaseToken'] as String,
        expectedStateRevision: revision,
        tokenState: sealed,
      );
      signedIn.tokenState.clear();
      return true;
    } catch (_) {
      return false;
    } finally {
      material?.dispose();
    }
  }

  /// The newest tokens under a reconnect lease, or the stored ones when no
  /// lease is granted; the edit never depends on it.
  Future<({Map<String, dynamic> tokens, bool leased})?> _previousTokens(
    McpServer server,
    McpServerMaterial current,
  ) async {
    final entry = server.entry;
    Map<String, dynamic>? state;
    var leased = false;
    try {
      state = await _remote
          .takeLease(entry.vaultId, entry.id, reconnect: true)
          .timeout(const Duration(seconds: 60));
      leased = true;
    } catch (_) {
      final model = await _remote.server(entry.vaultId, entry.id);
      state = {
        'stateRevision': model.stateRevision,
        'tokenState': model.tokenState,
      };
    }
    final revision = state['stateRevision'] as String?;
    final tokenState = state['tokenState'] as Map<String, dynamic>?;
    if (revision == null || tokenState == null) return null;
    try {
      return (
        tokens: _crypto.openTokenState(
          current,
          stateRevision: revision,
          tokenState: tokenState,
        ),
        leased: leased,
      );
    } catch (_) {
      // Tokens that do not open cannot be revoked; the edit still goes on.
      return null;
    }
  }

  /// The Key Entry the saved server will use, as the member saw it: the one
  /// chosen in the form, else the one shown with the server.
  static EntryEntity? _seenKey(
    McpServer server,
    McpServerEdit edit,
    String? keyEntryId,
  ) {
    if (keyEntryId == null) return null;
    final seen =
        edit.keyConnection?.keyEntry ??
        switch (server.keyEntry) {
          final linked? when linked.entryId == keyEntryId => linked.entry,
          _ => null,
        };
    if (seen == null || seen.id != keyEntryId) {
      throw const McpException(McpErrorKind.changed);
    }
    return seen;
  }

  /// [key] opened only at exactly the revision the member saw and never
  /// below the floor; another revision fails as `changed`.
  Future<T> _withKey<T>(
    McpSession session,
    EntryEntity key,
    Future<T> Function(McpPackageSecret key) run,
  ) {
    if (key.type != EntryType.key) {
      throw const McpException(McpErrorKind.notFound);
    }
    return _reader.withSecret(
      session,
      key,
      (bytes) => run(
        McpPackageSecret(
          entryId: key.id,
          revision: key.currentRevision,
          bytes: bytes,
        ),
      ),
    );
  }

  static McpServerConnection _connectionOf(Uint8List secret) {
    final opened = _parse(secret);
    try {
      return mcpServerConnection(opened);
    } finally {
      opened.clear();
    }
  }

  static Map<String, dynamic> _parse(Uint8List secret) =>
      VaultPlaintextCodec.parse(VaultPlaintextKind.memberSecret, secret);
}
