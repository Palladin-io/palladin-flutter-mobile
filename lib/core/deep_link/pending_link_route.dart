/// Memory-only target of an external app link that arrived before the
/// session could open it (restoring, signed out or locked). It is consumed
/// once after the normal login/unlock redirects and expires after [maxAge].
class PendingLinkRoute {
  PendingLinkRoute({DateTime Function()? now}) : _now = now ?? DateTime.now;

  static const Duration maxAge = Duration(minutes: 15);

  final DateTime Function() _now;
  String? _route;
  DateTime? _receivedAt;

  void remember(String route) {
    _route = route;
    _receivedAt = _now();
  }

  String? take() {
    final route = _route;
    final receivedAt = _receivedAt;
    _route = null;
    _receivedAt = null;
    if (route == null || receivedAt == null) return null;
    final age = _now().difference(receivedAt);
    return age.isNegative || age >= maxAge ? null : route;
  }
}
