import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:mocktail/mocktail.dart';

import 'package:mobile_palladin/core/crypto/recipient_key_wrapper.dart'
    show WrapperSuite;
import 'package:mobile_palladin/features/autofill/data/autofill_mutation_notifier.dart';
import 'package:mobile_palladin/features/vault/data/datasources/entry_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/features/grants/data/datasources/grants_remote_datasource.dart';
import 'package:mobile_palladin/features/grants/data/models/grant_model.dart';
import 'package:mobile_palladin/features/vault/data/services/canonical_entry_detail_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_aad.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_bytes.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_envelope_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_protocol/vault_protocol_signature_service.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:palladin_crypto/test_vectors.dart' as vectors;

import '../../../../support/vector_helpers.dart';

class _Entries extends Mock implements EntryRemoteDatasource {}

class _Vaults extends Mock implements VaultRemoteDatasource {}

class _Keys extends Mock implements VaultRotationCryptoService {}

class _Grants extends Mock implements GrantsRemoteDatasource {}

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
  Future<core.SecretKeyHandle> randomKey(String kind) async =>
      testKeyFrom(kind, List.filled(32, 7));

  @override
  Future<Uint8List> decrypt({
    required VaultAadProfile profile,
    required Map<String, Object?> envelope,
    required core.SecretKeyHandle key,
    required VaultEnvelopeExpectations expected,
  }) async => Uint8List.fromList(List<int>.filled(32, 9));

  @override
  Future<Map<String, String>> encrypt({
    required VaultAadProfile profile,
    required Map<String, Object?> context,
    required Uint8List plaintext,
    required core.SecretKeyHandle key,
  }) async {
    encrypted.add((
      profile: profile,
      context: Map<String, Object?>.from(context),
      plaintext: Uint8List.fromList(plaintext),
    ));
    return {'nonce': _b64(24), 'ciphertext': _b64(32)};
  }

  @override
  Future<core.SecretKeyHandle> decryptKey({
    required VaultAadProfile profile,
    required Map<String, Object?> envelope,
    required core.SecretKeyHandle key,
    required VaultEnvelopeExpectations expected,
    required String kind,
  }) async => testKeyFrom(kind, List<int>.filled(32, 9));

  @override
  Future<Map<String, String>> encryptKey({
    required VaultAadProfile profile,
    required Map<String, Object?> context,
    required core.SecretKeyHandle wrapped,
    required core.SecretKeyHandle key,
  }) => encrypt(
    profile: profile,
    context: context,
    plaintext: vectors.exportKeyBytes(key: wrapped),
    key: key,
  );
}

class _HistoryEnvelopes extends _RecordingEnvelopes {
  _HistoryEnvelopes({this.corruptSecret = false});

  final bool corruptSecret;
  Map<String, Object?>? wrapperUsed;
  core.SecretKeyHandle? dek;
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
    required core.SecretKeyHandle key,
    required VaultEnvelopeExpectations expected,
  }) async {
    if (corruptSecret) throw const FormatException('corrupt ciphertext');
    return plaintext;
  }

  @override
  Future<core.SecretKeyHandle> decryptKey({
    required VaultAadProfile profile,
    required Map<String, Object?> envelope,
    required core.SecretKeyHandle key,
    required VaultEnvelopeExpectations expected,
    required String kind,
  }) async {
    wrapperUsed = envelope;
    return dek = testKeyFrom(kind, List<int>.filled(32, 9));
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
      () => keys.openMemberVaultKey(
        any(),
        any(),
        expectedOrganizationId: any(named: 'expectedOrganizationId'),
        expectedVaultId: any(named: 'expectedVaultId'),
        memberKeyVersion: any(named: 'memberKeyVersion'),
      ),
    ).thenAnswer((_) async => testVaultKey(1));
    when(
      () => keys.openMemberVaultKey(
        any(),
        any(),
        expectedOrganizationId: any(named: 'expectedOrganizationId'),
        expectedVaultId: any(named: 'expectedVaultId'),
        expectedVaultKeyVersion: any(named: 'expectedVaultKeyVersion'),
        expectedMemberKeyGeneration: any(named: 'expectedMemberKeyGeneration'),
        memberKeyVersion: any(named: 'memberKeyVersion'),
      ),
    ).thenAnswer((_) async => testVaultKey(1));
    when(
      () => keys.openDiscoveryKey(any(), any()),
    ).thenAnswer((_) async => testVaultDiscoveryKey(2));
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
        memberPrivateKey: testSessionMemberKeyFrom(
          Uint8List.fromList(List<int>.filled(32, 7)),
          organizationId: '11111111-1111-4111-8111-111111111111',
        ),
      );
      expect(crypto.wrapperUsed?['keyVersion'], 1);
      expect((canonicalEntry()['entryKey'] as Map)['keyVersion'], 2);
      expect(result.payload['value'], 'historical-secret');
      expect(crypto.dek?.isDisposed, isTrue);
      expect(crypto.plaintext, everyElement(0));
      result.clear();
    });

    test('fails closed when the per-item historical key is absent', () async {
      await expectLater(
        historyService(_HistoryEnvelopes()).revealHistoryVersion(
          expected: entry,
          historyItem: historyItem(includeKey: false),
          memberPrivateKey: testSessionMemberKeyFrom(
            Uint8List(32),
            organizationId: '11111111-1111-4111-8111-111111111111',
          ),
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
          memberPrivateKey: testSessionMemberKeyFrom(
            Uint8List(32),
            organizationId: '11111111-1111-4111-8111-111111111111',
          ),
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
          memberPrivateKey: testSessionMemberKeyFrom(
            Uint8List(32),
            organizationId: '11111111-1111-4111-8111-111111111111',
          ),
        ),
        _isCorruptHistory,
      );
      expect(crypto.dek?.isDisposed, isTrue);
    });
  });

  test('a pre-canonical Entry is read-only and is never rewritten', () async {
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
        memberPrivateKey: testSessionMemberKeyFrom(
          Uint8List.fromList(List<int>.filled(32, 7)),
          organizationId: '11111111-1111-4111-8111-111111111111',
        ),
      ),
      throwsA(
        isA<CanonicalEntryDetailException>().having(
          (error) => error.kind,
          'kind',
          CanonicalEntryDetailError.legacyFormat,
        ),
      ),
    );
    verifyNever(() => entries.updateCanonicalEntry(vaultId, entryId, any()));
  });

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
