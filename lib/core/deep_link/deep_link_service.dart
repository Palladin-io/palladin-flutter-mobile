import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:flutter/foundation.dart';

import '../../features/agents/data/repositories/agent_pairing_repository.dart';
import '../router/app_router.dart';
import '../utils/app_logger.dart';

/// Resolves app links into in-app routes.
///
/// Handles the email-verification link
/// `palladin://verify-email?token=<token>` (→ `/verify-email?token=<token>`)
/// and the browser-pairing approval link
/// `<web origin>/agent-pairing/<uuid>` (→ `/agent-pairing/<uuid>`). Only
/// explicitly recognized shapes are mapped — an unknown link resolves to
/// `null` so a malicious or malformed URL can never drive arbitrary
/// navigation. Entry-share links never reach this service; native ingress
/// owns them.
///
/// The token is opaque and single-use server-side; it is never logged.
class DeepLinkService {
  DeepLinkService({
    AppLinks? appLinks,
    String? webOrigin,
    this._consume,
  }) : _appLinks = appLinks ?? AppLinks(),
       _webOrigin = webOrigin == null ? null : Uri.tryParse(webOrigin);

  final AppLinks _appLinks;
  final Uri? _webOrigin;

  /// Takes a link before routing, e.g. an MCP sign-in callback, which is
  /// never an in-app route.
  final bool Function(Uri uri)? _consume;
  StreamSubscription<Uri>? _subscription;

  static const _scheme = 'palladin';

  /// Resolves the link that cold-started the app (if any) into a route.
  Future<String?> initialRoute() async {
    try {
      final uri = await _appLinks.getInitialLink();
      return uri == null ? null : _routeFor(uri);
    } catch (e) {
      AppLogger.w(
        'DeepLink',
        'Initial link resolution failed: ${e.runtimeType}',
      );
      return null;
    }
  }

  /// Subscribes to deep links delivered while the app is running (resume /
  /// warm start). [onRoute] receives the resolved in-app route for each
  /// recognized link.
  void listen(void Function(String route) onRoute) {
    _subscription?.cancel();
    _subscription = _appLinks.uriLinkStream.listen(
      (uri) {
        if (_consume?.call(uri) ?? false) return;
        final route = _routeFor(uri);
        if (route != null) onRoute(route);
      },
      onError: (Object e) =>
          AppLogger.w('DeepLink', 'Link stream error: ${e.runtimeType}'),
    );
  }

  /// Maps a recognized [uri] to an in-app route, or `null` if unhandled.
  @visibleForTesting
  String? routeForUri(Uri uri) => _routeFor(uri);

  String? _routeFor(Uri uri) {
    if (uri.scheme != _scheme) return _webRouteFor(uri);
    // Both `palladin://verify-email?token=…` (host) and
    // `palladin:///verify-email?token=…` (path) shapes are tolerated.
    final target = uri.host.isNotEmpty
        ? uri.host
        : uri.pathSegments.firstOrNull;
    switch (target) {
      case 'verify-email':
        final token = uri.queryParameters['token'];
        if (token == null || token.isEmpty) return '/verify-email';
        return Uri(
          path: '/verify-email',
          queryParameters: {'token': token},
        ).toString();
      default:
        AppLogger.w('DeepLink', 'Unhandled deep link');
        return null;
    }
  }

  String? _webRouteFor(Uri uri) {
    final origin = _webOrigin;
    if (origin == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        !uri.hasAuthority ||
        uri.origin != origin.origin ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      return null;
    }
    final segments = uri.pathSegments;
    if (segments.length != 2 ||
        segments.first != 'agent-pairing' ||
        !AgentPairingRepository.isPairingId(segments[1])) {
      return null;
    }
    return AppRoutes.agentPairing(segments[1].toLowerCase());
  }

  void dispose() {
    _subscription?.cancel();
    _subscription = null;
  }
}
