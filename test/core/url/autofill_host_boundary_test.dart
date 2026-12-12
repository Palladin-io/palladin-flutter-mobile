import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/url/credential_host.dart';
import 'package:mobile_palladin/features/autofill/domain/autofill_domain.dart';

// CVT-690 gate for the AutoFill security boundary: hosts now come from the
// shared core, and nothing may match that did not match with the frozen Dart
// extraction below. Narrowing is allowed; the intended changes are listed.

String? _frozenUrlDomain(String raw) {
  final text = raw.trim();
  final uri = Uri.tryParse(text.contains('://') ? text : 'https://$text');
  return uri == null || uri.host.isEmpty ? null : uri.host.toLowerCase();
}

String? _urlDomain(String raw) => boundaryCredentialHost(raw);

String? frozenAutoFillDomain(String? raw) {
  if (raw == null) return null;
  final value = raw.trim();
  if (value.isEmpty) return null;
  try {
    if (value.codeUnits.any((unit) => unit > 0x7f)) return null;
    if (RegExp(
      r'^[a-z][a-z0-9+.-]*://[^/?#]+:[0-9]+(?:[/?#]|$)',
      caseSensitive: false,
    ).hasMatch(value)) {
      return null;
    }
    final uri = Uri.parse(value.contains('://') ? value : 'https://$value');
    if (uri.scheme != 'http' && uri.scheme != 'https') return null;
    if (uri.userInfo.isNotEmpty || uri.hasPort || uri.authority.contains(':')) {
      return null;
    }
    var host = uri.host.toLowerCase();
    while (host.endsWith('.')) {
      host = host.substring(0, host.length - 1);
    }
    if (host.isEmpty ||
        !host.contains('.') ||
        host.contains('..') ||
        host.startsWith('.') ||
        host
            .split('.')
            .any(
              (label) =>
                  label.isEmpty ||
                  label.length > 63 ||
                  label.startsWith('-') ||
                  label.endsWith('-') ||
                  !RegExp(r'^[a-z0-9-]+$').hasMatch(label),
            )) {
      return null;
    }
    return host;
  } on FormatException {
    return null;
  }
}

/// `(input, AutoFill before → after, urlDomain before → after, saved Entry
/// eligible before → after)`.
const _cases = <(String, String?, String?, String?, String?, String?, String?)>[
  // 1. A trailing dot names another host (narrowing, team-lead decision).
  (
    'example.com.',
    'example.com',
    null,
    'example.com.',
    'example.com.',
    'example.com',
    null,
  ),
  (
    'example.com..',
    'example.com',
    null,
    'example.com..',
    'example.com..',
    'example.com',
    null,
  ),
  (
    'https://example.com./',
    'example.com',
    null,
    'example.com.',
    'example.com.',
    'example.com',
    null,
  ),
  // 2. IDN, including a Cyrillic homograph, never becomes eligible.
  (
    'https://Bücher.example/',
    null,
    null,
    'b%c3%bccher.example',
    null,
    null,
    null,
  ),
  ('https://exаmple.com', null, null, 'ex%d0%b0mple.com', null, null, null),
  // 3. Only plain dotted-decimal IPv4; other spellings never merge into it.
  (
    'http://127.0.0.1/',
    '127.0.0.1',
    '127.0.0.1',
    '127.0.0.1',
    '127.0.0.1',
    '127.0.0.1',
    '127.0.0.1',
  ),
  ('http://0x7f.1/', '0x7f.1', null, '0x7f.1', null, '0x7f.1', null),
  ('http://127.1/', '127.1', null, '127.1', null, '127.1', null),
  (
    'http://0177.0.0.1/',
    '0177.0.0.1',
    null,
    '0177.0.0.1',
    null,
    '0177.0.0.1',
    null,
  ),
  ('http://2130706433/', null, null, '2130706433', null, null, null),
  // A numeric last label is parsed as IPv4 by WHATWG (narrowing).
  ('io.01', 'io.01', null, 'io.01', null, 'io.01', null),
  // 4. Tabs and newlines inside a host are never stripped into a match.
  ('https://exa\tmple.com/', null, null, 'exa%09mple.com', null, null, null),
  ('https://exa\nmple.com/', null, null, 'exa%0ample.com', null, null, null),
  // 5. Full-width text and an ideographic full stop never become example.com.
  (
    'https://ＥＸＡＭＰＬＥ.com/',
    null,
    null,
    '%ef%bc%a5%ef%bc%b8%ef%bc%a1%ef%bc%ad%ef%bc%b0%ef%bc%ac%ef%bc%a5.com',
    null,
    null,
    null,
  ),
  ('https://example。com/', null, null, 'example%e3%80%82com', null, null, null),
  // 6. IPv6 is never eligible; urlDomain takes the bracketed WHATWG form.
  ('https://[::1]/', null, null, '::1', '[::1]', null, null),
  ('https://[0:0::1]/', null, null, '0:0::1', '[::1]', null, null),
  // 7. Unchanged: case, percent-encoding, backslashes, schemes, ports, users.
  (
    'HTTPS://WWW.EXAMPLE.COM/x',
    'www.example.com',
    'www.example.com',
    'www.example.com',
    'www.example.com',
    'www.example.com',
    'www.example.com',
  ),
  (
    'https://ex%41mple.com/',
    'example.com',
    'example.com',
    'example.com',
    'example.com',
    'example.com',
    'example.com',
  ),
  // 2. The core takes a host only from an http(s) URL or a bare host
  //    (narrowing, core cdb664d): other schemes give no urlDomain.
  (r'https:\\example.com\login', null, null, 'https', null, null, null),
  (
    'ftp://example.com/',
    null,
    null,
    'example.com',
    null,
    'example.com',
    null,
  ),
  (
    'https://example.com:443/',
    null,
    null,
    'example.com',
    'example.com',
    'example.com',
    'example.com',
  ),
  (
    'https://user@example.com/',
    null,
    null,
    'example.com',
    'example.com',
    'example.com',
    'example.com',
  ),
  (
    'https://*.example.com/',
    null,
    null,
    '*.example.com',
    '*.example.com',
    null,
    null,
  ),
  (
    'https://a_b.example.com/',
    null,
    null,
    'a_b.example.com',
    'a_b.example.com',
    null,
    null,
  ),
];

void main() {
  for (final (
        input,
        autoBefore,
        autoAfter,
        domainBefore,
        domainAfter,
        savedBefore,
        savedAfter,
      )
      in _cases) {
    test('boundary host for ${Uri.encodeComponent(input)}', () {
      expect(frozenAutoFillDomain(input), autoBefore);
      expect(normalizeAutoFillDomain(input), autoAfter);
      expect(_frozenUrlDomain(input), domainBefore);
      expect(_urlDomain(input), domainAfter);
      expect(frozenAutoFillDomain(_frozenUrlDomain(input)), savedBefore);
      expect(normalizeAutoFillDomain(_urlDomain(input)), savedAfter);
    });
  }

  test('10k ASCII inputs never match more than the frozen extraction', () {
    final random = Random(6910);
    const labels = [
      'example',
      'EXAMPLE',
      'login',
      'a',
      'x-y',
      'sub1',
      'co',
      'com',
      'io',
      '9z',
      '127',
      '0x7f',
      '01',
    ];
    for (var index = 0; index < 10000; index++) {
      final host = List.generate(
        1 + random.nextInt(4),
        (_) => labels[random.nextInt(labels.length)],
      ).join('.');
      final dot = random.nextInt(8) == 0 ? '.' : '';
      final scheme = ['', 'https://', 'http://', 'HTTPS://'][random.nextInt(4)];
      final port = random.nextInt(6) == 0 ? ':${random.nextInt(65536)}' : '';
      final user = random.nextInt(8) == 0 ? 'user@' : '';
      final path = ['', '/', '/login', '/a?q=1', '#f'][random.nextInt(5)];
      final input = '$scheme$user$host$dot$port$path';
      for (final (before, after) in [
        (frozenAutoFillDomain(input), normalizeAutoFillDomain(input)),
        (
          frozenAutoFillDomain(_frozenUrlDomain(input)),
          normalizeAutoFillDomain(_urlDomain(input)),
        ),
      ]) {
        expect(after == null || after == before, isTrue, reason: input);
        if (after != before) {
          expect(
            dot.isNotEmpty ||
                RegExp(r'\.(?:[0-9]+|0x[0-9a-f]*)$').hasMatch(host),
            isTrue,
            reason: input,
          );
        }
      }
    }
  });
}
