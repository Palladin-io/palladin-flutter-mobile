import 'dart:typed_data';

import '../../../../support/vector_helpers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mobile_palladin/core/crypto/vault_session_store.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/models/encrypted_vault_summary_model.dart';
import 'package:mobile_palladin/features/vault/data/models/vault_v2_contracts.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_list_crypto_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_plaintext.dart';

class _Remote extends Mock implements VaultRemoteDatasource {}

class _Crypto extends Mock implements VaultCryptoService {}

void main() {
  late _Remote remote;
  late _Crypto crypto;
  late EncryptedVaultSummaryModel summary;
  setUpAll(() => registerFallbackValue(Uint8List(0)));
  setUp(() {
    remote = _Remote();
    crypto = _Crypto();
    summary = EncryptedVaultSummaryModel.fromJson({
      'id': '22222222-2222-4222-8222-222222222222',
      'isDefault': false,
      'protocolVersion': 2,
      'memberSequence': '11',
      'discoverySequence': '12',
      'memberKeyGeneration': 4,
      'metadataRevision': '5',
      'memberVaultMetadata': {'descriptor': {}},
      'memberVaultKey': {'wrappedVaultKey': {}},
      'currentKeyEpoch': {
        'vaultKeyVersion': 7,
        'vdkVersion': 8,
        'agentMessageKeyVersion': 9,
        'manifestSigningKeyVersion': 10,
      },
      'discoveryKey': {'descriptor': {}},
      'vaultPrivateKeys': [
        {'descriptor': {}},
        {'descriptor': {}},
      ],
      'createdAt': '2026-07-16T10:00:00Z',
      'updatedAt': '2026-07-16T11:00:00Z',
      'memberCount': 2,
      'entryCount': 7,
      'activeGrantCount': 1,
    });
    when(
      () => remote.listEncryptedVaults(offset: 0),
    ).thenAnswer((_) async => EncryptedVaultPage(vaults: [summary], total: 1));
    when(
      () => crypto.openVaultProjection(
        json: any(named: 'json'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
        memberKeyVersion: any(named: 'memberKeyVersion'),
        organizationId: any(named: 'organizationId'),
        vaultId: any(named: 'vaultId'),
      ),
    ).thenAnswer(
      (_) async => OpenedVaultProjection(
        organizationId: '00112233-4455-4677-8899-aabbccddeeff',
        vaultId: summary.id,
        vaultKey: testVaultKey(),
        vaultDiscoveryKey: null,
        metadata: const MemberVaultMetadata(
          name: 'Engineering',
          description: 'Canonical',
          icon: GlyphVaultIcon('shield'),
          color: '#EB4747',
          grantMode: 'full',
        ),
        epoch: const VaultKeyEpochModel(
          vaultKeyVersion: 7,
          vdkVersion: 8,
          agentMessageKeyVersion: 9,
          manifestSigningKeyVersion: 10,
        ),
        memberKeyGeneration: 4,
        wrapper: const MemberVaultKeyWrapperMetadata(
          wrapperSuiteId: 'suite',
          wrappedKeyVersion: 7,
          memberKeyGeneration: 4,
          recipientKeyVersion: 1,
          recipientFingerprint: 'fp',
        ),
      ),
    );
  });

  test(
    'reads list metadata only through canonical Vault projection opener',
    () async {
      final result =
          await VaultListCryptoService(remote: remote, crypto: crypto).load(
            testSessionMemberKeyFrom(
              Uint8List(32),
              organizationId: '00112233-4455-4677-8899-aabbccddeeff',
            ),
          );
      expect(result.vaults.single.name, 'Engineering');
      expect(result.vaults.single.icon, 'shield');
      expect(result.vaults.single.grantMode.name, 'full');
      final json =
          verify(
                () => crypto.openVaultProjection(
                  json: captureAny(named: 'json'),
                  memberPrivateKey: any(named: 'memberPrivateKey'),
                  memberKeyVersion: any(named: 'memberKeyVersion'),
                  organizationId: any(named: 'organizationId'),
                  vaultId: any(named: 'vaultId'),
                ),
              ).captured.single
              as Map<String, dynamic>;
      expect(json['memberVaultMetadata'], summary.memberVaultMetadata);
      expect(json['currentKeyEpoch'], summary.currentKeyEpoch);
    },
  );

  test('opens detail payload without legacy plaintext name', () async {
    final detail = {
      'id': summary.id,
      'isDefault': summary.isDefault,
      'protocolVersion': summary.protocolVersion,
      'memberSequence': summary.memberSequence,
      'discoverySequence': summary.discoverySequence,
      'memberKeyGeneration': summary.memberKeyGeneration,
      'metadataRevision': summary.metadataRevision,
      'memberVaultMetadata': summary.memberVaultMetadata,
      'memberVaultKey': summary.memberVaultKey,
      'currentKeyEpoch': summary.currentKeyEpoch,
      'discoveryKey': summary.discoveryKey,
      'vaultPrivateKeys': summary.vaultPrivateKeys,
      'createdAt': summary.createdAt.toIso8601String(),
      'updatedAt': summary.updatedAt.toIso8601String(),
      'memberCount': summary.memberCount,
      'entryCount': summary.entryCount,
      'activeGrantCount': summary.activeGrantCount,
    };
    when(
      () => remote.getEncryptedVault(summary.id),
    ).thenAnswer((_) async => detail);

    final vault = await VaultListCryptoService(remote: remote, crypto: crypto)
        .loadOne(
          summary.id,
          testSessionMemberKeyFrom(
            Uint8List(32),
            organizationId: '00112233-4455-4677-8899-aabbccddeeff',
          ),
        );

    expect(detail.containsKey('name'), isFalse);
    expect(vault.name, 'Engineering');
    verify(() => remote.getEncryptedVault(summary.id)).called(1);
  });
}
