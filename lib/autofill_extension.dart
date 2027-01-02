import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:palladin_crypto/palladin_crypto.dart';

import 'features/autofill/data/credential_provider_client.dart';
import 'features/autofill/data/ios_member_source_runtime.dart';
import 'features/autofill/data/passkey_registration_service.dart';

/// Dedicated credential-extension entrypoint: no app/account/network bootstrap.
@pragma('vm:entry-point')
void autoFillExtensionMain() {
  WidgetsFlutterBinding.ensureInitialized();
  final bridge = _AutoFillExtensionBridge(PalladinCrypto.init());
  bridge.install();
}

final class _AutoFillExtensionBridge {
  _AutoFillExtensionBridge(this._cryptoReady);

  /// Loading of the Rust core; an open waits for it before any key use.
  final Future<void> _cryptoReady;
  static const _channel = MethodChannel(
    'io.palladin.mobile/autofill-extension',
  );
  IosMemberSourceRuntime? _runtime;
  Future<IosMemberSourceRuntime>? _opening;
  var _generation = 0;
  var _closed = false;

  void install() {
    _channel.setMethodCallHandler(_handle);
    unawaited(_channel.invokeMethod<void>('ready'));
  }

  Future<Object?> _handle(MethodCall call) async {
    try {
      switch (call.method) {
        case 'open':
          if (_closed || _runtime != null || _opening != null) {
            throw const IosMemberSourceException(
              IosMemberSourceFailure.invalidated,
            );
          }
          final generation = _generation;
          final opening = _cryptoReady.then(
            (_) => IosMemberSourceRuntime.open(
              arguments: Map<dynamic, dynamic>.from(call.arguments as Map),
              validateNative: () async {
                if (_closed || generation != _generation) return false;
                final accepted = await _channel.invokeMethod<bool>(
                  'validateSource',
                );
                return accepted == true &&
                    !_closed &&
                    generation == _generation;
              },
              readAccountSecret: () async {
                if (_closed || generation != _generation) return null;
                return _channel.invokeMethod<Uint8List>('readAccountSecret');
              },
              readProviderKey: () async {
                if (_closed || generation != _generation) return null;
                return ProviderDeviceKeyBinding.parse(
                  await _channel.invokeMethod<Object?>('providerKey'),
                );
              },
              signWithProviderKey: (message) async {
                if (_closed || generation != _generation) {
                  throw const IosMemberSourceException(
                    IosMemberSourceFailure.invalidated,
                  );
                }
                final signature = await _channel.invokeMethod<Uint8List>(
                  'providerKeySign',
                  message,
                );
                return signature ??
                    (throw const IosMemberSourceException(
                      IosMemberSourceFailure.unavailable,
                    ));
              },
              completeNative: (value) async {
                if (_closed || generation != _generation) {
                  throw const IosMemberSourceException(
                    IosMemberSourceFailure.invalidated,
                  );
                }
                final accepted = await _channel.invokeMethod<bool>(
                  'complete',
                  value,
                );
                if (accepted != true) {
                  throw const IosMemberSourceException(
                    IosMemberSourceFailure.invalidated,
                  );
                }
              },
            ),
          );
          _opening = opening;
          final runtime = await opening;
          _runtime = runtime;
          if (_closed || generation != _generation) {
            await runtime.close();
            throw const IosMemberSourceException(
              IosMemberSourceFailure.invalidated,
            );
          }
          return await runtime.candidates();
        case 'select':
          final runtime = _runtime;
          if (_closed || runtime == null) {
            throw const IosMemberSourceException(
              IosMemberSourceFailure.invalidated,
            );
          }
          final arguments = call.arguments as Map;
          try {
            await runtime.session.select(
              selectionId: arguments['selectionId'] as String,
              selectedHost: arguments['selectedHost'] as String,
              manualConfirmed: arguments['manualConfirmed'] as bool,
            );
            return true;
          } finally {
            await runtime.close();
          }
        case 'selectPasskey':
          final runtime = _runtime;
          if (_closed || runtime == null) {
            throw const IosMemberSourceException(
              IosMemberSourceFailure.invalidated,
            );
          }
          final arguments = call.arguments as Map;
          try {
            await runtime.passkeySession.select(
              selectionId: arguments['selectionId'] as String,
            );
            return true;
          } finally {
            await runtime.close();
          }
        case 'selectPasskeyRegistration':
          final runtime = _runtime;
          if (_closed || runtime == null) {
            throw const IosMemberSourceException(
              IosMemberSourceFailure.invalidated,
            );
          }
          final arguments = call.arguments as Map;
          try {
            await runtime.registrationSession.select(
              selectionId: arguments['selectionId'] as String,
            );
            return true;
          } finally {
            await runtime.close();
          }
        case 'close':
          _closed = true;
          _generation++;
          try {
            final opening = _opening;
            if (opening != null) await opening;
          } catch (_) {
            // The opening operation owns its failed-attempt cleanup.
          }
          await _runtime?.close();
          return null;
        default:
          throw MissingPluginException();
      }
    } on PasskeyRegistrationException catch (error) {
      await _runtime?.close();
      // Only the value-free reason the provider shows the user.
      throw PlatformException(
        code: error.kind == PasskeyRegistrationFailure.duplicate
            ? 'PASSKEY_DUPLICATE'
            : 'AUTOFILL_SOURCE_UNAVAILABLE',
      );
    } catch (_) {
      await _runtime?.close();
      // Never forward exception strings, stack traces, account fields or keys.
      throw PlatformException(code: 'AUTOFILL_SOURCE_UNAVAILABLE');
    } finally {
      if (call.method == 'open' && call.arguments is Map) {
        final arguments = call.arguments as Map;
        final key = arguments.remove('masterKey');
        if (key is Uint8List) key.fillRange(0, key.length, 0);
        arguments.remove('masterPassword');
      }
    }
  }
}
