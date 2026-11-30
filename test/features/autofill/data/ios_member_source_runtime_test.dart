import 'dart:io';
import 'dart:convert';
import 'package:sodium/sodium_sumo.dart' as sodium_ffi;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:mobile_palladin/core/crypto/sodium_provider.dart';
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
import 'package:mobile_palladin/features/autofill/data/ios_member_source_runtime.dart';

class _CountingCrypto extends EntryV2CryptoService {
  var bodyOpens = 0;
  var dekOpens = 0;
  var indexOpens = 0;

  @override
  Future<Uint8List> openEntryDek({
    required Map<String, dynamic> entryKey,
    required Uint8List vaultKey,
  }) {
    dekOpens++;
    return super.openEntryDek(entryKey: entryKey, vaultKey: vaultKey);
  }

  @override
  Future<Map<String, dynamic>> openMemberIndex({
    required Map<String, dynamic> envelope,
    required Uint8List vaultKey,
  }) {
    indexOpens++;
    return super.openMemberIndex(envelope: envelope, vaultKey: vaultKey);
  }

  @override
  Future<Map<String, dynamic>> openMemberSecret({
    required Map<String, dynamic> entryKey,
    required Map<String, dynamic> memberSecret,
    required Uint8List vaultKey,
  }) {
    bodyOpens++;
    return super.openMemberSecret(
      entryKey: entryKey,
      memberSecret: memberSecret,
      vaultKey: vaultKey,
    );
  }
}

void main() {
  for (final (indexMode, usePassword, secretKeyAccount) in [
    for (final mode in ['missing', 'persisted', 'corrupt'])
      for (final password in [false, true]) (mode, password, false),
    ('missing', true, true),
  ]) {
    test(
      'real readonly SQLite ${usePassword ? (secretKeyAccount ? 'Secret Key account password KDF' : 'password KDF') : 'biometric key with future-issued lease'} with $indexMode search index opens only selected body',
      () async {
        sqfliteFfiInit();
        databaseFactory = databaseFactoryFfi;
        final sodium = await sodium_ffi.SodiumSumoInit.init();
        SodiumProvider.debugOverride = sodium;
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
                  privateKey,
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
              vaultKey.fillRange(0, vaultKey.length, 0);
            }
          }
          // This connection observes writes committed by the extension's
          // independent readonly connection, including attempted cache repair.
          final dataVersion = await db.rawQuery('PRAGMA data_version');
          final kdfSalt = Uint8List.fromList(List.filled(16, 6));
          final accountSecret = Uint8List.fromList(List.filled(32, 9));
          final derived = secretKeyAccount
              ? await IdentityKdfService().deriveV2(
                  password: 'synthetic-master-password',
                  accountId: member,
                  kdfSalt: kdfSalt,
                  accountSecret: accountSecret,
                )
              : await IdentityKdfService().derive(
                  password: 'synthetic-master-password',
                  accountId: member,
                  kdfSalt: kdfSalt,
                );
          final master = Uint8List.fromList(derived.masterKey);
          derived.dispose();
          final secureMaster = sodium_ffi.SecureKey.fromList(sodium, master);
          final nonce = sodium.randombytes.buf(
            sodium.crypto.secretBox.nonceBytes,
          );
          final private = base64Decode(fixture['privateKey'] as String);
          final encryptedPrivateKey = base64Encode([
            ...nonce,
            ...sodium.crypto.secretBox.easy(
              message: private,
              nonce: nonce,
              key: secureMaster,
            ),
          ]);
          private.fillRange(0, private.length, 0);
          secureMaster.dispose();
          final crypto = _CountingCrypto();
          var completions = 0;
          final issuedSecrets = <Uint8List>[];
          Future<Uint8List?> readAccountSecret() async {
            if (!secretKeyAccount) fail('legacy account read a Secret Key');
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
                'securityVersion': secretKeyAccount
                    ? IdentityKdfProfileV2.securityVersion
                    : IdentityKdfProfile.securityVersion,
                'minimumSecurityVersion': secretKeyAccount
                    ? IdentityKdfProfileV2.securityVersion
                    : IdentityKdfProfile.securityVersion,
                'profileId': secretKeyAccount
                    ? IdentityKdfProfileV2.id
                    : IdentityKdfProfile.id,
                'kdfSalt': base64UrlEncode(kdfSalt).replaceAll('=', ''),
                'credentialRevision': 1,
                'privateKeyWrapRevision': 1,
              },
            },
          };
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
          if (secretKeyAccount) {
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
          expect(issuedSecrets, hasLength(secretKeyAccount ? 2 : 0));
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
          SodiumProvider.debugOverride = null;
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
