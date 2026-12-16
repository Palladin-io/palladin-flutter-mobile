import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Reports unavailable device capabilities without invoking native plugins.
class PreviewBinding extends WidgetsFlutterBinding {
  // This binding is used only by the offline design entrypoint. Browser
  // iframe focus is not a device background event for synthetic fixtures.
  // Product bindings and their plaintext lifecycle protections are unchanged.
  @override
  void handleAppLifecycleStateChanged(AppLifecycleState state) {
    if (lifecycleState != AppLifecycleState.resumed) {
      super.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
  }

  @override
  BinaryMessenger createBinaryMessenger() =>
      _PreviewMessenger(super.createBinaryMessenger());
}

class _PreviewMessenger implements BinaryMessenger {
  _PreviewMessenger(this.delegate);
  final BinaryMessenger delegate;
  String _clipboard = '';

  @override
  Future<ByteData?>? send(String channel, ByteData? message) {
    if (channel == 'io.palladin.mobile/autofill') {
      const codec = StandardMethodCodec();
      final call = codec.decodeMethodCall(message);
      return Future.value(switch (call.method) {
        'getProviderStatus' => codec.encodeSuccessEnvelope('unsupported'),
        'getChromeAutofillStatus' => codec.encodeSuccessEnvelope('unavailable'),
        _ => codec.encodeErrorEnvelope(code: 'PREVIEW_DEVICE_UNAVAILABLE'),
      });
    }
    // Browsers refuse clipboard writes from a framed or scripted page; fixture
    // copies stay in memory so the product confirmation still appears.
    if (channel == SystemChannels.platform.name) {
      const codec = JSONMethodCodec();
      final call = codec.decodeMethodCall(message);
      switch (call.method) {
        case 'Clipboard.setData':
          _clipboard = (call.arguments as Map)['text'] as String? ?? '';
          return Future.value(codec.encodeSuccessEnvelope(null));
        case 'Clipboard.getData':
          return Future.value(
            codec.encodeSuccessEnvelope({'text': _clipboard}),
          );
        case 'Clipboard.hasStrings':
          return Future.value(
            codec.encodeSuccessEnvelope({'value': _clipboard.isNotEmpty}),
          );
      }
    }
    return delegate.send(channel, message);
  }

  @override
  void setMessageHandler(String channel, MessageHandler? handler) =>
      delegate.setMessageHandler(channel, handler);

  @override
  Future<void> handlePlatformMessage(
    String channel,
    ByteData? data,
    PlatformMessageResponseCallback? callback,
  ) => Future<void>.sync(
    () => ServicesBinding.instance.channelBuffers.push(
      channel,
      data,
      callback ?? (_) {},
    ),
  );
}
