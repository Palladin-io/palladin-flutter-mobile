import 'dart:io';
import 'dart:convert';

import '../../../support/vector_helpers.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:mobile_palladin/features/unlock/data/services/identity_kdf_service.dart';
import 'package:mobile_palladin/features/vault/data/services/member_sync_cache.dart';
import 'package:mobile_palladin/features/vault/data/services/member_search_index_codec.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/member_index_entry.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_v2_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/models/member_sync_models.dart';

import '../../../fixtures/autofill/ios_member_runtime_fixture.dart';

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:mobile_palladin/features/autofill/data/credential_provider_client.dart';
import 'package:mobile_palladin/features/autofill/data/ios_member_source_runtime.dart';
import 'package:palladin_crypto/test_vectors.dart' as vectors;

class _CountingCrypto extends EntryV2CryptoService {
  var bodyOpens = 0;
  var dekOpens = 0;
  var indexOpens = 0;

  @override
  Future<core.SecretKeyHandle> openEntryDek({
    required Map<String, dynamic> entryKey,
    required core.SecretKeyHandle vaultKey,
    required String organizationId,
    required String vaultId,
    required String entryId,
  }) {
    dekOpens++;
    return super.openEntryDek(
      entryKey: entryKey,
      vaultKey: vaultKey,
      organizationId: organizationId,
      vaultId: vaultId,
      entryId: entryId,
    );
  }

  @override
  Future<Map<String, dynamic>> openMemberIndex({
    required Map<String, dynamic> envelope,
    required core.SecretKeyHandle vaultKey,
  }) {
    indexOpens++;
    return super.openMemberIndex(envelope: envelope, vaultKey: vaultKey);
  }

  @override
  Future<Map<String, dynamic>> openMemberSecret({
    required Map<String, dynamic> entryKey,
    required Map<String, dynamic> memberSecret,
    required core.SecretKeyHandle vaultKey,
    required String organizationId,
    required String vaultId,
    required String entryId,
  }) {
    bodyOpens++;
    return super.openMemberSecret(
      entryKey: entryKey,
      memberSecret: memberSecret,
      vaultKey: vaultKey,
      organizationId: organizationId,
      vaultId: vaultId,
      entryId: entryId,
    );
  }
}

void main() {
  for (final (indexMode, usePassword) in [
    for (final mode in ['missing', 'persisted', 'corrupt'])
      for (final password in [false, true]) (mode, password),
  ]) {
    test(
      'real readonly SQLite ${usePassword ? 'Secret Key account password KDF' : 'biometric key with future-issued lease'} with $indexMode search index opens only selected body',
      () async {
        sqfliteFfiInit();
        databaseFactory = databaseFactoryFfi;
        final directory = await Directory.systemTemp.createTemp(
          'palladin-extension-real-',
        );
        final databasePath = '${directory.path}/vault_member_sync.db';
        final db = await openDatabase(
          databasePath,
          version: 2,
          onCreate: (db, _) async {
            await db.execute(
              'CREATE TABLE member_sync_heads (vault_id TEXT NOT NULL,generation TEXT NOT NULL,entry_id TEXT NOT NULL,envelope_json TEXT NOT NULL,PRIMARY KEY(vault_id,generation,entry_id))',
            );
            await db.execute(
              'CREATE TABLE member_sync_state (vault_id TEXT PRIMARY KEY,applied_sequence TEXT NOT NULL,access_context_json TEXT NOT NULL,member_vault_key_json TEXT NOT NULL,maximum_observed_wall_micros INTEGER NOT NULL)',
            );
            await db.execute(
              'CREATE TABLE member_sync_profile_fence (singleton INTEGER PRIMARY KEY CHECK(singleton=1),generation INTEGER NOT NULL)',
            );
          },
        );
        IosMemberSourceRuntime? runtime;
        try {
          final fixture = await xwingSyntheticFixture();
          const vault = '22222222-2222-4222-8222-222222222222';
          const member = '44444444-4444-4444-8444-444444444444';
          const org = '11111111-1111-4111-8111-111111111111';
          final now = DateTime.now().toUtc();
          final issuedAt = usePassword
              ? now.subtract(const Duration(minutes: 1))
              : now.add(const Duration(minutes: 4));
          final wrapper = fixture['wrapper'] as Map<String, dynamic>;
          final context = MemberOfflineAccessContext(
            contextVersion: 1,
            principalId: member,
            organizationId: org,
            organizationMembershipGeneration: '1',
            vaultId: vault,
            memberId: member,
            memberKeyGeneration: 1,
            vaultKeyVersion: 1,
            memberRecipientKeyVersion: 1,
            memberRecipientKeyFingerprint:
                wrapper['wrappedVaultKey']['descriptor']['recipientFingerprint']
                    as String,
            offlinePolicy: '24h',
            offlinePolicyVersion: 1,
            issuedAt: issuedAt,
            notAfter: issuedAt.add(const Duration(hours: 24)),
          );
          final cache = SqliteMemberSyncCache(databaseLoader: () async => db);
          await cache.beginSnapshot(vault, invalidateActive: false);
          await cache.appendSnapshot(vault, [
            MemberSyncItemModel(
              entryId: '33333333-3333-4333-8333-333333333333',
              kind: 'head',
              state: 'active',
              updatedAt: now,
              currentRevision: '1',
              memberIndexRevision: '1',
              currentKeyVersion: 1,
              entryKey: fixture['entryKey'],
              memberIndex: fixture['memberIndex'],
              memberSecret: fixture['memberSecret'],
            ),
          ]);
          await cache.promoteSnapshot(
            vault,
            sequence: '1',
            accessContext: context,
            memberVaultKey: wrapper,
            maximumObservedWallTime: now,
          );
          if (indexMode != 'missing') {
            final privateKey = base64Decode(fixture['privateKey'] as String);
            final vaultKey = await VaultRotationCryptoService()
                .openMemberVaultKey(
                  wrapper,
                  testMemberPrivateKeyFrom(privateKey),
                  memberKeyVersion: 1,
                  expectedOrganizationId: org,
                  expectedVaultId: vault,
                  expectedVaultKeyVersion: 1,
                  expectedMemberKeyGeneration: 1,
                );
            try {
              final state = (await cache.state(vault))!;
              final sealed = await MemberSearchIndexCodec().seal(
                entries: const [
                  MemberIndexEntry(
                    entryId: '33333333-3333-4333-8333-333333333333',
                    entryType: 1,
                    memberLabel: 'Synthetic',
                    username: 'synthetic',
                    searchFields: ['Synthetic', 'synthetic', 'example.invalid'],
                    revision: '1',
                    state: MemberEntryState.active,
                    autofillDomains: ['example.invalid'],
                  ),
                ],
                state: state,
                vaultKey: vaultKey,
              );
              var encoded = sealed.encoded;
              if (indexMode == 'corrupt') {
                final corrupted = jsonDecode(encoded) as Map<String, dynamic>;
                final manifest = corrupted['manifest'] as String;
                corrupted['manifest'] =
                    '${manifest.startsWith('A') ? 'B' : 'A'}${manifest.substring(1)}';
                encoded = jsonEncode(corrupted);
              }
              expect(
                await cache.writeSearchIndex(vault, state, encoded),
                isTrue,
              );
            } finally {
              privateKey.fillRange(0, privateKey.length, 0);
              vaultKey.dispose();
            }
          }
          // This connection observes writes committed by the extension's
          // independent readonly connection, including attempted cache repair.
          final dataVersion = await db.rawQuery('PRAGMA data_version');
          final kdfSalt = Uint8List.fromList(List.filled(16, 6));
          final accountSecret = Uint8List.fromList(List.filled(32, 9));
          final derived = await IdentityKdfService().deriveV2(
            password: 'synthetic-master-password',
            accountId: member,
            kdfSalt: kdfSalt,
            accountSecret: accountSecret,
          );
          final master = derived.masterKey.exportForDeviceEnvelope();
          derived.dispose();
          final nonce = core.randomBytes(length: 24);
          final private = base64Decode(fixture['privateKey'] as String);
          final encryptedPrivateKey = base64Encode([
            ...nonce,
            ...vectors.secretboxSeal(
              plaintext: private,
              nonce: nonce,
              key: master,
            ),
          ]);
          private.fillRange(0, private.length, 0);
          final crypto = _CountingCrypto();
          var completions = 0;
          final issuedSecrets = <Uint8List>[];
          Future<Uint8List?> readAccountSecret() async {
            final copy = Uint8List.fromList(accountSecret);
            issuedSecrets.add(copy);
            return copy;
          }

          Map<String, Object?> arguments() => {
            'databasePath': databasePath,
            if (usePassword)
              'masterPassword': 'synthetic-master-password'
            else
              'masterKey': master,
            'request': {
              'id': 'synthetic',
              'remainingMs': 60000,
              'mode': 'WEB',
              'verifiedHosts': ['example.invalid'],
              'usernameOnly': false,
            },
            'claims': {
              'principalId': member,
              'organizationId': org,
              'organizationMembershipGeneration': '1',
              'offlinePolicy': '24h',
              'offlinePolicyVersion': 1,
            },
            'accountUnlock': {
              'accountId': member,
              'encryptedPrivateKey': encryptedPrivateKey,
              'kdf': {
                'securityVersion': IdentityKdfProfileV2.securityVersion,
                'minimumSecurityVersion': IdentityKdfProfileV2.securityVersion,
                'profileId': IdentityKdfProfileV2.id,
                'kdfSalt': base64UrlEncode(kdfSalt).replaceAll('=', ''),
                'credentialRevision': 1,
                'privateKeyWrapRevision': 1,
              },
              'memberKeyVersion': 1,
            },
          };
          if (!usePassword && indexMode == 'missing') {
            final unbound = arguments()
              ..['masterKey'] = Uint8List.fromList(master);
            (unbound['accountUnlock']! as Map).remove('memberKeyVersion');
            await expectLater(
              IosMemberSourceRuntime.open(
                arguments: unbound,
                validateNative: () async => true,
                readAccountSecret: () async => fail('must not read'),
                entryCrypto: crypto,
                completeNative: (_) async {
                  fail('unbound Member key handoff');
                },
              ),
              throwsA(
                isA<IosMemberSourceException>().having(
                  (error) => error.kind,
                  'kind',
                  IosMemberSourceFailure.unavailable,
                ),
              ),
            );
            expect(crypto.dekOpens, 0);
            expect((await db.query('member_sync_heads')), hasLength(1));
          }
          if (usePassword) {
            await expectLater(
              IosMemberSourceRuntime.open(
                arguments: arguments()
                  ..['masterPassword'] = 'wrong-synthetic-password',
                validateNative: () async => true,
                readAccountSecret: readAccountSecret,
                completeNative: (_) async {
                  fail('wrong password handoff');
                },
                entryCrypto: crypto,
              ),
              throwsA(isA<IosMemberSourceException>()),
            );
            expect(crypto.bodyOpens, 0);
          }
          if (usePassword) {
            await expectLater(
              IosMemberSourceRuntime.open(
                arguments: arguments(),
                validateNative: () async => true,
                readAccountSecret: () async => null,
                completeNative: (_) async {
                  fail('missing Secret Key handoff');
                },
                entryCrypto: crypto,
              ),
              throwsA(isA<IosMemberSourceException>()),
            );
            expect(crypto.bodyOpens, 0);
          }
          if (usePassword) {
            // A passkey save needs the device key of exactly this account.
            ProviderDeviceKeyBinding binding(
              String user,
              String organization,
            ) => ProviderDeviceKeyBinding(
              keyId: '55555555-5555-4555-8555-555555555555',
              userId: user,
              organizationId: organization,
              apiBaseUrl: 'https://api.example.invalid',
              x: 'x',
              y: 'y',
            );
            for (final key in [
              null,
              binding('66666666-6666-4666-8666-666666666666', org),
              binding(member, '77777777-7777-4777-8777-777777777777'),
            ]) {
              await expectLater(
                IosMemberSourceRuntime.open(
                  arguments: arguments()
                    ..['request'] = {
                      'id': 'synthetic-registration',
                      'remainingMs': 60000,
                      'mode': 'PASSKEY_REGISTRATION',
                      'registration': {
                        'rpId': 'example.invalid',
                        'username': 'synthetic',
                        'userHandle': 'dXNlcg',
                        'algorithms': [-7],
                        'excludeCredentials': <String>[],
                      },
                    },
                  validateNative: () async => true,
                  readAccountSecret: () async => fail('must not derive keys'),
                  readProviderKey: () async => key,
                  signWithProviderKey: (_) async => fail('must not sign'),
                  entryCrypto: crypto,
                  completeNative: (_) async {
                    fail('registration without this account key');
                  },
                ),
                throwsA(
                  isA<IosMemberSourceException>().having(
                    (error) => error.kind,
                    'kind',
                    IosMemberSourceFailure.unavailable,
                  ),
                ),
              );
            }
            expect(crypto.bodyOpens, 0);
          }
          runtime = await IosMemberSourceRuntime.open(
            arguments: arguments(),
            validateNative: () async => true,
            readAccountSecret: readAccountSecret,
            entryCrypto: crypto,
            completeNative: (value) async {
              expect(value['username'], 'synthetic');
              expect(value['password'], 'synthetic-only');
              completions++;
            },
          );
          if (usePassword) master.fillRange(0, master.length, 0);
          expect(master, everyElement(0));
          expect(issuedSecrets, hasLength(usePassword ? 2 : 0));
          for (final issued in issuedSecrets) {
            expect(issued, everyElement(0));
          }
          final rows = await runtime.session.candidates();
          expect(rows, hasLength(1));
          expect(rows.single['label'], 'Synthetic');
          expect(crypto.bodyOpens, 0);
          expect(crypto.dekOpens, indexMode == 'persisted' ? 0 : 1);
          expect(crypto.indexOpens, indexMode == 'persisted' ? 0 : 1);
          if (!usePassword) {
            expect(DateTime.now().toUtc().isBefore(context.issuedAt), isTrue);
          }
          await runtime.session.select(
            selectionId: rows.single['selectionId'] as String,
            selectedHost: 'example.invalid',
            manualConfirmed: false,
          );
          expect(crypto.bodyOpens, 1);
          expect(completions, 1);
          expect((await db.query('member_sync_heads')), hasLength(1));
          expect(await db.rawQuery('PRAGMA data_version'), dataVersion);
        } finally {
          await runtime?.close();
          await db.close();
          await directory.delete(recursive: true);
        }
      },
    );
  }
  test(
    'missing canonical DB is rejected without creating a file or opening a network',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'palladin-extension-runtime-',
      );
      final path = '${directory.path}/vault_member_sync.db';
      final key = Uint8List(32);
      try {
        await expectLater(
          IosMemberSourceRuntime.open(
            arguments: {
              'databasePath': path,
              'request': {
                'id': 'synthetic',
                'remainingMs': 60000,
                'mode': 'WEB',
                'verifiedHosts': ['example.invalid'],
                'usernameOnly': false,
              },
              'claims': {
                'principalId': 'synthetic',
                'organizationId': 'org',
                'organizationMembershipGeneration': '1',
                'offlinePolicy': '24h',
                'offlinePolicyVersion': 1,
              },
              'accountUnlock': {
                'accountId': 'synthetic',
                'encryptedPrivateKey': 'invalid',
                'kdf': {},
              },
              'masterKey': key,
            },
            validateNative: () async => true,
            readAccountSecret: () async => fail('must not read'),
            completeNative: (_) async {
              fail('must not complete');
            },
          ),
          throwsA(isA<IosMemberSourceException>()),
        );
        expect(await File(path).exists(), isFalse);
        expect(key, everyElement(0));
      } finally {
        await directory.delete(recursive: true);
      }
    },
  );
  test(
    'native denial prevents even source database discovery and wipes incoming key',
    () async {
      final key = Uint8List.fromList(List.filled(32, 7));
      await expectLater(
        IosMemberSourceRuntime.open(
          arguments: {'masterKey': key},
          validateNative: () async => false,
          readAccountSecret: () async => fail('must not read'),
          completeNative: (_) async {
            fail('must not complete');
          },
        ),
        throwsA(isA<IosMemberSourceException>()),
      );
      expect(key, everyElement(0));
    },
  );
}
