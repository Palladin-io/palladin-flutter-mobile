import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_plaintext.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import 'vault_plaintext_reference.dart';

const _cases = 10000;
const _alphabet = [
  'a',
  'Z',
  '0',
  ' ',
  '"',
  r'\',
  '/',
  '\n',
  '\t',
  '\u0001',
  '\u007f',
  'ł',
  'Ż',
  'é',
  'ß',
  '漢',
  '😀',
  ' ',
  '<',
  '&',
  "'",
  '{',
  '}',
  ',',
  ':',
];

String _text(Random random, {int min = 0, int max = 24}) {
  final length = min + random.nextInt(max - min + 1);
  return List.generate(
    length,
    (_) => _alphabet[random.nextInt(_alphabet.length)],
  ).join();
}

String? _nullable(Random random) => random.nextBool() ? null : _text(random);

String _uuid(Random random) {
  final hex = List.generate(
    32,
    (_) => random.nextInt(16).toRadixString(16),
  ).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-4${hex.substring(13, 16)}'
      '-a${hex.substring(17, 20)}-${hex.substring(20)}';
}

T _pick<T>(Random random, List<T> values) =>
    values[random.nextInt(values.length)];

VaultPlaintextIcon? _icon(Random random) => switch (random.nextInt(3)) {
  0 => null,
  1 => GlyphVaultIcon(_text(random, min: 1, max: 8)),
  _ => EncryptedAssetVaultIcon(_uuid(random)),
};

Map<String, Object?> _totp(Random random) => {
  'secret': List.generate(
    8 + random.nextInt(24),
    (_) => 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567'[random.nextInt(32)],
  ).join(),
  'algorithm': _pick(random, const ['SHA1', 'SHA256', 'SHA512']),
  'digits': _pick(random, const [6, 8]),
  'period': 15 + random.nextInt(106),
  'issuer': _nullable(random),
  'account': _nullable(random),
};

List<VaultCustomField> _customFields(Random random) =>
    List.generate(random.nextInt(4), (_) {
      final kind = _pick(random, const ['text', 'multiline', 'concealed']);
      return VaultCustomField(
        id: _uuid(random),
        label: _text(random, min: 1, max: 12),
        kind: kind,
        value: _text(random),
      );
    });

MemberSecretContent _content(Random random, VaultEntryType type) {
  final custom = _customFields(random);
  return switch (type) {
    VaultEntryType.key => KeySecretContent(
      value: _text(random),
      url: _nullable(random),
      notes: _nullable(random),
      customFields: custom,
    ),
    VaultEntryType.credential => CredentialSecretContent(
      username: _text(random),
      password: _text(random),
      url: _nullable(random),
      urlDomain: _nullable(random),
      totp: random.nextBool() ? null : _totp(random),
      notes: _nullable(random),
      customFields: custom,
    ),
    VaultEntryType.script => ScriptSecretContent(
      source: _text(random),
      interpreter: _pick(random, const ['bash', 'sh', 'node', 'python']),
      refs: const [],
      execution: null,
      notes: _nullable(random),
      customFields: custom,
    ),
    VaultEntryType.creditCard => CreditCardSecretContent(
      cardholderName: _text(random, min: 1, max: 20),
      cardNumber: List.generate(
        12 + random.nextInt(8),
        (_) => random.nextInt(10),
      ).join(),
      cvv: random.nextBool()
          ? null
          : List.generate(
              3 + random.nextInt(2),
              (_) => random.nextInt(10),
            ).join(),
      expiryMonth: (1 + random.nextInt(12)).toString().padLeft(2, '0'),
      expiryYear: (2000 + random.nextInt(100)).toString(),
      billingAddress: _nullable(random),
      notes: _nullable(random),
      customFields: custom,
    ),
  };
}

/// Access modes both the Dart model and the core accept for each field.
List<AgentFieldAccess> _modes(String id, bool discoverable) {
  final modes = switch (id) {
    'memberLabel' ||
    'icon' ||
    'color' ||
    'creditCard.cvv' => const [AgentFieldAccess.never],
    'agentLabel' ||
    'entryType' ||
    'description' => const [AgentFieldAccess.never, AgentFieldAccess.discovery],
    'credential.username' || 'credential.urlDomain' => const [
      AgentFieldAccess.never,
      AgentFieldAccess.discovery,
      AgentFieldAccess.onGrantValue,
    ],
    'credential.totp' => const [
      AgentFieldAccess.never,
      AgentFieldAccess.onGrantDerived,
    ],
    'script.source' || 'script.refs' => const [
      AgentFieldAccess.never,
      AgentFieldAccess.onGrantRuntime,
    ],
    'script.interpreter' => const [
      AgentFieldAccess.never,
      AgentFieldAccess.discovery,
    ],
    _ when id.startsWith('creditCard.') => const [
      AgentFieldAccess.never,
      AgentFieldAccess.onGrantRuntime,
    ],
    _ => const [AgentFieldAccess.never, AgentFieldAccess.onGrantValue],
  };
  return discoverable
      ? modes
      : modes.where((mode) => mode != AgentFieldAccess.discovery).toList();
}

MemberSecret _secret(Random random) {
  final type = _pick(random, VaultEntryType.values);
  final content = _content(random, type);
  final discoverable = random.nextBool();
  final ids = [
    'memberLabel',
    'agentLabel',
    'description',
    'icon',
    'color',
    'entryType',
    ...content.fieldValues().keys,
  ];
  final access = {
    for (final id in ids) id: _pick(random, _modes(id, discoverable)),
    for (final field in content.customFields)
      field.fieldId: _pick(random, [
        AgentFieldAccess.never,
        if (type == VaultEntryType.script || type == VaultEntryType.creditCard)
          AgentFieldAccess.onGrantRuntime
        else
          AgentFieldAccess.onGrantValue,
        if (discoverable &&
            field.kind != 'concealed' &&
            type != VaultEntryType.script &&
            type != VaultEntryType.creditCard)
          AgentFieldAccess.discovery,
      ]),
    if (discoverable) ...{
      'entryType': AgentFieldAccess.discovery,
      'agentLabel': AgentFieldAccess.discovery,
    },
  };
  return MemberSecret(
    entryType: type,
    memberLabel: _text(random, min: 1, max: 40),
    agentLabel: discoverable ? _text(random, min: 1, max: 20) : null,
    description: _nullable(random),
    icon: _icon(random),
    color: random.nextBool()
        ? null
        : '#${List.generate(6, (_) => '0123456789ABCDEF'[random.nextInt(16)]).join()}',
    discoverable: discoverable,
    content: content,
    agentFieldAccess: access,
  );
}

Uint8List _core(String kind, Map<String, Object?> value) {
  try {
    return core.plaintextEncode(kind: kind, valueJson: jsonEncode(value));
  } on core.PalladinCryptoException catch (error) {
    fail("${error.kind}: ${error.message} ${jsonEncode(value)}");
  }
}

void main() {
  test('MemberSecret canonical bytes match the core encoder', () {
    final random = Random(6900);
    for (var index = 0; index < _cases; index++) {
      final secret = _secret(random);
      expect(
        _core('memberSecret', secret.toJson()),
        canonicalVaultJson(secret.toJson()),
        reason: 'case $index',
      );
    }
  });

  test('Agent Discovery projection and bytes match the core', () {
    final random = Random(6901);
    for (var index = 0; index < _cases; index++) {
      final secret = _secret(random);
      final dart = ReferenceProjector.agentDiscovery(secret);
      final projected = core.plaintextProject(
        kind: 'agentDiscovery',
        secretJson: jsonEncode(secret.toJson()),
        fieldIds: const [],
        nowMs: 0,
      );
      expect(jsonDecode(projected), dart, reason: 'case $index');
      if (dart != null) {
        expect(
          _core('agentDiscovery', dart),
          canonicalVaultJson(dart),
          reason: 'case $index',
        );
      }
    }
  });

  test('MemberIndex projection and bytes match the core', () {
    final random = Random(6902);
    for (var index = 0; index < _cases; index++) {
      final secret = _secret(random);
      final index_ = ReferenceProjector.memberIndex(secret);
      final projected = core.plaintextProject(
        kind: 'memberIndex',
        secretJson: jsonEncode(secret.toJson()),
        fieldIds: const [],
        nowMs: 0,
      );
      expect(jsonDecode(projected), index_.toJson(), reason: 'case $index');
      expect(
        _core('memberIndex', index_.toJson()),
        canonicalVaultJson(index_.toJson()),
        reason: 'case $index',
      );
    }
  });

  test('MemberVaultMetadata bytes match the core encoder', () {
    final random = Random(6903);
    for (var index = 0; index < _cases; index++) {
      final metadata = MemberVaultMetadata(
        name: _text(random, min: 1, max: 40),
        description: _nullable(random),
        icon: _icon(random),
        color: null,
        grantMode: _pick(random, const ['full', 'granular']),
      );
      expect(
        _core('memberVaultMetadata', metadata.toJson()),
        canonicalVaultJson(metadata.toJson()),
        reason: 'case $index',
      );
    }
  });
}
