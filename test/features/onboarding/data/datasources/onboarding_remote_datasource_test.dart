import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/onboarding/data/datasources/onboarding_remote_datasource.dart';

void main() {
  test('uses canonical challenge and default-Vault HTTP contracts', () async {
    final calls = <RequestOptions>[];
    final dio = Dio(BaseOptions(baseUrl: 'https://api.example.test'))
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            calls.add(options);
            handler.resolve(
              Response<Map<String, dynamic>>(
                requestOptions: options,
                statusCode: 200,
                data: options.path == '/api/vaults/creation-challenges'
                    ? {'vaultId': '33333333-3333-4333-8333-333333333333'}
                    : const {},
              ),
            );
          },
        ),
      );
    final remote = OnboardingRemoteDatasource(dio);

    final challenge = await remote.issueVaultCreationChallenge();
    await remote.createDefaultVault({
      'vaultId': challenge['vaultId'],
      'memberVaultMetadata': <String, dynamic>{},
    });

    expect(calls.map((call) => call.path), [
      '/api/vaults/creation-challenges',
      '/api/account/default-vault',
    ]);
    expect(calls.every((call) => call.method == 'POST'), isTrue);
    final create = calls[1].data as Map<String, dynamic>;
    expect(create['vaultId'], challenge['vaultId']);
    expect(create, isNot(contains('wrappedVK')));
  });
}
