import 'package:flutter/foundation.dart';

/// Tracks OS authentication prompts the app itself opened. The platform reports
/// them as `inactive`, so the cover then waits for `hidden`/`paused` instead of
/// flashing over the screen the prompt belongs to.
abstract final class AppAuthPrompt {
  static final ValueNotifier<int> active = ValueNotifier(0);

  static Future<T> guard<T>(Future<T> Function() prompt) async {
    active.value++;
    try {
      return await prompt();
    } finally {
      active.value--;
    }
  }
}
