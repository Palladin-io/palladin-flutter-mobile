import 'package:mobile_palladin/core/di/injection.dart';
import 'package:mobile_palladin/features/notifications/domain/entities/inbox_notification.dart';
import 'package:mobile_palladin/features/public_asset_catalog/domain/entities/public_asset.dart';
import 'package:mobile_palladin/features/public_asset_catalog/domain/services/website_icon_service.dart';
import 'package:mobile_palladin/features/submissions/domain/entities/submission_review.dart';
import 'package:mobile_palladin/features/submissions/domain/repositories/submission_review_repository.dart';

import 'activity_adapters.dart';
import 'asset_adapters.dart';

/// Memory-only Agent submissions: plaintext is fictional fixture data in place
/// of on-device verification and decryption; nothing is encrypted or sent.
final previewSubmissions = <String, SubmissionReview>{
  'submission-new': SubmissionReview(
    submissionId: 'submission-new',
    agentId: 'agent-codex',
    agentName: 'Codex',
    agentIconKey: 'terminal',
    agentIconColor: '#60A5FA',
    kind: SubmissionKind.newEntry,
    entryType: SubmissionEntryType.credential,
    createdAt: DateTime.now().subtract(const Duration(minutes: 4)),
    label: 'Figma',
    username: 'design@example.test',
    password: 'Preview-only-Figma-2026!',
    url: 'https://www.figma.com/login',
    suggestedVaultId: 'vault-work',
  ),
  'submission-update': SubmissionReview(
    submissionId: 'submission-update',
    agentId: 'agent-claude',
    agentName: 'Claude Code',
    agentIconKey: 'cloud',
    agentIconColor: '#A78BFA',
    kind: SubmissionKind.passwordUpdate,
    entryType: SubmissionEntryType.credential,
    createdAt: DateTime.now().subtract(const Duration(minutes: 35)),
    password: 'Preview-only-GitHub-rotated!',
    target: SubmissionTargetEntry(
      entryId: 'entry-github',
      vaultId: 'vault-work',
      label: 'GitHub',
      icon: previewPublicAssets['github.com']!.reference,
    ),
  ),
  'submission-trashed': SubmissionReview(
    submissionId: 'submission-trashed',
    agentId: 'agent-release',
    agentName: 'Release Runner',
    kind: SubmissionKind.newEntry,
    entryType: SubmissionEntryType.key,
    createdAt: DateTime.now().subtract(const Duration(hours: 26)),
    value: 'preview-only-release-token',
  ),
};

final _site = <String, String>{
  'submission-new': 'www.figma.com',
  'submission-update': 'github.com',
};

void registerSubmissionPreview() {
  getIt.registerSingleton<SubmissionReviewRepository>(
    PreviewSubmissionReviewRepository(),
  );
  getIt.registerSingleton<WebsiteIconService>(_PreviewWebsiteIcons());
  _notifyPending('submission-update');
  _notifyPending('submission-new');
  _notifyTrashed('submission-trashed');
}

void _notifyPending(String id) {
  final review = previewSubmissions[id]!;
  activityPreview.notifications.insert(
    0,
    InboxNotification(
      id: 'notice-$id',
      subjectId: id,
      type: 'submission_pending',
      titleKey: 'submission_pending',
      category: NotificationCategory.actionRequired,
      actionState: NotificationActionState.pending,
      occurredAt: review.createdAt,
      metadata: _metadata(review),
    ),
  );
}

void _notifyTrashed(String id) {
  final review = previewSubmissions[id]!;
  activityPreview.notifications.add(
    InboxNotification(
      id: 'resolved-$id-${DateTime.now().microsecondsSinceEpoch}',
      subjectId: id,
      type: 'submission_resolved',
      titleKey: 'submission_resolved',
      category: NotificationCategory.update,
      actionState: NotificationActionState.none,
      occurredAt: review.createdAt,
      readAt: review.createdAt,
      metadata: {..._metadata(review), 'trashed': true},
    ),
  );
}

/// Presentation the Inbox resolves on-device from the authorized submission
/// list and the locally verified payload (host and its public website icon).
Map<String, dynamic> _metadata(SubmissionReview review) {
  final site = _site[review.submissionId];
  final icon = site == null
      ? null
      : previewPublicAssets[site.replaceFirst('www.', '')]?.reference;
  return {
    'submissionId': review.submissionId,
    'agentId': review.agentId,
    'agentName': review.agentName,
    'agentIconKey': ?review.agentIconKey,
    'agentIconColor': ?review.agentIconColor,
    'submissionKind': review.kind == SubmissionKind.newEntry ? 'new' : 'update',
    'submissionEntryType': review.entryType == SubmissionEntryType.key
        ? 'key'
        : 'credential',
    'submissionSite': ?site,
    'submissionSiteIcon': ?icon,
  };
}

class PreviewSubmissionReviewRepository implements SubmissionReviewRepository {
  @override
  Future<SubmissionReview> open(String submissionId) async =>
      previewSubmissions[submissionId]!;

  @override
  Future<void> approveNewEntry(
    String submissionId, {
    required String label,
    required String vaultId,
  }) async => _removePending(submissionId);

  @override
  Future<void> approvePasswordUpdate(String submissionId) async =>
      _removePending(submissionId);

  @override
  Future<void> deny(String submissionId) async {
    _removePending(submissionId);
    _notifyTrashed(submissionId);
    final i = activityPreview.notifications.lastIndexWhere(
      (n) => n.subjectId == submissionId,
    );
    final moved = activityPreview.notifications.removeAt(i);
    activityPreview.notifications.insert(0, moved);
  }

  @override
  Future<void> restore(String submissionId) async {
    activityPreview.notifications.removeWhere(
      (n) => n.subjectId == submissionId && n.type == 'submission_resolved',
    );
    _notifyPending(submissionId);
  }

  void _removePending(String submissionId) =>
      activityPreview.notifications.removeWhere(
        (n) => n.subjectId == submissionId && n.type == 'submission_pending',
      );
}

/// The production hostname normalizer needs dart:io, which the web preview
/// lacks; the fixture catalog is matched by host directly.
class _PreviewWebsiteIcons extends WebsiteIconService {
  _PreviewWebsiteIcons() : super(PreviewPublicAssetRepository());

  @override
  Future<PublicAsset?> ensureOne(String? urlOrHostname) async {
    final host = Uri.tryParse(urlOrHostname ?? '')?.host ?? '';
    return previewPublicAssets[host.replaceFirst('www.', '')];
  }
}
