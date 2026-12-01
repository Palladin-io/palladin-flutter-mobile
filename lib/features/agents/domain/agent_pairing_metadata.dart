import 'dart:convert';
import 'dart:math';

import 'package:unorm_dart/unorm_dart.dart' as unorm;

/// Agent pairing metadata rules shared with the web panel
/// (`pairing-metadata.ts`). The descriptor and profile id are consumed by the
/// Palladin CLI, so their encoding must stay byte-identical across clients.
abstract final class AgentPairingMetadata {
  static const int maximumDisplayNameCodePoints = 64;
  static const String _setupPrefix = 'PALLADIN_AGENT_SETUP_V1:';
  static final RegExp _forbidden = RegExp(
    r'[\p{Cc}\p{Cf}\p{Zl}\p{Zp}]',
    unicode: true,
  );
  static final RegExp _marks = RegExp(r'\p{M}', unicode: true);
  static final RegExp _reservedProfile = RegExp(
    r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])$',
  );

  /// Trimmed NFC display name, or `null` when it is empty, too long or
  /// contains control/format/separator characters.
  static String? normalize(
    String value, {
    int maximumCodePoints = maximumDisplayNameCodePoints,
  }) {
    final normalized = unorm.nfc(value.trim());
    if (normalized.isEmpty) return null;
    if (normalized.runes.length > maximumCodePoints ||
        _forbidden.hasMatch(normalized)) {
      return null;
    }
    return normalized;
  }

  /// Local CLI profile id derived from a display name; `null` when the name
  /// has no Latin letter or digit.
  static String? profileId(String displayName) {
    var slug = unorm
        .nfkd(displayName.toLowerCase().replaceAll('ł', 'l'))
        .replaceAll(_marks, '')
        .replaceAll(RegExp('[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    if (slug.length > 64) slug = slug.substring(0, 64);
    slug = slug.replaceAll(RegExp(r'-+$'), '');
    if (slug.isEmpty) return null;
    return _reservedProfile.hasMatch(slug) ? 'agent-$slug' : slug;
  }

  /// Opaque `--setup-descriptor` value carrying the preferred display name.
  static String setupDescriptor(String displayName) {
    final normalized = normalize(displayName);
    final payload = <String, Object>{
      'v': 1,
      'userPreferredDisplayName': ?normalized,
    };
    final encoded = base64Url
        .encode(utf8.encode(jsonEncode(payload)))
        .replaceAll('=', '');
    return '$_setupPrefix$encoded';
  }

  /// `--host` argument for `palladin pair-agent`, or `null` for the production
  /// API, which is the CLI default (the Linux CLI rejects an explicit host).
  static String? pairingHost(String apiBaseUrl) {
    final parsed = Uri.parse(apiBaseUrl);
    var uri = parsed;
    // The Agent runs on the developer machine, not in an emulator.
    if (parsed.scheme == 'http' &&
        (parsed.host == 'localhost' || parsed.host == '10.0.2.2')) {
      uri = parsed.replace(host: '127.0.0.1');
    }
    final origin = uri.origin;
    return origin == 'https://api.palladin.io' ? null : origin;
  }

  /// The complete `palladin pair-agent` command, or `null` when the name
  /// cannot produce a CLI profile.
  static String? pairCommand({
    required String displayName,
    required String apiBaseUrl,
  }) {
    final normalized = normalize(displayName);
    final profile = normalized == null ? null : profileId(normalized);
    if (profile == null) return null;
    final host = pairingHost(apiBaseUrl);
    // Every token is space-free and constrained, so no shell quoting is needed.
    return [
      'palladin pair-agent --id $profile',
      if (host != null) '--host $host',
      '--setup-descriptor ${setupDescriptor(normalized!)}',
    ].join(' ');
  }

  static const _friendlyNames = {
    'pl': [
      'Bursztynowy Lis',
      'Spokojna Wydra',
      'Srebrny Ryś',
      'Ciekawy Żuraw',
      'Łagodny Borsuk',
      'Zwinny Sokół',
      'Radosna Kuna',
      'Mądra Sowa',
      'Odważny Jeleń',
      'Pogodny Delfin',
      'Cichy Wilk',
      'Złota Pszczoła',
      'Leśny Zając',
      'Błękitna Ważka',
      'Bystry Szop',
      'Wesoła Foka',
      'Szmaragdowy Kret',
      'Cierpliwy Żółw',
      'Dzielna Łasica',
      'Świetlisty Łabędź',
      'Miła Alpaka',
      'Uważny Kruk',
      'Słoneczna Salamandra',
      'Rześki Koziorożec',
    ],
    'en': [
      'Amber Fox',
      'Calm Otter',
      'Silver Lynx',
      'Curious Crane',
      'Gentle Badger',
      'Swift Falcon',
      'Joyful Marten',
      'Wise Owl',
      'Brave Deer',
      'Bright Dolphin',
      'Quiet Wolf',
      'Golden Bee',
      'Forest Hare',
      'Azure Dragonfly',
      'Clever Raccoon',
      'Happy Seal',
      'Emerald Mole',
      'Patient Turtle',
      'Bold Weasel',
      'Luminous Swan',
      'Kind Alpaca',
      'Watchful Raven',
      'Sunny Salamander',
      'Fresh Ibex',
    ],
  };

  static int get friendlyNameCount => _friendlyNames['en']!.length;

  /// A random suggested name in [languageCode], excluding [excluded]; `null`
  /// when every suggestion is excluded.
  static String? friendlyName(
    String languageCode, {
    Set<String> excluded = const {},
    Random? random,
  }) {
    final names = languageCode.toLowerCase().startsWith('pl')
        ? _friendlyNames['pl']!
        : _friendlyNames['en']!;
    final available = names.where((n) => !excluded.contains(n)).toList();
    if (available.isEmpty) return null;
    return available[(random ?? Random.secure()).nextInt(available.length)];
  }
}
