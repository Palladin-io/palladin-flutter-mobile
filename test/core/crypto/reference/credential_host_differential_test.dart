import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

/// The frozen Dart host extraction used before CVT-690.
String? _dartHost(String raw) {
  final uri = Uri.tryParse(raw.contains('://') ? raw : 'https://$raw');
  final host = uri?.host.toLowerCase();
  return host == null || host.isEmpty ? null : host;
}

const _labels = [
  'example',
  'EXAMPLE',
  'login',
  'a',
  'x-y',
  'sub1',
  'mail',
  'co',
  'com',
  'org',
  'test',
  'io',
  'zz9',
];

String _input(Random random) {
  final host = List.generate(
    1 + random.nextInt(4),
    (_) => _labels[random.nextInt(_labels.length)],
  ).join('.');
  final scheme = ['', 'https://', 'http://', 'HTTPS://'][random.nextInt(4)];
  final port = random.nextInt(5) == 0 ? ':${random.nextInt(65536)}' : '';
  final user = random.nextInt(8) == 0 ? 'user@' : '';
  final path = [
    '',
    '/',
    '/login',
    '/a/b?q=1',
    '?x=y',
    '#frag',
  ][random.nextInt(6)];
  final pad = random.nextInt(6) == 0 ? ' ' : '';
  return '$pad$scheme$user$host$port$path$pad';
}

void main() {
  _divergences();
  test('ASCII credential hosts match the frozen Dart extraction', () {
    final random = Random(6909);
    final diffs = <String>[];
    for (var index = 0; index < 10000; index++) {
      final input = _input(random);
      final dart = _dartHost(input.trim());
      final rust = core.credentialHost(urlOrHost: input);
      if (dart != rust) diffs.add('$input -> dart=$dart core=$rust');
    }
    expect(diffs, isEmpty, reason: diffs.take(20).join('\n'));
  });
}

void _divergences() {
  test('intended divergences follow the WHATWG host', () {
    for (final (input, frozen, shared) in [
      (
        'https://Bücher.example/',
        'b%c3%bccher.example',
        'xn--bcher-kva.example',
      ),
      ('http://0x7f.1/', '0x7f.1', '127.0.0.1'),
      ('https://[0:0::1]/', '0:0::1', '[::1]'),
    ]) {
      expect(_dartHost(input), frozen);
      expect(core.credentialHost(urlOrHost: input), shared);
    }
  });
}
