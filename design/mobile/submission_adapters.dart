import 'package:mobile_palladin/core/di/injection.dart';
import 'package:palladin_crypto/palladin_crypto.dart' as core;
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
    canCreate: true,
    replacesSecret: false,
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
    canCreate: true,
    replacesSecret: true,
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
    canCreate: true,
    replacesSecret: false,
    createdAt: DateTime.now().subtract(const Duration(hours: 26)),
    value: 'preview-only-release-token',
  ),
};

final _site = <String, String>{
  'submission-new': 'www.figma.com',
  'submission-update': 'github.com',
};

void registerSubmissionPreview() {
  getIt
    ..unregister<SubmissionReviewRepository>()
    ..registerSingleton<SubmissionReviewRepository>(
      PreviewSubmissionReviewRepository(),
    )
    ..unregister<WebsiteIconService>()
    ..registerSingleton<WebsiteIconService>(_PreviewWebsiteIcons());
  _notifyPending('submission-update');
  _notifyPending('submission-new');
  _trashed.add('submission-trashed');
  _notifyPending('submission-trashed');
  activityPreview.notifications.first = activityPreview.notifications.first
      .copyWith(actionState: NotificationActionState.resolved);
}

final _trashed = <String>{};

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

/// The backend Inbox row carries only the opaque submission id; the Inbox
/// resolves the rest from the submission lists.
Map<String, dynamic> _metadata(SubmissionReview review) => {
  'submissionId': review.submissionId,
};

class PreviewSubmissionReviewRepository implements SubmissionReviewRepository {
  @override
  Future<List<SubmissionListItem>> list(SubmissionListState state) async => [
    for (final review in previewSubmissions.values)
      if ((state == SubmissionListState.trashed) ==
          _trashed.contains(review.submissionId))
        SubmissionListItem(
          submissionId: review.submissionId,
          agentId: review.agentId,
          agentName: review.agentName,
          kind: review.kind,
          entryType: review.entryType,
          createdAt: review.createdAt,
          suggestedVaultId: review.suggestedVaultId,
        ),
  ];

  @override
  Future<SubmissionReview> open(
    String submissionId, {
    required core.SecretKeyHandle memberPrivateKey,
  }) async => previewSubmissions[submissionId]!;

  @override
  Future<Map<String, String>> sites(
    List<String> submissionIds, {
    required core.SecretKeyHandle memberPrivateKey,
  }) async => {
    for (final id in submissionIds)
      if (_site.containsKey(id)) id: _site[id]!,
  };

  @override
  Future<SubmissionAgentAccess> agentAccess({
    required String agentId,
    required String vaultId,
    String? entryId,
  }) async => SubmissionAgentAccess.none;

  @override
  Future<SubmissionApproval> approveNewEntry(
    String submissionId, {
    required String label,
    required String vaultId,
    required bool grantAgent,
    String? iconReference,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    _removePending(submissionId);
    return SubmissionApproval(vaultId: vaultId, entryId: 'entry-figma');
  }

  @override
  Future<SubmissionApproval> approveNewMcp(
    String submissionId, {
    required String vaultId,
    required String keyLabel,
    required McpSubmissionGrant? grant,
    String? iconReference,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    _removePending(submissionId);
    return SubmissionApproval(vaultId: vaultId, entryId: 'entry-figma');
  }

  @override
  Future<SubmissionApproval> approveUpdate(
    String submissionId, {
    required bool grantAgent,
    required core.SecretKeyHandle memberPrivateKey,
  }) async {
    _removePending(submissionId);
    final target = previewSubmissions[submissionId]!.target!;
    return SubmissionApproval(vaultId: target.vaultId, entryId: target.entryId);
  }

  @override
  Future<void> deny(String submissionId) async {
    _removePending(submissionId);
    _trashed.add(submissionId);
    _notifyPending(submissionId);
    activityPreview.notifications.first = activityPreview.notifications.first
        .copyWith(actionState: NotificationActionState.resolved);
  }

  @override
  Future<void> restore(String submissionId) async {
    _trashed.remove(submissionId);
    _removePending(submissionId);
    _notifyPending(submissionId);
  }

  @override
  void clear() {}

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
    final value = urlOrHostname ?? '';
    final parsed = Uri.tryParse(value)?.host ?? '';
    final host = parsed.isEmpty ? value : parsed;
    return previewPublicAssets[host.replaceFirst('www.', '')];
  }
}
