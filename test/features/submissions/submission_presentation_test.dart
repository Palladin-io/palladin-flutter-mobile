import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/notifications/domain/entities/inbox_notification.dart';
import 'package:mobile_palladin/features/public_asset_catalog/domain/services/website_icon_service.dart';
import 'package:mobile_palladin/features/submissions/domain/entities/submission_review.dart';
import 'package:mobile_palladin/features/submissions/presentation/cubit/submission_review_cubit.dart';
import 'package:mobile_palladin/features/submissions/presentation/cubit/submissions_cubit.dart';
import 'package:mobile_palladin/features/submissions/presentation/submission_inbox_presentation.dart';
import 'package:mobile_palladin/features/vault/data/services/member_sync_service.dart';
import 'package:mobile_palladin/features/vault/domain/entities/member_index_entry.dart';
import 'package:mocktail/mocktail.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:palladin_crypto/test_vectors.dart' as vectors;

import 'support/fake_submission_repository.dart';

final _created = DateTime.utc(2026, 12, 11);

SubmissionListItem _item(String id) => SubmissionListItem(
  submissionId: id,
  agentId: 'agent-1',
  agentName: 'Codex',
  kind: SubmissionKind.newEntry,
  entryType: SubmissionEntryType.credential,
  createdAt: _created,
);

SubmissionReview _review(String id) => SubmissionReview(
  submissionId: id,
  agentId: 'agent-1',
  agentName: 'Codex',
  kind: SubmissionKind.newEntry,
  entryType: SubmissionEntryType.credential,
  createdAt: _created,
  canCreate: true,
  replacesSecret: false,
  username: 'alice',
  password: 'synthetic',
);

SubmissionCardLabels _labels(String host) =>
    SubmissionCardLabels(entryLabel: 'Entry of $host', host: host);

InboxNotification _row(String submissionId) => InboxNotification(
  id: 'n-$submissionId',
  subjectId: submissionId,
  type: 'submission_pending',
  titleKey: 'notification.submission_pending.title',
  category: NotificationCategory.actionRequired,
  actionState: NotificationActionState.pending,
  occurredAt: _created,
  metadata: {'submissionId': submissionId},
);

void main() {
  late core.SecretKeyHandle key;

  setUp(() {
    key = vectors.importKeyBytes(
      kindName: 'member-private-key',
      bytes: List.filled(32, 1),
    );
  });

  group('Inbox submission row', () {
    test('resolves Agent, kind, type, Entry and host from the lists', () {
      final row = withSubmissionPresentation(
        _row('s1'),
        SubmissionsState(
          loaded: true,
          pending: {'s1': _item('s1')},
          labels: const {
            's1': SubmissionCardLabels(
              entryLabel: 'Example',
              host: 'example.com',
            ),
          },
          siteIcons: const {'example.com': 'public-asset:a|1|u'},
        ),
      );
      expect(row.isOpenAction, isTrue);
      expect(row.metadata['agentName'], 'Codex');
      expect(row.metadata['submissionKind'], 'new');
      expect(row.metadata['submissionEntryType'], 'credential');
      expect(row.metadata['submissionSite'], 'example.com');
      expect(row.metadata['entryLabel'], 'Example');
    });

    test('a case decided elsewhere loses its actions and stays hidden', () {
      final row = withSubmissionPresentation(
        _row('s1'),
        const SubmissionsState(loaded: true),
      );
      expect(row.isOpenAction, isFalse);
      expect(row.isCollapsedPending, isTrue);
    });

    test('a trashed submission offers Restore in History', () {
      final row = withSubmissionPresentation(
        _row('s1').copyWith(actionState: NotificationActionState.resolved),
        SubmissionsState(loaded: true, trashed: {'s1': _item('s1')}),
      );
      expect(row.isTrashedSubmission, isTrue);
      expect(row.isCollapsedPending, isFalse);
      expect(row.isOpenAction, isFalse);
    });

    InboxNotification decided(String type) => InboxNotification(
      id: 'n-s1',
      subjectId: 's1',
      type: type,
      titleKey: '',
      category: NotificationCategory.update,
      actionState: NotificationActionState.none,
      occurredAt: _created,
      metadata: const {'submissionId': 's1', 'agentId': 'agent-1'},
    );

    test('only a denied submission still in the trash offers Restore', () {
      final trashed = SubmissionsState(
        loaded: true,
        trashed: {'s1': _item('s1')},
        labels: {'s1': _labels('example.com')},
      );
      final denied = withSubmissionPresentation(
        decided('submission_denied'),
        trashed,
      );
      expect(denied.isTrashedSubmission, isTrue);
      expect(denied.metadata['entryLabel'], 'Entry of example.com');
      final approved = decided('submission_approved');
      expect(
        withSubmissionPresentation(approved, trashed).isTrashedSubmission,
        isFalse,
      );
      expect(
        withSubmissionPresentation(
          decided('submission_denied'),
          const SubmissionsState(loaded: true),
        ).isTrashedSubmission,
        isFalse,
      );
    });

    test('an update names and links only an Entry of the local index', () {
      InboxNotification present(
        String? label, {
        Map<String, String> vaultNames = const {'v1': 'Work'},
      }) => withSubmissionPresentation(
        _row('s1'),
        SubmissionsState(
          loaded: true,
          pending: {'s1': _item('s1')},
          labels: {
            's1': SubmissionCardLabels(
              entryLabel: label,
              target: SubmissionTargetEntry(
                entryId: 'e1',
                vaultId: 'v1',
                label: label,
              ),
            ),
          },
        ),
        vaultNames: vaultNames,
      );
      final known = present('GitHub');
      expect(known.metadata['vaultName'], 'Work');
      expect(known.entryId, 'e1');
      expect(present(null).entryId, isNull);

      final revoked = present('GitHub', vaultNames: const {});
      expect(revoked.metadata, isNot(contains('entryLabel')));
      expect(revoked.vaultId, isNull);
      expect(revoked.entryId, isNull);
    });

    test('before the lists load a pending row keeps its actions', () {
      final row = withSubmissionPresentation(
        _row('s1'),
        const SubmissionsState(),
      );
      expect(row.isOpenAction, isTrue);
    });
  });

  group('SubmissionsCubit', () {
    test(
      'lock drops plaintext-derived hosts and clears the repository',
      () async {
        final repository = FakeSubmissionRepository(
          pending: [_item('s1')],
          labels: {'s1': _labels('example.com')},
        );
        final icons = _Icons();
        when(() => icons.ensureOne(any())).thenAnswer((_) async => null);
        final cubit = SubmissionsCubit(repository: repository, icons: icons);
        await cubit.refresh(memberPrivateKey: key);
        expect(cubit.state.labels['s1']?.host, 'example.com');
        cubit.lock();
        expect(cubit.state.labels, isEmpty);
        expect(cubit.state.pending.keys, ['s1']);
        expect(repository.clears, 1);
        await cubit.close();
      },
    );

    test('a decision during the label read keeps the host away', () async {
      final repository = FakeSubmissionRepository(
        pending: [_item('s1'), _item('s2')],
        labels: {'s1': _labels('one.example'), 's2': _labels('two.example')},
      )..labelsGate = Completer<void>();
      final icons = _Icons();
      when(() => icons.ensureOne(any())).thenAnswer((_) async => null);
      final cubit = SubmissionsCubit(repository: repository, icons: icons);
      final refreshing = cubit.refresh(memberPrivateKey: key);
      await Future<void>.delayed(Duration.zero);
      cubit.removePending('s1');
      repository.labelsGate!.complete();
      await refreshing;
      expect(cubit.state.labels.keys, ['s2']);
      verifyNever(() => icons.ensureOne('one.example'));
      await cubit.close();
    });

    test('a key swap drops hosts and fences a late label read', () async {
      final repository = FakeSubmissionRepository(
        pending: [_item('s1')],
        labels: {'s1': _labels('one.example')},
      );
      final icons = _Icons();
      when(() => icons.ensureOne(any())).thenAnswer((_) async => null);
      final cubit = SubmissionsCubit(repository: repository, icons: icons);
      cubit.sessionReplaced('account-a');
      await cubit.refresh(memberPrivateKey: key);
      expect(cubit.state.labels, isNotEmpty);

      repository.labelsGate = Completer<void>();
      repository.labels = {
        's1': _labels('one.example'),
        's2': _labels('two.example'),
      };
      repository.pending = [_item('s1'), _item('s2')];
      final late = cubit.refresh(memberPrivateKey: key);
      await Future<void>.delayed(Duration.zero);
      cubit.sessionReplaced('account-a');
      expect(cubit.state.labels, isEmpty);
      expect(cubit.state.pending, isNotEmpty);
      repository.labelsGate!.complete();
      await late;
      expect(cubit.state.labels, isEmpty);

      cubit.sessionReplaced('account-b');
      expect(cubit.state.pending, isEmpty);
      expect(cubit.state.loaded, isFalse);
      await cubit.close();
    });

    test('a denied submission keeps its labels until lock', () async {
      final repository = FakeSubmissionRepository(
        trashed: [_item('s1')],
        labels: {'s1': _labels('one.example')},
      );
      final icons = _Icons();
      when(() => icons.ensureOne(any())).thenAnswer((_) async => null);
      final cubit = SubmissionsCubit(repository: repository, icons: icons);
      await cubit.refresh(memberPrivateKey: key);
      expect(cubit.state.labels.keys, ['s1']);
      cubit.lock();
      expect(cubit.state.labels, isEmpty);
      await cubit.close();
    });

    test('lost permission removes every submission', () async {
      final repository = FakeSubmissionRepository(pending: [_item('s1')]);
      final cubit = SubmissionsCubit(repository: repository, icons: _Icons());
      await cubit.refresh();
      cubit.reset();
      expect(cubit.state.pending, isEmpty);
      expect(cubit.state.loaded, isFalse);
      await cubit.close();
    });
  });

  group('SubmissionReviewCubit', () {
    late FakeSubmissionRepository repository;
    late StreamController<void> sessionEnded;
    late SubmissionReviewCubit cubit;
    core.SecretKeyHandle? current;

    setUp(() {
      repository = FakeSubmissionRepository(reviews: {'s1': _review('s1')});
      sessionEnded = StreamController<void>();
      current = key;
      cubit = SubmissionReviewCubit(
        submissionId: 's1',
        repository: repository,
        index: _Index(),
        memberKey: () => current,
        sessionEnded: sessionEnded.stream,
      );
    });

    tearDown(() async {
      await cubit.close();
      await sessionEnded.close();
    });

    test('lock removes the decrypted review from memory', () async {
      await cubit.load();
      expect(cubit.state, isA<SubmissionReviewReady>());
      current = null;
      sessionEnded.add(null);
      await Future<void>.delayed(Duration.zero);
      expect(
        cubit.state,
        isA<SubmissionReviewClosed>().having(
          (state) => state.outcome,
          'outcome',
          SubmissionReviewOutcome.locked,
        ),
      );
    });

    test('an open finishing after a key change is discarded', () async {
      repository.openGate = Completer<void>();
      final loading = cubit.load();
      current = vectors.importKeyBytes(
        kindName: 'member-private-key',
        bytes: List.filled(32, 2),
      );
      repository.openGate!.complete();
      await loading;
      expect(cubit.state, isNot(isA<SubmissionReviewReady>()));
    });

    test('a case decided elsewhere closes without actions', () async {
      repository.failure = const SubmissionException(
        SubmissionErrorKind.decided,
      );
      await cubit.load();
      expect(
        cubit.state,
        isA<SubmissionReviewClosed>().having(
          (state) => state.outcome,
          'outcome',
          SubmissionReviewOutcome.decidedElsewhere,
        ),
      );
    });

    test('approval keys not ready still allow Deny', () async {
      repository.failure = const SubmissionException(
        SubmissionErrorKind.approverKeysUnavailable,
      );
      await cubit.load();
      expect(cubit.state, isA<SubmissionReviewUnavailable>());
      await cubit.deny();
      expect(repository.calls, contains('deny:s1'));
      expect(
        cubit.state,
        isA<SubmissionReviewClosed>().having(
          (state) => state.outcome,
          'outcome',
          SubmissionReviewOutcome.denied,
        ),
      );
    });

    test('a stale target keeps the review open with the conflict', () async {
      await cubit.load();
      await cubit.loadAccess('vault-1');
      repository.failure = const SubmissionException(
        SubmissionErrorKind.staleTarget,
      );
      await cubit.approveNew(
        label: 'Example',
        vaultId: 'vault-1',
        grantAgent: true,
      );
      final state = cubit.state as SubmissionReviewReady;
      expect(state.conflict, SubmissionErrorKind.staleTarget);
      expect(state.busy, isFalse);
    });

    test('approval closes with the saved location', () async {
      await cubit.load();
      await cubit.approveNew(
        label: 'Example',
        vaultId: 'vault-1',
        grantAgent: false,
      );
      expect(repository.calls, contains('approveNew:s1:Example:vault-1:false'));
      final state = cubit.state as SubmissionReviewClosed;
      expect(state.outcome, SubmissionReviewOutcome.approved);
      expect(state.approval?.entryId, 'entry-new');
    });
  });
}

class _Icons extends Mock implements WebsiteIconService {}

class _Index implements MemberIndexReader {
  @override
  Future<void> waitForCurrent(String vaultId) async {}

  @override
  List<MemberIndexEntry> entries(String vaultId) => const [];
}
