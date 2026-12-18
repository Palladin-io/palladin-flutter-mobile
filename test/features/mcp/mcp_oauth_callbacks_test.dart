import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/mcp/data/upstream/mcp_oauth_callbacks.dart';

void main() {
  final redirect = Uri.parse(
    'https://panel.example.invalid/oauth/mcp/callback',
  );
  Uri answer(String state) =>
      redirect.replace(queryParameters: {'code': 'c', 'state': state});

  test('exactly one callback with the pending state is accepted', () async {
    final callbacks = McpOAuthCallbacks(redirectUri: redirect);
    final waiting = callbacks.expect('s1', timeout: const Duration(minutes: 1));
    expect(callbacks.accept(answer('other')), isTrue);
    expect(callbacks.accept(answer('s1')), isTrue);
    expect(await waiting, answer('s1'));
    // A second answer finds no pending sign-in and is dropped.
    expect(callbacks.accept(answer('s1')), isTrue);
  });

  test('another address is left to the app routes', () {
    final callbacks = McpOAuthCallbacks(redirectUri: redirect);
    expect(
      callbacks.accept(
        Uri.parse('https://panel.example.invalid/agent-pairing/x'),
      ),
      isFalse,
    );
    expect(McpOAuthCallbacks(redirectUri: null).accept(redirect), isFalse);
  });

  test('a cancel and a timeout end the wait', () async {
    final callbacks = McpOAuthCallbacks(redirectUri: redirect);
    final cancelled = callbacks.expect(
      's1',
      timeout: const Duration(minutes: 1),
    );
    callbacks.cancel();
    await expectLater(cancelled, throwsA(isA<McpSignInCancelled>()));
    expect(callbacks.accept(answer('s1')), isTrue);

    final late = callbacks.expect('s2', timeout: Duration.zero);
    await expectLater(late, throwsA(isA<TimeoutException>()));
    final next = callbacks.expect('s3', timeout: const Duration(minutes: 1));
    callbacks.accept(answer('s2'));
    callbacks.accept(answer('s3'));
    expect(await next, answer('s3'));
  });
}
