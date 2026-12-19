import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/autofill/data/autofill_credential_source.dart';
import 'package:mobile_palladin/features/autofill/data/passkey_credential_source.dart';
import 'package:mobile_palladin/features/autofill/data/passkey_registration_service.dart';
import 'package:mobile_palladin/features/autofill/data/webauthn_client_data.dart';
import 'package:mobile_palladin/features/vault/data/models/member_sync_models.dart';
import 'package:mobile_palladin/features/vault/data/services/canonical_entry_detail_service.dart';
import 'package:mobile_palladin/features/vault/data/services/local_current_entry_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_entity.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_plaintext.dart';
import 'package:mocktail/mocktail.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;

import '../../../support/vector_helpers.dart';
import '../support/credential_source_fixture.dart';

/// Captures what the creation service would store.
class _Creator {
  Map<String, Object?>? stored;
  Future<EntryEntity> call({
    required String vaultId,
    required MemberSecret secret,
    required core.SecretKeyHandle memberPrivateKey,
    bool Function()? isOperationCurrent,
    Future<bool> Function()? validateOperation,
  }) async {
    stored = jsonDecode(jsonEncode(secret.toJson())) as Map<String, Object?>;
    return EntryEntity(
      id: 'passkey',
      vaultId: vaultId,
      label: secret.memberLabel,
      type: EntryType.passkey,
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
  }
}

const _rpId = 'login.example.com';
const _handle = 'dXNlci1oYW5kbGU';

PasskeyRegistrationRequest _request({
  List<int> algorithms = const [-7],
  Set<String> exclude = const {},
  String username = 'alice@example.com',
}) => PasskeyRegistrationRequest(
  rpId: _rpId,
  rpName: 'Example',
  userHandle: _handle,
  username: username,
  userDisplayName: 'Alice',
  algorithms: algorithms,
  excludeCredentials: exclude,
);

VaultEntity _vault(String id, {bool isDefault = false}) => VaultEntity(
  id: id,
  name: id,
  grantMode: GrantMode.granular,
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
  entryCount: 0,
  activeGrantCount: 0,
  memberCount: 1,
  isDefault: isDefault,
);

LocalCurrentEntryReveal _reveal(
  Map<String, Object?> secret, {
  String id = 'passkey',
  DateTime? notAfter,
}) => LocalCurrentEntryReveal(
  snapshot: CanonicalEntrySnapshot(
    entry: {
      'id': id,
      'vaultId': 'vault',
      'organizationId': 'org',
      'state': 'active',
      'currentRevision': '1',
      'currentKeyVersion': 1,
    },
    payload: {},
    secret: {},
    canonicalSecret: jsonDecode(jsonEncode(secret)) as Map<String, dynamic>,
  ),
  accessContext: MemberOfflineAccessContext(
    contextVersion: 1,
    principalId: 'user',
    organizationId: 'org',
    organizationMembershipGeneration: '1',
    vaultId: 'vault',
    memberId: 'member',
    memberKeyGeneration: 1,
    vaultKeyVersion: 1,
    memberRecipientKeyVersion: 1,
    memberRecipientKeyFingerprint: 'synthetic',
    offlinePolicy: '24h',
    offlinePolicyVersion: 1,
    issuedAt: DateTime.utc(2026),
    notAfter: notAfter ?? DateTime.utc(2100),
  ),
);

void main() {
  late TestAutoFillIndex index;
  late TestAutoFillEntries entries;
  late _Creator creator;
  late PasskeyCredentialSource source;
  late PasskeyRegistrationService registrations;
  late core.SecretKeyHandle key;
  var authorized = true;
  void guard() {
    if (!authorized) throw StateError('Request invalidated');
  }

  setUpAll(() {
    registerFallbackValue(Uint8List(32));
  });

  setUp(() {
    authorized = true;
    index = TestAutoFillIndex()
      ..values = [syntheticAutoFillEntry('passkey', type: 4, domain: _rpId)];
    entries = TestAutoFillEntries();
    creator = _Creator();
    source = PasskeyCredentialSource(memberIndex: index, localEntries: entries);
    registrations = PasskeyRegistrationService(
      memberIndex: index,
      passkeys: source,
      store: creator.call,
    );
    key = testMemberPrivateKeyFrom(Uint8List(32));
  });

  /// Registers through the service and returns the MemberSecret it stored.
  Future<(PasskeyRegistration, Map<String, Object?>)> register({
    List<int> algorithms = const [-7],
  }) async {
    index.values = [];
    final registration = await registrations.register(
      request: _request(algorithms: algorithms),
      vaultId: 'vault',
      vaultIds: ['vault'],
      memberPrivateKey: key,
      validateRequest: guard,
    );
    index.values = [syntheticAutoFillEntry('passkey', type: 4, domain: _rpId)];
    return (registration, creator.stored!);
  }

  void reveals(Map<String, Object?> secret, {DateTime? notAfter}) => when(
    () => entries.revealCurrentWithAuthority(
      vaultId: 'vault',
      entryId: 'passkey',
      memberPrivateKey: any(named: 'memberPrivateKey'),
    ),
  ).thenAnswer((_) async => _reveal(secret, notAfter: notAfter));

  test('only passkeys of exactly the rpId are candidates, unopened', () async {
    index.values = [
      syntheticAutoFillEntry('passkey', type: 4, domain: _rpId),
      syntheticAutoFillEntry('parent', type: 4, domain: 'example.com'),
      syntheticAutoFillEntry('login', domain: _rpId),
    ];
    final rows = await source.candidates(
      vaultIds: ['vault'],
      rpId: _rpId,
      validateRequest: guard,
    );
    expect(rows.map((row) => row.entryId), ['passkey']);
    verifyZeroInteractions(entries);
    expect(
      () => source.candidates(
        vaultIds: ['vault'],
        rpId: 'https://$_rpId',
        validateRequest: guard,
      ),
      throwsA(isA<AutoFillCredentialException>()),
    );
  });

  test('ML-DSA-65 is chosen whenever the service accepts it', () async {
    final (pq, _) = await register(algorithms: [-7, -49]);
    expect(pq.publicKeyAlgorithm, -49);
    final (classic, stored) = await register(algorithms: [-7, -257]);
    expect(classic.publicKeyAlgorithm, -7);
    final content = stored['content'] as Map;
    expect(content['rpId'], _rpId);
    expect(content['userHandle'], _handle);
    expect(
      stored['agentFieldAccess'],
      containsPair('passkey.privateKey', 'onGrantRuntime'),
    );
  });

  test(
    'a stored registration signs an assertion with UV for its rpId',
    () async {
      final (registration, stored) = await register();
      reveals(stored);
      final candidate = (await source.candidates(
        vaultIds: ['vault'],
        rpId: _rpId,
        validateRequest: guard,
      )).single;
      final hash = Uint8List.fromList(List.filled(32, 7));
      final assertion = await source.sign(
        candidate: candidate,
        rpId: _rpId,
        clientDataHash: hash,
        allowCredentials: {registration.credentialId},
        memberPrivateKey: key,
        validateRequest: guard,
      );
      expect(assertion.credentialId, registration.credentialId);
      expect(assertion.userHandle, _handle);
      final authData = base64Url.decode(
        base64Url.normalize(assertion.authenticatorData),
      );
      expect(authData.sublist(0, 32), sha256.convert(utf8.encode(_rpId)).bytes);
      // UP | UV | BE | BS, counter 0.
      expect(authData[32], 0x1d);
      expect(authData.sublist(33, 37), [0, 0, 0, 0]);
    },
  );

  test('a credential the service did not allow is never used', () async {
    final (_, stored) = await register();
    reveals(stored);
    final candidate = (await source.candidates(
      vaultIds: ['vault'],
      rpId: _rpId,
      validateRequest: guard,
    )).single;
    await expectLater(
      source.sign(
        candidate: candidate,
        rpId: _rpId,
        clientDataHash: Uint8List(32),
        allowCredentials: {'b3RoZXI'},
        memberPrivateKey: key,
        validateRequest: guard,
      ),
      throwsA(isA<AutoFillCredentialException>()),
    );
  });

  test(
    'another rpId, a changed Entry or an expired lease fail closed',
    () async {
      final (_, stored) = await register();
      final candidate = (await source.candidates(
        vaultIds: ['vault'],
        rpId: _rpId,
        validateRequest: guard,
      )).single;
      Future<PasskeyAssertion> sign(String rpId) => source.sign(
        candidate: candidate,
        rpId: rpId,
        clientDataHash: Uint8List(32),
        allowCredentials: const {},
        memberPrivateKey: key,
        validateRequest: guard,
      );

      reveals(stored);
      await expectLater(
        sign('example.com'),
        throwsA(isA<AutoFillCredentialException>()),
      );
      reveals(stored, notAfter: DateTime.utc(2026, 1, 2));
      await expectLater(
        sign(_rpId),
        throwsA(isA<AutoFillCredentialException>()),
      );
      reveals(stored);
      index.values = [
        syntheticAutoFillEntry(
          'passkey',
          type: 4,
          domain: _rpId,
          revision: '2',
        ),
      ];
      await expectLater(
        sign(_rpId),
        throwsA(isA<AutoFillCredentialException>()),
      );
      index.values = [
        syntheticAutoFillEntry('passkey', type: 4, domain: _rpId),
      ];
      authorized = false;
      await expectLater(sign(_rpId), throwsA(isA<StateError>()));
    },
  );

  test(
    'the same account or an excluded credential is not saved twice',
    () async {
      final (registration, stored) = await register();
      reveals(stored);
      expect(
        await registrations.duplicate(
          request: _request(),
          vaultIds: ['vault'],
          memberPrivateKey: key,
          validateRequest: guard,
        ),
        isNotNull,
      );
      final other = PasskeyRegistrationRequest(
        rpId: _rpId,
        rpName: '',
        userHandle: 'b3RoZXI',
        username: 'bob',
        userDisplayName: '',
        algorithms: const [-7],
        excludeCredentials: {registration.credentialId},
      );
      expect(
        await registrations.duplicate(
          request: other,
          vaultIds: ['vault'],
          memberPrivateKey: key,
          validateRequest: guard,
        ),
        isNotNull,
      );
      await expectLater(
        registrations.register(
          request: other,
          vaultId: 'vault',
          vaultIds: ['vault'],
          memberPrivateKey: key,
          validateRequest: guard,
        ),
        throwsA(
          isA<PasskeyRegistrationException>().having(
            (error) => error.kind,
            'kind',
            PasskeyRegistrationFailure.duplicate,
          ),
        ),
      );
    },
  );

  test('default Vault: account login, then last used, then default', () async {
    final vaults = [_vault('a'), _vault('b', isDefault: true), _vault('c')];
    index.values = [];
    expect(
      registrations.defaultVaultId(request: _request(), vaults: vaults),
      'b',
    );
    await register();
    index.values = [];
    expect(
      registrations.defaultVaultId(
        request: _request(),
        vaults: [...vaults, _vault('vault')],
      ),
      'vault',
    );
    index.values = [
      syntheticAutoFillEntry(
        'login',
        domain: 'sub.$_rpId',
        username: ' Alice@Example.com',
      ),
    ];
    // The fixture index returns the login for every Vault; the first wins.
    expect(
      registrations.defaultVaultId(request: _request(), vaults: vaults),
      'a',
    );
    expect(
      registrations.defaultVaultId(
        request: _request(username: 'bob'),
        vaults: vaults,
      ),
      'b',
    );
    expect(
      registrations.defaultVaultId(request: _request(), vaults: []),
      isNull,
    );
  });

  test('identities carry the public credential ID and user handle', () async {
    final (registration, stored) = await register();
    reveals(stored);
    final identities = await source.identities(
      vaultIds: ['vault'],
      memberPrivateKey: key,
      validateRequest: guard,
    );
    expect(identities.single.toJson(), {
      'vaultId': 'vault',
      'entryId': 'passkey',
      'rpId': _rpId,
      'username': 'alice@example.com',
      'credentialId': registration.credentialId,
      'userHandle': _handle,
    });
    expect(identities.single.toJson().keys, isNot(contains('privateKey')));
  });

  test('client data uses the platform origin and canonical challenge', () {
    final data = WebAuthnClientData.build(
      create: false,
      challenge: 'AAEC',
      origin: 'android:apk-key-hash:abc',
      androidPackageName: 'com.example.app',
    );
    expect(
      utf8.decode(data.json),
      '{"type":"webauthn.get","challenge":"AAEC","origin":"android:apk-key-hash:abc",'
      '"crossOrigin":false,"androidPackageName":"com.example.app"}',
    );
    expect(data.hash, sha256.convert(data.json).bytes);
    expect(
      () => WebAuthnClientData.build(create: true, challenge: '', origin: 'x'),
      throwsFormatException,
    );
  });
}
