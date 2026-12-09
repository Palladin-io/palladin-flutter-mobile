import 'dart:convert';
import 'dart:typed_data';

import '../../../../support/vector_helpers.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/recipient_key_wrapper.dart';
import 'package:mobile_palladin/core/crypto/signature/signature_suite.dart';
import 'package:mobile_palladin/features/approval/data/services/script_execution_package_service.dart';
import 'package:mobile_palladin/features/autofill/data/autofill_mutation_notifier.dart';
import 'package:mobile_palladin/features/grants/data/datasources/grants_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/datasources/entry_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/models/vault_signing_key_migration.dart';
import 'package:mobile_palladin/features/vault/data/services/canonical_entry_detail_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_envelope_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_signing_key.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mocktail/mocktail.dart';

const _organizationId = '11111111-1111-4111-8111-111111111111';
const _vaultId = '22222222-2222-4222-8222-222222222222';
const _scriptId = '33333333-3333-4333-8333-333333333333';
const _grantId = '44444444-4444-4444-8444-444444444444';
const _agentId = '55555555-5555-4555-8555-555555555555';
const _referenceId = '66666666-6666-4666-8666-666666666666';

class _Packages extends Mock implements ScriptExecutionPackageService {}

/// The canonical service with Entry plaintext supplied in memory.
final class _Entries extends CanonicalEntryDetailService {
  _Entries(ScriptExecutionPackageService packages, this.referenceRevision)
    : super(
        entries: _EntryRemote(),
        vaults: _VaultRemote(),
        keys: _Keys(),
        envelopes: _Envelopes(),
        grants: _Grants(),
        autoFillMutationNotifier: AutoFillMutationNotifier(),
        scriptPackages: packages,
      );

  final String referenceRevision;

  @override
  Future<CanonicalEntrySnapshot> reveal({
    required EntryEntity expected,
    required core.SecretKeyHandle memberPrivateKey,
  }) async => CanonicalEntrySnapshot(
    entry: {
      'id': expected.id,
      'organizationId': _organizationId,
      'vaultId': _vaultId,
      'currentRevision': '7',
    },
    payload: {
      'script': 'echo ok',
      'interpreter': 'bash',
      'refs': [
        const ScriptRef(
          env: 'API_KEY',
          vaultId: _vaultId,
          entryId: _referenceId,
          field: 'key.value',
        ).toJson(),
      ],
    },
    secret: {'entryType': EntryType.script.toWire()},
  );

  @override
  Future<CanonicalScriptReference> openScriptReference({
    required EntryEntity expected,
    required core.SecretKeyHandle memberPrivateKey,
  }) async => CanonicalScriptReference(
    entryId: expected.id,
    entryRevision: referenceRevision,
    encodedMemberSecret: Uint8List.fromList(utf8.encode('{}')),
  );
}

class _EntryRemote extends Mock implements EntryRemoteDatasource {}

class _VaultRemote extends Mock implements VaultRemoteDatasource {}

class _Keys extends Mock implements VaultRotationCryptoService {}

class _Envelopes extends Mock implements VaultEnvelopeCryptography {}

class _Grants extends Mock implements GrantsRemoteDatasource {}

void main() {
  late VaultSigner signer;

  setUpAll(() async {
    signer = VaultSigner.generate(
      suites: SignatureSuiteService(),
      keyVersion: 2,
    );
    registerFallbackValue(signer);
    registerFallbackValue(Uint8List(0));
    registerFallbackValue(WrapperSuite.xwingV1);
    registerFallbackValue(<String, dynamic>{});
    registerFallbackValue(<ScriptExecutionPackageEntryInput>[]);
  });
  tearDownAll(() => signer.dispose());

  VaultSigningKeyMigrationScriptGrant grant({String scriptRevision = '7'}) =>
      VaultSigningKeyMigrationScriptGrant(
        grantId: _grantId,
        agentId: _agentId,
        publicKey: base64.encode(Uint8List(1216)),
        keySuiteId: 'palladin-xwing-v1',
        recipientKeyVersion: 3,
        scriptExecutionPackage: {
          'organizationId': _organizationId,
          'vaultId': _vaultId,
          'grantId': _grantId,
          'agentId': _agentId,
          'agentAccessEpoch': 4,
          'scriptEntryId': _scriptId,
          'scriptRevision': scriptRevision,
          'packageRevision': '9',
          'scopes': [
            {'entryId': _scriptId, 'entryRevision': '7', 'isScript': true},
            {'entryId': _referenceId, 'entryRevision': '5', 'isScript': false},
          ],
        },
      );

  _Packages packages() {
    final packages = _Packages();
    when(
      () => packages.seal(
        grantId: any(named: 'grantId'),
        packageRevision: any(named: 'packageRevision'),
        agentId: any(named: 'agentId'),
        agentAccessEpoch: any(named: 'agentAccessEpoch'),
        agentPublicKey: any(named: 'agentPublicKey'),
        agentKeySuite: any(named: 'agentKeySuite'),
        recipientAgentKeyVersion: any(named: 'recipientAgentKeyVersion'),
        signer: any(named: 'signer'),
        scriptEntry: any(named: 'scriptEntry'),
        scriptPayload: any(named: 'scriptPayload'),
        referencedEntries: any(named: 'referencedEntries'),
      ),
    ).thenAnswer((_) async => {'sealed': true});
    return packages;
  }

  Future<List<Map<String, Object?>>> rebuild(
    _Packages packages, {
    String referenceRevision = '5',
    String scriptRevision = '7',
  }) =>
      _Entries(packages, referenceRevision).rebuildScriptPackagesForSigningKey(
        organizationId: _organizationId,
        vaultId: _vaultId,
        grants: [grant(scriptRevision: scriptRevision)],
        signer: signer,
        memberPrivateKey: testMemberPrivateKeyFrom(Uint8List(32)),
      );

  test('refreshes the same grant in place with the new key', () async {
    final sealer = packages();

    expect(await rebuild(sealer), [
      {'sealed': true},
    ]);

    final references =
        verify(
              () => sealer.seal(
                grantId: _grantId,
                packageRevision: 10,
                agentId: _agentId,
                agentAccessEpoch: 4,
                agentPublicKey: any(named: 'agentPublicKey'),
                agentKeySuite: WrapperSuite.xwingV1,
                recipientAgentKeyVersion: 3,
                signer: signer,
                scriptEntry: any(named: 'scriptEntry'),
                scriptPayload: any(named: 'scriptPayload'),
                referencedEntries: captureAny(named: 'referencedEntries'),
              ),
            ).captured.single
            as List<ScriptExecutionPackageEntryInput>;
    expect(references.single.entryId, _referenceId);
    expect(references.single.entryRevision, '5');
  });

  test('a changed Script revision is not silently re-scoped', () async {
    final sealer = packages();

    await expectLater(
      rebuild(sealer, scriptRevision: '6'),
      throwsFormatException,
    );
    verifyZeroInteractions(sealer);
  });

  test('a changed referenced Entry revision is not re-scoped', () async {
    final sealer = packages();

    await expectLater(
      rebuild(sealer, referenceRevision: '6'),
      throwsFormatException,
    );
    verifyZeroInteractions(sealer);
  });
}
