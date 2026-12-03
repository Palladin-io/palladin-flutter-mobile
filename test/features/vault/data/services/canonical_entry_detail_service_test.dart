import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

import 'package:mobile_palladin/core/crypto/recipient_key_wrapper.dart'
    show WrapperSuite;
import 'package:mobile_palladin/features/autofill/data/autofill_mutation_notifier.dart';
import 'package:mobile_palladin/features/vault/data/datasources/entry_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/features/grants/data/datasources/grants_remote_datasource.dart';
import 'package:mobile_palladin/features/grants/data/models/grant_model.dart';
import 'package:mobile_palladin/features/grants/domain/entities/grant.dart';
import 'package:mobile_palladin/features/vault/data/services/canonical_entry_detail_service.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_v2_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_aad.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_bytes.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_envelope_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_signature_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';

class _Entries extends Mock implements EntryRemoteDatasource {}

class _Vaults extends Mock implements VaultRemoteDatasource {}

class _Keys extends Mock implements VaultRotationCryptoService {}

class _Grants extends Mock implements GrantsRemoteDatasource {}

class _EntryV2 extends Mock implements EntryV2CryptoService {}

class _RecordingEnvelopes implements VaultEnvelopeCryptography {
  final encrypted =
      <
        ({
          VaultAadProfile profile,
          Map<String, Object?> context,
          Uint8List plaintext,
        })
      >[];

  @override
  Future<Uint8List> randomKey() async => Uint8List.fromList(List.filled(32, 7));

  @override
  Future<Uint8List> decrypt({
    required VaultAadProfile profile,
    required Map<String, Object?> envelope,
    required Uint8List key,
    required VaultEnvelopeExpectations expected,
  }) async => Uint8List.fromList(List<int>.filled(32, 9));

  @override
  Future<Map<String, String>> encrypt({
    required VaultAadProfile profile,
    required Map<String, Object?> context,
    required Uint8List plaintext,
    required Uint8List key,
  }) async {
    encrypted.add((
      profile: profile,
      context: Map<String, Object?>.from(context),
      plaintext: Uint8List.fromList(plaintext),
    ));
    return {'nonce': _b64(24), 'ciphertext': _b64(32)};
  }
}

class _HistoryEnvelopes extends _RecordingEnvelopes {
  _HistoryEnvelopes({this.corruptSecret = false});

  final bool corruptSecret;
  Map<String, Object?>? wrapperUsed;
  late final Uint8List dek = Uint8List.fromList(List<int>.filled(32, 9));
  late final Uint8List plaintext = VaultProtocolBytes.utf8Encode(
    canonicalizeVaultJson({
      'agentVisibilityPolicy': {
        'discoverable': false,
        'fields': <String, dynamic>{},
      },
      'content': {'type': 0, 'value': 'historical-secret'},
      'entryType': 0,
      'memberLabel': 'Historical',
      'schemaVersion': 1,
    }),
  );

  @override
  Future<Uint8List> decrypt({
    required VaultAadProfile profile,
    required Map<String, Object?> envelope,
    required Uint8List key,
    required VaultEnvelopeExpectations expected,
  }) async {
    if (profile == VaultAadProfile.entryKeyWrapper) {
      wrapperUsed = envelope;
      return dek;
    }
    if (corruptSecret) throw const FormatException('corrupt ciphertext');
    return plaintext;
  }
}

String _b64(int length) => base64Url
    .encode(List<int>.generate(length, (index) => index))
    .replaceAll('=', '');

final Matcher _isCorruptHistory = throwsA(
  isA<CanonicalEntryDetailException>().having(
    (error) => error.kind,
    'kind',
    CanonicalEntryDetailError.corrupt,
  ),
);

void main() {
  const organizationId = '11111111-1111-4111-8111-111111111111';
  const vaultId = '22222222-2222-4222-8222-222222222222';
  const entryId = '33333333-3333-4333-8333-333333333333';
  final entry = EntryEntity(
    id: entryId,
    vaultId: vaultId,
    label: 'Old',
    type: EntryType.credential,
    createdAt: DateTime.utc(2026, 7, 1),
    updatedAt: DateTime.utc(2026, 7, 2),
  );

  late _Entries entries;
  late _Vaults vaults;
  late _Keys keys;
  late _Grants grants;
  late _RecordingEnvelopes envelopes;
  late AutoFillMutationNotifier autoFillMutationNotifier;
  late List<AutoFillMutationAction> autoFillActions;
  late CanonicalEntryDetailService service;

  Map<String, dynamic> header(int projection, int keyVersion) => {
    'protocolVersion': 2,
    'algorithmSuite': 1,
    'resourceKind': 2,
    'projectionKind': projection,
    'resourceRevision': '7',
    'keyVersion': keyVersion,
    'memberKeyGeneration': 3,
    'nonce': _b64(24),
  };

  Map<String, dynamic> canonicalEntry() => {
    'organizationId': organizationId,
    'vaultId': vaultId,
    'id': entryId,
    'currentRevision': '7',
    'memberIndexRevision': '3',
    'agentDiscoveryRevision': '5',
    'agentDiscoveryRevisionHighWatermark': '5',
    'currentKeyVersion': 2,
    'entryKey': {
      'organizationId': organizationId,
      'vaultId': vaultId,
      'entryId': entryId,
      'wrapperRevision': '1',
      'keyVersion': 2,
      'memberKeyGeneration': 3,
      'wrappingKeyVersion': 4,
      'header': header(8, 2),
      'wrappedEntryDekByVk': _b64(32),
    },
    'memberSecret': {
      'organizationId': organizationId,
      'vaultId': vaultId,
      'entryId': entryId,
      'revision': '7',
      'operation': 1,
      'header': header(3, 2),
      'ciphertext': _b64(32),
    },
  };

  Map<String, dynamic> vault() => {
    'organizationId': organizationId,
    'memberKeyGeneration': 3,
    'currentKeyEpoch': {'vaultKeyVersion': 4, 'vdkVersion': 6},
    'memberVaultKey': <String, dynamic>{},
    'discoveryKey': <String, dynamic>{},
  };

  CanonicalEntrySnapshot snapshot() => CanonicalEntrySnapshot(
    entry: canonicalEntry(),
    payload: {
      'type': 'CREDENTIAL',
      'username': 'old@example.com',
      'password': 'old-secret',
      'notes': 'old note',
    },
    secret: {
      'schemaVersion': 1,
      'agentLabel': 'Agent label',
      'agentVisibilityPolicy': {
        'discoverable': true,
        'fields': {
          'agentLabel': 'discovery',
          'username': 'discovery',
          'urlDomain': 'discovery',
          'password': 'onGrantValue',
          'notes': 'onGrantValue',
        },
      },
    },
  );

  setUpAll(() {
    registerFallbackValue(<String, dynamic>{});
    registerFallbackValue(Uint8List(0));
    registerFallbackValue(WrapperSuite.xwingV1);
  });

  setUp(() {
    entries = _Entries();
    vaults = _Vaults();
    keys = _Keys();
    grants = _Grants();
    envelopes = _RecordingEnvelopes();
    autoFillMutationNotifier = AutoFillMutationNotifier();
    autoFillActions = [];
    final subscription = autoFillMutationNotifier.changes.listen(
      autoFillActions.add,
    );
    addTearDown(subscription.cancel);
    service = CanonicalEntryDetailService(
      entries: entries,
      vaults: vaults,
      keys: keys,
      envelopes: envelopes,
      grants: grants,
      autoFillMutationNotifier: autoFillMutationNotifier,
    );
    when(
      () => grants.listGrants(
        vaultId,
        status: 'active',
        cursor: any(named: 'cursor'),
        pageSize: 100,
      ),
    ).thenAnswer((_) async => const GrantPage(grants: []));
    when(
      () => vaults.getEncryptedVault(vaultId),
    ).thenAnswer((_) async => vault());
    when(
      () => keys.openMemberVaultKey(any(), any()),
    ).thenAnswer((_) async => Uint8List.fromList(List<int>.filled(32, 1)));
    when(
      () => keys.openMemberVaultKey(
        any(),
        any(),
        expectedOrganizationId: any(named: 'expectedOrganizationId'),
        expectedVaultId: any(named: 'expectedVaultId'),
        expectedVaultKeyVersion: any(named: 'expectedVaultKeyVersion'),
        expectedMemberKeyGeneration: any(named: 'expectedMemberKeyGeneration'),
      ),
    ).thenAnswer((_) async => Uint8List.fromList(List<int>.filled(32, 1)));
    when(
      () => keys.openDiscoveryKey(any(), any()),
    ).thenAnswer((_) async => Uint8List.fromList(List<int>.filled(32, 2)));
  });

  group('historical MemberSecret reveal', () {
    Map<String, dynamic> historyItem({
      bool includeKey = true,
      String itemEntryId = entryId,
    }) => {
      'revision': '4',
      'keyVersion': 1,
      if (includeKey)
        'entryKey': {
          'organizationId': organizationId,
          'vaultId': vaultId,
          'entryId': itemEntryId,
          'wrapperRevision': '2',
          'keyVersion': 1,
          'memberKeyGeneration': 3,
          'wrappingKeyVersion': 4,
          'header': header(8, 1),
          'wrappedEntryDekByVk': _b64(32),
        },
      'memberSecret': {
        'organizationId': organizationId,
        'vaultId': vaultId,
        'entryId': entryId,
        'revision': '4',
        'operation': 2,
        'header': {...header(3, 1), 'resourceRevision': '4'},
        'ciphertext': _b64(32),
      },
    };

    CanonicalEntryDetailService historyService(_HistoryEnvelopes crypto) =>
        CanonicalEntryDetailService(
          entries: entries,
          vaults: vaults,
          keys: keys,
          envelopes: crypto,
          grants: grants,
          autoFillMutationNotifier: autoFillMutationNotifier,
        );

    setUp(() {
      when(
        () => entries.getCanonicalEntry(vaultId, entryId),
      ).thenAnswer((_) async => canonicalEntry());
    });

    test('uses the per-item historical key rather than current key', () async {
      final crypto = _HistoryEnvelopes();
      final result = await historyService(crypto).revealHistoryVersion(
        expected: entry,
        historyItem: historyItem(),
        memberPrivateKey: Uint8List.fromList(List<int>.filled(32, 7)),
      );
      expect(crypto.wrapperUsed?['keyVersion'], 1);
      expect((canonicalEntry()['entryKey'] as Map)['keyVersion'], 2);
      expect(result.payload['value'], 'historical-secret');
      expect(crypto.dek, everyElement(0));
      expect(crypto.plaintext, everyElement(0));
      result.clear();
    });

    test('fails closed when the per-item historical key is absent', () async {
      await expectLater(
        historyService(_HistoryEnvelopes()).revealHistoryVersion(
          expected: entry,
          historyItem: historyItem(includeKey: false),
          memberPrivateKey: Uint8List(32),
        ),
        _isCorruptHistory,
      );
    });

    test('fails closed when the historical key scope mismatches', () async {
      await expectLater(
        historyService(_HistoryEnvelopes()).revealHistoryVersion(
          expected: entry,
          historyItem: historyItem(
            itemEntryId: '44444444-4444-4444-8444-444444444444',
          ),
          memberPrivateKey: Uint8List(32),
        ),
        _isCorruptHistory,
      );
    });

    test('fails closed and wipes locals for corrupt ciphertext', () async {
      final crypto = _HistoryEnvelopes(corruptSecret: true);
      await expectLater(
        historyService(crypto).revealHistoryVersion(
          expected: entry,
          historyItem: historyItem(),
          memberPrivateKey: Uint8List(32),
        ),
        _isCorruptHistory,
      );
      expect(crypto.dek, everyElement(0));
    });
  });

  test(
    'emits one atomic N+1 update with all consistent projection heads',
    () async {
      Map<String, dynamic>? request;
      when(
        () => entries.updateCanonicalEntry(vaultId, entryId, any()),
      ).thenAnswer((invocation) async {
        request = invocation.positionalArguments[2] as Map<String, dynamic>;
        return Response<Map<String, dynamic>>(
          requestOptions: RequestOptions(path: '/entries'),
          statusCode: 200,
          data: {'currentRevision': '8'},
        );
      });

      await service.update(
        snapshot: snapshot(),
        expected: entry,
        label: 'New label',
        description: 'Description',
        icon: 'key',
        type: EntryType.credential,
        content: {
          'type': 'CREDENTIAL',
          'username': 'new@example.com',
          'password': 'new-secret',
          'url': 'https://Example.com/login',
        },
        memberPrivateKey: Uint8List.fromList(List<int>.filled(32, 7)),
      );

      expect(request?['baseRevision'], '7');
      expect((request?['memberSecret'] as Map)['revision'], '8');
      expect((request?['memberIndex'] as Map)['memberIndexRevision'], '4');
      expect(
        (request?['agentDiscovery'] as Map)['agentDiscoveryRevision'],
        '6',
      );
      expect(request?['agentDiscoveryChanged'], isTrue);
      expect(
        ((request?['memberSecret'] as Map)['header']
            as Map)['resourceRevision'],
        '8',
      );
      expect(
        ((request?['memberIndex'] as Map)['header'] as Map)['resourceRevision'],
        '4',
      );
      expect(
        ((request?['agentDiscovery'] as Map)['header']
            as Map)['resourceRevision'],
        '6',
      );
      expect(request?['grantEnvelopes'], isEmpty);
      expect(
        envelopes.encrypted.map((value) => value.profile),
        containsAll({
          VaultAadProfile.memberSecret,
          VaultAadProfile.memberIndex,
          VaultAadProfile.agentDiscovery,
        }),
      );
      final discovery = envelopes.encrypted.singleWhere(
        (value) => value.profile == VaultAadProfile.agentDiscovery,
      );
      final discoveryJson = jsonDecode(utf8.decode(discovery.plaintext)) as Map;
      expect(discoveryJson['fields'], {
        'agentLabel': 'Agent label',
        'urlDomain': 'example.com',
        'username': 'new@example.com',
      });
      verify(
        () => entries.updateCanonicalEntry(vaultId, entryId, any()),
      ).called(1);
      expect(autoFillActions, [
        AutoFillMutationAction.invalidate,
        AutoFillMutationAction.rebuild,
      ]);
    },
  );

  test('maps 409 to an explicit conflict without retrying', () async {
    when(
      () => entries.updateCanonicalEntry(vaultId, entryId, any()),
    ).thenAnswer(
      (_) async => Response<Map<String, dynamic>>(
        requestOptions: RequestOptions(path: '/entries'),
        statusCode: 409,
      ),
    );

    await expectLater(
      service.update(
        snapshot: snapshot(),
        expected: entry,
        label: 'New label',
        description: '',
        icon: '',
        type: EntryType.credential,
        content: {
          'type': 'CREDENTIAL',
          'username': 'new@example.com',
          'password': 'new-secret',
        },
        memberPrivateKey: Uint8List.fromList(List<int>.filled(32, 7)),
      ),
      throwsA(
        isA<CanonicalEntryDetailException>().having(
          (error) => error.kind,
          'kind',
          CanonicalEntryDetailError.conflict,
        ),
      ),
    );
    verify(
      () => entries.updateCanonicalEntry(vaultId, entryId, any()),
    ).called(1);
    expect(autoFillActions, [
      AutoFillMutationAction.invalidate,
      AutoFillMutationAction.rebuild,
    ]);
  });

  test('ambiguous update failure leaves AutoFill invalidated', () async {
    when(() => entries.updateCanonicalEntry(vaultId, entryId, any())).thenThrow(
      DioException(
        requestOptions: RequestOptions(path: '/entries'),
        type: DioExceptionType.connectionError,
      ),
    );

    await expectLater(
      service.update(
        snapshot: snapshot(),
        expected: entry,
        label: 'New label',
        description: '',
        icon: '',
        type: EntryType.credential,
        content: {
          'type': 'CREDENTIAL',
          'username': 'new@example.com',
          'password': 'new-secret',
        },
        memberPrivateKey: Uint8List.fromList(List<int>.filled(32, 7)),
      ),
      throwsA(
        isA<CanonicalEntryDetailException>().having(
          (error) => error.kind,
          'kind',
          CanonicalEntryDetailError.network,
        ),
      ),
    );

    expect(autoFillActions, [AutoFillMutationAction.invalidate]);
  });

  test(
    'rewraps the DEK and binds projections after generation advances',
    () async {
      final stale = snapshot();
      final wrapper = stale.entry['entryKey'] as Map<String, dynamic>;
      wrapper['memberKeyGeneration'] = 2;
      (wrapper['header'] as Map<String, dynamic>)['memberKeyGeneration'] = 2;
      Map<String, dynamic>? request;
      when(
        () => entries.updateCanonicalEntry(vaultId, entryId, any()),
      ).thenAnswer((invocation) async {
        request = invocation.positionalArguments[2] as Map<String, dynamic>;
        return Response<Map<String, dynamic>>(
          requestOptions: RequestOptions(path: '/entries'),
          statusCode: 200,
          data: {'currentRevision': '8'},
        );
      });

      await service.update(
        snapshot: stale,
        expected: entry,
        label: 'New label',
        description: '',
        icon: '',
        type: EntryType.credential,
        content: {
          'type': 'CREDENTIAL',
          'username': 'new@example.com',
          'password': 'new-secret',
        },
        memberPrivateKey: Uint8List.fromList(List<int>.filled(32, 7)),
      );

      final newKey = request?['newEntryKey'] as Map;
      expect(newKey['keyVersion'], 3);
      expect(newKey['memberKeyGeneration'], 3);
      expect(
        ((request?['memberSecret'] as Map)['header'] as Map)['keyVersion'],
        3,
      );
      expect(
        envelopes.encrypted.map((value) => value.profile),
        contains(VaultAadProfile.entryKeyWrapper),
      );
    },
  );

  ({CanonicalEntryDetailService service, _EntryV2 crypto}) grantRefresher() {
    final crypto = _EntryV2();
    when(
      () => crypto.sealGrant(
        organizationId: any(named: 'organizationId'),
        vaultId: any(named: 'vaultId'),
        entryId: any(named: 'entryId'),
        grantId: any(named: 'grantId'),
        agentId: any(named: 'agentId'),
        entryRevision: any(named: 'entryRevision'),
        memberKeyGeneration: any(named: 'memberKeyGeneration'),
        agentPublicKey: any(named: 'agentPublicKey'),
        agentKeySuite: any(named: 'agentKeySuite'),
        recipientKeyVersion: any(named: 'recipientKeyVersion'),
        approvedMethods: any(named: 'approvedMethods'),
        deliveryPolicy: any(named: 'deliveryPolicy'),
        fieldIds: any(named: 'fieldIds'),
        grantPayload: any(named: 'grantPayload'),
        grantEnvelopeRevision: any(named: 'grantEnvelopeRevision'),
        grantKeyVersion: any(named: 'grantKeyVersion'),
        expiresAt: any(named: 'expiresAt'),
        remainingUses: any(named: 'remainingUses'),
      ),
    ).thenAnswer((_) async => {'sealed': true});
    return (
      service: CanonicalEntryDetailService(
        entries: entries,
        vaults: vaults,
        keys: keys,
        envelopes: envelopes,
        grants: grants,
        entryV2: crypto,
        autoFillMutationNotifier: autoFillMutationNotifier,
      ),
      crypto: crypto,
    );
  }

  Map<Symbol, dynamic> sealedGrant(_EntryV2 crypto) =>
      verify(
        () => crypto.sealGrant(
          organizationId: organizationId,
          vaultId: vaultId,
          entryId: entryId,
          grantId: '44444444-4444-4444-8444-444444444444',
          agentId: '55555555-5555-4555-8555-555555555555',
          entryRevision: captureAny(named: 'entryRevision'),
          memberKeyGeneration: 3,
          agentPublicKey: any(named: 'agentPublicKey'),
          agentKeySuite: WrapperSuite.xwingV1,
          recipientKeyVersion: 3,
          approvedMethods: captureAny(named: 'approvedMethods'),
          deliveryPolicy: 0,
          fieldIds: captureAny(named: 'fieldIds'),
          grantPayload: captureAny(named: 'grantPayload'),
          grantEnvelopeRevision: captureAny(named: 'grantEnvelopeRevision'),
          grantKeyVersion: captureAny(named: 'grantKeyVersion'),
          expiresAt: null,
          remainingUses: captureAny(named: 'remainingUses'),
        ),
      ).captured.asMap().map(
        (index, value) => MapEntry(
          const [
            #entryRevision,
            #approvedMethods,
            #fieldIds,
            #grantPayload,
            #grantEnvelopeRevision,
            #grantKeyVersion,
            #remainingUses,
          ][index],
          value,
        ),
      );

  test(
    'refreshes every active grant to the exact N+1 revision atomically',
    () async {
      final activeGrant = GrantModel(
        id: '44444444-4444-4444-8444-444444444444',
        vaultId: vaultId,
        agentId: '55555555-5555-4555-8555-555555555555',
        status: 'active',
        type: GrantScope.granular,
        createdAt: '2026-07-01T00:00:00Z',
        agentPublicKey: base64.encode(List<int>.filled(1216, 4)),
        agentKeySuiteId: 'palladin-xwing-v1',
        recipientAgentKeyVersion: 3,
        methods: 'Exec',
        queryLimit: 10,
        queryCount: 2,
        entryScopes: const [
          GrantEntryScope(
            entryId: entryId,
            fieldIds: ['password'],
            grantEnvelopeRevision: '4',
            entryRevision: '7',
            grantKeyVersion: 5,
            memberKeyGeneration: 3,
            recipientAgentKeyVersion: 3,
            agentKeyFingerprint: 'ignored',
          ),
        ],
      );
      when(
        () => grants.listGrants(
          vaultId,
          status: 'active',
          cursor: any(named: 'cursor'),
          pageSize: 100,
        ),
      ).thenAnswer((_) async => GrantPage(grants: [activeGrant]));
      final refresher = grantRefresher();
      Map<String, dynamic>? request;
      when(
        () => entries.updateCanonicalEntry(vaultId, entryId, any()),
      ).thenAnswer((invocation) async {
        request = invocation.positionalArguments[2] as Map<String, dynamic>;
        return Response(
          requestOptions: RequestOptions(path: '/entries'),
          statusCode: 200,
          data: {'currentRevision': '8'},
        );
      });

      await refresher.service.update(
        snapshot: snapshot(),
        expected: entry,
        label: 'New',
        description: '',
        icon: '',
        type: EntryType.credential,
        content: {
          'username': 'old@example.com',
          'password': 'new-secret',
          'notes': 'new note',
        },
        memberPrivateKey: Uint8List.fromList(List<int>.filled(32, 3)),
      );

      expect(request!['grantEnvelopes'], [
        {'sealed': true},
      ]);
      final sealed = sealedGrant(refresher.crypto);
      expect(sealed[#entryRevision], 8);
      expect(sealed[#approvedMethods], 2);
      expect(sealed[#grantEnvelopeRevision], 5);
      expect(sealed[#grantKeyVersion], 6);
      expect(sealed[#remainingUses], 8);
      expect(sealed[#fieldIds], ['credential.password']);
      expect(sealed[#grantPayload], {
        'schema': 'palladin.grant-payload.v2',
        'entryType': 'credential',
        'fields': [
          {
            'id': 'credential.password',
            'kind': 'concealed',
            'mode': 'value',
            'value': 'new-secret',
          },
        ],
      });
    },
  );

  test(
    'refreshes an active canonical Key URL grant through one projector',
    () async {
      final keyEntry = EntryEntity(
        id: entryId,
        vaultId: vaultId,
        label: 'Old key',
        type: EntryType.key,
        createdAt: DateTime.utc(2026, 7, 1),
        updatedAt: DateTime.utc(2026, 7, 2),
      );
      final activeGrant = GrantModel(
        id: '44444444-4444-4444-8444-444444444444',
        vaultId: vaultId,
        agentId: '55555555-5555-4555-8555-555555555555',
        status: 'active',
        type: GrantScope.granular,
        createdAt: '2026-07-01T00:00:00Z',
        agentPublicKey: base64.encode(List<int>.filled(1216, 4)),
        agentKeySuiteId: 'palladin-xwing-v1',
        recipientAgentKeyVersion: 3,
        methods: 'Inject',
        entryScopes: const [
          GrantEntryScope(
            entryId: entryId,
            fieldIds: ['key.url'],
            grantEnvelopeRevision: '4',
            entryRevision: '7',
            grantKeyVersion: 5,
            memberKeyGeneration: 3,
            recipientAgentKeyVersion: 3,
            agentKeyFingerprint: 'ignored',
          ),
        ],
      );
      when(
        () => grants.listGrants(
          vaultId,
          status: 'active',
          cursor: any(named: 'cursor'),
          pageSize: 100,
        ),
      ).thenAnswer((_) async => GrantPage(grants: [activeGrant]));
      final refresher = grantRefresher();
      when(
        () => entries.updateCanonicalEntry(vaultId, entryId, any()),
      ).thenAnswer(
        (_) async => Response(
          requestOptions: RequestOptions(path: '/entries'),
          statusCode: 200,
          data: {'currentRevision': '8'},
        ),
      );

      await refresher.service.update(
        snapshot: CanonicalEntrySnapshot(
          entry: canonicalEntry(),
          payload: {
            'type': 'KEY',
            'value': 'old-secret',
            'url': 'https://old.example.test',
          },
          secret: {
            'schemaVersion': 1,
            'agentLabel': 'Agent key',
            'agentVisibilityPolicy': {
              'discoverable': true,
              'fields': {
                'agentLabel': 'discovery',
                'value': 'onGrantValue',
                'url': 'onGrantValue',
              },
            },
          },
        ),
        expected: keyEntry,
        label: 'New key',
        description: '',
        icon: '',
        type: EntryType.key,
        content: {'value': 'new-secret', 'url': 'https://new.example.test'},
        memberPrivateKey: Uint8List.fromList(List<int>.filled(32, 3)),
      );

      final sealed = sealedGrant(refresher.crypto);
      expect(sealed[#fieldIds], ['key.url']);
      expect(sealed[#grantPayload], {
        'schema': 'palladin.grant-payload.v2',
        'entryType': 'key',
        'fields': [
          {
            'id': 'key.url',
            'kind': 'url',
            'mode': 'value',
            'value': 'https://new.example.test',
          },
        ],
      });
    },
  );
  test(
    'canonical encoding preserves uppercase method policy identity and opaque neighbors',
    () {
      const id = 'AAAAAAAA-AAAA-4AAA-8AAA-AAAAAAAAAAAA';
      const opaqueId = 'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb';
      final base = snapshot();
      base.entry['vaultId'] = vaultId;
      base.secret['entryType'] = 1;
      base.secret['memberLabel'] = 'Synthetic';
      base.payload['fields'] = [
        {
          'id': id,
          'label': 'Google',
          'type': 'palladin.signin.v1',
          'value': {
            'provider': 'google',
            'account': 'synthetic@example.test',
            'entry': null,
          },
        },
        {
          'id': opaqueId,
          'label': 'Opaque',
          'type': 'future.v9',
          'value': {'unchanged': true},
        },
      ];
      final policy =
          (base.secret['agentVisibilityPolicy'] as Map)['fields'] as Map;
      policy[id] = 'discovery';
      policy[opaqueId] = 'never';
      final bytes = service.encodeCanonicalMemberSecret(base);
      try {
        final decoded = jsonDecode(utf8.decode(bytes)) as Map;
        final fields = (decoded['content'] as Map)['customFields'] as List;
        expect(fields.first['id'], 'custom:$id');
        expect(fields.first['type'], 'palladin.signin.v1');
        expect(fields.last['value'], {'unchanged': true});
        final adapted = service.adaptCanonicalSecret(
          Map<String, dynamic>.from(decoded),
        );
        expect(((adapted['content'] as Map)['fields'] as List).first['id'], id);
        expect(
          ((adapted['agentVisibilityPolicy'] as Map)['fields'] as Map)[id],
          'discovery',
        );
        expect((decoded['agentFieldAccess'] as Map)['custom:$id'], 'discovery');
        expect(
          (decoded['agentFieldAccess'] as Map)['custom:$opaqueId'],
          'never',
        );
      } finally {
        bytes.fillRange(0, bytes.length, 0);
      }
    },
  );
}
