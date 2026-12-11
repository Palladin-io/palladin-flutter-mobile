import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_contract.dart';
import 'package:mobile_palladin/core/crypto/recipient_key_wrapper.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_v2_crypto_service.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../support/xwing.dart';

/// Refusals of the core grant producer; the differential gate against the
/// former Dart producer ran in the commit that introduced the switch.
void main() {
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
