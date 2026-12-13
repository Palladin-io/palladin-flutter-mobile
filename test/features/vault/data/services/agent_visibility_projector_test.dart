import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:mobile_palladin/features/vault/data/services/agent_visibility_projector.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_signature_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/agent_visibility_policy.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';

const _seed = 'JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP';

Map<String, dynamic> _credential({
  String? url = 'https://example.test/login',
  String? notes,
  Map<String, Object?>? totp,
  Map<String, String> access = const {},
}) => {
  'schema': 'palladin.member-secret.v1',
  'entryType': 'credential',
  'memberLabel': 'Example',
  'agentLabel': 'Example',
  'description': null,
  'icon': null,
  'color': null,
  'discoverable': true,
  'content': {
    'username': 'synthetic-user',
    'password': 'synthetic-secret',
    'url': url,
    'urlDomain': null,
    'totp': totp,
    'notes': notes,
    'customFields': const [],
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
    'credential.totp': 'never',
    'notes': 'never',
    ...access,
  },
};

void main() {
  test(
    'retained scope normalizes payload IDs and never adds unselected fields',
    () {
      expect(
        AgentVisibilityProjector.retainGrantableFields(
          type: EntryType.credential,
          selectedFieldIds: const ['credential.password', 'credential.totp'],
          grantableFieldIds: const ['password', 'username'],
        ),
        ['password'],
      );
      expect(
        AgentVisibilityProjector.retainGrantableFields(
          type: EntryType.credential,
          selectedFieldIds: const ['credential.totp'],
          grantableFieldIds: const ['password', 'username'],
        ),
        isEmpty,
      );
    },
  );

  test(
    'legacy mobile GrantPayload remains a read-only compatibility vector',
    () {
      final contract =
          jsonDecode(
                File(
                  'test/fixtures/grant-payload/v1/vectors.json',
                ).readAsStringSync(),
              )
              as Map<String, dynamic>;
      final vector =
          (contract['compatibilityVectors'] as List).single
              as Map<String, dynamic>;
      final rejectedIds = (contract['rejectedExamples'] as List)
          .map((value) => (value as Map<String, dynamic>)['id'] as String)
          .where((id) => id.startsWith('legacy-'))
          .toSet();

      expect(
        vector['producerContract'],
        'flutter-mobile.legacy-grant-payload.v1',
      );
      expect(vector['readOnly'], isTrue);
      expect(
        canonicalizeVaultJson(vector['plaintext']),
        vector['plaintextCanonical'],
      );
      expect((vector['plaintext'] as Map).containsKey('schema'), isFalse);
      expect(rejectedIds, {
        'legacy-current-hybrid',
        'legacy-broadened-access',
        'legacy-field-set-mismatch',
        'legacy-missing-inject-origin',
        'legacy-unsupported-method',
      });
    },
  );

  test('TOTP can only be never or derived-only', () {
    expect(
      () => AgentVisibilityPolicy.fromJson(
        EntryType.credential,
        {
          'discoverable': true,
          'fields': {'agentLabel': 'discovery', 'totp': 'onGrantValue'},
        },
        content: {'totp': 'SEED'},
      ),
      throwsFormatException,
    );
  });

  test('TOTP can only be never or derived-only', () {
    expect(
      () => AgentVisibilityPolicy.fromJson(
        EntryType.credential,
        {
          'discoverable': true,
          'fields': {'agentLabel': 'discovery', 'totp': 'onGrantValue'},
        },
        content: {'totp': 'SEED'},
      ),
      throwsFormatException,
    );
  });

  test('Script source and refs can only be never or runtime-only', () {
    for (final field in ['script', 'refs']) {
      expect(
        () => AgentVisibilityPolicy.fromJson(
          EntryType.script,
          {
            'discoverable': true,
            'fields': {'agentLabel': 'discovery', field: 'onGrantValue'},
          },
          content: {'script': 'secret script', 'refs': const []},
        ),
        throwsFormatException,
      );
    }
  });

  test('description remains discovery-only and cannot enter a Grant', () {
    expect(
      () => AgentVisibilityPolicy.fromJson(EntryType.key, {
        'discoverable': true,
        'fields': {'agentLabel': 'discovery', 'description': 'onGrantValue'},
      }, content: const {}),
      throwsFormatException,
    );
  });

  test('grant payload matches the public cross-client contract bytes', () {
    final contract =
        jsonDecode(
              File(
                'test/fixtures/grant-payload/v1/vectors.json',
              ).readAsStringSync(),
            )
            as Map<String, dynamic>;
    final vector = (contract['vectors'] as List).single as Map<String, dynamic>;
    final secret = _credential(
      access: const {
        'credential.username': 'onGrantValue',
        'credential.password': 'onGrantValue',
        'credential.url': 'onGrantValue',
      },
    );
    final payload = AgentVisibilityProjector.grantPayloadV3(secret, const [
      'username',
      'password',
      'url',
    ]);
    expect(payload['schema'], 'palladin.grant-payload.v3');
    expect(payload['fields'], (vector['plaintext'] as Map)['fields']);
    expect(
      AgentVisibilityProjector.grantPayloadFieldIds(payload),
      vector['fieldIds'],
    );
  });

  test('an authorized optional field without a value stays grantable', () {
    final secret = _credential(
      url: null,
      access: const {
        'credential.username': 'onGrantValue',
        'credential.url': 'onGrantValue',
        'notes': 'onGrantValue',
      },
    );
    expect(AgentVisibilityProjector.grantableFieldIds(secret), [
      'url',
      'username',
      'notes',
    ]);
    final payload = AgentVisibilityProjector.grantPayloadV3(secret, const [
      'url',
    ]);
    expect((payload['fields'] as List).single, containsPair('value', null));
  });

  test('notes use the namespaced public contract id', () {
    final payload = AgentVisibilityProjector.grantPayloadV3(
      _credential(
        notes: 'synthetic note',
        access: const {'notes': 'onGrantValue'},
      ),
      const ['notes'],
    );
    expect(AgentVisibilityProjector.grantPayloadFieldIds(payload), [
      'credential.notes',
    ]);
  });

  test('a field outside the policy never enters a Grant', () {
    expect(
      () => AgentVisibilityProjector.grantPayloadV3(_credential(), const [
        'password',
      ]),
      throwsFormatException,
    );
  });

  test('a TOTP Grant carries the renewable source, never display labels', () {
    final payload = AgentVisibilityProjector.grantPayloadV3(
      _credential(
        totp: const {
          'secret': _seed,
          'algorithm': 'SHA1',
          'digits': 6,
          'period': 30,
          'issuer': 'Example',
          'account': 'synthetic-user',
        },
        access: const {'credential.totp': 'onGrantDerived'},
      ),
      const ['totp'],
    );
    final field = (payload['fields'] as List).single as Map;
    expect(field['mode'], 'derived');
    expect(field['value'], {
      'source': 'totp',
      'secret': _seed,
      'algorithm': 'SHA1',
      'digits': 6,
      'period': 30,
    });
  });

  test('a credit card is never grantable', () {
    expect(
      AgentVisibilityProjector.grantableFieldIds({
        'schema': 'palladin.member-secret.v1',
        'entryType': 'creditCard',
        'memberLabel': 'Card',
        'agentLabel': null,
        'description': null,
        'icon': null,
        'color': null,
        'discoverable': false,
        'content': {
          'cardholderName': 'Holder',
          'cardNumber': '4111111111111111',
          'expiryMonth': '09',
          'expiryYear': '2030',
          'billingAddress': null,
          'notes': null,
          'customFields': const [],
        },
        'agentFieldAccess': {
          'memberLabel': 'never',
          'agentLabel': 'never',
          'description': 'never',
          'icon': 'never',
          'color': 'never',
          'entryType': 'never',
          'creditCard.cardholderName': 'onGrantRuntime',
          'creditCard.cardNumber': 'onGrantRuntime',
          'creditCard.expiryMonth': 'onGrantRuntime',
          'creditCard.expiryYear': 'onGrantRuntime',
          'creditCard.billingAddress': 'never',
          'notes': 'never',
        },
      }),
      isEmpty,
    );
  });
}
