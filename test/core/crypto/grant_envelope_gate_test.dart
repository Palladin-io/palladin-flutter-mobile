import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_contract.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_suite.dart';
import 'package:mobile_palladin/core/crypto/recipient_key_wrapper.dart';
import 'package:mobile_palladin/features/vault/data/services/agent_visibility_projector.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_v2_crypto_service.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../support/agent_key_wrapper.dart';
import '../../support/xwing.dart';
import 'reference/grant_envelope_reference.dart';

/// Differential gate: the core grant producer against the pre-CVT-690 Dart
/// producer. Sealing is randomized, so equality is checked on the
/// deterministic structure and each output is opened by the Agent-side
/// opener against the reference's independently built contexts.
void main() {
  const cases = 1000;
  final random = Random(690);
  final secrets = _secrets();
  const xwing = XWing();
  final agentSeed = xwing.generateSeed();
  final agentPublicKey = xwing.publicKeyFromSeed(agentSeed);
  const service = EntryV2CryptoService();

  String uuid() {
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  test(
    'core grant envelopes match the Dart reference ($cases cases)',
    () async {
      var compared = 0;
      for (var index = 0; index < cases; index++) {
        final secret = secrets[index % secrets.length];
        final grantable = _grantable(secret);
        final approved = [
          for (final id in grantable)
            if (random.nextBool()) id,
        ];
        if (approved.isEmpty) {
          approved.add(grantable[random.nextInt(grantable.length)]);
        }
        approved.sort();
        final expiresAt = random.nextBool()
            ? null
            : DateTime.utc(2026 + random.nextInt(10)).add(
                Duration(
                  microseconds:
                      random.nextInt(1 << 31) * 1000 + random.nextInt(1000),
                ),
              );
        final remainingUses = random.nextBool() ? null : 1 + random.nextInt(50);
        final inputs = (
          organizationId: uuid(),
          vaultId: uuid(),
          entryId: uuid(),
          grantId: uuid(),
          agentId: uuid(),
          entryRevision: 1 + random.nextInt(1 << 30),
          memberKeyGeneration: 1 + random.nextInt(100),
          recipientKeyVersion: 1 + random.nextInt(100),
          approvedMethods: 1 + random.nextInt(7),
          deliveryPolicy: random.nextInt(3),
          grantEnvelopeRevision: 1 + random.nextInt(1 << 30),
          grantKeyVersion: 1 + random.nextInt(100),
        );
        final produced = service.sealGrant(
          organizationId: inputs.organizationId,
          vaultId: inputs.vaultId,
          entryId: inputs.entryId,
          grantId: inputs.grantId,
          agentId: inputs.agentId,
          entryRevision: inputs.entryRevision,
          memberKeyGeneration: inputs.memberKeyGeneration,
          agentPublicKey: agentPublicKey,
          agentKeySuite: WrapperSuite.xwingV1,
          recipientKeyVersion: inputs.recipientKeyVersion,
          approvedMethods: inputs.approvedMethods,
          deliveryPolicy: inputs.deliveryPolicy,
          secret: secret,
          approvedFieldIds: approved,
          grantEnvelopeRevision: inputs.grantEnvelopeRevision,
          grantKeyVersion: inputs.grantKeyVersion,
          expiresAt: expiresAt,
          remainingUses: remainingUses,
        );
        final payload = AgentVisibilityProjector.grantPayloadV3(
          secret,
          approved,
        );
        final reference = await referenceSealGrant(
          organizationId: inputs.organizationId,
          vaultId: inputs.vaultId,
          entryId: inputs.entryId,
          grantId: inputs.grantId,
          agentId: inputs.agentId,
          entryRevision: inputs.entryRevision,
          memberKeyGeneration: inputs.memberKeyGeneration,
          agentPublicKey: agentPublicKey,
          agentKeySuite: WrapperSuite.xwingV1,
          recipientKeyVersion: inputs.recipientKeyVersion,
          approvedMethods: inputs.approvedMethods,
          deliveryPolicy: inputs.deliveryPolicy,
          fieldIds: AgentVisibilityProjector.grantPayloadFieldIds(payload),
          grantPayload: payload,
          grantEnvelopeRevision: inputs.grantEnvelopeRevision,
          grantKeyVersion: inputs.grantKeyVersion,
          expiresAt: expiresAt,
          remainingUses: remainingUses,
        );

        expect(
          produced['fieldIds'],
          reference.envelope['fieldIds'],
          reason: '$index',
        );
        expect(
          _withoutNullMember(produced['descriptor']),
          _withoutNullMember(reference.envelope['descriptor']),
          reason: '$index',
        );
        expect(
          (produced['wrappedGrantDek']! as Map)['descriptor'],
          (reference.envelope['wrappedGrantDek']! as Map)['descriptor'],
          reason: '$index',
        );
        final expected = utf8.encode(jsonEncode(payload));
        for (final envelope in [produced, reference.envelope]) {
          final opened = await _agentOpen(
            envelope,
            reference.descriptor,
            reference.wrapper,
            agentSeed,
          );
          expect(
            jsonDecode(utf8.decode(opened)),
            jsonDecode(utf8.decode(expected)),
          );
          opened.fillRange(0, opened.length, 0);
        }
        compared++;
      }
      expect(compared, cases);
    },
  );

  test(
    'a core envelope does not open under a different approved binding',
    () async {
      final secret = secrets.first;
      final approved = _grantable(secret).take(1).toList();
      final ids = (
        org: uuid(),
        vault: uuid(),
        entry: uuid(),
        grant: uuid(),
        agent: uuid(),
      );
      Map<String, Object?> seal(int methods) => service.sealGrant(
        organizationId: ids.org,
        vaultId: ids.vault,
        entryId: ids.entry,
        grantId: ids.grant,
        agentId: ids.agent,
        entryRevision: 3,
        memberKeyGeneration: 2,
        agentPublicKey: agentPublicKey,
        agentKeySuite: WrapperSuite.xwingV1,
        recipientKeyVersion: 1,
        approvedMethods: methods,
        deliveryPolicy: 0,
        secret: secret,
        approvedFieldIds: approved,
      );
      final payload = AgentVisibilityProjector.grantPayloadV3(secret, approved);
      final reference = await referenceSealGrant(
        organizationId: ids.org,
        vaultId: ids.vault,
        entryId: ids.entry,
        grantId: ids.grant,
        agentId: ids.agent,
        entryRevision: 3,
        memberKeyGeneration: 2,
        agentPublicKey: agentPublicKey,
        agentKeySuite: WrapperSuite.xwingV1,
        recipientKeyVersion: 1,
        approvedMethods: 1,
        deliveryPolicy: 0,
        fieldIds: AgentVisibilityProjector.grantPayloadFieldIds(payload),
        grantPayload: payload,
      );
      await expectLater(
        _agentOpen(seal(2), reference.descriptor, reference.wrapper, agentSeed),
        throwsA(anything),
      );
    },
  );

  test('the core refuses fields the agent-access policy does not grant', () {
    final secret = secrets.first;
    final access = (secret['agentFieldAccess']! as Map).cast<String, Object?>();
    final denied = access.entries.firstWhere((e) => e.value == 'never').key;
    expect(
      () => service.sealGrant(
        organizationId: uuid(),
        vaultId: uuid(),
        entryId: uuid(),
        grantId: uuid(),
        agentId: uuid(),
        entryRevision: 1,
        memberKeyGeneration: 1,
        agentPublicKey: agentPublicKey,
        agentKeySuite: WrapperSuite.xwingV1,
        recipientKeyVersion: 1,
        approvedMethods: 1,
        deliveryPolicy: 0,
        secret: secret,
        approvedFieldIds: [denied],
      ),
      throwsA(isA<EnvelopeException>()),
    );
  });

  test('an invalid Agent public key is refused before sealing', () {
    expect(
      () => service.sealGrant(
        organizationId: uuid(),
        vaultId: uuid(),
        entryId: uuid(),
        grantId: uuid(),
        agentId: uuid(),
        entryRevision: 1,
        memberKeyGeneration: 1,
        agentPublicKey: Uint8List(32),
        agentKeySuite: WrapperSuite.xwingV1,
        recipientKeyVersion: 1,
        approvedMethods: 1,
        deliveryPolicy: 0,
        secret: secrets.first,
        approvedFieldIds: _grantable(secrets.first).take(1).toList(),
      ),
      throwsFormatException,
    );
  });
}

Future<Uint8List> _agentOpen(
  Map<String, Object?> envelope,
  EnvelopeDescriptor descriptor,
  WrapperContext wrapper,
  Uint8List agentSeed,
) async {
  final wrapped = (envelope['wrappedGrantDek']! as Map).cast<String, Object?>();
  final dek = agentOpenWrappedKey(
    context: wrapper,
    wrapped: base64Url.decode(
      base64Url.normalize(wrapped['encodedSealedKeyPackage']! as String),
    ),
    agentSeed: agentSeed,
  );
  try {
    return await const XChaChaVaultEnvelopeSuite().open(
      descriptor: descriptor,
      rootKey: dek,
      payload: EncodedSuitePayload.fromBase64Url(
        envelope['encodedSuitePayload']! as String,
      ),
    );
  } finally {
    dek.dispose();
  }
}

/// The Dart producer serialized `memberId: null` in a grant scope; the core
/// omits it. Both bind the same AAD, which the cross-open checks.
Object? _withoutNullMember(Object? descriptor) {
  final copy = jsonDecode(jsonEncode(descriptor)) as Map<String, dynamic>;
  final scope = copy['scope'] as Map<String, dynamic>;
  if (scope.containsKey('memberId') && scope['memberId'] == null) {
    scope.remove('memberId');
  }
  return copy;
}

List<String> _grantable(Map<String, Object?> secret) =>
    (jsonDecode(
              core.plaintextProject(
                kind: 'grantableFieldIds',
                secretJson: jsonEncode(secret),
                fieldIds: const [],
                nowMs: 0,
              ),
            )
            as List)
        .cast<String>();

List<Map<String, Object?>> _secrets() {
  final fixture =
      jsonDecode(
            File(
              'test/fixtures/member-secret-v1/cases.json',
            ).readAsStringSync(),
          )
          as Map<String, dynamic>;
  final secrets = <Map<String, Object?>>[];
  for (final raw in fixture['cases'] as List) {
    final input = (raw as Map)['input'];
    if (raw['expected'] is! Map ||
        (raw['expected'] as Map)['canonical'] == null ||
        input is! Map) {
      continue;
    }
    final secret = input.cast<String, Object?>();
    try {
      if (_grantable(secret).isNotEmpty) secrets.add(secret);
    } on core.PalladinCryptoException {
      continue;
    }
  }
  return secrets;
}
