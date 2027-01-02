import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/vault/data/export/cxf_export.dart';
import 'package:mobile_palladin/features/vault/data/import/import_engine.dart';
import 'package:mobile_palladin/features/vault/data/import/import_models.dart';
import 'package:mobile_palladin/features/vault/data/import/import_passkey.dart';
import 'package:mobile_palladin/features/vault/domain/entities/passkey_payload.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

/// The stored content of a fresh passkey from the shared core.
Map<String, Object?> _passkey({
  int algorithm = -7,
  String rpId = 'example.com',
}) {
  final created =
      jsonDecode(
            core.passkeyCreate(
              inputJson: jsonEncode({
                'rpId': rpId,
                'rpName': 'Example',
                'userHandle': 'dXNlcg',
                'username': 'alice@example.com',
                'userDisplayName': 'Alice',
                'algorithms': [algorithm],
                'createdAt': '2026-12-16T10:20:30.000Z',
              }),
            ),
          )
          as Map<String, dynamic>;
  return Map<String, Object?>.from(created['content'] as Map)
    ..remove('customFields');
}

List<ParsedEntry> _parse(Object root) {
  final outcome = ImportEngine.parse(
    Uint8List.fromList(utf8.encode(jsonEncode(root))),
  );
  return (outcome as ImportParsed).result.entries;
}

Map<String, Object?> _bitwarden(List<Object?> fido2, {String? password}) => {
  'folders': <Object>[],
  'items': [
    {
      'type': 1,
      'name': 'Example',
      'notes': 'Login note',
      'login': {
        'username': 'alice@example.com',
        'password': ?password,
        'uris': [
          {'uri': 'https://example.com'},
        ],
        'fido2Credentials': fido2,
      },
    },
  ],
};

Map<String, Object?> _bitwardenKey(
  Map<String, Object?> passkey, {
  String curve = 'P-256',
  Object counter = '0',
}) => {
  'credentialId': '9d00a881-d4d0-4a34-b970-0e931d06e6ac',
  'keyType': 'public-key',
  'keyAlgorithm': 'ECDSA',
  'keyCurve': curve,
  'keyValue': passkey['privateKey'],
  'rpId': passkey['rpId'],
  'userHandle': passkey['userHandle'],
  'userName': passkey['username'],
  'counter': counter,
  'rpName': 'Example',
  'userDisplayName': 'Alice',
  'creationDate': '2026-12-16T10:20:30.000Z',
};

void main() {
  test('a Bitwarden login with a passkey imports as two Entries', () {
    final passkey = _passkey();
    final entries = _parse(
      _bitwarden([_bitwardenKey(passkey)], password: 'secret'),
    );
    expect(entries, hasLength(2));
    expect(entries.first.passkey, isNull);
    final imported = entries.last.passkey!;
    expect(imported.supported, isTrue);
    // A Bitwarden GUID becomes the base64url of its 16 bytes.
    expect(imported.content!['credentialId'], 'nQCogdTQSjS5cA6THQbmrA');
    expect(imported.content!['privateKey'], passkey['privateKey']);
    expect(imported.content!['rpName'], 'Example');
    expect(entries.last.name, 'Example');
    expect(entries.last.urlDomain, 'example.com');
  });

  test('a Bitwarden login with only a passkey imports as the passkey', () {
    final entries = _parse(_bitwarden([_bitwardenKey(_passkey())]));
    expect(entries.single.passkey!.supported, isTrue);
    expect(entries.single.notes, 'Login note');
    expect(entries.single.toPayload()['notes'], 'Login note');
  });

  test('a passkey that cannot be kept stays visible with its reason', () {
    final passkey = _passkey();
    final entries = _parse(
      _bitwarden([
        _bitwardenKey(passkey, curve: 'P-384'),
        _bitwardenKey(passkey, counter: 3),
        {..._bitwardenKey(passkey), 'keyValue': 'not a key!'},
        {..._bitwardenKey(passkey), 'credentialId': 'nonsense'},
      ], password: 'secret'),
    );
    expect(entries.skip(1).map((entry) => entry.passkey!.skipReason), [
      PasskeySkipReason.algorithm,
      PasskeySkipReason.counter,
      PasskeySkipReason.invalid,
      PasskeySkipReason.invalid,
    ]);
    expect(entries.skip(1).every((entry) => entry.skippedPasskey), isTrue);
    expect(
      entries.skip(1).map((entry) => entry.passkey!.content),
      everyElement(isNull),
    );
  });

  test('a copied passkey is one CXF item that imports back unchanged', () {
    final passkey = {..._passkey(algorithm: -49), 'notes': 'Recovery'};
    final extensions = {'prf': 'c2VjcmV0'};
    passkey['fido2Extensions'] = extensions;
    final copied = jsonDecode(cxfPasskeyJson('Example', passkey)) as Map;
    // Copying clears only its own maps, never the Entry shown on screen.
    expect(passkey['privateKey'], isNotNull);
    expect(extensions, {'prf': 'c2VjcmV0'});
    expect(copied['version'], {'major': 1, 'minor': 0});
    final items = (copied['accounts'] as List).single['items'] as List;
    final credentials = items.single['credentials'] as List;
    expect(credentials.first['type'], 'passkey');
    expect(credentials.first['key'], passkey['privateKey']);
    expect(credentials.last, {
      'type': 'note',
      'content': {'fieldType': 'string', 'value': 'Recovery'},
    });

    final imported = _parse(copied).single;
    expect(imported.name, 'Example');
    expect(imported.notes, 'Recovery');
    final content = imported.passkey!.content!;
    for (final field in [
      'credentialId',
      'rpId',
      'userHandle',
      'username',
      'userDisplayName',
      'privateKey',
      'createdAt',
    ]) {
      expect(content[field], passkey[field], reason: field);
    }
    expect(content['algorithm'], -49);
  });

  test('a CXF item with a login and passkeys imports each one', () {
    final passkey = _passkey(algorithm: -49);
    final file =
        jsonDecode(
              cxfJson([
                const CxfItem.login(
                  id: 'login',
                  title: 'Example',
                  username: 'alice',
                  password: 'secret',
                  url: 'https://example.com',
                  totp: 'otpauth://totp/x?secret=JBSWY3DPEHPK3PXP&digits=6',
                ),
              ]),
            )
            as Map<String, dynamic>;
    final item =
        ((file['accounts'] as List).single['items'] as List).single as Map;
    (item['credentials'] as List)
      ..add({
        'type': 'passkey',
        'credentialId': passkey['credentialId'],
        'rpId': passkey['rpId'],
        'username': passkey['username'],
        'userHandle': passkey['userHandle'],
        'key': passkey['privateKey'],
      })
      ..add({'type': 'passkey', 'credentialId': 'YWJj', 'rpId': 'example.com'});
    final entries = _parse(file);
    expect(entries, hasLength(3));
    expect(entries.first.password, 'secret');
    expect(entries.first.totp, contains('JBSWY3DPEHPK3PXP'));
    expect(entries[1].passkey!.algorithm, -49);
    expect(entries[2].passkey!.skipReason, PasskeySkipReason.invalid);
  });

  test('a Palladin JSON passkey keeps every stored field', () {
    final passkey = {
      ..._passkey(),
      'fido2Extensions': {
        'hmacCredentials': {'alg': 'HS256'},
      },
    };
    final entry = _parse({
      'vaults': [
        {
          'name': 'Personal',
          'entries': [
            {
              'type': 'passkey',
              'name': 'Example',
              'notes': 'n',
              'passkey': passkey,
            },
          ],
        },
      ],
    }).single;
    final payload = entry.toPayload();
    for (final field in passkey.keys.where((key) => key != 'notes')) {
      expect(payload[field], passkey[field], reason: field);
    }
    expect(payload['notes'], 'n');
    // The stored MemberSecret accepts the content and keeps extensions hidden.
    final secret = passkeyMemberSecret(label: 'Example', content: payload);
    expect(
      secret.toJson()['agentFieldAccess'],
      containsPair('passkey.fido2Extensions', 'never'),
    );
  });

  test('a CXF item with only a TOTP keeps it as a login', () {
    final entries = _parse({
      'version': {'major': 1, 'minor': 0},
      'exporterRpId': 'example.org',
      'accounts': [
        {
          'items': [
            {
              'title': 'Example',
              'credentials': [
                {
                  'type': 'totp',
                  'secret': 'JBSWY3DPEHPK3PXP',
                  'username': 'alice',
                  'period': 30,
                  'digits': 6,
                  'algorithm': 'sha1',
                },
              ],
            },
          ],
        },
      ],
    });
    expect(entries.single.username, 'alice');
    expect(entries.single.totp, contains('JBSWY3DPEHPK3PXP'));
  });
}
