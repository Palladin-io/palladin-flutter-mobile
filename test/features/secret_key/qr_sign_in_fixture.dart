import 'dart:convert';
import 'dart:typed_data';

import 'package:mobile_palladin/core/crypto/identity/qr_sign_in.dart';
import 'package:mobile_palladin/core/crypto/kem/xwing.dart';
import 'package:mobile_palladin/core/crypto/key_wrapper/key_wrapper.dart';
import 'package:mobile_palladin/core/crypto/vault_session_store.dart';
import 'package:mobile_palladin/core/storage/account_secret_store.dart';
import 'package:mobile_palladin/core/storage/device_owner_verifier.dart';
import 'package:mobile_palladin/features/secret_key/data/datasources/qr_sign_in_remote_datasource.dart';
import 'package:mobile_palladin/features/secret_key/presentation/cubit/qr_sign_in_approval_cubit.dart';
import 'package:mobile_palladin/features/unlock/data/datasources/account_remote_datasource.dart';
import 'package:mobile_palladin/features/unlock/data/models/account_response.dart';
import 'package:mobile_palladin/features/unlock/data/services/identity_kdf_service.dart';
import 'package:mocktail/mocktail.dart';
import 'package:sodium/sodium_sumo.dart';

import '../../support/native_sodium.dart';

class MockQrSignInDatasource extends Mock implements QrSignInRemoteDatasource {}

class MockAccountDatasource extends Mock implements AccountRemoteDatasource {}

class MockSecretStore extends Mock implements AccountSecretStore {}

class MockVerifier extends Mock implements DeviceOwnerVerifier {}

/// Protocol vector values shared by the QR sign-in cubit and page tests.
final qrVectors = readJsonFixture('test/fixtures/qr-sign-in-v1/vectors.json');
final _vector = qrVectors['qrSignIn'] as Map<String, dynamic>;
final _material = _vector['material'] as Map<String, dynamic>;

final qrAccountId = _vector['accountId'] as String;
final qrSignInId = _vector['signInIdBase64url'] as String;
final qrCode = _vector['qr'] as String;
final qrChallenge = _vector['challengeBase64url'] as String;
final qrRecipientKey = _vector['recipientPublicKeyBase64url'] as String;
final qrSas = _vector['sas'] as String;
final qrMemberKeyVersion = _material['memberKeyVersion'] as int;
Uint8List qrMemberPrivateKey() =>
    hexBytes(_material['memberPrivateKeyHex'] as String);
Uint8List qrAccountSecret() =>
    b64urlBytes(_material['accountSecretBase64url'] as String);

final qrRequester = QrSignInRequester(
  browser: 'Firefox',
  os: 'macOS',
  location: '203.0.113.0/24',
  createdAt: DateTime.utc(2026, 11, 30, 21, 15),
);

QrSignInSession qrSession({
  String? accountId,
  String? challenge,
  String? recipientPublicKey,
}) => QrSignInSession(
  accountId: accountId ?? qrAccountId,
  challenge: challenge ?? qrChallenge,
  recipientPublicKey: recipientPublicKey ?? qrRecipientKey,
  requester: qrRequester,
);

AccountResponse qrAccount({int securityVersion = 2, int? memberKeyVersion}) =>
    AccountResponse(
      userId: qrAccountId,
      memberKeyVersion: memberKeyVersion ?? qrMemberKeyVersion,
      kdf: IdentityKdfMetadata(
        securityVersion: securityVersion,
        minimumSecurityVersion: securityVersion,
        profileId: securityVersion == 2
            ? IdentityKdfProfileV2.id
            : IdentityKdfProfile.id,
        kdfSalt: 'AAAAAAAAAAAAAAAAAAAAAA',
        credentialRevision: 1,
        privateKeyWrapRevision: 1,
      ),
    );

/// Mocks wired to the vector session; tests override individual answers.
final class QrSignInHarness {
  QrSignInHarness(this.sodium) {
    sessionStore.setMemberPrivateKey(qrMemberPrivateKey());
    when(() => datasource.read(qrSignInId))
        .thenAnswer((_) async => qrSession());
    when(() => datasource.approve(any(), any())).thenAnswer((_) async {});
    when(() => datasource.reject(any())).thenAnswer((_) async {});
    when(accounts.getAccount).thenAnswer((_) async => qrAccount());
    when(() => secrets.read(qrAccountId)).thenAnswer((_) async => storedSecret);
    when(() => verifier.verify(any()))
        .thenAnswer((_) async => DeviceOwnerVerification.verified);
  }

  static void registerFallbacks() => registerFallbackValue(
    const QrSignInEnvelope(kemCiphertext: '', ciphertext: ''),
  );

  final SodiumSumo sodium;
  final datasource = MockQrSignInDatasource();
  final accounts = MockAccountDatasource();
  final secrets = MockSecretStore();
  final verifier = MockVerifier();
  final sessionStore = VaultSessionStore();
  final storedSecret = qrAccountSecret();

  QrSignInApprovalCubit build() => QrSignInApprovalCubit(
    accountId: qrAccountId,
    datasource: datasource,
    accountDatasource: accounts,
    crypto: QrSignInCrypto(sodiumLoader: () async => sodium),
    secretStore: secrets,
    sessionStore: sessionStore,
    verifier: verifier,
  );

  /// Opens a submitted envelope with the browser's vector seed, as the
  /// browser would, and returns the plaintext as hex.
  String open(QrSignInEnvelope envelope) {
    final offer = QrSignInOffer.verify(
      accountId: qrAccountId,
      scanned: QrSignInQr.parse(qrCode),
      servedChallenge: qrChallenge,
      servedRecipientPublicKey: qrRecipientKey,
    );
    final kemCiphertext = b64urlBytes(envelope.kemCiphertext);
    final transcript = offer.transcriptHash(kemCiphertext);
    final key = SecureKey.fromList(
      sodium,
      hkdfSha256(
        ikm: XWing(sodium).decapsulate(
          kemCiphertext,
          hexBytes(_vector['recipientSeedHex'] as String),
        ),
        salt: transcript,
        info: Uint8List.fromList(
          ascii.encode('palladin:qr-sign-in:v1:sign-in-material'),
        ),
      ),
    );
    try {
      return toHex(
        sodium.crypto.aeadXChaCha20Poly1305IETF.decrypt(
          cipherText: b64urlBytes(envelope.ciphertext),
          nonce: Uint8List(24),
          key: key,
          additionalData: Uint8List.fromList([
            ...ascii.encode('PLDNQS1A'),
            ...transcript,
          ]),
        ),
      );
    } finally {
      key.dispose();
    }
  }
}

String get qrPlaintextHex => _vector['plaintextHex'] as String;
