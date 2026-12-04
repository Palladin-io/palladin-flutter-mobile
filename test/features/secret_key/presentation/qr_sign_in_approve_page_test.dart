import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:mobile_palladin/core/crypto/identity/device_pairing.dart';
import 'package:mobile_palladin/core/router/app_router.dart';
import 'package:mobile_palladin/core/storage/device_owner_verifier.dart';
import 'package:mobile_palladin/features/secret_key/data/datasources/secret_key_transfer_remote_datasource.dart';
import 'package:mobile_palladin/features/secret_key/presentation/cubit/device_transfer_sender_cubit.dart';
import 'package:mobile_palladin/features/secret_key/presentation/cubit/qr_sign_in_approval_cubit.dart';
import 'package:mobile_palladin/features/secret_key/presentation/pages/device_transfer_approve_page.dart';
import 'package:mobile_palladin/features/secret_key/presentation/pages/qr_sign_in_approve_page.dart';
import 'package:mobile_palladin/features/shell/presentation/pages/app_shell.dart';
import 'package:mobile_palladin/l10n/generated/app_localizations.dart';
import 'package:mocktail/mocktail.dart';
import 'package:sodium/sodium_sumo.dart';

import '../../../support/native_sodium.dart';
import '../qr_sign_in_fixture.dart';

class _MockTransferDatasource extends Mock
    implements SecretKeyTransferRemoteDatasource {}

Widget _scope(BuildContext context, Widget? child) => AppShellScope(
  openSettingsDrawer: () {},
  setBottomNavHidden: (_) {},
  setFab: (_, _) {},
  clearFab: (_) {},
  child: child!,
);

void main() {
  late SodiumSumo sodium;
  late QrSignInHarness h;

  setUpAll(() async {
    sodium = await loadTestSodium();
    QrSignInHarness.registerFallbacks();
  });

  setUp(() => h = QrSignInHarness(sodium));

  Future<QrSignInApprovalCubit> pump(
    WidgetTester tester,
    ThemeData theme,
  ) async {
    final cubit = h.build();
    await tester.runAsync(() => cubit.onScanned(qrCode));
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: _scope,
        home: BlocProvider.value(
          value: cubit,
          child: const QrSignInApproveView(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return cubit;
  }

  Future<void> settle(
    WidgetTester tester,
    QrSignInApprovalCubit cubit,
    bool Function(QrSignInApprovalState) done,
  ) async {
    await tester.runAsync(() async {
      while (!done(cubit.state)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pumpAndSettle();
  }

  for (final (name, theme) in [
    ('light', ThemeData(brightness: Brightness.light)),
    ('dark', ThemeData(brightness: Brightness.dark)),
  ]) {
    group('$name theme', () {
      testWidgets('shows requester, SAS, warning and both actions', (
        tester,
      ) async {
        await pump(tester, theme);

        expect(find.text('Approve sign-in'), findsOneWidget);
        for (final text in [
          'Browser',
          'Firefox',
          'Operating system',
          'macOS',
          'Network',
          '203.0.113.0/24',
          'Time',
          qrSas,
          'Approve only a sign-in on a device in front of you.',
          'Approve',
          'Reject',
        ]) {
          expect(find.text(text), findsOneWidget, reason: text);
        }
        expect(tester.takeException(), isNull);
      });

      testWidgets('Approve verifies the owner, then seals and sends', (
        tester,
      ) async {
        final cubit = await pump(tester, theme);
        await tester.tap(find.text('Approve'));
        await settle(tester, cubit, (s) => s is QrSignInApprovalApproved);

        expect(find.text('Sign-in approved'), findsOneWidget);
        verify(() => h.verifier.verify('Approve sign-in on another device'))
            .called(1);
        verify(() => h.datasource.approve(qrSignInId, any())).called(1);
      });

      testWidgets('Reject sends nothing', (tester) async {
        final cubit = await pump(tester, theme);
        await tester.tap(find.text('Reject'));
        await settle(tester, cubit, (s) => s is QrSignInApprovalRejected);

        expect(find.text('Sign-in rejected'), findsOneWidget);
        expect(find.text('Nothing was sent.'), findsOneWidget);
        verifyNever(() => h.datasource.approve(any(), any()));
        verifyNever(() => h.verifier.verify(any()));
      });
    });
  }

  testWidgets('a canceled prompt keeps the comparison and sends nothing', (
    tester,
  ) async {
    when(() => h.verifier.verify(any()))
        .thenAnswer((_) async => DeviceOwnerVerification.canceled);
    final cubit = await pump(tester, ThemeData(brightness: Brightness.dark));
    await tester.tap(find.text('Approve'));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pumpAndSettle();

    expect(cubit.state, isA<QrSignInApprovalCompare>());
    expect(find.text(qrSas), findsOneWidget);
    verifyNever(() => h.datasource.approve(any(), any()));
  });

  testWidgets('step-up failure asks to sign in again', (tester) async {
    when(() => h.datasource.approve(any(), any())).thenThrow(
      const SecretKeyTransferException(
        SecretKeyTransferErrorKind.stepUpRequired,
      ),
    );
    final cubit = await pump(tester, ThemeData(brightness: Brightness.dark));
    await tester.tap(find.text('Approve'));
    await settle(tester, cubit, (s) => s is QrSignInApprovalFailed);

    expect(
      find.text('Sign in again on this phone, then approve.'),
      findsOneWidget,
    );
  });

  testWidgets('the Devices scanner routes QR sign-in codes to approval', (
    tester,
  ) async {
    final transfers = _MockTransferDatasource();
    final sender = DeviceTransferSenderCubit(
      accountId: qrAccountId,
      datasource: transfers,
      crypto: DevicePairingCrypto(sodiumLoader: () async => sodium),
      secretStore: h.secrets,
    );
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => BlocProvider.value(
            value: sender,
            child: DeviceTransferApproveView(
              scanQr: (_, {required title, required instruction}) async =>
                  qrCode,
            ),
          ),
        ),
        GoRoute(
          path: AppRoutes.settingsQrSignIn,
          builder: (_, state) => Text('qr:${state.extra}'),
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp.router(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: _scope,
        routerConfig: router,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add a device'));
    await tester.pumpAndSettle();

    expect(find.text('qr:$qrCode'), findsOneWidget);
    verifyNever(() => transfers.readAsSender(any()));
    expect(sender.state, isA<DeviceTransferSenderReady>());
  });
}
