import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/autofill/data/autofill_mutation_notifier.dart';
import 'package:mobile_palladin/features/vault/data/datasources/entry_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/features/grants/data/datasources/grants_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/services/agent_visibility_projector.dart';
import 'package:mobile_palladin/features/vault/data/services/canonical_entry_detail_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_envelope_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/agent_visibility_policy.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mocktail/mocktail.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import 'agent_visibility_reference.dart';

class _Entries extends Mock implements EntryRemoteDatasource {}

class _Vaults extends Mock implements VaultRemoteDatasource {}

class _Keys extends Mock implements VaultRotationCryptoService {}

class _Envelopes extends Mock implements VaultEnvelopeCryptography {}

class _Grants extends Mock implements GrantsRemoteDatasource {}

const _cases = 10000;
const _vaultId = '22222222-2222-4222-8222-222222222222';
const _text = ['a', 'Z', '0', ' ', 'ł', '漢', '😀', '"'];

String _string(Random random) => List.generate(
  1 + random.nextInt(10),
  (_) => _text[random.nextInt(_text.length)],
).join();

String? _maybe(Random random) =>
    random.nextInt(3) == 0 ? null : _string(random);

String _uuid(Random random) {
  final hex = List.generate(32, (_) => random.nextInt(16).toRadixString(16));
  return '${hex.sublist(0, 8).join()}-${hex.sublist(8, 12).join()}-4'
      '${hex.sublist(13, 16).join()}-a${hex.sublist(17, 20).join()}-'
      '${hex.sublist(20).join()}';
}

T _pick<T>(Random random, List<T> values) =>
    values[random.nextInt(values.length)];

/// A canonical MemberSecret every client accepts, with a random grant policy
/// and random optional values.
Map<String, dynamic> _secret(Random random) {
  final type = _pick(random, const ['key', 'credential', 'script']);
  final discoverable = random.nextBool();
  final custom = [
    for (var index = 0; index < random.nextInt(3); index++)
      () {
        final kind = _pick(random, const ['text', 'multiline', 'concealed']);
        return {
          'id': 'custom:${_uuid(random)}',
          'label': _string(random),
          'type': kind,
          'value': _string(random),
        };
      }(),
  ];
  final runtime = type == 'script';
  final content = switch (type) {
    'key' => {
      'value': _string(random),
      'url': random.nextBool() ? 'https://k.example' : null,
      'notes': _maybe(random),
      'customFields': custom,
    },
    'credential' => {
      'username': _string(random),
      'password': _string(random),
      'url': random.nextBool() ? 'https://c.example/login' : null,
      'urlDomain': null,
      'totp': random.nextBool()
          ? {
              'secret': 'JBSWY3DPEHPK3PXPJBSWY3DPEHPK3PXP',
              'algorithm': 'SHA1',
              'digits': 6,
              'period': 30,
              'issuer': null,
              'account': null,
            }
          : null,
      'notes': _maybe(random),
      'customFields': custom,
    },
    _ => {
      'source': _string(random),
      'interpreter': 'bash',
      'refs': const [],
      'notes': _maybe(random),
      'customFields': custom,
    },
  };
  String grant(List<String> modes) => _pick(random, modes);
  final access = <String, String>{
    'memberLabel': 'never',
    'agentLabel': discoverable ? 'discovery' : 'never',
    'description': 'never',
    'icon': 'never',
    'color': 'never',
    'entryType': discoverable ? 'discovery' : 'never',
    'notes': grant(['never', 'onGrantValue']),
    if (type == 'key') ...{
      'key.value': grant(['never', 'onGrantValue']),
      if (content['url'] != null) 'key.url': grant(['never', 'onGrantValue']),
    },
    if (type == 'credential') ...{
      'credential.username': grant(['never', 'onGrantValue']),
      'credential.password': grant(['never', 'onGrantValue']),
      'credential.url': grant(['never', 'onGrantValue']),
      'credential.urlDomain': 'never',
      'credential.totp': grant(['never', 'onGrantDerived']),
    },
    if (type == 'script') ...{
      'script.source': grant(['never', 'onGrantRuntime']),
      'script.interpreter': 'never',
      'script.refs': grant(['never', 'onGrantRuntime']),
    },
    for (final field in custom)
      field['id']!: grant([
        'never',
        if (runtime) 'onGrantRuntime' else 'onGrantValue',
      ]),
  };
  return {
    'schema': 'palladin.member-secret.v1',
    'entryType': type,
    'memberLabel': _string(random),
    'agentLabel': discoverable ? _string(random) : null,
    'description': _maybe(random),
    'icon': null,
    'color': null,
    'discoverable': discoverable,
    'content': content,
    'agentFieldAccess': access,
  };
}

void main() {
  final service = CanonicalEntryDetailService(
    entries: _Entries(),
    vaults: _Vaults(),
    keys: _Keys(),
    envelopes: _Envelopes(),
    grants: _Grants(),
    autoFillMutationNotifier: AutoFillMutationNotifier(),
  );

  test('grantable fields and GrantPayload v2 match the frozen projector', () {
    final random = Random(6913);
    var granted = 0;
    var unrepresentable = 0;
    for (var index = 0; index < _cases; index++) {
      final canonical = _secret(random);
      final adapted = service.adaptCanonicalSecret(
        jsonDecode(jsonEncode(canonical)) as Map<String, dynamic>,
      );
      final type = EntryTypeExtension.fromWire(adapted['entryType'] as int);
      final payload = Map<String, dynamic>.from(adapted['content'] as Map);
      if (type == EntryType.script) {
        payload['script'] = payload.remove('source');
      }
      final AgentVisibilityPolicy policy;
      try {
        policy = AgentVisibilityPolicy.fromJson(
          type,
          Map<String, dynamic>.from(adapted['agentVisibilityPolicy'] as Map),
          content: payload,
        );
      } on FormatException {
        // The frozen UI policy cannot represent this canonical policy.
        unrepresentable++;
        continue;
      }
      final agentLabel =
          adapted['agentLabel'] as String? ?? adapted['memberLabel'] as String;
      final description = adapted['description'] as String? ?? '';
      final frozen = FrozenProjector.grantableFieldIds(
        type: type,
        agentLabel: agentLabel,
        description: description,
        content: payload,
        policy: policy,
      );
      final current = AgentVisibilityProjector.grantableFieldIds(canonical);
      expect(current.toSet(), frozen.toSet(), reason: 'case $index');
      final denied = policy.fields.entries
          .where((item) => item.value == AgentFieldAccess.never)
          .map((item) => item.key)
          .where((id) => id != 'agentLabel' && id != 'description')
          .toList();
      if (denied.isNotEmpty) {
        final id = denied[random.nextInt(denied.length)];
        expect(
          () => FrozenProjector.grantPayloadV2(
            type: type,
            vaultId: _vaultId,
            agentLabel: agentLabel,
            description: description,
            content: payload,
            policy: policy,
            approvedFieldIds: [id],
          ),
          throwsFormatException,
        );
        expect(
          () => AgentVisibilityProjector.grantPayloadV2(canonical, [id]),
          throwsFormatException,
          reason: 'case $index $id',
        );
      }
      if (frozen.isEmpty) continue;
      granted++;
      final before = FrozenProjector.grantPayloadV2(
        type: type,
        vaultId: _vaultId,
        agentLabel: agentLabel,
        description: description,
        content: payload,
        policy: policy,
        approvedFieldIds: frozen,
      );
      final after = AgentVisibilityProjector.grantPayloadV2(canonical, frozen);
      expect(
        core.canonicalVaultJson(valueJson: jsonEncode(after)),
        core.canonicalVaultJson(valueJson: jsonEncode(before)),
        reason: 'case $index',
      );
    }
    // ignore: avoid_print
    print('GATE granted=$granted unrepresentable=$unrepresentable');
    expect(granted, greaterThan(_cases ~/ 2));
  });

  // Intended divergence: a TOTP seed shorter than 128 bits cannot be a
  // GrantPayload v2 source. The frozen projector listed it as grantable and
  // then failed to build the payload; the core never lists it.
  test('a short TOTP seed is not grantable', () {
    final canonical = _secret(Random(1));
    canonical['entryType'] = 'credential';
    canonical['content'] = {
      'username': 'u',
      'password': 'p',
      'url': null,
      'urlDomain': null,
      'totp': {
        'secret': 'JBSWY3DPEHPK3PXP',
        'algorithm': 'SHA1',
        'digits': 6,
        'period': 30,
        'issuer': null,
        'account': null,
      },
      'notes': null,
      'customFields': const [],
    };
    canonical['agentFieldAccess'] = {
      'memberLabel': 'never',
      'agentLabel': canonical['discoverable'] == true ? 'discovery' : 'never',
      'description': 'never',
      'icon': 'never',
      'color': 'never',
      'entryType': canonical['discoverable'] == true ? 'discovery' : 'never',
      'notes': 'never',
      'credential.username': 'never',
      'credential.password': 'never',
      'credential.url': 'never',
      'credential.urlDomain': 'never',
      'credential.totp': 'onGrantDerived',
    };
    expect(AgentVisibilityProjector.grantableFieldIds(canonical), isEmpty);
  });
}
