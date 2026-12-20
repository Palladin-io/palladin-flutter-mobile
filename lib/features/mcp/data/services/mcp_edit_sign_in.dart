import 'dart:async';

import '../../domain/entities/mcp_server.dart';
import '../../domain/exceptions/mcp_exceptions.dart';
import '../datasources/mcp_remote_datasource.dart';
import '../upstream/mcp_config_input.dart';
import '../upstream/mcp_oauth_client.dart';
import '../upstream/mcp_oauth_rules.dart';
import '../upstream/mcp_sign_in_discovery.dart';
import '../upstream/mcp_tools_client.dart';
import '../upstream/mcp_upstream.dart';
import 'mcp_session_revoker.dart';

/// The one new OAuth sign-in of an edit, in memory until the save uses or
/// the page drops it. Its tokens never reach the old server or issuer.
class McpEditSignIn {
  McpEditSignIn({
    required this._remote,
    required this._oauth,
    required this._revoker,
    McpUpstream? upstream,
  }) : _upstream = upstream ?? McpUpstream();

  final McpRemoteDatasource _remote;
  final McpOAuthClient _oauth;
  final McpSessionRevoker _revoker;
  final McpUpstream _upstream;

  ({String entryId, String url, McpSignedIn signedIn})? _pending;

  /// Raised by [clear]; a sign-in that finishes after it is not kept.
  var _generation = 0;

  /// Signs in for the server at [url]; the discovery always starts at the
  /// new address, never from the saved entry.
  Future<McpSignInAccount> signIn(String entryId, String url) async {
    clear();
    final generation = _generation;
    final server = readMcpSource(url).servers.firstOrNull;
    if (server == null ||
        server.url != url ||
        server.auth != null ||
        server.extraHeaders.isNotEmpty) {
      throw const McpException(McpErrorKind.signInUnavailable);
    }
    try {
      final probe = await McpToolsClient(_upstream).probe(Uri.parse(url));
      if (probe.status != 401 && probe.status != 403) {
        throw const McpException(McpErrorKind.signInUnavailable);
      }
      final clientMetadataUrl = await _remote.oauthClientMetadataUrl();
      final offer = await McpSignInDiscovery(
        _upstream,
      ).offer(url, probe.challenge, clientMetadataUrl: clientMetadataUrl);
      final signedIn = await _oauth.signIn(
        offer,
        serverUrl: url,
        clientMetadataUrl: clientMetadataUrl,
      );
      // The page closed or the Vault locked while the code was exchanged.
      if (generation != _generation) {
        unawaited(discard(signedIn));
        throw const McpException(McpErrorKind.signInNotCompleted);
      }
      _pending = (entryId: entryId, url: url, signedIn: signedIn);
      return McpSignInAccount(
        signInHost: Uri.parse(signedIn.issuer).host,
        account: signedIn.accountLabel ?? signedIn.subject,
      );
    } on McpOAuthException catch (error) {
      throw McpException(switch (error.code) {
        McpOAuthCode.cancelled ||
        McpOAuthCode.accessDenied ||
        McpOAuthCode.invalidGrant ||
        McpOAuthCode.providerError => McpErrorKind.signInNotCompleted,
        _ => McpErrorKind.signInUnavailable,
      });
    } on McpUpstreamException {
      throw const McpException(McpErrorKind.signInUnavailable);
    }
  }

  /// The pending sign-in for [url] of [entryId]; the caller owns it from now.
  McpSignedIn take(String entryId, String url) {
    final pending = _pending;
    if (pending == null || pending.entryId != entryId || pending.url != url) {
      throw const McpException(McpErrorKind.signInNotCompleted);
    }
    _pending = null;
    return pending.signedIn;
  }

  /// Drops a pending sign-in and ends one still waiting in the browser.
  void clear() {
    _generation++;
    _oauth.cancel();
    final pending = _pending;
    _pending = null;
    if (pending != null) unawaited(discard(pending.signedIn));
  }

  /// Ends tokens nobody in Palladin keeps, at the issuer that issued them.
  Future<void> discard(McpSignedIn signedIn) =>
      discardMcpSignIn(_revoker, signedIn);
}
