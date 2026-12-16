import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_contract.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_suite.dart';
import 'package:mobile_palladin/features/autofill/data/autofill_mutation_notifier.dart';
import 'package:mobile_palladin/features/grants/data/datasources/grants_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/datasources/entry_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/models/vault_v2_contracts.dart';
import 'package:mobile_palladin/features/vault/data/services/canonical_entry_detail_service.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_v2_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_crypto_service.dart';
import 'package:mobile_palladin/core/crypto/vault_session_store.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_envelope_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_plaintext.dart';
import 'package:mocktail/mocktail.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../support/vector_helpers.dart';

const _org = '11111111-1111-4111-8111-111111111111';
const _vault = '22222222-2222-4222-8222-222222222222';
const _entry = '33333333-3333-4333-8333-333333333333';

// Deliberately not canonical JSON: a re-encode would change the bytes.
const _futureSecret =
    '{ "schema":"palladin.member-secret.v1","entryType":"futureType",'
    '"content":{"credentialId":"AA","privateKey":"synthetic"}}';

Uint8List _futureIndex(String type) => canonicalVaultJson({
  'schema': 'palladin.member-index.v1',
  'entryType': type,
  'memberLabel': 'Company VPN',
  'description': null,
  'icon': null,
  'color': null,
  'username': 'alice',
  'urlDomain': 'vpn.example.com',
  'customIndex': <Object>[],
});

class _Entries extends Mock implements EntryRemoteDatasource {}

class _Vaults extends Mock implements VaultRemoteDatasource {}

class _Keys extends Mock implements VaultRotationCryptoService {}

class _VaultCrypto extends Mock implements VaultCryptoService {}

class _Envelopes extends Mock implements VaultEnvelopeCryptography {}

class _Grants extends Mock implements GrantsRemoteDatasource {}

void main() {
  const crypto = EntryV2CryptoService();
  const suite = XChaChaVaultEnvelopeSuite();
  late _Entries entries;
  late _VaultCrypto vaultCrypto;
  late CanonicalEntryDetailService service;
  late core.SecretKeyHandle openedVaultKey;

  Map<String, dynamic> wire(Map<String, Object?> value) =>
      jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

  Future<Uint8List> open(
    Map<String, dynamic> entryKey,
    Map<String, dynamic> envelope,
    EnvelopePurpose purpose,
  ) async {
    final dek = await crypto.openEntryDek(
      entryKey: entryKey,
      vaultKey: testVaultKey(),
      organizationId: _org,
      vaultId: _vault,
      entryId: _entry,
    );
    return suite.open(
      descriptor: entryEnvelopeDescriptorFromJson(
        envelope['descriptor'] as Map<String, dynamic>,
        purpose,
      ),
      rootKey: dek,
      payload: EncodedSuitePayload.fromBase64Url(
        envelope['encodedSuitePayload'] as String,
      ),
    );
  }

  /// Revision 7 of an Entry written by a newer client.
  Future<Map<String, dynamic>> head({String type = 'futureType'}) async {
    final bundle = await crypto.seal(
      organizationId: _org,
      vaultId: _vault,
      entryId: _entry,
      revision: 7,
      entryKeyVersion: 2,
      vaultKeyVersion: 4,
      vdkVersion: 6,
      memberKeyGeneration: 3,
      operation: 2,
      secret: MemberSecret(
        entryType: VaultEntryType.key,
        memberLabel: 'x',
        agentLabel: null,
        description: null,
        icon: null,
        color: null,
        discoverable: false,
        content: const KeySecretContent(
          value: 'x',
          notes: null,
          customFields: [],
        ),
        agentFieldAccess: const {
          'memberLabel': AgentFieldAccess.never,
          'agentLabel': AgentFieldAccess.never,
          'description': AgentFieldAccess.never,
          'icon': AgentFieldAccess.never,
          'color': AgentFieldAccess.never,
          'entryType': AgentFieldAccess.never,
          'key.value': AgentFieldAccess.never,
          'notes': AgentFieldAccess.never,
        },
      ),
      vaultKey: testVaultKey(),
      vaultDiscoveryKey: testVaultDiscoveryKey(),
    );
    final entryKey = wire(bundle.entryKey);
    final dek = await crypto.openEntryDek(
      entryKey: entryKey,
      vaultKey: testVaultKey(),
      organizationId: _org,
      vaultId: _vault,
      entryId: _entry,
    );
    Future<Map<String, dynamic>> replace(
      Map<String, Object?> envelope,
      EnvelopePurpose purpose,
      Uint8List plaintext,
    ) async {
      final value = wire(envelope);
      final payload = await suite.seal(
        descriptor: entryEnvelopeDescriptorFromJson(
          value['descriptor'] as Map<String, dynamic>,
          purpose,
        ),
        rootKey: dek,
        plaintext: plaintext,
      );
      return value..['encodedSuitePayload'] = payload.toBase64Url();
    }

    return {
      'organizationId': _org,
      'vaultId': _vault,
      'id': _entry,
      'state': 'active',
      'currentRevision': '7',
      'memberIndexRevision': '7',
      'currentKeyVersion': 2,
      'entryKey': entryKey,
      'memberIndex': await replace(
        bundle.memberIndex,
        EnvelopePurpose.memberIndex,
        _futureIndex(type),
      ),
      'memberSecret': await replace(
        bundle.memberSecret,
        EnvelopePurpose.memberSecret,
        Uint8List.fromList(utf8.encode(_futureSecret)),
      ),
    };
  }

  final expected = EntryEntity(
    id: _entry,
    vaultId: _vault,
    label: 'Company VPN',
    type: EntryType.unsupported,
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
    currentRevision: '7',
    currentKeyVersion: 2,
  );

  Future<void> delete({bool Function()? isSessionCurrent}) =>
      service.deleteUnsupportedEntry(
        expected: expected,
        memberPrivateKey: testSessionMemberKey(organizationId: _org),
        isSessionCurrent: isSessionCurrent ?? () => true,
      );

  void serve(Map<String, dynamic> value) => when(
    () => entries.getCanonicalEntry(_vault, _entry),
  ).thenAnswer((_) async => value);

  void verifyNothingSent() => verifyNever(
    () => entries.deleteEntry(
      any(),
      any(),
      any(),
      isSessionCurrent: any(named: 'isSessionCurrent'),
    ),
  );

  Matcher fails(CanonicalEntryDetailError kind) => throwsA(
    isA<CanonicalEntryDetailException>().having((e) => e.kind, 'kind', kind),
  );

  setUpAll(() {
    registerFallbackValue(testVaultKey());
    registerFallbackValue(() => true);
  });

  setUp(() {
    entries = _Entries();
    vaultCrypto = _VaultCrypto();
    openedVaultKey = testVaultKey();
    final vaults = _Vaults();
    final keys = _Keys();
    service = CanonicalEntryDetailService(
      entries: entries,
      vaults: vaults,
      keys: keys,
      vaultCrypto: vaultCrypto,
      envelopes: _Envelopes(),
      grants: _Grants(),
      entryV2: crypto,
      autoFillMutationNotifier: AutoFillMutationNotifier(),
    );
    when(() => vaults.getEncryptedVault(_vault)).thenAnswer(
      (_) async => {
        'organizationId': _org,
        'memberKeyGeneration': 3,
        'currentKeyEpoch': {'vaultKeyVersion': 4, 'vdkVersion': 6},
        'memberVaultKey': {
          'wrappedVaultKey': {
            'descriptor': {
              'scope': {'organizationId': _org, 'vaultId': _vault},
              'wrappedKeyVersion': 4,
              'memberKeyGeneration': 3,
            },
          },
        },
      },
    );
    when(
      () => keys.openMemberVaultKey(
        any(),
        any(),
        memberKeyVersion: any(named: 'memberKeyVersion'),
        expectedOrganizationId: any(named: 'expectedOrganizationId'),
        expectedVaultId: any(named: 'expectedVaultId'),
        expectedVaultKeyVersion: any(named: 'expectedVaultKeyVersion'),
        expectedMemberKeyGeneration: any(named: 'expectedMemberKeyGeneration'),
      ),
    ).thenAnswer((_) async => testVaultKey());
    when(
      () => vaultCrypto.openVaultProjection(
        json: any(named: 'json'),
        memberPrivateKey: any(named: 'memberPrivateKey'),
        memberKeyVersion: any(named: 'memberKeyVersion'),
        organizationId: any(named: 'organizationId'),
        vaultId: any(named: 'vaultId'),
      ),
    ).thenAnswer(
      (_) async => OpenedVaultProjection(
        organizationId: _org,
        vaultId: _vault,
        vaultKey: openedVaultKey,
        vaultDiscoveryKey: testVaultDiscoveryKey(),
        metadata: const MemberVaultMetadata(
          name: 'Vault',
          description: null,
          icon: null,
          color: null,
          grantMode: 'granular',
        ),
        epoch: const VaultKeyEpochModel(
          vaultKeyVersion: 4,
          vdkVersion: 6,
          agentMessageKeyVersion: 1,
          manifestSigningKeyVersion: 1,
        ),
        memberKeyGeneration: 3,
        wrapper: const MemberVaultKeyWrapperMetadata(
          wrapperSuiteId: 'x25519',
          wrappedKeyVersion: 4,
          memberKeyGeneration: 3,
          recipientKeyVersion: 1,
          recipientFingerprint: 'fingerprint',
        ),
      ),
    );
    when(
      () => entries.deleteEntry(
        any(),
        any(),
        any(),
        isSessionCurrent: any(named: 'isSessionCurrent'),
      ),
    ).thenAnswer(
      (_) async => Response(
        requestOptions: RequestOptions(path: '/delete'),
        statusCode: 200,
      ),
    );
  });

  test('seals the same bytes under a new Entry key as operation 5', () async {
    final current = await head();
    serve(current);

    await delete();

    final body =
        verify(
              () => entries.deleteEntry(
                _vault,
                _entry,
                captureAny(),
                isSessionCurrent: any(named: 'isSessionCurrent'),
              ),
            ).captured.single
            as Map<String, dynamic>;
    expect(body['baseRevision'], '7');
    final entryKey = wire(body['newEntryKey'] as Map<String, Object?>);
    final index = wire(body['memberIndex'] as Map<String, Object?>);
    final secret = wire(body['memberSecret'] as Map<String, Object?>);
    expect(
      await open(entryKey, index, EnvelopePurpose.memberIndex),
      _futureIndex('futureType'),
    );
    expect(
      utf8.decode(await open(entryKey, secret, EnvelopePurpose.memberSecret)),
      _futureSecret,
    );
    final descriptor = secret['descriptor'] as Map;
    expect(descriptor['resourceRevision'], '8');
    expect(descriptor['keyVersion'], 3);
    expect(descriptor['binding'], {'operation': 5});
    await expectLater(
      open(
        current['entryKey'] as Map<String, dynamic>,
        secret,
        EnvelopePurpose.memberSecret,
      ),
      throwsA(isA<EnvelopeException>()),
    );
    expect(openedVaultKey.isDisposed, isTrue);
  });

  test('refuses an Entry of a known type', () async {
    serve(await head(type: 'credential'));
    await expectLater(delete(), fails(CanonicalEntryDetailError.corrupt));
    verifyNothingSent();
    expect(openedVaultKey.isDisposed, isTrue);
  });

  test('refuses a damaged secret and a foreign index', () async {
    final damaged = await head();
    final secret = damaged['memberSecret'] as Map<String, dynamic>;
    final payload = secret['encodedSuitePayload'] as String;
    secret['encodedSuitePayload'] =
        '${payload.startsWith('A') ? 'B' : 'A'}${payload.substring(1)}';
    serve(damaged);
    await expectLater(delete(), fails(CanonicalEntryDetailError.corrupt));

    openedVaultKey = testVaultKey();
    final foreign = await head();
    final descriptor = (foreign['memberIndex'] as Map)['descriptor'] as Map;
    (descriptor['scope'] as Map)['entryId'] = _vault;
    serve(foreign);
    await expectLater(delete(), fails(CanonicalEntryDetailError.corrupt));
    verifyNothingSent();
  });

  test('refuses a stale head and a replaced session', () async {
    serve(
      await head()
        ..['currentRevision'] = '8',
    );
    await expectLater(delete(), fails(CanonicalEntryDetailError.conflict));

    serve(await head());
    var checks = 0;
    await expectLater(
      delete(isSessionCurrent: () => checks++ == 0),
      fails(CanonicalEntryDetailError.forbidden),
    );
    verifyNothingSent();
  });

  test('the secret cannot be revealed, whatever type is claimed', () async {
    serve(await head());
    for (final type in [EntryType.unsupported, EntryType.key]) {
      await expectLater(
        service.reveal(
          expected: EntryEntity(
            id: _entry,
            vaultId: _vault,
            label: '',
            type: type,
            createdAt: DateTime.utc(2026),
            updatedAt: DateTime.utc(2026),
          ),
          memberPrivateKey: testSessionMemberKey(organizationId: _org),
        ),
        fails(CanonicalEntryDetailError.corrupt),
      );
    }
  });
}
