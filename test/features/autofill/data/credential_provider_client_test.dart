import 'dart:convert';

import 'package:crypto/crypto.dart' show sha256;
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/autofill/data/autofill_request_controller.dart';
import 'package:mobile_palladin/features/autofill/data/credential_provider_client.dart';
import 'package:mobile_palladin/features/autofill/data/passkey_registration_extension_session.dart';
import 'package:mobile_palladin/features/autofill/data/provider_device_key_service.dart';

const _user = '44444444-4444-4444-8444-444444444444';
const _org = '11111111-1111-4111-8111-111111111111';
const _hybridJwk = {'kty': 'AKP', 'alg': 'ML-DSA-65-ES256', 'pub': 'pubkey'};
const _p256Jwk = {'kty': 'EC', 'crv': 'P-256', 'x': 'xcoord', 'y': 'ycoord'};

final class _Server implements HttpClientAdapter {
  _Server(this.respond);

  final Object? Function(RequestOptions options) respond;
  final requests = <RequestOptions>[];

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    final body = respond(options);
    if (body is int) return ResponseBody.fromString('', body);
    return ResponseBody.fromString(
      jsonEncode(body),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

Map<String, dynamic> _decodePart(String part) =>
    jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(part))))
        as Map<String, dynamic>;

void main() {
  final now = DateTime.utc(2026, 12, 20, 12);
  const binding = ProviderDeviceKeyBinding(
    keyId: '55555555-5555-4555-8555-555555555555',
    userId: _user,
    organizationId: _org,
    apiBaseUrl: 'https://api.example.invalid',
    jwk: _hybridJwk,
  );

  ({CredentialProviderClient client, _Server server, List<Uint8List> signed})
  build({
    String user = _user,
    String org = _org,
    ProviderDeviceKeyBinding? key,
  }) {
    final signed = <Uint8List>[];
    final server = _Server((options) {
      return switch (options.path) {
        '/api/credential-provider/nonces' => {'nonce': 'server-nonce'},
        '/api/credential-provider/tokens' => {
          'accessToken': 'narrow-token',
          'expiresAt': now.add(const Duration(minutes: 2)).toIso8601String(),
          'userId': user,
          'organizationId': org,
        },
        _ => {
          'items': [
            {'entryId': 'entry-1'},
          ],
        },
      };
    });
    final dio = Dio(BaseOptions(baseUrl: binding.apiBaseUrl))
      ..httpClientAdapter = server;
    final client = CredentialProviderClient(
      binding: key ?? binding,
      sign: (message) async {
        signed.add(message);
        return Uint8List(3381);
      },
      principalId: _user,
      organizationId: _org,
      dio: dio,
      now: () => now,
    );
    return (client: client, server: server, signed: signed);
  }

  test('proves possession with an RFC 9449 proof over the server nonce '
      'and reuses the short-lived token', () async {
    final (:client, :server, :signed) = build();

    expect(await client.issueCreationChallenge('vault-1'), 'entry-1');
    await client.createPasskeyEntry('vault-1', {'entryId': 'entry-1'});

    final paths = server.requests.map((r) => r.path).toList();
    expect(paths, [
      '/api/credential-provider/nonces',
      '/api/credential-provider/tokens',
      '/api/credential-provider/vaults/vault-1/entries/creation-challenges',
      '/api/credential-provider/vaults/vault-1/entries',
    ]);
    expect(server.requests.first.data, {'keyId': binding.keyId});
    final proof = server.requests[1].headers['DPoP'] as String;
    final parts = proof.split('.');
    expect(parts, hasLength(3));
    expect(_decodePart(parts[0]), {
      'typ': 'dpop+jwt',
      'alg': 'ML-DSA-65-ES256',
      'jwk': _hybridJwk,
    });
    expect(base64Url.decode(base64Url.normalize(parts[2])), hasLength(3381));
    final payload = _decodePart(parts[1]);
    expect(payload['htm'], 'POST');
    expect(
      payload['htu'],
      'https://api.example.invalid/api/credential-provider/tokens',
    );
    expect(payload['nonce'], 'server-nonce');
    expect(payload['iat'], now.millisecondsSinceEpoch ~/ 1000);
    expect(payload['jti'], isA<String>());
    expect(payload.containsKey('ath'), isFalse);
    expect(ascii.decode(signed.first), '${parts[0]}.${parts[1]}');

    // The token is DPoP-bound: each resource request has its own proof for
    // its method and target, tied to the token by `ath` (RFC 9449 §7).
    final ath = base64Url
        .encode(sha256.convert(ascii.encode('narrow-token')).bytes)
        .replaceAll('=', '');
    final jtis = {payload['jti']};
    for (final (request, method) in [
      (server.requests[2], 'POST'),
      (server.requests[3], 'POST'),
    ]) {
      expect(request.headers['Authorization'], 'DPoP narrow-token');
      final resourceProof = _decodePart(
        (request.headers['DPoP'] as String).split('.')[1],
      );
      expect(resourceProof['htm'], method);
      expect(
        resourceProof['htu'],
        'https://api.example.invalid${request.path}',
      );
      expect(resourceProof['ath'], ath);
      expect(resourceProof.containsKey('nonce'), isFalse);
      expect(jtis.add(resourceProof['jti']), isTrue);
    }
    expect(signed, hasLength(3));
  });

  test(
    'the proof targets the token endpoint under the API base path',
    () async {
      final server = _Server(
        (options) =>
            options.path.endsWith('/nonces') ? {'nonce': 'server-nonce'} : 401,
      );
      final client = CredentialProviderClient(
        binding: const ProviderDeviceKeyBinding(
          keyId: 'key-1',
          userId: _user,
          organizationId: _org,
          apiBaseUrl: 'https://example.invalid:8443/palladin/',
          jwk: _hybridJwk,
        ),
        sign: (_) async => Uint8List(64),
        principalId: _user,
        organizationId: _org,
        dio: Dio(BaseOptions(baseUrl: 'https://example.invalid:8443/palladin/'))
          ..httpClientAdapter = server,
      );
      await expectLater(
        client.getEncryptedVault('vault-1'),
        throwsA(isA<CredentialProviderException>()),
      );
      final proof = server.requests[1].headers['DPoP'] as String;
      expect(
        _decodePart(proof.split('.')[1])['htu'],
        'https://example.invalid:8443/palladin/api/credential-provider/tokens',
      );
    },
  );

  test('a P-256 key alone signs ES256 proofs', () async {
    final (:client, :server, signed: _) = build(
      key: const ProviderDeviceKeyBinding(
        keyId: '55555555-5555-4555-8555-555555555555',
        userId: _user,
        organizationId: _org,
        apiBaseUrl: 'https://api.example.invalid',
        jwk: _p256Jwk,
      ),
    );
    await client.issueCreationChallenge('vault-1');
    final proof = server.requests[1].headers['DPoP'] as String;
    expect(_decodePart(proof.split('.')[0]), {
      'typ': 'dpop+jwt',
      'alg': 'ES256',
      'jwk': _p256Jwk,
    });
  });

  test('refuses a token issued for another account or organization', () async {
    for (final (user, org) in [
      ('66666666-6666-4666-8666-666666666666', _org),
      (_user, '77777777-7777-4777-8777-777777777777'),
    ]) {
      final (:client, :server, signed: _) = build(user: user, org: org);
      await expectLater(
        client.getEncryptedVault('vault-1'),
        throwsA(
          isA<CredentialProviderException>().having(
            (error) => error.kind,
            'kind',
            CredentialProviderFailure.accountMismatch,
          ),
        ),
      );
      expect(
        server.requests.map((r) => r.path),
        isNot(contains('/api/credential-provider/vaults/vault-1')),
      );
    }
  });

  test('a rejected exchange stops before any Vault request', () async {
    final server = _Server(
      (options) => options.path == '/api/credential-provider/tokens'
          ? 401
          : {'nonce': 'server-nonce'},
    );
    final client = CredentialProviderClient(
      binding: binding,
      sign: (_) async => Uint8List(64),
      principalId: _user,
      organizationId: _org,
      dio: Dio(BaseOptions(baseUrl: binding.apiBaseUrl))
        ..httpClientAdapter = server,
    );
    await expectLater(
      client.getEncryptedVault('vault-1'),
      throwsA(isA<CredentialProviderException>()),
    );
    expect(server.requests, hasLength(2));
  });

  group('PasskeyRegistrationProviderRequest', () {
    Map<String, Object?> raw() => {
      'id': 'request-1',
      'remainingMs': 60000,
      'mode': 'PASSKEY_REGISTRATION',
      'registration': {
        'rpId': 'example.com',
        'username': 'alice',
        'userHandle': 'dXNlcg',
        'algorithms': [-49, -7],
        'excludeCredentials': <String>[],
      },
    };

    test('parses the OS registration', () {
      final request = PasskeyRegistrationProviderRequest.parse(raw());
      expect(request.registration.rpId, 'example.com');
      expect(request.registration.algorithms, [-49, -7]);
      expect(request.registration.label, 'example.com');
    });

    test('rejects other modes and malformed registrations', () {
      final cases = <void Function(Map<String, Object?>)>[
        (r) => r['mode'] = 'PASSKEY',
        (r) => (r['registration']! as Map)['rpId'] = 'https://example.com',
        (r) => (r['registration']! as Map)['userHandle'] = '',
        (r) => (r['registration']! as Map)['algorithms'] = <int>[],
        (r) => r['remainingMs'] = 0,
      ];
      for (final mutate in cases) {
        final value = raw();
        mutate(value);
        expect(
          () => PasskeyRegistrationProviderRequest.parse(value),
          throwsA(isA<AutoFillRequestInvalidated>()),
        );
      }
    });
  });

  group('ProviderDeviceKeyService', () {
    const channel = MethodChannel('test/provider-device-key');
    late List<MethodCall> calls;
    late bool available;
    late Map<String, String> jwk;

    setUp(() {
      TestWidgetsFlutterBinding.ensureInitialized();
      calls = [];
      available = true;
      jwk = _hybridJwk;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            calls.add(call);
            return switch (call.method) {
              'isAvailable' => available,
              'create' => jwk,
              'binding' => {'keyId': 'key-1'},
              _ => null,
            };
          });
    });

    ProviderDeviceKeyService service(_Server server) =>
        ProviderDeviceKeyService(
          dio: Dio(BaseOptions(baseUrl: 'https://api.example.invalid'))
            ..httpClientAdapter = server,
          apiBaseUrl: 'https://api.example.invalid',
          channel: channel,
        );

    test('enrolls the public key once per process and binds it', () async {
      final server = _Server((_) => {'keyId': 'key-1'});
      final keys = service(server);
      await keys.ensureEnrolled(userId: _user, organizationId: _org);
      await keys.ensureEnrolled(userId: _user, organizationId: _org);

      expect(server.requests.single.data, {'publicKeyJwk': _hybridJwk});
      expect(calls.map((c) => c.method), ['isAvailable', 'create', 'bind']);
      expect(calls.last.arguments, {
        'keyId': 'key-1',
        'userId': _user,
        'organizationId': _org,
        'apiBaseUrl': 'https://api.example.invalid',
      });
    });

    test('registers the P-256 key of hardware without ML-DSA', () async {
      jwk = _p256Jwk;
      final server = _Server((_) => {'keyId': 'key-1'});
      await service(server).ensureEnrolled(userId: _user, organizationId: _org);
      expect(server.requests.single.data, {'publicKeyJwk': _p256Jwk});
    });

    test('a failed registration keeps the current key and retries', () async {
      var status = 503;
      final server = _Server(
        (_) => status == 503 ? status : {'keyId': 'key-1'},
      );
      final keys = service(server);
      await expectLater(
        keys.ensureEnrolled(userId: _user, organizationId: _org),
        throwsA(isA<DioException>()),
      );
      expect(calls.map((c) => c.method), ['isAvailable', 'create']);
      status = 200;
      await keys.ensureEnrolled(userId: _user, organizationId: _org);
      expect(calls.last.method, 'bind');
    });

    test('overlapping enrollments run one after another', () async {
      final server = _Server((_) => {'keyId': 'key-1'});
      final keys = service(server);
      await Future.wait([
        keys.ensureEnrolled(userId: _user, organizationId: _org),
        keys.ensureEnrolled(userId: _user, organizationId: _org),
      ]);
      expect(server.requests, hasLength(1));
      expect(calls.map((c) => c.method), ['isAvailable', 'create', 'bind']);
    });

    test('does nothing without a Secure Enclave', () async {
      available = false;
      final server = _Server((_) => fail('no request'));
      await service(server).ensureEnrolled(userId: _user, organizationId: _org);
      expect(calls.map((c) => c.method), ['isAvailable']);
    });

    test('logout deletes local keys even when the server is down', () async {
      final server = _Server((_) => 503);
      await expectLater(
        service(server).revoke(userId: _user),
        throwsA(isA<DioException>()),
      );
      expect(server.requests.single.method, 'DELETE');
      expect(
        server.requests.single.path,
        '/api/credential-provider/device-keys/key-1',
      );
      expect(calls.last.method, 'deleteAll');
    });
  });
}
