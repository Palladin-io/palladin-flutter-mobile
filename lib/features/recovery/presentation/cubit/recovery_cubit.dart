import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/storage/account_secret_store.dart';
import '../../../../core/utils/app_logger.dart';
import '../../../unlock/data/services/identity_kdf_service.dart';
import '../../data/datasources/recovery_remote_datasource.dart';
import '../../data/services/recovery_crypto_service.dart';
import '../../domain/recovery_exceptions.dart';
import 'recovery_state.dart';

export 'recovery_state.dart';

/// Drives the account-recovery wizard.
///
/// The cubit exposes two entry points that map 1:1 to wizard steps:
///
///   * [validateAndProceed] — called after the user enters their 24-word
///     mnemonic. Fetches `GET /api/account`, derives the recovery key,
///     and tries to open `encryptedPrivateKeyByRecovery`. On success the
///     mnemonic is retained in [RecoveryKeyValidated] so step 2 can
///     re-use it without re-prompting.
///
///   * [completeRecovery] — called after the user sets a new master
///     password. Re-runs the full crypto pipeline (unwrap → re-wrap with
///     new MK → re-wrap with a fresh RK + mnemonic) in memory only.
///
///   * [confirmRecovery] — called once the user has the new Emergency Kit
///     and confirmed the new recovery phrase (identity-kdf v3 `recovery`
///     order). Stores the new Secret Key and submits the bundle to
///     `PUT /api/account/recovery`.
///
/// Failures surface as [RecoveryFailed] carrying typed exceptions so the
/// presentation layer can choose the correct localized message.
class RecoveryCubit extends Cubit<RecoveryState> {
  RecoveryCubit({
    required this.datasource,
    required this.cryptoService,
    required this._sessionUserId,
    this.accountSecrets,
  }) : super(const RecoveryInitial());

  final RecoveryRemoteDatasource datasource;
  final RecoveryCryptoService cryptoService;
  final AccountSecretStore? accountSecrets;
  Uint8List? _newAccountSecret;
  (String accountId, RecoveryResult result)? _prepared;

  /// New Secret Key for the Emergency Kit step; owned by this cubit.
  Uint8List? get newAccountSecret => _newAccountSecret;

  @override
  Future<void> close() {
    _discardPrepared();
    _newAccountSecret?.fillRange(0, _newAccountSecret!.length, 0);
    _newAccountSecret = null;
    return super.close();
  }

  void _discardPrepared() {
    _prepared?.$2.request.wipeSecrets();
    _prepared = null;
  }

  /// User id of the authenticated session; the challenge must be bound to it.
  final Future<String?> Function() _sessionUserId;

  /// Validates the user-supplied recovery mnemonic.
  ///
  /// On success emits [RecoveryKeyValidated]; the UI advances to the
  /// "choose new password" step. On failure emits [RecoveryFailed] with
  /// one of [WrongRecoveryKeyException], [RecoveryMaterialMissingException],
  /// or [RecoveryServerException].
  Future<void> validateAndProceed(String mnemonic) async {
    final trimmed = mnemonic.trim();
    if (trimmed.isEmpty) return;
    AppLogger.d('Recovery', 'Validating recovery mnemonic');
    emit(const RecoveryLoading());

    try {
      final account = await datasource.getAccount();
      final recoverySalt = account.recoverySalt;
      final encryptedByRecovery = account.encryptedPrivateKeyByRecovery;
      final kdf = account.kdf;
      if (recoverySalt == null || encryptedByRecovery == null || kdf == null) {
        AppLogger.w('Recovery', 'Account missing recovery material');
        emit(const RecoveryFailed(RecoveryMaterialMissingException()));
        return;
      }
      _requireCurrentProfile(kdf);

      // Cheaper than the full pipeline — we just need to verify the
      // mnemonic unwraps the private key. The real pipeline runs in
      // [completeRecovery] once the user has chosen a new master
      // password.
      await cryptoService.validateRecoveryMnemonic(
        recoveryMnemonic: trimmed,
        recoverySaltBase64: recoverySalt,
        encryptedPrivateKeyByRecoveryBase64: encryptedByRecovery,
      );

      AppLogger.i('Recovery', 'Recovery mnemonic validated');
      emit(RecoveryKeyValidated(validatedMnemonic: trimmed));
    } on WrongRecoveryKeyException catch (e) {
      AppLogger.w('Recovery', 'Wrong recovery mnemonic');
      emit(RecoveryFailed(e));
    } on RecoveryMaterialMissingException catch (e) {
      emit(RecoveryFailed(e));
    } on DioException catch (e, s) {
      AppLogger.e('Recovery', 'Account fetch failed', error: e, stackTrace: s);
      emit(RecoveryFailed(RecoveryServerException(_classifyDioError(e))));
    } catch (e, s) {
      AppLogger.e('Recovery', 'Validation failed', error: e, stackTrace: s);
      emit(RecoveryFailed(e));
    }
  }

  /// Runs the full recovery pipeline.
  ///
  /// Requires the cubit to be in [RecoveryKeyValidated] so the already-
  /// validated mnemonic is available. On success emits
  /// [RecoveryAwaitingConfirmation] with the new 24-word mnemonic; nothing is
  /// stored or committed until [confirmRecovery].
  Future<void> completeRecovery(String newPassword) async {
    final current = state;
    if (current is! RecoveryKeyValidated) {
      AppLogger.w('Recovery', 'completeRecovery called without validated key');
      return;
    }
    if (newPassword.isEmpty) return;

    AppLogger.d('Recovery', 'Executing full recovery pipeline');
    emit(const RecoveryLoading());

    try {
      final account = await datasource.getAccount();
      final recoverySalt = account.recoverySalt;
      final encryptedByRecovery = account.encryptedPrivateKeyByRecovery;
      final kdf = account.kdf;
      if (recoverySalt == null || encryptedByRecovery == null || kdf == null) {
        emit(const RecoveryFailed(RecoveryMaterialMissingException()));
        return;
      }
      _requireCurrentProfile(kdf);

      final sessionUserId = await _sessionUserId();
      if (sessionUserId == null) {
        emit(
          const RecoveryFailed(
            RecoveryServerException(RecoveryServerErrorKind.invalidResponse),
          ),
        );
        return;
      }
      // The challenge is one-time, so every attempt fetches a fresh one.
      final sealedChallenge = await datasource.createRecoveryChallenge();
      final result = await cryptoService.recoverAccount(
        recoveryMnemonic: current.validatedMnemonic,
        newPassword: newPassword,
        recoverySaltBase64: recoverySalt,
        encryptedPrivateKeyByRecoveryBase64: encryptedByRecovery,
        accountId: account.userId,
        sessionUserId: sessionUserId,
        sealedChallenge: sealedChallenge,
        baseCredentialRevision: kdf.credentialRevision,
        basePrivateKeyWrapRevision: kdf.privateKeyWrapRevision,
      );

      if (isClosed) {
        result.request.wipeSecrets();
        result.newAccountSecret.fillRange(0, result.newAccountSecret.length, 0);
        return;
      }
      _prepared = (account.userId, result);
      _newAccountSecret = result.newAccountSecret;
      emit(
        RecoveryAwaitingConfirmation(
          newRecoveryMnemonic: result.newRecoveryMnemonic,
          accountId: account.userId,
          email: account.email,
        ),
      );
    } on WrongRecoveryKeyException catch (e) {
      // The mnemonic was validated in step 1 but the server rotated the
      // ciphertext between steps — very unlikely but surface the same
      // error so the user can restart from the top.
      AppLogger.w('Recovery', 'Mnemonic no longer valid at completion');
      emit(RecoveryFailed(e));
    } on RecoveryChallengeException {
      AppLogger.w('Recovery', 'Recovery challenge rejected');
      emit(
        const RecoveryFailed(
          RecoveryServerException(RecoveryServerErrorKind.invalidResponse),
        ),
      );
    } on DioException catch (e, s) {
      AppLogger.e(
        'Recovery',
        'Recovery request failed',
        error: e,
        stackTrace: s,
      );
      if (e.response?.statusCode == 404 &&
          e.requestOptions.path.endsWith('/recovery/challenge')) {
        emit(const RecoveryFailed(RecoveryMaterialMissingException()));
        return;
      }
      emit(RecoveryFailed(RecoveryServerException(_classifyDioError(e))));
    } catch (e, s) {
      AppLogger.e('Recovery', 'Recovery failed', error: e, stackTrace: s);
      emit(RecoveryFailed(e));
    }
  }

  /// Commits the prepared recovery after the user confirmed the new
  /// recovery phrase. The request is sent once; a lost response is not
  /// retried because the one-time challenge is already consumed.
  Future<void> confirmRecovery() async {
    final prepared = _prepared;
    if (state is! RecoveryAwaitingConfirmation || prepared == null) return;
    final (accountId, result) = prepared;
    emit(const RecoveryLoading());
    try {
      await _commitWithDurableSecretKey(accountId, result);
      AppLogger.i('Recovery', 'Account recovery completed');
      emit(const RecoveryCompleted());
      return;
    } on DioException catch (e, s) {
      AppLogger.e(
        'Recovery',
        'Recovery request failed',
        error: e,
        stackTrace: s,
      );
      emit(RecoveryFailed(RecoveryServerException(_classifyDioError(e))));
    } catch (e, s) {
      AppLogger.e('Recovery', 'Recovery failed', error: e, stackTrace: s);
      emit(RecoveryFailed(e));
    } finally {
      _discardPrepared();
    }
    _newAccountSecret?.fillRange(0, _newAccountSecret!.length, 0);
    _newAccountSecret = null;
  }

  void _requireCurrentProfile(IdentityKdfMetadata kdf) {
    if (kdf.securityVersion == IdentityKdfProfile.securityVersion) {
      throw const AccountRecreationRequiredException();
    }
  }

  /// Stores the new Secret Key on this device before the irreversible
  /// commit, so a lost response never loses the only copy. Only a definite
  /// rejection restores the previous copy; an ambiguous failure keeps the new
  /// one because the server may already have committed it. A 401 is
  /// ambiguous: the auth interceptor reports it when a token-refresh retry,
  /// which may have committed, lost its response.
  Future<void> _commitWithDurableSecretKey(
    String accountId,
    RecoveryResult result,
  ) async {
    final store = accountSecrets;
    final previous = await store?.read(accountId);
    try {
      await store?.write(accountId, result.newAccountSecret);
      try {
        await datasource.recoverAccount(result.request);
      } on DioException catch (e) {
        final status = e.response?.statusCode;
        if (status != null &&
            status >= 400 &&
            status < 500 &&
            status != 401 &&
            status != 408) {
          await _restoreSecretKey(accountId, previous);
        }
        rethrow;
      }
    } finally {
      previous?.fillRange(0, previous.length, 0);
    }
  }

  Future<void> _restoreSecretKey(String accountId, Uint8List? previous) async {
    try {
      if (previous == null) {
        await accountSecrets?.delete(accountId);
      } else {
        await accountSecrets?.write(accountId, previous);
      }
    } catch (e) {
      AppLogger.w(
        'Recovery',
        'Previous Secret Key not restored: ${e.runtimeType}',
      );
    }
  }

  /// Maps a [DioException] to a typed [RecoveryServerErrorKind] so the
  /// UI can resolve the correct localized message.
  RecoveryServerErrorKind _classifyDioError(DioException e) {
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.receiveTimeout) {
      return RecoveryServerErrorKind.serverNotResponding;
    }
    if (e.type == DioExceptionType.connectionError ||
        e.error is SocketException) {
      return RecoveryServerErrorKind.cannotConnect;
    }
    if (e.response?.statusCode == 403 &&
        '${e.response?.data}'.contains('recovery-proof-invalid')) {
      return RecoveryServerErrorKind.recoveryProofInvalid;
    }
    if (e.type == DioExceptionType.badResponse) {
      return RecoveryServerErrorKind.invalidResponse;
    }
    return RecoveryServerErrorKind.connectionFailed;
  }

  /// Drops any transient error / loading state back to [RecoveryInitial].
  ///
  /// Called when the user navigates backwards in the wizard so a stale
  /// server-error banner doesn't linger over the freshly-shown step.
  void reset() {
    if (state is RecoveryInitial) return;
    emit(const RecoveryInitial());
  }
}
