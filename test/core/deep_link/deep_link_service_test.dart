import 'package:mocktail/mocktail.dart';
import 'package:app_links/app_links.dart';
import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/deep_link/deep_link_service.dart';

void main() {
  final service = DeepLinkService();

  test('maps the verify-email deep link to the route with its token', () {
    final route = service.routeForUri(
      Uri.parse('palladin://verify-email?token=abc123'),
    );
    expect(route, '/verify-email?token=abc123');
  });

  test('maps a verify-email link without a token to the bare route', () {
    final route = service.routeForUri(Uri.parse('palladin://verify-email'));
    expect(route, '/verify-email');
  });

  test('ignores a foreign scheme', () {
    final route = service.routeForUri(
      Uri.parse('https://palladin.io/verify-email?token=abc'),
    );
    expect(route, isNull);
  });

  test('ignores an unknown host', () {
    final route = service.routeForUri(
      Uri.parse('palladin://something-else?token=abc'),
    );
    expect(route, isNull);
  });

  group('browser-pairing approval links', () {
    const id = '0f1e2d3c-4b5a-4968-8778-a6b5c4d3e2f1';
    final web = DeepLinkService(webOrigin: 'https://palladin.example');

    test('map to the in-app pairing route with a lowercase id', () {
      expect(
        web.routeForUri(
          Uri.parse(
            'https://palladin.example/agent-pairing/${id.toUpperCase()}',
          ),
        ),
        '/agent-pairing/$id',
      );
    });

    for (final link in [
      'https://evil.example/agent-pairing/$id',
      'http://palladin.example/agent-pairing/$id',
      'https://palladin.example:8443/agent-pairing/$id',
      'https://user@palladin.example/agent-pairing/$id',
      'https://palladin.example/agent-pairing/not-a-uuid',
      'https://palladin.example/agent-pairing/$id/approve',
      'https://palladin.example/agent-pairing/$id?next=/vaults',
      'https://palladin.example/agent-pairing/$id#fragment',
      'https://palladin.example/agent-pairing/%2e%2e',
      'https://palladin.example/share/$id',
      'https://palladin.example',
    ]) {
      test('ignore $link', () {
        expect(web.routeForUri(Uri.parse(link)), isNull);
      });
    }

    test('are ignored without a configured web origin', () {
      expect(
        service.routeForUri(
          Uri.parse('https://palladin.example/agent-pairing/$id'),
        ),
        isNull,
      );
    });
  });

  test(
    'a consumed link, such as a sign-in callback, is never routed',
    () async {
      final links = StreamController<Uri>();
      final appLinks = _AppLinks();
      when(() => appLinks.uriLinkStream).thenAnswer((_) => links.stream);
      final callback = Uri.parse(
        'https://palladin.example/oauth/mcp/callback?code=c&state=s',
      );
      final service = DeepLinkService(
        appLinks: appLinks,
        webOrigin: 'https://palladin.example',
        consume: (uri) => uri.path == '/oauth/mcp/callback',
      );
      final routes = <String>[];
      service.listen(routes.add);
      links
        ..add(callback)
        ..add(Uri.parse('palladin://verify-email?token=t'));
      await pumpEventQueue();
      expect(routes, ['/verify-email?token=t']);
      service.dispose();
      await links.close();
    },
  );
}

class _AppLinks extends Mock implements AppLinks {}
