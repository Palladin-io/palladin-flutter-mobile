import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/mcp/data/services/mcp_edit_sign_in.dart';
import 'package:mobile_palladin/features/mcp/data/upstream/mcp_oauth_callbacks.dart';
import 'package:mobile_palladin/features/mcp/data/upstream/mcp_oauth_client.dart';
import 'package:mobile_palladin/features/mcp/domain/exceptions/mcp_exceptions.dart';
import 'package:mocktail/mocktail.dart';

import '../../support/fake_mcp_provider.dart';
import '../../support/mcp_fixture.dart';

void main() {
  final redirect = Uri.parse(
    'https://panel.example.invalid/oauth/mcp/callback',
  );
  late FakeMcpProvider provider;
  late MockRevoker revoker;
  late McpEditSignIn signIn;
  final revokedAt = <String>[];
  var clearAfterCallback = false;

  setUp(() {
    revokedAt.clear();
    clearAfterCallback = false;
    provider = FakeMcpProvider()
      ..apiKey = (name: 'Authorization', value: 'Bearer synthetic-access')
      ..documents.addAll({
        'https://mcp.example.com/.well-known/oauth-protected-resource/mcp':
            FakeAnswer.json({
              'resource': fakeMcpUrl,
              'authorization_servers': ['https://auth.example.com'],
            }),
        'https://auth.example.com/.well-known/oauth-authorization-server':
            FakeAnswer.json({
              'issuer': 'https://auth.example.com',
              'authorization_endpoint': 'https://auth.example.com/authorize',
              'token_endpoint': 'https://auth.example.com/token',
              'registration_endpoint': 'https://auth.example.com/register',
              'code_challenge_methods_supported': ['S256'],
            }),
        'https://auth.example.com/register': FakeAnswer.json({
          'client_id': 'synthetic-client',
          'token_endpoint_auth_method': 'none',
        }, status: 201),
        'https://auth.example.com/token': FakeAnswer.json({
          'access_token': 'synthetic-access',
          'token_type': 'Bearer',
          'refresh_token': 'synthetic-refresh',
        }),
      });
    revoker = MockRevoker();
    when(
      () => revoker.revoke(
        issuer: any(named: 'issuer'),
        tokens: any(named: 'tokens'),
        client: any(named: 'client'),
      ),
    ).thenAnswer((invocation) async {
      revokedAt.add(invocation.namedArguments[#issuer] as String);
      return true;
    });
    final callbacks = McpOAuthCallbacks(redirectUri: redirect);
    signIn = McpEditSignIn(
      remote: FakeMcpRemote(),
      revoker: revoker,
      upstream: provider.upstream(),
      oauth: McpOAuthClient(
        upstream: provider.upstream(),
        callbacks: callbacks,
        launch: (url) async {
          scheduleMicrotask(() {
            callbacks.accept(
              redirect.replace(
                queryParameters: {
                  'code': 'synthetic-code',
                  'state': url.queryParameters['state'],
                },
              ),
            );
            // The page closes while the code is being exchanged.
            if (clearAfterCallback) scheduleMicrotask(signIn.clear);
          });
          return true;
        },
        clientName: 'Palladin',
      ),
    );
  });

  test('the sign-in is used only for the address it was made for', () async {
    final account = await signIn.signIn('entry', fakeMcpUrl);
    expect(account.signInHost, 'auth.example.com');
    expect(
      () => signIn.take('entry', 'https://mcp.example.com/other'),
      throwsA(isA<McpException>()),
    );
    final signedIn = signIn.take('entry', fakeMcpUrl);
    expect(signedIn.tokenState['accessToken'], 'synthetic-access');
    expect(
      () => signIn.take('entry', fakeMcpUrl),
      throwsA(isA<McpException>()),
    );
  });

  test('a sign-in the edit drops ends at its own issuer', () async {
    await signIn.signIn('entry', fakeMcpUrl);
    signIn.clear();
    await pumpEventQueue();
    expect(revokedAt, ['https://auth.example.com']);
    expect(
      () => signIn.take('entry', fakeMcpUrl),
      throwsA(isA<McpException>()),
    );
  });

  test('a sign-in that finishes after a clear is ended, not kept', () async {
    clearAfterCallback = true;
    await expectLater(
      signIn.signIn('entry', fakeMcpUrl),
      throwsA(
        isA<McpException>().having(
          (error) => error.kind,
          'kind',
          McpErrorKind.signInNotCompleted,
        ),
      ),
    );
    await pumpEventQueue();
    expect(revokedAt, ['https://auth.example.com']);
    expect(
      () => signIn.take('entry', fakeMcpUrl),
      throwsA(isA<McpException>()),
    );
  });

  test('an address with a credential is never signed in to', () async {
    await expectLater(
      signIn.signIn('entry', 'https://user:secret@mcp.example.com/mcp'),
      throwsA(
        isA<McpException>().having(
          (error) => error.kind,
          'kind',
          McpErrorKind.signInUnavailable,
        ),
      ),
    );
    expect(provider.requests, isEmpty);
  });
}
