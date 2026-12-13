import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:mobile_palladin/core/crypto/vault_session_store.dart';
import 'package:mobile_palladin/features/grants/data/datasources/grants_remote_datasource.dart';
import 'package:mobile_palladin/features/grants/data/repositories/grants_repository_impl.dart';
import 'package:mobile_palladin/features/notifications/data/services/notification_presentation_resolver.dart';
import 'package:mobile_palladin/features/notifications/domain/entities/inbox_notification.dart';
import 'package:mobile_palladin/features/vault/data/services/member_sync_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_entity.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:mobile_palladin/core/crypto/signature/signature_suite.dart';
import 'package:mobile_palladin/core/crypto/recipient_key_wrapper.dart'
    show WrapperSuite;
import 'package:dio/dio.dart';
import 'package:fake_async/fake_async.dart';
import 'package:mocktail/mocktail.dart';
import 'package:mobile_palladin/features/approval/data/services/encrypted_reason_crypto_service.dart';
import 'package:mobile_palladin/features/approval/data/services/grant_history_reason_resolver.dart';
import 'package:mobile_palladin/features/approval/domain/entities/encrypted_reason.dart';
import 'package:mobile_palladin/features/grants/data/models/grant_model.dart';
import 'package:mobile_palladin/features/grants/domain/entities/grant.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_rotation_crypto_service.dart';

import '../../support/vector_helpers.dart';

class _Remote extends Mock implements GrantsRemoteDatasource {}

class _Index extends Mock implements MemberIndexReader {}

class _Vaults extends Mock implements VaultRemoteDatasource {}

class _Keys extends Mock implements VaultRotationCryptoService {}

class _ReasonCrypto extends Mock implements EncryptedReasonCrypto {}

void main() {
  setUpAll(() => registerFallbackValue(Uint8List(0)));

  for (final scenario in [
    'shared',
    'slow-grant',
    'unreadable-grant',
    'forged-reason',
    'fresh-resolution',
    'overlapping-resolutions',
    'lock-during-decrypt',
    'failed-vault',
    'timed-reads',
    'paged-http',
  ]) {
    test(
      'Inbox shares encrypted reads with independent key lifetime: $scenario',
      () async {
        final messagePrivateBytes = List<int>.generate(
          32,
          (index) => index + 1,
        );
        const fingerprint = 'authenticated-message-key-fingerprint';

        final reason = EncryptedReason(
          descriptor: {
            'protocolVersion': 2,
            'purpose': 'encryptedReason',
            'scope': {
              'organizationId': 'org-1',
              'vaultId': 'v-1',
              'entryId': 'e-1',
              'grantOrRequestId': 'g-1',
              'agentId': 'a-1',
              'memberId': null,
            },
            'resourceRevision': '1',
            'keyVersion': 1,
            'memberKeyGeneration': 1,
            'binding': {
              'recipientKeyVersion': 1,
              'recipientKeyFingerprint': fingerprint,
              'requestedMethods': 1,
            },
          },
          encodedSuitePayload: 'payload',
          wrappedReasonDek: const {},
          agentSignature: 'signature',
        );
        final encryptedReason = <String, dynamic>{
          'descriptor': reason.descriptor,
          'encodedSuitePayload': reason.encodedSuitePayload,
          'wrappedReasonDek': reason.wrappedReasonDek,
          'agentSignature': reason.agentSignature,
        };
        final agentSigningKey = SigningKeyPublication(
          signatureSuiteId: SignatureSuiteIds.ed25519,
          keyKind: SigningKeyKinds.agentSigning,
          keyVersion: 1,
          publicKey: base64UrlEncode(
            List<int>.filled(32, 9),
          ).replaceAll('=', ''),
        );
        registerFallbackValue(reason);
        registerFallbackValue(agentSigningKey);
        final grants = List.generate(
          8,
          (i) => GrantModel(
            id: 'g-$i',
            vaultId: scenario == 'failed-vault' && i == 7 ? 'v-2' : 'v-1',
            agentId: 'a-1',
            status: 'active',
            type: GrantScope.granular,
            createdAt: '2026-08-07T10:00:00Z',
            entryId: 'e-1',
            methods: 'get',
            agentSigningKey: agentSigningKey,
            encryptedReason: {
              ...encryptedReason,
              'descriptor': {
                ...reason.descriptor,
                'scope': {
                  ...reason.descriptor['scope'] as Map<String, dynamic>,
                  'grantOrRequestId': 'g-$i',
                  'vaultId': scenario == 'failed-vault' && i == 7
                      ? 'v-2'
                      : 'v-1',
                  if (scenario == 'forged-reason' && i == 0)
                    'entryId': 'forged-entry',
                },
              },
            },
          ),
        );
        final vaults = _Vaults();
        final keys = _Keys();
        final reasonCrypto = _ReasonCrypto();
        final remote = _Remote();
        final index = _Index();
        final session = VaultSessionStore()
          ..setMemberPrivateKey(
            testSessionMemberKeyFrom(Uint8List(32), organizationId: 'org-1'),
          );
        addTearDown(session.clear);
        final temporaryBuffers = <Uint8List>[];
        final decryptGate = Completer<void>();
        final temporaryKeys = <core.SecretKeyHandle>[];
        Uint8List fresh(Uint8List value) {
          final copy = Uint8List.fromList(value);
          temporaryBuffers.add(copy);
          return copy;
        }

        core.SecretKeyHandle freshKey(core.SecretKeyHandle key) {
          temporaryKeys.add(key);
          return key;
        }

        final plaintext = Uint8List.fromList(
          utf8.encode('{"reason":"Deploy release"}'),
        );

        when(() => vaults.getEncryptedVault(any())).thenAnswer((call) async {
          if (scenario == 'timed-reads') {
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
          if (scenario == 'failed-vault' &&
              call.positionalArguments.single == 'v-1') {
            throw StateError('Synthetic unavailable context');
          }
          return <String, dynamic>{
            'organizationId': 'org-1',
            'memberVaultKey': <String, dynamic>{'wrappedVaultKey': const {}},
            'vaultAgentMessagePublicKey': {'keyVersion': 1},
            'vaultAgentMessageKeySuiteId': 'palladin-xwing-v1',
            'vaultPrivateKeys': <Map<String, dynamic>>[
              {
                'descriptor': {
                  'purpose': 'vaultAgentMessagePrivateKey',
                  'keyVersion': 1,
                },
              },
            ],
          };
        });
        when(
          () => keys.openMemberVaultKey(
            any(),
            any(),
            expectedOrganizationId: any(named: 'expectedOrganizationId'),
            expectedVaultId: any(named: 'expectedVaultId'),
            memberKeyVersion: any(named: 'memberKeyVersion'),
          ),
        ).thenAnswer((_) async => freshKey(testVaultKey(7)));
        when(
          () => keys.openCanonicalAgentMessagePrivateKey(
            any(),
            any(),
            organizationId: any(named: 'organizationId'),
            vaultId: any(named: 'vaultId'),
            expectedKeyVersion: 1,
          ),
        ).thenAnswer(
          (_) async => freshKey(
            testKeyFrom('vault-agent-message-private-key', messagePrivateBytes),
          ),
        );
        when(
          () => reasonCrypto.verifyAndOpenKey(
            reason: any(named: 'reason'),
            messageKeySuite: WrapperSuite.xwingV1,
            agentSigningKey: any(named: 'agentSigningKey'),
            recipientPrivateKey: any(named: 'recipientPrivateKey'),
          ),
        ).thenAnswer((_) async {
          if (scenario == 'lock-during-decrypt') await decryptGate.future;
          return freshKey(testKeyFrom('reason-key', List.filled(32, 8)));
        });
        when(
          () => reasonCrypto.decrypt(
            reason: any(named: 'reason'),
            messageKeySuite: WrapperSuite.xwingV1,
            reasonKey: any(named: 'reasonKey'),
          ),
        ).thenAnswer((_) async => fresh(plaintext));

        final delayedGrant = Completer<GrantModel>();
        when(() => remote.getGrant(any(), any())).thenAnswer((call) async {
          final id = call.positionalArguments[1];
          if (id == 'g-0') {
            if (scenario == 'slow-grant') return delayedGrant.future;
            if (scenario == 'unreadable-grant') {
              throw StateError('Synthetic unavailable grant');
            }
          }
          return grants.firstWhere((grant) => grant.id == id);
        });
        when(() => index.waitForCurrent(any())).thenAnswer((_) async {});
        when(() => index.entries(any())).thenReturn([]);
        final requests = <String, int>{};
        GrantsRemoteDatasource grantSource = remote;
        VaultRemoteDatasource vaultSource = vaults;
        if (scenario == 'paged-http') {
          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          final dio = Dio(
            BaseOptions(
              baseUrl: 'http://${server.address.address}:${server.port}',
            ),
          );
          addTearDown(() async {
            dio.close(force: true);
            await server.close(force: true);
          });
          server.listen((request) async {
            final path = request.uri.path;
            final page = request.uri.queryParameters['afterId'];
            final target = page == null ? path : '$path?afterId=$page';
            requests[target] = (requests[target] ?? 0) + 1;
            Object? body;
            if (path == '/api/vaults/v-1') {
              body = await vaults.getEncryptedVault('v-1');
            } else if (path.startsWith('/api/vaults/v-1/grants/')) {
              final grant = grants.firstWhere(
                (grant) => grant.id == request.uri.pathSegments.last,
              );
              body = {
                'id': grant.id,
                'vaultId': grant.vaultId,
                'agentId': grant.agentId,
                'status': 'active',
                'type': 'granular',
                'createdAt': grant.createdAt,
                'entryId': grant.entryId,
                'methods': grant.methods,
                'encryptedReason': grant.encryptedReason,
                'agentSigningKey': agentSigningKey.toJson(),
              };
            } else {
              request.response.statusCode = 404;
            }
            request.response.headers.contentType = ContentType.json;
            request.response.write(jsonEncode(body));
            await request.response.close();
          });
          grantSource = GrantsRemoteDatasource(dio);
          vaultSource = VaultRemoteDatasource(dio, opaqueAssetDio: dio);
        }
        final repository = GrantsRepositoryImpl(
          grantSource,
          vaultSessionStore: session,
          reasonResolver: LocalGrantReasonResolver(
            vaults: vaultSource,
            keys: keys,
            reasonCrypto: reasonCrypto,
            messageKeyFingerprint: (_, _) async => fingerprint,
          ),
        );
        final published = <String, InboxNotification>{};
        Future<List<InboxNotification>> resolve() =>
            NotificationPresentationResolver(
              index: index,
              grants: repository,
            ).resolve(
              onResolved: (item) => published[item.id] = item,
              items: [
                for (final grant in grants)
                  InboxNotification(
                    id: grant.id,
                    type: 'grant_approved',
                    category: NotificationCategory.update,
                    titleKey: '',
                    actionState: NotificationActionState.none,
                    occurredAt: DateTime(2026),
                    metadata: {
                      'vaultId': grant.vaultId,
                      'grantId': grant.id,
                      'agentId': 'a-1',
                    },
                  ),
              ],
              unlocked: true,
              activeAccountId: 'account',
              activeOrganizationId: 'org-1',
              activeVaults: [
                for (final vaultId in ['v-1', 'v-2'])
                  VaultEntity(
                    id: vaultId,
                    name: 'Vault',
                    grantMode: GrantMode.granular,
                    createdAt: DateTime(2026),
                    updatedAt: DateTime(2026),
                    entryCount: 1,
                    activeGrantCount: 8,
                    memberCount: 1,
                  ),
              ],
            );
        List<InboxNotification>? timedResult;
        if (scenario == 'timed-reads') {
          fakeAsync((clock) {
            Duration? completedAt;
            resolve().then((value) {
              timedResult = value;
              completedAt = clock.elapsed;
            });
            clock.elapse(const Duration(seconds: 1));
            expect(completedAt, const Duration(milliseconds: 100));
          });
        }
        final completed = timedResult;
        final resolving = completed == null
            ? resolve()
            : Future.value(completed);
        if (scenario == 'slow-grant') {
          await Future<void>.delayed(Duration.zero);
          expect(
            published.values.where((item) => item.metadata['reason'] != null),
            hasLength(7),
          );
          delayedGrant.complete(grants.first);
        }
        if (scenario == 'lock-during-decrypt') {
          await Future<void>.delayed(Duration.zero);
          session.clear();
          decryptGate.complete();
        }
        final overlapping = scenario == 'overlapping-resolutions'
            ? resolve()
            : null;
        final result = await resolving;
        final rejected =
            scenario == 'unreadable-grant' || scenario == 'forged-reason';
        final locked = scenario == 'lock-during-decrypt';
        final failedVault = scenario == 'failed-vault';
        final opens = failedVault
            ? 1
            : locked
            ? 4
            : rejected
            ? 7
            : 8;
        expect(
          result.map((item) => item.metadata['reason']),
          failedVault
              ? [...List.filled(7, null), 'Deploy release']
              : locked
              ? List.filled(8, null)
              : [
                  if (rejected) null else 'Deploy release',
                  ...List.filled(7, 'Deploy release'),
                ],
        );
        var passes = 1;
        if (scenario == 'fresh-resolution' || overlapping != null) {
          final again = await (overlapping ?? resolve());
          expect(
            again.map((item) => item.metadata['reason']),
            List.filled(8, 'Deploy release'),
          );
          passes++;
        }
        expect(
          temporaryBuffers.length + temporaryKeys.length,
          opens * 4 * passes,
        );
        expect(
          temporaryBuffers.every((buffer) => buffer.every((byte) => byte == 0)),
          true,
        );
        expect(temporaryKeys.every((key) => key.isDisposed), true);
        verify(
          () => keys.openMemberVaultKey(
            any(),
            any(),
            expectedOrganizationId: any(named: 'expectedOrganizationId'),
            expectedVaultId: any(named: 'expectedVaultId'),
            memberKeyVersion: any(named: 'memberKeyVersion'),
          ),
        ).called(opens * passes);
        if (scenario == 'paged-http') {
          expect(requests, {
            for (var i = 0; i < 8; i++) '/api/vaults/v-1/grants/g-$i': 1,
            '/api/vaults/v-1': 1,
          });
        } else {
          verify(
            () => remote.getGrant(any(), any()),
          ).called((locked ? 4 : 8) * passes);
          verify(
            () => vaults.getEncryptedVault(any()),
          ).called(failedVault ? 2 : passes);
        }
      },
    );
  }
}
