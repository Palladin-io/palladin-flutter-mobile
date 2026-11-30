import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mobile_palladin/core/storage/account_secret_store.dart';
import 'package:mobile_palladin/features/autofill/data/autofill_password_verifier.dart';
import 'package:mobile_palladin/features/unlock/data/datasources/account_remote_datasource.dart';
import 'package:mobile_palladin/features/unlock/data/models/account_response.dart';
import 'package:mobile_palladin/features/unlock/data/services/identity_kdf_service.dart';
import 'package:mobile_palladin/features/unlock/data/services/unlock_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/member_sync_service.dart';
import 'package:mobile_palladin/features/vault/data/services/member_sync_session_authority_provider.dart';
import 'package:sodium/sodium_sumo.dart';

class _Account extends Mock implements AccountRemoteDatasource {}

class _Crypto extends Mock implements UnlockCryptoService {}

void main() {
  final kdf = IdentityKdfMetadata.fromJson({
    'securityVersion': 1,
    'minimumSecurityVersion': 1,
    'profileId': 'identity-argon2id-password-v1',
    'kdfSalt': 'AAECAwQFBgcICQoLDA0ODw',
    'credentialRevision': 1,
    'privateKeyWrapRevision': 1,
  });
  const claims = MemberSyncSessionAuthority(
    principalId: 'p',
    organizationId: 'o',
    organizationMembershipGeneration: '1',
    offlinePolicy: '24h',
    offlinePolicyVersion: 1,
  );
  for (final rejectProof in [false, true]) {
    test(
      'fresh request password wipes derived keys when receipt rejection is $rejectProof',
      () async {
        final account = _Account();
        final crypto = _Crypto();
        final keys = UnlockResult(
          masterKey: Uint8List.fromList(List.filled(32, 7)),
          privateKey: Uint8List.fromList(List.filled(32, 8)),
        );
        var verified = false;
        when(account.getUnlockAccount).thenAnswer(
          (_) async => AccountResponse(
            userId: 'p',
            encryptedPrivateKey: 'synthetic',
            kdf: kdf,
          ),
        );
        when(
          () => crypto.deriveAndDecrypt(
            masterPassword: 'synthetic',
            accountId: 'p',
            kdf: kdf,
            encryptedPrivateKeyBase64: 'synthetic',
          ),
        ).thenAnswer((_) async => keys);
        final service = AutoFillPasswordVerifier(
          account: account,
          crypto: crypto,
          authority: MemberSyncSessionAuthorityProvider.independent(
            readClaims: () async => claims,
            sessionRevision: () => 0,
          ),
          captureAuthorization: () => () async {
            verified = true;
            if (rejectProof) throw StateError('canceled request');
          },
        );
        if (rejectProof) {
          await expectLater(service.verify('synthetic'), throwsStateError);
        } else {
          await service.verify('synthetic');
        }
        expect(verified, isTrue);
        expect(keys.masterKey, everyElement(0));
        expect(keys.privateKey, everyElement(0));
      },
    );
  }
  test(
    'authority change during KDF cannot authorize and wipes the derived keys',
    () async {
      final account = _Account();
      final crypto = _Crypto();
      var revision = 0;
      var authorized = false;
      final keys = UnlockResult(
        masterKey: Uint8List.fromList(List.filled(32, 7)),
        privateKey: Uint8List.fromList(List.filled(32, 8)),
      );
      when(account.getUnlockAccount).thenAnswer(
        (_) async => AccountResponse(
          userId: 'p',
          encryptedPrivateKey: 'synthetic',
          kdf: kdf,
        ),
      );
      when(
        () => crypto.deriveAndDecrypt(
          masterPassword: 'synthetic',
          accountId: 'p',
          kdf: kdf,
          encryptedPrivateKeyBase64: 'synthetic',
        ),
      ).thenAnswer((_) async {
        revision++;
        return keys;
      });
      final verifier = AutoFillPasswordVerifier(
        account: account,
        crypto: crypto,
        authority: MemberSyncSessionAuthorityProvider.independent(
          readClaims: () async => claims,
          sessionRevision: () => revision,
        ),
        captureAuthorization: () => () async {
          authorized = true;
        },
      );
      await expectLater(verifier.verify('synthetic'), throwsStateError);
      expect(authorized, isFalse);
      expect(keys.masterKey, everyElement(0));
      expect(keys.privateKey, everyElement(0));
    },
  );

  group('real Identity KDF with the production crypto wiring', () {
    const accountId = '00112233-4455-4677-8899-aabbccddeeff';
    const password = 'synthetic-password';
    final salt = Uint8List.fromList(List.generate(16, (index) => index));
    final accountSecret = Uint8List.fromList(List.filled(32, 9));
    late SodiumSumo sodium;

    setUpAll(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      sodium = await SodiumSumoInit.init();
    });

    String wrapPrivateKey(Uint8List masterKey) {
      final key = SecureKey.fromList(sodium, masterKey);
      try {
        final nonce = sodium.randombytes.buf(
          sodium.crypto.secretBox.nonceBytes,
        );
        final cipher = sodium.crypto.secretBox.easy(
          message: Uint8List(32),
          nonce: nonce,
          key: key,
        );
        return base64Url.encode([...nonce, ...cipher]);
      } finally {
        key.dispose();
      }
    }

    IdentityKdfMetadata metadata(int version, String profileId) =>
        IdentityKdfMetadata.fromJson({
          'securityVersion': version,
          'minimumSecurityVersion': version,
          'profileId': profileId,
          'kdfSalt': base64Url.encode(salt).replaceAll('=', ''),
          'credentialRevision': 1,
          'privateKeyWrapRevision': 1,
        });

    Future<void> verify({
      required IdentityKdfMetadata kdf,
      required String encryptedPrivateKey,
      required void Function() onAuthorized,
    }) async {
      final account = _Account();
      when(account.getUnlockAccount).thenAnswer(
        (_) async => AccountResponse(
          userId: accountId,
          encryptedPrivateKey: encryptedPrivateKey,
          kdf: kdf,
        ),
      );
      final verifier = AutoFillPasswordVerifier(
        account: account,
        // Mirrors the DI registration: the Secret Key comes from this
        // device's AccountSecretStore, as on the regular unlock path.
        crypto: UnlockCryptoService(sodiumLoader: () async => sodium),
        authority: MemberSyncSessionAuthorityProvider.independent(
          readClaims: () async => const MemberSyncSessionAuthority(
            principalId: accountId,
            organizationId: 'o',
            organizationMembershipGeneration: '1',
            offlinePolicy: '24h',
            offlinePolicyVersion: 1,
          ),
          sessionRevision: () => 0,
        ),
        captureAuthorization: () =>
            () async => onAuthorized(),
      );
      await verifier.verify(password);
    }

    Future<String> secretKeyAccountCiphertext() async {
      final outputs = await IdentityKdfService(sodiumLoader: () async => sodium)
          .deriveV2(
            password: password,
            accountId: accountId,
            kdfSalt: salt,
            accountSecret: accountSecret,
          );
      try {
        return wrapPrivateKey(outputs.masterKey);
      } finally {
        outputs.dispose();
      }
    }

    test('Secret Key account authorizes with the device Secret Key', () async {
      FlutterSecureStorage.setMockInitialValues({
        AccountSecretStore.itemKey(accountId): base64Url
            .encode(accountSecret)
            .replaceAll('=', ''),
      });
      var authorized = false;
      await verify(
        kdf: metadata(
          IdentityKdfProfileV2.securityVersion,
          IdentityKdfProfileV2.id,
        ),
        encryptedPrivateKey: await secretKeyAccountCiphertext(),
        onAuthorized: () => authorized = true,
      );
      expect(authorized, isTrue);
    });

    test(
      'Secret Key account without a device Secret Key fails closed',
      () async {
        FlutterSecureStorage.setMockInitialValues({});
        final ciphertext = await secretKeyAccountCiphertext();
        var authorized = false;
        await expectLater(
          verify(
            kdf: metadata(
              IdentityKdfProfileV2.securityVersion,
              IdentityKdfProfileV2.id,
            ),
            encryptedPrivateKey: ciphertext,
            onAuthorized: () => authorized = true,
          ),
          throwsA(isA<AccountSecretRequiredException>()),
        );
        expect(authorized, isFalse);
      },
    );

    test('legacy password-only account still authorizes', () async {
      FlutterSecureStorage.setMockInitialValues({});
      final outputs = await IdentityKdfService(sodiumLoader: () async => sodium)
          .derive(password: password, accountId: accountId, kdfSalt: salt);
      final String ciphertext;
      try {
        ciphertext = wrapPrivateKey(outputs.masterKey);
      } finally {
        outputs.dispose();
      }
      var authorized = false;
      await verify(
        kdf: metadata(
          IdentityKdfProfile.securityVersion,
          IdentityKdfProfile.id,
        ),
        encryptedPrivateKey: ciphertext,
        onAuthorized: () => authorized = true,
      );
      expect(authorized, isTrue);
    });
  });
}
