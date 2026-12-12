import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/identity/qr_sign_in.dart';
import 'package:mobile_palladin/features/secret_key/data/datasources/qr_sign_in_remote_datasource.dart';
import 'package:mobile_palladin/features/secret_key/data/datasources/secret_key_transfer_remote_datasource.dart';

class _Adapter implements HttpClientAdapter {
  int status = 200;
  Object? body;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return ResponseBody.fromString(
      body == null ? '' : jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  const id = 'UVFRUVFRUVFRUVFRUVFRUQ';
  late _Adapter adapter;
  late QrSignInRemoteDatasource datasource;

  setUp(() {
    adapter = _Adapter();
    datasource = QrSignInRemoteDatasource(
      Dio(BaseOptions(baseUrl: 'https://api.test'))
        ..httpClientAdapter = adapter,
    );
  });

  Matcher failsWith(SecretKeyTransferErrorKind kind) => throwsA(
    isA<SecretKeyTransferException>().having((e) => e.kind, 'kind', kind),
  );

  test('reads the bound session and its requester details', () async {
    adapter.body = {
      'signInId': id,
      'accountId': '00112233-4455-6677-8899-aabbccddeeff',
      'state': 'bound',
      'challenge': 'challenge',
      'recipientPublicKey': 'key',
      'requester': {
        'browser': 'Firefox',
        'os': 'macOS',
        'location': '203.0.113.0/24',
        'createdAt': '2026-11-30T21:15:00Z',
      },
      'expiresAt': '2026-11-30T21:20:00Z',
    };
    final session = await datasource.read(id);

    expect(adapter.requests.single.path, '/api/account/qr-sign-ins/$id');
    expect(session.accountId, '00112233-4455-6677-8899-aabbccddeeff');
    expect(session.challenge, 'challenge');
    expect(session.recipientPublicKey, 'key');
    expect(session.requester.browser, 'Firefox');
    expect(session.requester.os, 'macOS');
    expect(session.requester.location, '203.0.113.0/24');
    expect(session.requester.createdAt, DateTime.utc(2026, 11, 30, 21, 15));
  });

  test('missing requester details stay displayable', () async {
    adapter.body = {
      'accountId': '00112233-4455-6677-8899-aabbccddeeff',
      'challenge': 'challenge',
      'recipientPublicKey': 'key',
      'requester': {'browser': ' ', 'createdAt': 'not a date'},
    };
    final requester = (await datasource.read(id)).requester;
    expect(requester.browser, isNull);
    expect(requester.location, isNull);
    expect(requester.createdAt, isNull);
  });

  test('approve posts the envelope and reject deletes the session', () async {
    adapter.status = 204;
    await datasource.approve(
      id,
      const QrSignInEnvelope(kemCiphertext: 'kem', ciphertext: 'ct'),
    );
    await datasource.reject(id);

    final [approve, reject] = adapter.requests;
    expect(approve.method, 'POST');
    expect(approve.path, '/api/account/qr-sign-ins/$id/approve');
    expect(approve.data, {'kemCiphertext': 'kem', 'ciphertext': 'ct'});
    expect(reject.method, 'DELETE');
    expect(reject.path, '/api/account/qr-sign-ins/$id');
  });

  test('maps backend errors to typed kinds', () async {
    for (final (status, kind) in [
      (403, SecretKeyTransferErrorKind.stepUpRequired),
      (404, SecretKeyTransferErrorKind.notFound),
      (409, SecretKeyTransferErrorKind.consumed),
      (410, SecretKeyTransferErrorKind.expired),
      (400, SecretKeyTransferErrorKind.server),
    ]) {
      adapter.status = status;
      await expectLater(
        datasource.approve(
          id,
          const QrSignInEnvelope(kemCiphertext: 'kem', ciphertext: 'ct'),
        ),
        failsWith(kind),
      );
    }
  });
}
