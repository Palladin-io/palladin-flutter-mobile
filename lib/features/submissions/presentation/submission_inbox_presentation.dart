import '../../notifications/domain/entities/inbox_notification.dart';
import '../domain/entities/submission_review.dart';
import 'cubit/submissions_cubit.dart';

/// Resolves an Inbox submission row locally. The authorized pending and trashed
/// lists supply Agent, kind and type; the unlocked payload and the Member index
/// supply the Entry name and website host. A row whose submission is no longer
/// pending loses its actions; a denied one still in the trash offers Restore.
InboxNotification withSubmissionPresentation(
  InboxNotification item,
  SubmissionsState submissions, {
  Map<String, String> vaultNames = const {},
}) {
  if (!item.type.startsWith('submission_')) return item;
  final submissionId =
      item.submissionId ?? (item.subjectId.isEmpty ? null : item.subjectId);
  if (submissionId == null) return item;
  final listed =
      submissions.pending[submissionId] ?? submissions.trashed[submissionId];
  final labels = submissions.labels[submissionId];
  final target = labels?.target;
  // Cached names of an existing Entry outlive the Member's access to its Vault.
  final targetRevoked =
      target?.label != null && !vaultNames.containsKey(target!.vaultId);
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
        SubmissionEntryType.unknown => null,
      },
    },
    if (!targetRevoked) 'entryLabel': ?labels?.entryLabel,
    'submissionSite': ?labels?.host,
    // Only an Entry of the local index can be opened.
    if (target != null && target.label != null && !targetRevoked) ...{
      'vaultId': target.vaultId,
      'entryId': target.entryId,
      'vaultName': vaultNames[target.vaultId],
    },
  };
  final icon = submissions
      .siteIcons[metadata['submissionSite'] ?? metadata['entryHost']];
  if (icon != null) metadata['submissionSiteIcon'] = icon;
  if (item.type != 'submission_approved' &&
      submissions.trashed.containsKey(submissionId)) {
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
