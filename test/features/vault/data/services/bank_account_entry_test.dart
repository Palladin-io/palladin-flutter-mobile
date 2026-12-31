import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/envelope/envelope_contract.dart';
import 'package:mobile_palladin/core/crypto/vault_session_store.dart';
import 'package:mobile_palladin/features/autofill/data/autofill_mutation_notifier.dart';
import 'package:mobile_palladin/features/grants/data/datasources/grants_remote_datasource.dart';
import 'package:mobile_palladin/features/grants/data/models/grant_model.dart';
import 'package:mobile_palladin/features/grants/domain/entities/grant.dart';
import 'package:mobile_palladin/features/vault/data/datasources/entry_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/models/vault_v2_contracts.dart';
import 'package:mobile_palladin/features/vault/data/services/agent_visibility_projector.dart';
import 'package:mobile_palladin/features/vault/data/services/canonical_entry_detail_service.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_sharing/entry_share_selection_service.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_v2_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/new_entry_field_access.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_envelope_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/bank_account_payload.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/domain/entities/member_index_entry.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_plaintext.dart';
import 'package:mocktail/mocktail.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../../support/vector_helpers.dart';

const _org = '11111111-1111-4111-8111-111111111111';
const _vault = '22222222-2222-4222-8222-222222222222';
const _entry = '33333333-3333-4333-8333-333333333333';
const _iban = 'PL61109010140000071219812874';
const _field = '0b5c7a8e-3f1d-4c2a-9e6b-1d2c3b4a5f60';

class _Entries extends Mock implements EntryRemoteDatasource {}

class _Vaults extends Mock implements VaultRemoteDatasource {}

class _Keys extends Mock implements VaultRotationCryptoService {}

class _VaultCrypto extends Mock implements VaultCryptoService {}

class _Envelopes extends Mock implements VaultEnvelopeCryptography {}

class _Grants extends Mock implements GrantsRemoteDatasource {}

void main() {
  const crypto = EntryV2CryptoService();
  late _Entries entries;
  late CanonicalEntryDetailService service;
  late Map<String, dynamic> head;

  Map<String, dynamic> wire(Object? value) =>
      jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

  Future<Map<String, dynamic>> stored() => crypto.openMemberSecret(
    entryKey: head['entryKey'] as Map<String, dynamic>,
    memberSecret: head['memberSecret'] as Map<String, dynamic>,
    vaultKey: testVaultKey(),
    organizationId: _org,
    vaultId: _vault,
    entryId: _entry,
  );

  Future<void> store() async {
    const content = BankAccountSecretContent(
      iban: _iban,
      accountHolder: 'Alice Example',
      bankName: 'Example Bank',
      bic: 'WBKPPLPP',
      notes: 'Old note',
      customFields: [
        VaultCustomField(id: _field, label: 'Branch', kind: 'text', value: '7'),
      ],
    );
    final bundle = await crypto.seal(
      organizationId: _org,
      vaultId: _vault,
      entryId: _entry,
      revision: 7,
      entryKeyRevision: 1,
      entryKeyVersion: 2,
      vaultKeyVersion: 4,
      vdkVersion: 6,
      memberKeyGeneration: 3,
      operation: 2,
      secret: MemberSecret(
        entryType: VaultEntryType.bankAccount,
        memberLabel: 'Household',
        agentLabel: null,
        description: null,
        icon: null,
        color: null,
        discoverable: false,
        content: content,
        agentFieldAccess: newEntryFieldAccess(
          VaultEntryType.bankAccount,
          content,
        ),
      ),
      vaultKey: testVaultKey(),
      vaultDiscoveryKey: testVaultDiscoveryKey(),
    );
    expect(bundle.agentDiscovery, isNull);
    head = {
      'organizationId': _org,
      'vaultId': _vault,
      'id': _entry,
      'state': 'active',
      'currentRevision': '7',
      'memberIndexRevision': '7',
      'agentDiscoveryRevisionHighWatermark': '7',
      'currentKeyVersion': 2,
      'memberKeyGeneration': 3,
      'updatedAt': '2026-12-16T10:20:30Z',
      'entryKey': wire(bundle.entryKey),
      'memberIndex': wire(bundle.memberIndex),
      'memberSecret': wire(bundle.memberSecret),
    };
  }

  /// The stored head after the backend accepts [body].
  void commit(Map<String, dynamic> body, {String state = 'active'}) {
    final next = wire(body);
    head = {
      ...head,
      'state': state,
      'currentRevision': '${int.parse(head['currentRevision'] as String) + 1}',
      'memberIndexRevision':
          (next['memberIndex']['descriptor']
                  as Map<String, dynamic>)['resourceRevision']
              as String,
      'memberIndex': next['memberIndex'],
      'memberSecret': next['memberSecret'],
      if (next['newEntryKey'] != null) ...{
        'entryKey': next['newEntryKey'],
        'currentKeyVersion':
            (next['newEntryKey']['descriptor']
                as Map<String, dynamic>)['keyVersion'],
      },
    };
  }

  Future<Map<String, dynamic>> storedIndex() async {
    final dek = await crypto.openEntryDek(
      entryKey: head['entryKey'] as Map<String, dynamic>,
      vaultKey: testVaultKey(),
      organizationId: _org,
      vaultId: _vault,
      entryId: _entry,
    );
    return crypto.openMemberIndex(
      envelope: head['memberIndex'] as Map<String, dynamic>,
      vaultKey: dek,
    );
  }

  EntryEntity expected() => EntryEntity(
    id: _entry,
    vaultId: _vault,
    label: 'Household',
    type: EntryType.bankAccount,
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
    currentRevision: head['currentRevision'] as String,
    currentKeyVersion: head['currentKeyVersion'] as int,
  );

  core.SecretKeyHandle memberKey() =>
      testSessionMemberKey(organizationId: _org);

  Future<CanonicalEntrySnapshot> reveal() =>
      service.reveal(expected: expected(), memberPrivateKey: memberKey());

  Response<T> ok<T>() =>
      Response<T>(requestOptions: RequestOptions(path: '/'), statusCode: 200);

  setUpAll(() {
    registerFallbackValue(testVaultKey());
    registerFallbackValue(() => true);
  });

  setUp(() {
    entries = _Entries();
    final vaults = _Vaults();
    final keys = _Keys();
    final vaultCrypto = _VaultCrypto();
    final grants = _Grants();
    service = CanonicalEntryDetailService(
      entries: entries,
      vaults: vaults,
      keys: keys,
      vaultCrypto: vaultCrypto,
      envelopes: _Envelopes(),
      grants: grants,
      entryV2: crypto,
      autoFillMutationNotifier: AutoFillMutationNotifier(),
    );
    when(
      () => entries.getCanonicalEntry(_vault, _entry),
    ).thenAnswer((_) async => wire(head));
    when(
      () => grants.listGrants(
        any(),
        status: any(named: 'status'),
        cursor: any(named: 'cursor'),
        pageSize: any(named: 'pageSize'),
      ),
    ).thenAnswer(
      (_) async => const GrantPage(
        grants: [
          GrantModel(
            id: '44444444-4444-4444-8444-444444444444',
            vaultId: _vault,
            agentId: '55555555-5555-4555-8555-555555555555',
            status: 'active',
            type: GrantScope.full,
            createdAt: '2026-12-16T10:00:00Z',
          ),
        ],
      ),
    );
    when(() => vaults.getEncryptedVault(_vault)).thenAnswer(
      (_) async => {
        'organizationId': _org,
        'memberKeyGeneration': 3,
        'currentKeyEpoch': {'vaultKeyVersion': 4, 'vdkVersion': 6},
        // Sealed for real: restore opens it with the current-format opener.
        'discoveryKey': VaultCryptoService.sealUnderVaultKey(
          organizationId: _org,
          vaultId: _vault,
          purpose: EnvelopePurpose.vaultDiscoveryKeyByVk,
          resourceRevision: 1,
          keyVersion: 6,
          memberKeyGeneration: 3,
          vaultKeyVersion: 4,
          vaultKey: testVaultKey(),
          key: testVaultDiscoveryKey(),
        ),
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
        vaultKey: testVaultKey(),
        vaultDiscoveryKey: testVaultDiscoveryKey(),
        metadata: const MemberVaultMetadata(
          name: 'Vault',
          description: null,
          icon: null,
          color: null,
          grantMode: 'full',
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
    when(() => entries.updateCanonicalEntry(any(), any(), any())).thenAnswer((
      call,
    ) async {
      commit(call.positionalArguments[2] as Map<String, dynamic>);
      return ok();
    });
    when(() => entries.restoreCanonicalEntry(any(), any(), any())).thenAnswer((
      call,
    ) async {
      commit(call.positionalArguments[2] as Map<String, dynamic>);
      return ok();
    });
    when(
      () => entries.deleteEntry(
        any(),
        any(),
        any(),
        isSessionCurrent: any(named: 'isSessionCurrent'),
      ),
    ).thenAnswer((call) async {
      commit(
        call.positionalArguments[2] as Map<String, dynamic>,
        state: 'deleted',
      );
      return ok();
    });
  });

  test('an edit under an active FULL grant stays hidden from Agents', () async {
    await store();
    final updated = await service.update(
      snapshot: await reveal(),
      expected: expected(),
      label: 'Savings',
      description: 'Shared account',
      icon: 'account_balance',
      type: EntryType.bankAccount,
      content: const BankAccountPayload(
        iban: _iban,
        accountHolder: 'Bob Example',
      ).toJson(),
      memberPrivateKey: memberKey(),
    );

    final secret = await stored();
    expect(secret['memberLabel'], 'Savings');
    expect(secret['agentLabel'], isNull);
    expect(secret['discoverable'], isFalse);
    expect((secret['agentFieldAccess'] as Map).values.toSet(), {'never'});
    expect(secret['content'], {
      'iban': _iban,
      'accountHolder': 'Bob Example',
      'bankName': null,
      'bic': null,
      'notes': null,
      'customFields': <Object>[],
    });
    final body =
        verify(
              () => entries.updateCanonicalEntry(any(), any(), captureAny()),
            ).captured.single
            as Map<String, dynamic>;
    expect(body['agentDiscoveryChanged'], isFalse);
    expect(body['grantEnvelopes'], isEmpty);
    expect(body['scriptGrantPackages'], isEmpty);

    final index = await storedIndex();
    expect(index['entryType'], 'bankAccount');
    expect(index['username'], 'PL61 •••• 2874');
    expect(index['urlDomain'], isNull);
    expect(updated.username, index['username']);
  });

  test('deleting and restoring keeps the whole Entry', () async {
    await store();
    final original = await stored();
    await service.deleteEntry(
      expected: expected(),
      memberPrivateKey: memberKey(),
      isSessionCurrent: () => true,
    );
    await service.restoreRecoverable(
      vaultId: _vault,
      entry: MemberIndexEntry(
        entryId: _entry,
        entryType: EntryType.bankAccount.toWire(),
        memberLabel: 'Household',
        searchFields: const [],
        revision: head['currentRevision'] as String,
        currentKeyVersion: head['currentKeyVersion'] as int,
        state: MemberEntryState.deleted,
      ),
      memberPrivateKey: memberKey(),
    );
    expect(head['state'], 'active');
    expect(await stored(), original);
  });

  test('no field can be granted to an Agent', () async {
    await store();
    final canonical = (await reveal()).canonicalSecret!;
    for (final id in ['bankAccount.iban', 'notes', 'custom:$_field']) {
      expect(
        () => AgentVisibilityProjector.grantPayloadV3(canonical, [id]),
        throwsFormatException,
        reason: id,
      );
    }
  });

  test('a Member shares it with the contract field ids', () async {
    await store();
    final selection = const EntryShareSelectionService().project(
      await reveal(),
    );
    final snapshot = selection.select([
      'bankAccount.iban',
      'bankAccount.accountHolder',
      'bankAccount.bankName',
      'bankAccount.bic',
    ]);
    expect(snapshot.entryType, 'bankAccount');
    expect(snapshot.fields.map((field) => (field.type, field.value)), [
      ('text', _iban),
      ('text', 'Alice Example'),
      ('text', 'Example Bank'),
      ('text', 'WBKPPLPP'),
    ]);
  });

  test('uses code 7 and leaves 5 and 6 unsupported', () {
    expect(EntryType.bankAccount.toWire(), 7);
    expect(EntryTypeExtension.fromWire(7), EntryType.bankAccount);
    expect(EntryTypeExtension.fromWire(6), EntryType.unsupported);
    expect(EntryType.bankAccount.index, VaultEntryType.bankAccount.index);
    expect(EntryType.bankAccount.isGrantable, isFalse);
  });
}
