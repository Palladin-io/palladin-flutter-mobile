import 'dart:async';

/// The app's one pending OAuth sign-in, waiting for its https callback.
/// The state and the PKCE verifier live in memory only. Exactly one callback
/// is accepted per sign-in; any other one at the callback address is
/// dropped, and a lock, a timeout or a cancel ends the wait.
class McpOAuthCallbacks {
  McpOAuthCallbacks({required this.redirectUri});

  /// `https://<panel origin>/oauth/mcp/callback`, or null where the app has
  /// no verified link host: then no sign-in is offered.
  final Uri? redirectUri;

  String? _state;
  Completer<Uri>? _waiting;

  /// Waits for the callback of the sign-in with [state].
  Future<Uri> expect(String state, {required Duration timeout}) {
    cancel();
    _state = state;
    final waiting = _waiting = Completer<Uri>();
    return waiting.future.timeout(
      timeout,
      onTimeout: () {
        if (identical(_waiting, waiting)) {
          _state = null;
          _waiting = null;
        }
        throw TimeoutException('sign-in');
      },
    );
  }

  /// Whether [uri] is a callback address; such a link is never routed in
  /// the app, whether or not a sign-in waits for it.
  bool accept(Uri uri) {
    final redirect = redirectUri;
    if (redirect == null ||
        uri.scheme != redirect.scheme ||
        uri.authority != redirect.authority ||
        uri.path != redirect.path) {
      return false;
    }
    final waiting = _waiting;
    final states = uri.queryParametersAll['state'];
    if (waiting != null &&
        !waiting.isCompleted &&
        states != null &&
        states.length == 1 &&
        states.single == _state) {
      _state = null;
      _waiting = null;
      waiting.complete(uri);
    }
    return true;
  }

  /// Ends the pending sign-in, if any.
  void cancel() {
    final waiting = _waiting;
    _state = null;
    _waiting = null;
    if (waiting != null && !waiting.isCompleted) {
      waiting.completeError(const McpSignInCancelled());
    }
  }
}

class McpSignInCancelled implements Exception {
  const McpSignInCancelled();
}
