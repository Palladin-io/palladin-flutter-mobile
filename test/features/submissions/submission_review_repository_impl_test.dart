import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/crypto/member_key_authority.dart';
import 'package:mobile_palladin/core/crypto/vault_session_store.dart';
import 'package:mobile_palladin/features/agents/data/datasources/agents_remote_data_source.dart';
import 'package:mobile_palladin/features/autofill/data/autofill_mutation_notifier.dart';
import 'package:mobile_palladin/features/grants/data/datasources/grants_remote_datasource.dart';
import 'package:mobile_palladin/features/submissions/data/datasources/submission_remote_datasource.dart';
import 'package:mobile_palladin/features/submissions/data/repositories/submission_review_repository_impl.dart';
import 'package:mobile_palladin/features/submissions/domain/entities/submission_review.dart';
import 'package:mobile_palladin/features/vault/data/datasources/entry_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/datasources/vault_remote_datasource.dart';
import 'package:mobile_palladin/features/vault/data/services/canonical_entry_detail_service.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_v2_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/member_sync_service.dart';
import 'package:mobile_palladin/features/vault/data/services/member_sync_session_authority_provider.dart';
import 'package:mobile_palladin/features/vault/data/services/vault_crypto_service.dart';
import 'package:mobile_palladin/features/vault/data/services/new_entry_field_access.dart';
import 'package:mobile_palladin/features/vault/domain/entities/agent_visibility_policy.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/domain/entities/member_index_entry.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_plaintext.dart'
    hide AgentFieldAccess;
import 'package:mocktail/mocktail.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:palladin_crypto/test_vectors.dart' as vectors;

const _organizationId = '0a0a0a0a-0a0a-4a0a-8a0a-0a0a0a0a0a0a';
const _memberId = 'dddddddd-eeee-4fff-8000-111111111111';
const _agentId = '0b0b0b0b-0b0b-4b0b-8b0b-0b0b0b0b0b0b';
const _otherAgentId = '0c0c0c0c-0c0c-4c0c-8c0c-0c0c0c0c0c0c';
const _submissionId = '0d0d0d0d-0d0d-4d0d-8d0d-0d0d0d0d0d0d';
const _suite = 'palladin-xwing-v1';
const _updateId = '0e0e0e0e-1111-4e0e-8e0e-0e0e0e0e0e0e';
const _vaultId = '0a0b0c0d-0000-4000-8000-000000000001';
const _entryId = '0a0b0c0d-0000-4000-8000-000000000002';

CanonicalEntrySnapshot _snapshot({required String revision, String? entryId}) =>
    CanonicalEntrySnapshot(
      entry: {
        'organizationId': _organizationId,
        'vaultId': _vaultId,
        'id': entryId ?? _entryId,
        'currentRevision': revision,
      },
      payload: {
        'username': 'alice',
        'password': 'old-password',
        'url': 'https://login.example.com',
        'notes': null,
        'fields': <Map<String, dynamic>>[],
      },
      secret: {
        'entryType': 1,
        'memberLabel': 'Example',
        'description': null,
        'iconReference': null,
        'agentVisibilityPolicy': {
          'discoverable': true,
          'fields': {'agentLabel': 'discovery'},
        },
      },
    );

void main() {
  late core.SecretKeyHandle memberKey;
  late Map<String, dynamic> keySet;
  late Map<String, dynamic> built;
  late Map<String, dynamic> builtUpdate;
  late _Remote remote;
  late VaultSessionStore keys;
  late String tokenOrganization;
  late SubmissionReviewRepositoryImpl repository;
  late _Canonical canonical;

  setUpAll(() {
    final member = core.generateMemberKeyPair(suiteId: _suite);
    memberKey = member.takePrivateKey();
    MemberKeyAuthority.bind(
      memberKey,
      organizationId: _organizationId,
      keyVersion: 1,
    );
    final recipient = {
      'memberId': _memberId,
      'memberKeyVersion': 1,
      'memberKeySuiteId': _suite,
      'hasWrap': false,
      'memberPublicKey': _b64(member.publicKey),
      'memberKeyFingerprint': _b64(
        core.keyWrapperFingerprint(
          suiteId: _suite,
          keyKind: 5,
          publicKey: member.publicKey,
        ),
      ),
    };
    keySet = Map<String, dynamic>.from(
      jsonDecode(
            core.buildFirstApproverKeySet(
              inputJson: jsonEncode({
                'kind': 'bootstrap',
                'organizationId': _organizationId,
                'memberId': _memberId,
                'memberKeySuiteId': _suite,
                'challenge': {
                  'issuedAt': '2026-12-11T10:00:00Z',
                  'approverSetRevision': '1',
                  'approvers': [recipient],
                },
              }),
              memberPrivateKey: memberKey,
            ),
          )
          as Map,
    );
    built = Map<String, dynamic>.from(
      jsonDecode(
            vectors.buildTestAgentSubmission(
              identityJson: jsonEncode({
                'organizationId': _organizationId,
                'submissionId': _submissionId,
                'agentId': _agentId,
                'submissionKind': 1,
                'entryType': 1,
                'target': {'kind': 'new'},
              }),
              approverManifestJson: jsonEncode(keySet['manifest']),
              contentJson: jsonEncode({
                'username': 'alice',
                'password': 'synthetic-password',
                'url': 'https://login.example.com/sign-in',
              }),
              label: 'Example',
              agentAccessEpoch: 1,
            ),
          )
          as Map,
    );
  });

  setUpAll(() {
    builtUpdate = Map<String, dynamic>.from(
      jsonDecode(
            vectors.buildTestAgentSubmission(
              identityJson: jsonEncode({
                'organizationId': _organizationId,
                'submissionId': _updateId,
                'agentId': _agentId,
                'submissionKind': 2,
                'entryType': 1,
                'target': {
                  'kind': 'update',
                  'vaultId': _vaultId,
                  'entryId': _entryId,
                  'expectedEntryRevision': '3',
                },
              }),
              approverManifestJson: jsonEncode(keySet['manifest']),
              contentJson: jsonEncode({'password': 'rotated-password'}),
              agentAccessEpoch: 1,
            ),
          )
          as Map,
    );
  });

  setUp(() {
    tokenOrganization = _organizationId;
    keys = VaultSessionStore();
    remote = _Remote(
      pending: [
        {
          'submissionId': _submissionId,
          'agentId': _agentId,
          'agentName': 'Codex',
          'submissionKind': 1,
          'entryType': 1,
          'createdAt': '2026-12-11T10:00:00Z',
          'target': {'kind': 'new'},
        },
      ],
      detailBody: {
        'submission': built['submission'],
        'agentSigningKey': built['agentSigningKey'],
      },
      approverKeysBody: {
        'status': 'ready',
        'manifest': keySet['manifest'],
        'myWraps': keySet['wraps'],
      },
    );
    final agents = _Agents();
    when(() => agents.getAgent(any())).thenThrow(Exception('offline'));
    repository = SubmissionReviewRepositoryImpl(
      remote: remote,
      sessionAuthority: MemberSyncSessionAuthorityProvider.independent(
        readClaims: () async => MemberSyncSessionAuthority(
          principalId: _memberId,
          organizationId: tokenOrganization,
          organizationMembershipGeneration: '1',
          offlinePolicy: 'disabled',
          offlinePolicyVersion: 1,
        ),
        sessionRevision: () => 1,
      ),
      keys: keys,
      agents: agents,
      grants: _Grants(),
      vaults: _Vaults(),
      entries: _Entries(),
      vaultCrypto: VaultCryptoService(),
      entryCrypto: const EntryV2CryptoService(),
      canonical: canonical = _Canonical(),
      index: _Index(),
      autoFill: _AutoFill(),
    );
  });

  test('opens a pending submission with independent bindings', () async {
    final review = await repository.open(
      _submissionId,
      memberPrivateKey: memberKey,
    );
    expect(review.agentId, _agentId);
    expect(review.agentName, 'Codex');
    expect(review.kind, SubmissionKind.newEntry);
    expect(review.entryType, SubmissionEntryType.credential);
    expect(review.username, 'alice');
    expect(review.password, 'synthetic-password');
    expect(review.label, 'Example');
    expect(review.canCreate, isTrue);
  });

  test('refuses a submission attributed to another Agent', () async {
    remote.pending.first['agentId'] = _otherAgentId;
    await expectLater(
      repository.open(_submissionId, memberPrivateKey: memberKey),
      _throwsKind(SubmissionErrorKind.unverified),
    );
  });

  test('a submission missing from the pending list is decided', () async {
    remote.pending.clear();
    await expectLater(
      repository.open(_submissionId, memberPrivateKey: memberKey),
      _throwsKind(SubmissionErrorKind.decided),
    );
  });

  test('the token organization must match the Member key', () async {
    tokenOrganization = '0e0e0e0e-0e0e-4e0e-8e0e-0e0e0e0e0e0e';
    await expectLater(
      repository.open(_submissionId, memberPrivateKey: memberKey),
      _throwsKind(SubmissionErrorKind.locked),
    );
  });

  test('approver keys that are not ready refuse to open', () async {
    remote.approverKeysBody = {'status': 'absent'};
    await expectLater(
      repository.open(_submissionId, memberPrivateKey: memberKey),
      _throwsKind(SubmissionErrorKind.approverKeysUnavailable),
    );
  });

  test('lock during an open never returns plaintext', () async {
    remote.detailGate = Completer<void>();
    final opening = repository.open(_submissionId, memberPrivateKey: memberKey);
    await Future<void>.delayed(Duration.zero);
    repository.clear();
    remote.detailGate!.complete();
    await expectLater(opening, _throwsKind(SubmissionErrorKind.locked));
  });

  test('a decision during an open never revives the case', () async {
    remote.detailGate = Completer<void>();
    final opening = repository.open(_submissionId, memberPrivateKey: memberKey);
    await Future<void>.delayed(Duration.zero);
    await repository.deny(_submissionId);
    remote.detailGate!.complete();
    await expectLater(opening, _throwsKind(SubmissionErrorKind.decided));
    expect(remote.denied, [_submissionId]);
  });

  group('approve as update', () {
    setUp(() {
      remote.pending.add({'submissionId': _updateId, 'agentId': _agentId});
      remote.extraDetails[_updateId] = {
        'submission': builtUpdate['submission'],
        'agentSigningKey': builtUpdate['agentSigningKey'],
      };
    });

    test(
      'commits the merged revision through the submission endpoint',
      () async {
        canonical.snapshot = _snapshot(revision: '3');
        remote.decision = 200;
        final approval = await repository.approveUpdate(
          _updateId,
          grantAgent: false,
          memberPrivateKey: memberKey,
        );
        expect(approval.entryId, _entryId);
        expect(canonical.content!['password'], 'rotated-password');
        expect(canonical.content!['username'], 'alice');
        final body = remote.decisions.single;
        expect(body['submissionId'], _updateId);
        expect(body['entry'], containsPair('vaultId', _vaultId));
        expect(body['entry'], containsPair('entryId', _entryId));
        expect(body.containsKey('grant'), isFalse);
        expect(canonical.snapshot!.entry, isEmpty, reason: 'snapshot wiped');
      },
    );

    test('refuses a moved target before sealing', () async {
      canonical.snapshot = _snapshot(revision: '4');
      await expectLater(
        repository.approveUpdate(
          _updateId,
          grantAgent: false,
          memberPrivateKey: memberKey,
        ),
        _throwsKind(SubmissionErrorKind.staleTarget),
      );
      expect(canonical.content, isNull);
      expect(remote.decisions, isEmpty);
    });

    test('refuses an Entry response outside the signed target', () async {
      canonical.snapshot = _snapshot(revision: '3', entryId: _otherAgentId);
      await expectLater(
        repository.approveUpdate(
          _updateId,
          grantAgent: false,
          memberPrivateKey: memberKey,
        ),
        _throwsKind(SubmissionErrorKind.unverified),
      );
      expect(remote.decisions, isEmpty);
    });

    for (final (code, kind) in [
      ('stale-target-revision', SubmissionErrorKind.staleTarget),
      ('submission-already-decided', SubmissionErrorKind.decided),
      ('approver-key-rotated', SubmissionErrorKind.decided),
      ('agent-already-has-access', SubmissionErrorKind.agentHasAccess),
    ]) {
      test('maps the 409 code $code', () async {
        canonical.snapshot = _snapshot(revision: '3');
        remote.decision = 409;
        remote.conflictCode = code;
        await expectLater(
          repository.approveUpdate(
            _updateId,
            grantAgent: false,
            memberPrivateKey: memberKey,
          ),
          _throwsKind(kind),
        );
      });
    }
  });

  test('a decision during the label read drops its labels', () async {
    remote.detailGate = Completer<void>();
    final reading = repository.cardLabels([
      _submissionId,
    ], memberPrivateKey: memberKey);
    await Future<void>.delayed(Duration.zero);
    await repository.deny(_submissionId);
    remote.detailGate!.complete();
    expect(await reading, isEmpty);
  });

  test('one unreadable submission does not hide the others', () async {
    remote.pending.add({
      'submissionId': '0f0f0f0f-0f0f-4f0f-8f0f-0f0f0f0f0f0f',
      'agentId': _agentId,
    });
    final labels = await repository.cardLabels([
      '0f0f0f0f-0f0f-4f0f-8f0f-0f0f0f0f0f0f',
      _submissionId,
    ], memberPrivateKey: memberKey);
    expect(labels[_submissionId]?.host, 'login.example.com');
    expect(labels['0f0f0f0f-0f0f-4f0f-8f0f-0f0f0f0f0f0f']?.host, isNull);
  });
}

Matcher _throwsKind(SubmissionErrorKind kind) => throwsA(
  isA<SubmissionException>().having((error) => error.kind, 'kind', kind),
);

String _b64(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');

class _Remote extends SubmissionRemoteDatasource {
  _Remote({
    required this.pending,
    required this.detailBody,
    required this.approverKeysBody,
  }) : super(Dio());

  final List<Map<String, dynamic>> pending;
  final Map<String, dynamic> detailBody;
  Map<String, dynamic> approverKeysBody;
  Completer<void>? detailGate;
  final denied = <String>[];
  final extraDetails = <String, Map<String, dynamic>>{};
  final decisions = <Map<String, dynamic>>[];
  int decision = 200;
  String? conflictCode;

  @override
  Future<Response<Map<String, dynamic>>> approveUpdate(
    String submissionId,
    Map<String, dynamic> body,
  ) async {
    decisions.add(body);
    return Response(
      requestOptions: RequestOptions(),
      statusCode: decision,
      data: decision == 409 ? {'code': conflictCode} : {},
    );
  }

  @override
  Future<List<Map<String, dynamic>>> list(SubmissionListState state) async =>
      state == SubmissionListState.pending
      ? [for (final item in pending) Map.of(item)]
      : const [];

  @override
  Future<Map<String, dynamic>> detail(String submissionId) async {
    await detailGate?.future;
    if (extraDetails[submissionId] case final extra?) return extra;
    // Another submission id returns a copy the core must refuse.
    return submissionId == _submissionId
        ? detailBody
        : {
            ...detailBody,
            'submission': {...detailBody['submission'] as Map},
          };
  }

  @override
  Future<Map<String, dynamic>> approverKeys() async => approverKeysBody;

  @override
  Future<void> deny(String submissionId) async => denied.add(submissionId);
}

class _Agents extends Mock implements AgentsRemoteDataSource {}

class _Grants extends Mock implements GrantsRemoteDatasource {}

class _Vaults extends Mock implements VaultRemoteDatasource {}

class _Entries extends Mock implements EntryRemoteDatasource {}

/// Stands in for the canonical update pipeline: hands the merged content to
/// the committer like the real service and reports a 409 as a conflict.
class _Canonical extends Mock implements CanonicalEntryDetailService {
  CanonicalEntrySnapshot? snapshot;
  Map<String, dynamic>? content;

  @override
  Future<CanonicalEntrySnapshot> reveal({
    required EntryEntity expected,
    required core.SecretKeyHandle memberPrivateKey,
  }) async => snapshot!;

  @override
  Future<EntryEntity> update({
    required CanonicalEntrySnapshot snapshot,
    required EntryEntity expected,
    required String label,
    required String description,
    required String icon,
    String? color,
    required EntryType type,
    required Map<String, dynamic> content,
    required core.SecretKeyHandle memberPrivateKey,
    AgentVisibilityPolicy? agentVisibilityPolicy,
    String? agentLabel,
    bool useContentUrlDomain = false,
    CanonicalUpdateCommitter? commit,
  }) async {
    expect(useContentUrlDomain, isTrue);
    this.content = content;
    final response = await commit!(
      CanonicalPreparedUpdate(
        body: {'baseRevision': snapshot.entry['currentRevision']},
        secret: _keySecret(),
        organizationId: _organizationId,
        revision: 4,
        memberKeyGeneration: 1,
      ),
    );
    if (response.statusCode == 409) {
      throw const CanonicalEntryDetailException(
        CanonicalEntryDetailError.conflict,
      );
    }
    return expected;
  }
}

MemberSecret _keySecret() {
  const content = KeySecretContent(value: 'v', notes: null, customFields: []);
  return MemberSecret(
    entryType: VaultEntryType.key,
    memberLabel: 'Example',
    agentLabel: 'Example',
    description: null,
    icon: null,
    color: null,
    discoverable: true,
    content: content,
    agentFieldAccess: newEntryFieldAccess(VaultEntryType.key, content),
  );
}

class _AutoFill extends Mock implements AutoFillMutationNotifier {}

class _Index implements MemberIndexReader {
  @override
  Future<void> waitForCurrent(String vaultId) async {}

  @override
  List<MemberIndexEntry> entries(String vaultId) => const [];
}
