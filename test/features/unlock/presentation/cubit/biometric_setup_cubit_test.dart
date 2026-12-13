import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mobile_palladin/core/storage/biometric_key_store.dart';
import 'package:mobile_palladin/features/auth/presentation/bloc/auth_bloc.dart';
import 'package:mobile_palladin/features/unlock/presentation/cubit/biometric_setup_cubit.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:palladin_crypto/test_vectors.dart' as vectors;

import '../../../../support/vector_helpers.dart';

class Keys extends Mock implements BiometricKeyStore {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const copy = BiometricPromptCopy(
    promptTitle: 'dummy',
    enrollTitle: 'dummy',
    accessTitle: 'dummy',
    cancelLabel: 'dummy',
  );
  late Keys keys;
  late SharedPreferences prefs;
  late AuthState auth;
  late core.SecretKeyHandle sourceKey;
  setUpAll(() {
    registerFallbackValue(Uint8List(0));
    registerFallbackValue(copy);
  });
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    keys = Keys();
    sourceKey = testMasterKey();
    auth = AuthAuthenticated(
      userId: 'account-a',
      isOnboarded: true,
      isVaultLocked: false,
      masterKey: sourceKey,
      privateKey: testMemberPrivateKeyFrom(Uint8List(32)),
    );
    when(() => keys.generation).thenReturn(0);
    when(() => keys.canStore()).thenAnswer((_) async => true);
    when(() => keys.isEnrolled()).thenAnswer((_) async => false);
    when(() => keys.clear()).thenAnswer((_) async {});
    when(
      () => keys.enroll(
        any(),
        any(),
        expectedGeneration: any(named: 'expectedGeneration'),
      ),
    ).thenAnswer((_) async {});
  });
  BiometricSetupCubit build() => BiometricSetupCubit(
    keyStore: keys,
    preferences: prefs,
    currentAuth: () => auth,
  );

  test(
    'discovery never prompts; Not now persists only for this account',
    () async {
      final cubit = build();
      await cubit.refresh();
      expect(cubit.state.status, BiometricSetupStatus.available);
      verifyNever(
        () => keys.enroll(
          any(),
          any(),
          expectedGeneration: any(named: 'expectedGeneration'),
        ),
      );
      await cubit.dismiss();
      await cubit.close();
      final next = build();
      await next.refresh();
      expect(next.state.dismissed, isTrue);
      auth = const AuthAuthenticated(userId: 'account-b', isOnboarded: true);
      await next.refresh();
      expect(next.state.dismissed, isFalse);
      await next.close();
    },
  );

  test(
    'only Enable enrolls, then wipes its copy without changing live session keys',
    () async {
      Uint8List? supplied;
      when(() => keys.enroll(any(), any(), expectedGeneration: 0)).thenAnswer((
        call,
      ) async {
        supplied = call.positionalArguments[0] as Uint8List;
      });
      final cubit = build();
      await cubit.refresh();
      await cubit.enable(copy);
      expect(cubit.state.status, BiometricSetupStatus.enabled);
      expect(supplied, everyElement(0));
      expect(vectors.exportKeyBytes(key: sourceKey), everyElement(7));
      expect(auth, isA<AuthAuthenticated>());
      await cubit.close();
    },
  );

  test(
    'lost enrollment after enabling offers setup without a dismissal',
    () async {
      final cubit = build();
      await cubit.refresh();
      await cubit.enable(copy);
      await cubit.close();
      // A later protected enrollment loss must not count as the user's Not now.
      final reopened = build();
      await reopened.refresh();
      expect(reopened.state.status, BiometricSetupStatus.available);
      expect(reopened.state.dismissed, isFalse);
      await reopened.close();
    },
  );

  test(
    'ambiguous legacy handled flag cannot suppress missing enrollment',
    () async {
      await prefs.setBool('biometric_setup_dismissed:account-a', true);
      final cubit = build();
      await cubit.refresh();
      expect(cubit.state.status, BiometricSetupStatus.available);
      expect(cubit.state.dismissed, isFalse);
      await cubit.dismiss();
      await cubit.close();
      final reopened = build();
      await reopened.refresh();
      expect(reopened.state.dismissed, isTrue);
      await reopened.close();
    },
  );

  test(
    'declined biometric does not fail or clear the authenticated session',
    () async {
      when(() => keys.enroll(any(), any(), expectedGeneration: 0)).thenThrow(
        const BiometricAuthException(BiometricAuthFailureReason.canceled),
      );
      final cubit = build();
      await cubit.refresh();
      await cubit.enable(copy);
      expect(cubit.state.status, BiometricSetupStatus.available);
      expect(auth, isA<AuthAuthenticated>());
      expect(vectors.exportKeyBytes(key: sourceKey), everyElement(7));
      await cubit.close();
    },
  );

  test(
    'closing during enrollment revokes its late copy and wipes its buffer',
    () async {
      final entered = Completer<void>();
      final finish = Completer<void>();
      Uint8List? supplied;
      when(() => keys.enroll(any(), any(), expectedGeneration: 0)).thenAnswer((
        call,
      ) async {
        supplied = call.positionalArguments[0] as Uint8List;
        entered.complete();
        await finish.future;
      });
      final cubit = build();
      await cubit.refresh();
      final enabling = cubit.enable(copy);
      await entered.future;
      await cubit.close();
      finish.complete();
      await enabling;
      verify(() => keys.clear()).called(1);
      expect(supplied, everyElement(0));
      expect(vectors.exportKeyBytes(key: sourceKey), everyElement(7));
    },
  );
  test(
    'logout fences late enrollment without clearing a newer generation',
    () async {
      final entered = Completer<void>();
      final finish = Completer<void>();
      Uint8List? supplied;
      when(() => keys.enroll(any(), any(), expectedGeneration: 0)).thenAnswer((
        call,
      ) async {
        supplied = call.positionalArguments[0] as Uint8List;
        entered.complete();
        await finish.future;
      });
      final cubit = build();
      await cubit.refresh();
      final operation = cubit.enable(copy);
      await entered.future;
      auth = const AuthUnauthenticated();
      when(() => keys.generation).thenReturn(1);
      finish.complete();
      await operation;
      expect(cubit.state.status, isNot(BiometricSetupStatus.enabled));
      expect(supplied, everyElement(0));
      verifyNever(() => keys.clear());
      await cubit.close();
    },
  );

  test('failed protected deletion never reports disabled', () async {
    when(() => keys.isEnrolled()).thenAnswer((_) async => true);
    when(() => keys.clear()).thenThrow(const BiometricKeyCleanupException());
    final cubit = build();
    await cubit.refresh();
    await cubit.disable();
    expect(cubit.state.status, BiometricSetupStatus.enabled);
    expect(cubit.state.failed, isTrue);
    expect(auth, isA<AuthAuthenticated>());
    await cubit.close();
  });
  for (final interruption in ['dispose', 'lock', 'new-generation']) {
    test(
      'partial write then error after $interruption revokes only its generation',
      () async {
        final written = Completer<void>();
        final finish = Completer<void>();
        var protectedCopyExists = false;
        Uint8List? supplied;
        when(() => keys.clear()).thenAnswer((_) async {
          protectedCopyExists = false;
        });
        when(() => keys.enroll(any(), any(), expectedGeneration: 0)).thenAnswer(
          (call) async {
            supplied = call.positionalArguments[0] as Uint8List;
            protectedCopyExists = true;
            written.complete();
            await finish.future;
            throw StateError('dummy marker write failed');
          },
        );
        final cubit = build();
        await cubit.refresh();
        final operation = cubit.enable(copy);
        await written.future;
        if (interruption == 'dispose') {
          await cubit.close();
        } else {
          auth = (auth as AuthAuthenticated).copyWith(
            isVaultLocked: true,
            clearKeys: true,
          );
        }
        if (interruption == 'new-generation') {
          when(() => keys.generation).thenReturn(1);
        }
        finish.complete();
        await operation;
        expect(protectedCopyExists, interruption == 'new-generation');
        expect(supplied, everyElement(0));
        expect(vectors.exportKeyBytes(key: sourceKey), everyElement(7));
        if (interruption == 'new-generation') {
          verifyNever(() => keys.clear());
        } else {
          verify(() => keys.clear()).called(1);
        }
        if (!cubit.isClosed) await cubit.close();
      },
    );
  }
}
