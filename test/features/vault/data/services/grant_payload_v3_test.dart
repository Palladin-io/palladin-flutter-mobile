import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/vault/data/services/agent_visibility_projector.dart';
import 'package:mobile_palladin/features/vault/data/services/grant_totp_source.dart';
import 'package:mobile_palladin/features/vault/data/services/totp_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_signature_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/totp_config.dart';

Map<String, dynamic> _credential({
  required Map<String, Object?> totp,
  required String customId,
  required Map<String, Object?> customValue,
  required String access,
}) => {
  'schema': 'palladin.member-secret.v1',
  'entryType': 'credential',
  'memberLabel': 'Synthetic',
  'agentLabel': 'Synthetic',
  'description': null,
  'icon': null,
  'color': null,
  'discoverable': true,
  'content': {
    'username': 'synthetic-user',
    'password': 'synthetic-secret',
    'url': null,
    'urlDomain': null,
    'totp': {...totp, 'issuer': null, 'account': null},
    'notes': null,
    'customFields': [
      {
        'id': 'custom:$customId',
        'label': 'TOTP',
        'type': 'totp',
        'value': customValue,
      },
    ],
  },
  'agentFieldAccess': {
    'memberLabel': 'never',
    'agentLabel': 'discovery',
    'description': 'never',
    'icon': 'never',
    'color': 'never',
    'entryType': 'discovery',
    'credential.username': 'never',
    'credential.password': 'never',
    'credential.url': 'never',
    'credential.urlDomain': 'never',
    'credential.totp': access,
    'notes': 'never',
    'custom:$customId': access,
  },
};

void main() {
  test(
    'Member labels omitted; URI defaults explicit without algorithm fallback',
    () {
      const secret = 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ';
      final source = GrantTotpSource.fromMemberValue(
        'otpauth://totp/Example:user?secret=$secret&issuer=Example',
      );
      expect(source, {
        'source': 'totp',
        'secret': secret,
        'algorithm': 'SHA1',
        'digits': 6,
        'period': 30,
      });
      for (final invalid in [
        'otpauth://totp/user?secret=$secret&algorithm=MD5',
        'otpauth://totp/user?secret=$secret&digits=0',
        'otpauth://totp/user?secret=$secret&period=abc',
        'otpauth://totp/user?secret=$secret&secret=$secret',
        {'secret': secret, 'algorithm': 'unknown'},
        {'secret': secret, 'period': 0},
        {'secret': secret, 'digits': 6.5},
      ]) {
        expect(
          () => GrantTotpSource.fromMemberValue(invalid),
          throwsFormatException,
        );
      }
    },
  );
  test('V3 cannot widen a private native or custom TOTP', () {
    const customId = '11111111-2222-4333-8444-555555555555';
    const seed = {
      'secret': 'GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ',
      'algorithm': 'SHA1',
      'digits': 6,
      'period': 30,
    };
    final secret = _credential(
      totp: seed,
      customId: customId,
      customValue: seed,
      access: 'never',
    );
    for (final id in ['totp', customId]) {
      expect(
        () => AgentVisibilityProjector.grantPayloadV3(secret, [id]),
        throwsFormatException,
      );
    }
  });
  final fixtures =
      jsonDecode(
            File(
              'test/fixtures/grant-payload/v2/vectors.json',
            ).readAsStringSync(),
          )
          as Map;
  for (final vector in fixtures['vectors'] as List) {
    test(
      'V3 producer keeps published V2 TOTP sources and later codes: ${vector['id']}',
      () {
        final expected = vector['plaintext'] as Map;
        final expectedFields = expected['fields'] as List;
        // V3 is V2 plus the Member's label on each custom field.
        final expectedV3 = {
          ...expected,
          'schema': 'palladin.grant-payload.v3',
          'fields': [
            for (final field in expectedFields)
              {
                ...field as Map,
                if ((field['id'] as String).startsWith('custom:'))
                  'label': 'TOTP',
              },
          ],
        };
        final source = Map<String, dynamic>.from(
          expectedFields.first['value'] as Map,
        )..remove('source');
        final customId = (expectedFields.last['id'] as String).substring(7);
        final payload = AgentVisibilityProjector.grantPayloadV3(
          _credential(
            totp: source,
            customId: customId,
            customValue: source,
            access: 'onGrantDerived',
          ),
          [customId, 'totp'],
        );
        expect(
          canonicalizeVaultJson(payload),
          canonicalizeVaultJson(expectedV3),
        );
        expect(
          AgentVisibilityProjector.grantPayloadFieldIds(payload),
          expectedFields.map((dynamic f) => f['id']).toList(),
        );
        final value = (payload['fields'] as List).first['value'] as Map;
        GrantTotpSource.validate(value);
        for (final derivation in vector['derivations'] as List) {
          final code = const TotpService().generate(
            TotpConfig.fromJson(Map<String, dynamic>.from(value)),
            at: DateTime.fromMillisecondsSinceEpoch(
              (derivation['unixSeconds'] as int) * 1000,
              isUtc: true,
            ),
          );
          expect(code.code, derivation['code']);
          expect(code.secondsRemaining, derivation['expiresIn']);
        }
      },
    );
  }
  final v3 =
      jsonDecode(
            File(
              'test/fixtures/grant-payload/v3/vectors.json',
            ).readAsStringSync(),
          )
          as Map;
  final labelled = (v3['vectors'] as List).firstWhere(
    (dynamic vector) => vector['id'] == 'credential-custom-labels',
  );

  Map<String, dynamic> labelledPayload({String? authTokenLabel}) {
    final fields = (labelled['plaintext'] as Map)['fields'] as List;
    Map field(String id) => fields.firstWhere((dynamic f) => f['id'] == id);
    final totp = Map<String, dynamic>.from(field('credential.totp')['value'])
      ..remove('source');
    final custom = [
      for (final f in fields.where(
        (dynamic f) => (f['id'] as String).startsWith('custom:'),
      ))
        {
          'id': f['id'],
          'label': f['label'] == 'auth_token'
              ? authTokenLabel ?? 'auth_token'
              : f['label'],
          'type': f['kind'],
          'value': f['kind'] == 'totp' ? totp : f['value'],
        },
    ];
    final secret = <String, dynamic>{
      'schema': 'palladin.member-secret.v1',
      'entryType': 'credential',
      'memberLabel': 'Synthetic',
      'agentLabel': null,
      'description': null,
      'icon': null,
      'color': null,
      'discoverable': false,
      'content': {
        'username': field('credential.username')['value'],
        'password': 'not-granted',
        'url': field('credential.url')['value'],
        'urlDomain': null,
        'totp': {...totp, 'issuer': null, 'account': null},
        'notes': null,
        'customFields': custom,
      },
      'agentFieldAccess': {
        'memberLabel': 'never',
        'agentLabel': 'never',
        'description': 'never',
        'icon': 'never',
        'color': 'never',
        'entryType': 'never',
        'credential.username': 'onGrantValue',
        'credential.password': 'never',
        'credential.url': 'onGrantValue',
        'credential.urlDomain': 'never',
        'credential.totp': 'onGrantDerived',
        'notes': 'never',
        for (final f in custom)
          f['id'] as String: f['type'] == 'totp'
              ? 'onGrantDerived'
              : 'onGrantValue',
      },
    };
    return AgentVisibilityProjector.grantPayloadV3(secret, [
      'credential.username',
      'credential.url',
      'credential.totp',
      for (final f in custom) f['id'] as String,
    ]);
  }

  test('V3 producer matches published labelled bytes', () {
    expect(
      canonicalizeVaultJson(labelledPayload()),
      labelled['plaintextCanonical'],
    );
  });

  test('V3 producer rejects a label the Agent runtime would refuse', () {
    for (final label in ['', 'a' * 129]) {
      expect(
        () => labelledPayload(authTokenLabel: label),
        throwsFormatException,
        reason: label,
      );
    }
  });

  // The core normalizes MemberSecret labels to NFC before validating, so a
  // decomposed label is delivered composed and the Agent opens it.
  test('V3 producer delivers a decomposed label in NFC', () {
    final payload = labelledPayload(authTokenLabel: 'e\u0301');
    final labels = [
      for (final field in payload['fields'] as List) (field as Map)['label'],
    ];
    expect(labels, contains('\u00e9'));
  });

  for (final vector in fixtures['invalidSources'] as List) {
    test('reject published invalid source: ${vector['id']}', () {
      final fields = (vector['plaintext'] as Map)['fields'] as List;
      expect(
        () => GrantTotpSource.validate(fields.first['value']),
        throwsFormatException,
      );
    });
  }
}
