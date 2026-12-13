export 'autofill_extension.dart' show autoFillExtensionMain;

import 'package:flutter/material.dart';
import 'package:palladin_crypto/palladin_crypto.dart';
import 'core/storage/device_secure_storage.dart';

import 'app.dart';
import 'config/env_config.dart';
import 'core/analytics/analytics_headers_service.dart';
import 'core/analytics/analytics_service.dart';
import 'core/di/injection.dart';
import 'core/firebase/push_bootstrap.dart';
import 'core/storage/user_preferences.dart';

/// Entry point for the **local** flavor (localhost backend).
///
/// Run with:
/// ```
/// flutter run --flavor local -t lib/main_local.dart
/// ```
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await PalladinCrypto.init();

  final config = EnvConfig.local();

  await AnalyticsService.instance.init(config);
  await AnalyticsHeadersService.instance.init();
  await bootstrapPush();
  configureDependencies(config);

  final prefs = UserPreferences(deviceSecureStorage);
  final themeMode = await prefs.themeMode;
  final locale = await prefs.locale;

  runApp(
    PalladinApp(
      config: config,
      userPreferences: prefs,
      initialThemeMode: themeMode,
      initialLocale: locale,
    ),
  );
}
