import '../../notifications/domain/entities/inbox_notification.dart';
import '../domain/entities/submission_review.dart';
import 'cubit/submissions_cubit.dart';

/// Resolves an Inbox submission row locally. The feed carries only the opaque
/// submission id; the authorized submission lists supply Agent, kind and type,
/// and the unlocked payload the website host. A row whose submission is no
/// longer pending loses its actions; a trashed one offers Restore.
InboxNotification withSubmissionPresentation(
  InboxNotification item,
  SubmissionsState submissions,
) {
  if (!item.type.startsWith('submission_')) return item;
  final submissionId =
      item.submissionId ?? (item.subjectId.isEmpty ? null : item.subjectId);
  if (submissionId == null) return item;
  final listed =
      submissions.pending[submissionId] ?? submissions.trashed[submissionId];
  final site = submissions.sites[submissionId];
  final icon = site == null ? null : submissions.siteIcons[site];
  final metadata = <String, dynamic>{
    ...item.metadata,
    'submissionId': submissionId,
    if (listed != null) ...{
      'agentId': listed.agentId,
      if (listed.agentName.isNotEmpty) 'agentName': listed.agentName,
      'submissionKind': switch (listed.kind) {
        SubmissionKind.newEntry => 'new',
        SubmissionKind.passwordUpdate => 'update',
        SubmissionKind.unknown => null,
      },
      'submissionEntryType': switch (listed.entryType) {
        SubmissionEntryType.credential => 'credential',
        SubmissionEntryType.key => 'key',
        SubmissionEntryType.mcp => 'mcp',
        SubmissionEntryType.unknown => null,
      },
    },
    'submissionSite': ?site,
    'submissionSiteIcon': ?icon,
  };
  if (submissions.trashed.containsKey(submissionId)) {
    return item.copyWith(
      actionState: NotificationActionState.none,
      metadata: {...metadata, 'submissionTrashed': true},
    );
  }
  if (submissions.loaded &&
      item.isOpenAction &&
      !submissions.pending.containsKey(submissionId)) {
    // Decided elsewhere: the backend collapse may still be in flight.
    return item.copyWith(
      actionState: NotificationActionState.resolved,
      metadata: metadata,
    );
  }
  return item.copyWith(metadata: metadata);
}
