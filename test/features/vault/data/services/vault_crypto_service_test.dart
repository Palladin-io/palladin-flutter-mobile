import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_contract.dart';
import '../../../../support/xwing.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';
import 'package:mobile_palladin/core/crypto/signature/signature_suite.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_entity.dart';

import '../../../../support/vector_helpers.dart';

const _organizationId = '11111111-1111-4111-8111-111111111111';
const _vaultId = '22222222-2222-4222-8222-222222222222';
const _memberId = '44444444-4444-4444-8444-444444444444';

void main() {
  late Map<String, dynamic> vault;
  late List<int> seed;

  setUp(() async {
    seed = const XWing().generateSeed();
    final bundle = await const VaultCryptoService().createVaultBundle(
      organizationId: _organizationId,
      memberId: _memberId,
      memberKeyVersion: 2,
      vaultId: _vaultId,
      memberPrivateKey: testMemberPrivateKeyFrom(seed),
      name: 'Fictional Vault',
      grantMode: GrantMode.granular,
    );
    final request = jsonDecode(jsonEncode(bundle.request.toJson())) as Map;
    final creatorKey = request['creatorVaultKey'] as Map<String, dynamic>;
    vault = {
      'id': _vaultId,
      'organizationId': _organizationId,
      'memberKeyGeneration':
          ((creatorKey['wrappedVaultKey'] as Map)['descriptor']
              as Map)['memberKeyGeneration'],
      'metadataRevision': '1',
      'memberVaultMetadata': request['memberVaultMetadata'],
      'memberVaultKey': creatorKey,
      'currentKeyEpoch': request['currentKeyEpoch'],
      'discoveryKey': request['discoveryKey'],
      'vaultPrivateKeys': request['vaultPrivateKeys'],
      'vaultManifestSigningPublicKey': request['vaultManifestSigningPublicKey'],
    };
    bundle.dispose();
  });

  test('opens a Vault projection for the authenticated Member key version, '
      'organization and Vault', () async {
    final opened = await const VaultCryptoService().openVaultProjection(
      json: vault,
      memberPrivateKey: testMemberPrivateKeyFrom(seed),
      memberKeyVersion: 2,
      organizationId: _organizationId,
      vaultId: _vaultId,
    );
    expect(opened.organizationId, _organizationId);
    expect(opened.vaultId, _vaultId);
    expect(opened.wrapper.recipientKeyVersion, 2);
    opened.vaultKey.dispose();
    opened.vaultDiscoveryKey?.dispose();
  });

  for (final (name, keyVersion, organizationId, vaultId) in [
    ('Member key version', 3, _organizationId, _vaultId),
    ('organization', 2, '33333333-3333-4333-8333-333333333333', _vaultId),
    ('Vault', 2, _organizationId, '55555555-5555-4555-8555-555555555555'),
  ]) {
    test('rejects a wrapper for another $name before opening', () async {
      await expectLater(
        const VaultCryptoService().openVaultProjection(
          json: vault,
          memberPrivateKey: testMemberPrivateKeyFrom(seed),
          memberKeyVersion: keyVersion,
          organizationId: organizationId,
          vaultId: vaultId,
        ),
        throwsA(
          isA<EnvelopeException>().having(
            (error) => error.kind,
            'kind',
            EnvelopeErrorKind.invalidDescriptor,
          ),
        ),
      );
    });
  }

  for (final (name, revision) in [('another', '2'), ('a missing', null)]) {
    test('rejects metadata bound to $name response metadataRevision', () async {
      final tampered = Map<String, dynamic>.from(vault);
      if (revision == null) {
        tampered.remove('metadataRevision');
      } else {
        tampered['metadataRevision'] = revision;
      }
      await expectLater(
        const VaultCryptoService().openVaultProjection(
          json: tampered,
          memberPrivateKey: testMemberPrivateKeyFrom(seed),
          memberKeyVersion: 2,
          organizationId: _organizationId,
          vaultId: _vaultId,
        ),
        throwsA(
          isA<EnvelopeException>().having(
            (error) => error.kind,
            'kind',
            EnvelopeErrorKind.invalidDescriptor,
          ),
        ),
      );
    });
  }

  test('a Vault with a hybrid signing key opens and signs', () async {
    final opened = await const VaultCryptoService().openVaultProjection(
      json: vault,
      memberPrivateKey: testMemberPrivateKeyFrom(seed),
      memberKeyVersion: 2,
      organizationId: _organizationId,
      vaultId: _vaultId,
    );
    try {
      final signer = await VaultRotationCryptoService().openVaultSigner(
        vault: vault,
        vaultKey: opened.vaultKey,
      );
      expect(
        signer.publication.signatureSuiteId,
        SignatureSuiteIds.ed25519MlDsa65,
      );
      signer.dispose();
    } finally {
      opened.vaultKey.dispose();
      opened.vaultDiscoveryKey?.dispose();
    }
  });
}
