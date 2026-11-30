import 'dart:typed_data';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/crypto/identity/qr_sign_in.dart';
import '../../../../core/crypto/key_wrapper/key_wrapper.dart';
import '../../../../core/crypto/vault_session_store.dart';
import '../../../../core/storage/account_secret_store.dart';
import '../../../../core/storage/device_owner_verifier.dart';
import '../../../../core/utils/app_logger.dart';
import '../../../unlock/data/datasources/account_remote_datasource.dart';
import '../../../unlock/data/services/identity_kdf_service.dart';
import '../../data/datasources/qr_sign_in_remote_datasource.dart';
import '../../data/datasources/secret_key_transfer_remote_datasource.dart';
import 'device_transfer_failure.dart';

export 'device_transfer_failure.dart';

sealed class QrSignInApprovalState {
  const QrSignInApprovalState();
}

final class QrSignInApprovalLoading extends QrSignInApprovalState {
  const QrSignInApprovalLoading();
}

/// The user compares [sas] with the browser and decides.
final class QrSignInApprovalCompare extends QrSignInApprovalState {
  const QrSignInApprovalCompare({
    required this.requester,
    required this.sas,
    this.busy = false,
  });

  final QrSignInRequester requester;
  final String sas;
  final bool busy;

  QrSignInApprovalCompare copyWith({required bool busy}) =>
      QrSignInApprovalCompare(requester: requester, sas: sas, busy: busy);
}

final class QrSignInApprovalApproved extends QrSignInApprovalState {
  const QrSignInApprovalApproved();
}

final class QrSignInApprovalRejected extends QrSignInApprovalState {
  const QrSignInApprovalRejected();
}

final class QrSignInApprovalFailed extends QrSignInApprovalState {
  const QrSignInApprovalFailed(this.failure);
  final DeviceTransferFailure failure;
}

/// Approves a browser sign-in shown as a `palladin-qr-sign-in:v1:` code
/// (palladin-protocol `qr-sign-in/v1`).
///
/// The served challenge and recipient key must match the scanned code, and
/// every approval needs the SAS comparison plus a fresh device-owner
/// verification before the member key and Secret Key are read and sealed.
class QrSignInApprovalCubit extends Cubit<QrSignInApprovalState> {
  QrSignInApprovalCubit({
    required this.accountId,
    required this._datasource,
    required this._accountDatasource,
    required this._crypto,
    required this._secretStore,
    required this._sessionStore,
    required this._verifier,
  }) : super(const QrSignInApprovalLoading());

  final String accountId;
  final QrSignInRemoteDatasource _datasource;
  final AccountRemoteDatasource _accountDatasource;
  final QrSignInCrypto _crypto;
  final AccountSecretStore _secretStore;
  final VaultSessionStore _sessionStore;
  final DeviceOwnerVerifier _verifier;

  String? _signInId;
  QrSignInOffer? _offer;
  int? _memberKeyVersion;
  int? _memberKeyGeneration;

  /// Handles a scanned payload; anything but a valid `qr-sign-in:v1` code
  /// fails without contacting the backend.
  Future<void> onScanned(String raw) async {
    if (state is! QrSignInApprovalLoading || _signInId != null) return;
    final QrSignInQr qr;
    try {
      qr = QrSignInQr.parse(raw);
    } on QrSignInException {
      emit(const QrSignInApprovalFailed(DeviceTransferFailure.invalidCode));
      return;
    }
    _signInId = qr.signInId;
    try {
      final generation = _sessionStore.memberKeySessionGeneration;
      final accountRead = _accountDatasource.getAccount()..ignore();
      final session = await _datasource.read(qr.signInId);
      final account = await accountRead;
      final memberKeyVersion = account.memberKeyVersion;
      if (account.kdf?.securityVersion !=
              IdentityKdfProfileV2.securityVersion ||
          memberKeyVersion == null) {
        throw const SecretKeyTransferException(
          SecretKeyTransferErrorKind.server,
        );
      }
      if (session.accountId.toLowerCase() != accountId.toLowerCase()) {
        AppLogger.w('QrSignIn', 'Session bound to another account');
        await _cancel();
        if (!isClosed) {
          emit(
            const QrSignInApprovalFailed(DeviceTransferFailure.accountMismatch),
          );
        }
        return;
      }
      final offer = QrSignInOffer.verify(
        accountId: accountId,
        scanned: qr,
        servedChallenge: session.challenge,
        servedRecipientPublicKey: session.recipientPublicKey,
      );
      _offer = offer;
      _memberKeyVersion = memberKeyVersion;
      _memberKeyGeneration = generation;
      if (!isClosed) {
        emit(
          QrSignInApprovalCompare(requester: session.requester, sas: offer.sas),
        );
      }
    } catch (error) {
      await _fail(error, 'offer');
    }
  }

  /// The SAS matches; [reason] is the localized OS prompt text.
  Future<void> approve(String reason) async {
    final current = state;
    final offer = _offer;
    final signInId = _signInId;
    final memberKeyVersion = _memberKeyVersion;
    if (current is! QrSignInApprovalCompare ||
        current.busy ||
        offer == null ||
        signInId == null ||
        memberKeyVersion == null) {
      return;
    }
    emit(current.copyWith(busy: true));
    final verification = await _verifier.verify(reason);
    if (isClosed) return;
    switch (verification) {
      case DeviceOwnerVerification.canceled:
        emit(current.copyWith(busy: false));
        return;
      case DeviceOwnerVerification.unavailable:
        await _cancel();
        if (!isClosed) {
          emit(
            const QrSignInApprovalFailed(
              DeviceTransferFailure.verificationUnavailable,
            ),
          );
        }
        return;
      case DeviceOwnerVerification.verified:
        break;
    }
    Uint8List? secret;
    Uint8List? memberPrivateKey;
    try {
      secret = await _secretStore.read(accountId);
      if (secret == null) {
        await _cancel();
        if (!isClosed) {
          emit(
            const QrSignInApprovalFailed(
              DeviceTransferFailure.secretKeyMissing,
            ),
          );
        }
        return;
      }
      // The version was read for the member key unlocked at that time.
      if (_sessionStore.memberKeySessionGeneration != _memberKeyGeneration) {
        throw StateError('Member key changed');
      }
      memberPrivateKey = _sessionStore.copyMemberPrivateKey();
      final envelope = await _crypto.seal(
        confirmed: ConfirmedQrSignInOffer(offer),
        material: QrSignInMaterial(
          memberPrivateKey: memberPrivateKey,
          memberKeyVersion: memberKeyVersion,
          memberKeySuiteId: WrapperSuite.memberKeySuite.wireValue,
          accountSecret: secret,
        ),
      );
      await _datasource.approve(signInId, envelope);
      _reset();
      if (!isClosed) emit(const QrSignInApprovalApproved());
    } catch (error) {
      await _fail(error, 'seal');
    } finally {
      secret?.fillRange(0, secret.length, 0);
      memberPrivateKey?.fillRange(0, memberPrivateKey.length, 0);
    }
  }

  Future<void> reject() async {
    final current = state;
    if (current is! QrSignInApprovalCompare || current.busy) return;
    await _cancel();
    if (!isClosed) emit(const QrSignInApprovalRejected());
  }

  Future<void> _fail(Object error, String step) async {
    AppLogger.w('QrSignIn', 'Approval $step failed: ${error.runtimeType}');
    await _cancel();
    if (!isClosed) emit(QrSignInApprovalFailed(transferFailureOf(error)));
  }

  Future<void> _cancel() async {
    final signInId = _signInId;
    _reset();
    if (signInId == null) return;
    try {
      await _datasource.reject(signInId);
    } on SecretKeyTransferException {
      // The session expires on its own within five minutes.
    }
  }

  void _reset() {
    _signInId = null;
    _offer = null;
    _memberKeyVersion = null;
    _memberKeyGeneration = null;
  }

  @override
  Future<void> close() async {
    if (_signInId != null) await _cancel();
    return super.close();
  }
}
