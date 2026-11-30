import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/identity/device_pairing.dart';
import 'package:mobile_palladin/core/crypto/identity/qr_sign_in.dart';
import 'package:mobile_palladin/core/storage/device_owner_verifier.dart';
import 'package:mobile_palladin/features/secret_key/data/datasources/secret_key_transfer_remote_datasource.dart';
import 'package:mobile_palladin/features/secret_key/presentation/cubit/qr_sign_in_approval_cubit.dart';
import 'package:mocktail/mocktail.dart';
import 'package:sodium/sodium_sumo.dart';

import '../../../support/native_sodium.dart';
import '../qr_sign_in_fixture.dart';

void main() {
  late SodiumSumo sodium;
  late QrSignInHarness h;

  setUpAll(() async {
    sodium = await loadTestSodium();
    QrSignInHarness.registerFallbacks();
  });

  setUp(() => h = QrSignInHarness(sodium));

  Future<QrSignInApprovalCubit> scanned([String? raw]) async {
    final cubit = h.build();
    await cubit.onScanned(raw ?? qrCode);
    return cubit;
  }

  DeviceTransferFailure failureOf(QrSignInApprovalCubit cubit) =>
      (cubit.state as QrSignInApprovalFailed).failure;

  void expectNothingSent() {
    verifyNever(() => h.datasource.approve(any(), any()));
  }

  test(
    'scan, compare, verify and approve seals the session material',
    () async {
      final cubit = await scanned();
      final compare = cubit.state as QrSignInApprovalCompare;
      expect(compare.sas, qrSas);
      expect(compare.requester, same(qrRequester));
      verifyNever(() => h.verifier.verify(any()));
      verifyNever(() => h.secrets.read(any()));

      await cubit.approve('Approve sign-in');

      expect(cubit.state, isA<QrSignInApprovalApproved>());
      verify(() => h.verifier.verify('Approve sign-in')).called(1);
      final envelope =
          verify(() => h.datasource.approve(qrSignInId, captureAny()))
                  .captured
                  .single
              as QrSignInEnvelope;
      expect(h.open(envelope), qrPlaintextHex);
      expect(h.storedSecret.every((byte) => byte == 0), isTrue);
      verifyNever(() => h.datasource.reject(any()));
      await cubit.close();
      verifyNever(() => h.datasource.reject(any()));
    },
  );

  test(
    'biometric cancel returns to the comparison and sends nothing',
    () async {
      when(() => h.verifier.verify(any()))
          .thenAnswer((_) async => DeviceOwnerVerification.canceled);
      final cubit = await scanned();
      await cubit.approve('reason');

      final state = cubit.state as QrSignInApprovalCompare;
      expect(state.busy, isFalse);
      expect(state.sas, qrSas);
      expectNothingSent();
      verifyNever(() => h.secrets.read(any()));
      verifyNever(() => h.datasource.reject(any()));
    },
  );

  test(
    'unavailable verification rejects the session and sends nothing',
    () async {
      when(() => h.verifier.verify(any()))
          .thenAnswer((_) async => DeviceOwnerVerification.unavailable);
      final cubit = await scanned();
      await cubit.approve('reason');

      expect(failureOf(cubit), DeviceTransferFailure.verificationUnavailable);
      expectNothingSent();
      verifyNever(() => h.secrets.read(any()));
      verify(() => h.datasource.reject(qrSignInId)).called(1);
    },
  );

  test('every approval asks for verification again', () async {
    when(() => h.verifier.verify(any()))
        .thenAnswer((_) async => DeviceOwnerVerification.canceled);
    final cubit = await scanned();
    await cubit.approve('reason');
    when(() => h.verifier.verify(any()))
        .thenAnswer((_) async => DeviceOwnerVerification.verified);
    await cubit.approve('reason');

    verify(() => h.verifier.verify(any())).called(2);
    expect(cubit.state, isA<QrSignInApprovalApproved>());
  });

  test(
    'a served challenge different from the scanned code never sends',
    () async {
      when(() => h.datasource.read(qrSignInId)).thenAnswer(
        (_) async =>
            qrSession(challenge: 'YmJiYmJiYmJiYmJiYmJiYmJiYmJiYmJiYmJiYmJiYmI'),
      );
      final cubit = await scanned();

      expect(failureOf(cubit), DeviceTransferFailure.keyMismatch);
      await cubit.approve('reason');
      expectNothingSent();
      verifyNever(() => h.verifier.verify(any()));
      verify(() => h.datasource.reject(qrSignInId)).called(1);
    },
  );

  test(
    'a served key that does not match the scanned digest never sends',
    () async {
      final substitute = await DevicePairingCrypto(
        sodiumLoader: () async => sodium,
      ).generateRecipientKey();
      when(() => h.datasource.read(qrSignInId)).thenAnswer(
        (_) async => qrSession(recipientPublicKey: b64url(substitute.$2)),
      );
      final cubit = await scanned();

      expect(failureOf(cubit), DeviceTransferFailure.keyMismatch);
      expectNothingSent();
      verify(() => h.datasource.reject(qrSignInId)).called(1);
    },
  );

  test('a session bound to another account shows no SAS', () async {
    when(() => h.datasource.read(qrSignInId)).thenAnswer(
      (_) async => qrSession(accountId: '00112233-4455-6677-8899-aabbccddeef0'),
    );
    final cubit = await scanned();

    expect(failureOf(cubit), DeviceTransferFailure.accountMismatch);
    expectNothingSent();
  });

  test('device-pairing and malformed codes never reach the backend', () async {
    for (final raw in [
      'palladin-pair:v2:r:UVFRUVFRUVFRUVFRUVFRUQ.'
          'wE5mJVgCPWE1_yFKnudoQhq9IakQY-t-T7oyDvLZMkA',
      '$qrCode.AA',
    ]) {
      final cubit = await scanned(raw);
      expect(failureOf(cubit), DeviceTransferFailure.invalidCode);
    }
    verifyNever(() => h.datasource.read(any()));
  });

  test('network and expiry errors while loading are reported', () async {
    for (final (kind, failure) in [
      (SecretKeyTransferErrorKind.network, DeviceTransferFailure.network),
      (SecretKeyTransferErrorKind.expired, DeviceTransferFailure.expired),
      (SecretKeyTransferErrorKind.notFound, DeviceTransferFailure.expired),
    ]) {
      when(() => h.datasource.read(qrSignInId))
          .thenThrow(SecretKeyTransferException(kind));
      final cubit = await scanned();
      expect(failureOf(cubit), failure);
    }
    expectNothingSent();
  });

  test('an approve failure is reported and the session is rejected', () async {
    for (final (kind, failure) in [
      (SecretKeyTransferErrorKind.network, DeviceTransferFailure.network),
      (SecretKeyTransferErrorKind.consumed, DeviceTransferFailure.expired),
      (
        SecretKeyTransferErrorKind.stepUpRequired,
        DeviceTransferFailure.stepUpRequired,
      ),
    ]) {
      h = QrSignInHarness(sodium);
      when(() => h.datasource.approve(any(), any()))
          .thenThrow(SecretKeyTransferException(kind));
      final cubit = await scanned();
      await cubit.approve('reason');
      expect(failureOf(cubit), failure);
      verify(() => h.datasource.reject(qrSignInId)).called(1);
      expect(h.storedSecret.every((byte) => byte == 0), isTrue);
    }
  });

  test('without a Secret Key nothing is sealed', () async {
    when(() => h.secrets.read(qrAccountId)).thenAnswer((_) async => null);
    final cubit = await scanned();
    await cubit.approve('reason');

    expect(failureOf(cubit), DeviceTransferFailure.secretKeyMissing);
    expectNothingSent();
    verify(() => h.datasource.reject(qrSignInId)).called(1);
  });

  test('a member key replaced after loading is never sealed', () async {
    final cubit = await scanned();
    h.sessionStore.setMemberPrivateKey(qrMemberPrivateKey());
    await cubit.approve('reason');

    expect(failureOf(cubit), DeviceTransferFailure.server);
    expectNothingSent();
  });

  test(
    'an account without the Secret Key security version shows no SAS',
    () async {
      when(h.accounts.getAccount)
          .thenAnswer((_) async => qrAccount(securityVersion: 1));
      final cubit = await scanned();

      expect(cubit.state, isA<QrSignInApprovalFailed>());
      expectNothingSent();
    },
  );

  test(
    'reject deletes the session without verification or key reads',
    () async {
      final cubit = await scanned();
      await cubit.reject();

      expect(cubit.state, isA<QrSignInApprovalRejected>());
      verify(() => h.datasource.reject(qrSignInId)).called(1);
      verifyNever(() => h.verifier.verify(any()));
      verifyNever(() => h.secrets.read(any()));
      expectNothingSent();
    },
  );

  test('closing during the comparison rejects the session', () async {
    final cubit = await scanned();
    await cubit.close();
    verify(() => h.datasource.reject(qrSignInId)).called(1);
  });
}
