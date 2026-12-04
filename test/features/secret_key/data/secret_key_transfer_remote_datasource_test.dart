import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/identity/device_pairing.dart';
import 'package:mobile_palladin/features/secret_key/data/datasources/secret_key_transfer_remote_datasource.dart';

class _Adapter implements HttpClientAdapter {
  Object? body;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async => ResponseBody.fromString(
    jsonEncode(body),
    200,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );

  @override
  void close({bool force = false}) {}
}

void main() {
  const accountId = '00112233-4455-6677-8899-aabbccddeeff';
  late _Adapter adapter;
  late SecretKeyTransferRemoteDatasource datasource;

  setUp(() {
    adapter = _Adapter();
    datasource = SecretKeyTransferRemoteDatasource(
      Dio(BaseOptions(baseUrl: 'https://api.test'))
        ..httpClientAdapter = adapter,
    );
  });

  Future<ClaimedTransfer?> claim() =>
      datasource.claim(transferId: 'transfer', pollToken: 'poll');

  test(
    'a sealed claim yields the account and the two envelope fields',
    () async {
      adapter.body = {
        'accountId': accountId,
        'kemCiphertext': 'kem',
        'ciphertext': 'sealed',
      };
      final claimed = await claim();
      expect(claimed!.accountId, accountId);
      expect(claimed.envelope.kemCiphertext, 'kem');
      expect(claimed.envelope.ciphertext, 'sealed');
    },
  );

  for (final (name, body) in [
    (
      'an unknown envelope field',
      {
        'accountId': accountId,
        'kemCiphertext': 'kem',
        'ciphertext': 'sealed',
        'protocolVersion': 1,
      },
    ),
    (
      'a missing envelope field',
      {'accountId': accountId, 'kemCiphertext': 'kem'},
    ),
  ]) {
    test('$name is malformed-envelope before opening', () async {
      adapter.body = body;
      await expectLater(
        claim,
        throwsA(
          isA<DevicePairingException>().having(
            (error) => error.error,
            'error',
            DevicePairingError.malformedEnvelope,
          ),
        ),
      );
    });
  }
}
