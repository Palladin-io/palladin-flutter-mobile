import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../core/theme/app_colors.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../../core/utils/supplied_text.dart';
import '../../mcp/domain/entities/mcp_server.dart';
import '../../mcp/presentation/mcp_format.dart';
import '../domain/entities/audit_log_entry.dart';
import '../domain/exceptions/audit_exceptions.dart';

/// [auditEventLabel] refined by the row: an interrupted tool call has an
/// unknown result, so it is not called failed.
String auditEntryLabel(AppLocalizations l10n, AuditLogEntry entry) =>
    _isInterruptedCall(entry)
    ? l10n.auditEventMcpToolInterrupted
    : auditEventLabel(l10n, entry.eventType, entry.rawEventType);

bool _isInterruptedCall(AuditLogEntry entry) =>
    entry.eventType == AuditEventType.mcpToolFailed &&
    entry.metadata['code'] == 'interrupted';

/// Localized label for an audit [eventType]. Unknown events fall back to
/// the raw wire string so a new backend event still reads sensibly.
String auditEventLabel(
  AppLocalizations l10n,
  AuditEventType eventType,
  String rawEventType,
) {
  return switch (eventType) {
    AuditEventType.loginFailed => l10n.auditEventLoginFailed,
    AuditEventType.grantCreated => l10n.auditEventGrantCreated,
    AuditEventType.grantRequested => l10n.auditEventGrantRequested,
    AuditEventType.grantApproved => l10n.auditEventGrantApproved,
    AuditEventType.grantDenied => l10n.auditEventGrantDenied,
    AuditEventType.grantRevoked => l10n.auditEventGrantRevoked,
    AuditEventType.grantConsumed => l10n.auditEventGrantConsumed,
    AuditEventType.grantExpired => l10n.auditEventGrantExpired,
    AuditEventType.grantSuperseded => l10n.auditEventGrantSuperseded,
    AuditEventType.grantUpdated => l10n.auditEventGrantUpdated,
    AuditEventType.credentialAccessed => l10n.auditEventCredentialAccessed,
    AuditEventType.credentialAccessDenied =>
      l10n.auditEventCredentialAccessDenied,
    AuditEventType.agentEnrolled => l10n.auditEventAgentEnrolled,
    AuditEventType.agentBlocked => l10n.auditEventAgentBlocked,
    AuditEventType.agentReactivated => l10n.auditEventAgentReactivated,
    AuditEventType.agentDeleted => l10n.auditEventAgentDeleted,
    AuditEventType.agentSubmissionSubmitted =>
      l10n.auditEventAgentSubmissionSubmitted,
    AuditEventType.agentSubmissionApproved =>
      l10n.auditEventAgentSubmissionApproved,
    AuditEventType.agentSubmissionDenied =>
      l10n.auditEventAgentSubmissionDenied,
    AuditEventType.agentSubmissionUsed => l10n.auditEventAgentSubmissionUsed,
    AuditEventType.agentSubmissionRewrapped =>
      l10n.auditEventAgentSubmissionRewrapped,
    AuditEventType.agentSubmissionRewrapSourceServed =>
      l10n.auditEventAgentSubmissionRewrapSourceServed,
    AuditEventType.agentSubmissionRestored =>
      l10n.auditEventAgentSubmissionRestored,
    AuditEventType.agentSubmissionPurged =>
      l10n.auditEventAgentSubmissionPurged,
    AuditEventType.vaultCreated => l10n.auditEventVaultCreated,
    AuditEventType.vaultUpdated => l10n.auditEventVaultUpdated,
    AuditEventType.vaultDeleted => l10n.auditEventVaultDeleted,
    AuditEventType.vaultExported => l10n.auditEventVaultExported,
    AuditEventType.entryCreated => l10n.auditEventEntryCreated,
    AuditEventType.entryUpdated => l10n.auditEventEntryUpdated,
    AuditEventType.entryDeleted => l10n.auditEventEntryDeleted,
    AuditEventType.entryShareCreated => l10n.auditEventEntryShareCreated,
    AuditEventType.entryShareDelivered => l10n.auditEventEntryShareDelivered,
    AuditEventType.entryShareConfirmed => l10n.auditEventEntryShareConfirmed,
    AuditEventType.entryShareProtectionChanged =>
      l10n.auditEventEntryShareProtectionChanged,
    AuditEventType.entryShareExpired => l10n.auditEventEntryShareExpired,
    AuditEventType.entryShareRevoked => l10n.auditEventEntryShareRevoked,
    AuditEventType.entryShareEnded => l10n.auditEventEntryShareEnded,
    AuditEventType.entryShareSourceAccessRemoved =>
      l10n.auditEventEntryShareSourceAccessRemoved,
    AuditEventType.apikeyCreated => l10n.auditEventApiKeyCreated,
    AuditEventType.apikeyActivated => l10n.auditEventApiKeyActivated,
    AuditEventType.apikeyRevoked => l10n.auditEventApiKeyRevoked,
    AuditEventType.apikeyDeleted => l10n.auditEventApiKeyDeleted,
    AuditEventType.orgCreated => l10n.auditEventOrgCreated,
    AuditEventType.orgUpdated => l10n.auditEventOrgUpdated,
    AuditEventType.orgMemberInvited => l10n.auditEventOrgMemberInvited,
    AuditEventType.orgInvitationResent => l10n.auditEventOrgInvitationResent,
    AuditEventType.orgInvitationCancelled =>
      l10n.auditEventOrgInvitationCancelled,
    AuditEventType.orgInvitationRoleChanged =>
      l10n.auditEventOrgInvitationRoleChanged,
    AuditEventType.orgMemberJoined => l10n.auditEventOrgMemberJoined,
    AuditEventType.orgMemberRemoved => l10n.auditEventOrgMemberRemoved,
    AuditEventType.orgMemberRoleChanged => l10n.auditEventOrgMemberRoleChanged,
    AuditEventType.auditExportRequested => l10n.auditEventAuditExportRequested,
    AuditEventType.userSignedUp => l10n.auditEventUserSignedUp,
    AuditEventType.accountSetupCompleted =>
      l10n.auditEventAccountSetupCompleted,
    AuditEventType.accountRecoveryCompleted =>
      l10n.auditEventAccountRecoveryCompleted,
    AuditEventType.mcpToolCalled => l10n.auditEventMcpToolCalled,
    AuditEventType.mcpToolFailed => l10n.auditEventMcpToolFailed,
    AuditEventType.mcpToolDenied => l10n.auditEventMcpToolDenied,
    AuditEventType.mcpConnected => l10n.auditEventMcpConnected,
    AuditEventType.mcpReconnected => l10n.auditEventMcpReconnected,
    AuditEventType.mcpReconnectRequired => l10n.auditEventMcpReconnectRequired,
    AuditEventType.mcpReconnectFailed => l10n.auditEventMcpReconnectFailed,
    AuditEventType.mcpTokenRefreshed => l10n.auditEventMcpTokenRefreshed,
    AuditEventType.mcpCatalogChanged => l10n.auditEventMcpCatalogChanged,
    AuditEventType.mcpCatalogApproved => l10n.auditEventMcpCatalogApproved,
    AuditEventType.mcpCatalogRejected => l10n.auditEventMcpCatalogRejected,
    AuditEventType.mcpToolClassificationChanged =>
      l10n.auditEventMcpToolClassificationChanged,
    AuditEventType.mcpSettingsChanged => l10n.auditEventMcpSettingsChanged,
    AuditEventType.unknown =>
      rawEventType.isEmpty ? l10n.auditEventUnknown : rawEventType,
  };
}

/// Brand color for an audit [eventType] — the dot/accent shown on each row.
/// Positive/success = green, destructive/denied = red, **pending = peach (only
/// an outstanding access request)**, neutral lifecycle/creation = blue,
/// terminal/inert (consumed/expired) = grey. Single source of truth, mirrored
/// by the legend.
Color auditEventColor(AuditEventType eventType) {
  return switch (eventType) {
    // Positive / success — green.
    AuditEventType.credentialAccessed ||
    AuditEventType.entryShareDelivered ||
    AuditEventType.entryShareConfirmed ||
    AuditEventType.grantCreated ||
    AuditEventType.grantApproved ||
    AuditEventType.agentReactivated ||
    AuditEventType.apikeyActivated ||
    AuditEventType.accountSetupCompleted ||
    AuditEventType.accountRecoveryCompleted ||
    AuditEventType.orgMemberJoined ||
    AuditEventType.agentSubmissionApproved ||
    AuditEventType.agentSubmissionUsed ||
    AuditEventType.agentSubmissionRestored ||
    AuditEventType.mcpToolCalled ||
    AuditEventType.mcpConnected ||
    AuditEventType.mcpReconnected ||
    AuditEventType.mcpCatalogApproved => AppColors.positiveAccent,
    // Destructive / denied — red.
    AuditEventType.loginFailed ||
    AuditEventType.entryShareRevoked ||
    AuditEventType.entryShareSourceAccessRemoved ||
    AuditEventType.credentialAccessDenied ||
    AuditEventType.grantDenied ||
    AuditEventType.grantRevoked ||
    AuditEventType.agentBlocked ||
    AuditEventType.agentDeleted ||
    AuditEventType.vaultDeleted ||
    AuditEventType.entryDeleted ||
    AuditEventType.apikeyRevoked ||
    AuditEventType.apikeyDeleted ||
    AuditEventType.orgInvitationCancelled ||
    AuditEventType.orgMemberRemoved ||
    AuditEventType.agentSubmissionDenied ||
    AuditEventType.mcpToolFailed ||
    AuditEventType.mcpToolDenied ||
    AuditEventType.mcpReconnectRequired ||
    AuditEventType.mcpReconnectFailed ||
    AuditEventType.mcpCatalogRejected => AppColors.brandRed,
    // Pending — peach. Only an outstanding access request is "pending".
    AuditEventType.grantRequested ||
    AuditEventType.agentSubmissionSubmitted => AppColors.vaultPeach,
    // Neutral lifecycle / creation — blue.
    AuditEventType.agentEnrolled ||
    AuditEventType.entryShareCreated ||
    AuditEventType.entryShareProtectionChanged ||
    AuditEventType.vaultCreated ||
    AuditEventType.vaultUpdated ||
    AuditEventType.vaultExported ||
    AuditEventType.entryCreated ||
    AuditEventType.entryUpdated ||
    AuditEventType.apikeyCreated ||
    AuditEventType.orgCreated ||
    AuditEventType.orgUpdated ||
    AuditEventType.userSignedUp ||
    AuditEventType.orgMemberInvited ||
    AuditEventType.orgInvitationResent ||
    AuditEventType.orgInvitationRoleChanged ||
    AuditEventType.orgMemberRoleChanged ||
    AuditEventType.agentSubmissionRewrapped ||
    AuditEventType.agentSubmissionRewrapSourceServed ||
    AuditEventType.grantUpdated ||
    AuditEventType.mcpToolClassificationChanged ||
    AuditEventType.mcpSettingsChanged => AppColors.vaultBlue,
    // Terminal / inert — grey.
    AuditEventType.grantConsumed ||
    AuditEventType.entryShareExpired ||
    AuditEventType.entryShareEnded ||
    AuditEventType.grantExpired ||
    AuditEventType.grantSuperseded ||
    AuditEventType.auditExportRequested ||
    AuditEventType.agentSubmissionPurged ||
    AuditEventType.mcpTokenRefreshed ||
    AuditEventType.mcpCatalogChanged ||
    AuditEventType.unknown => AppColors.textTertiary,
  };
}

/// Icon shown on the event chip of an audit row, next to its label.
IconData auditEventIcon(AuditEventType eventType) {
  return switch (eventType) {
    AuditEventType.loginFailed => Icons.login,
    AuditEventType.grantRequested => Icons.hourglass_empty,
    AuditEventType.grantCreated ||
    AuditEventType.grantApproved => Icons.verified_user_outlined,
    AuditEventType.grantDenied ||
    AuditEventType.agentBlocked ||
    AuditEventType.agentSubmissionDenied => Icons.block,
    AuditEventType.grantRevoked => Icons.remove_moderator_outlined,
    AuditEventType.grantConsumed ||
    AuditEventType.agentSubmissionUsed => Icons.done_all,
    AuditEventType.grantExpired ||
    AuditEventType.entryShareExpired => Icons.timer_off_outlined,
    AuditEventType.grantSuperseded => Icons.swap_horiz,
    AuditEventType.grantUpdated ||
    AuditEventType.mcpToolClassificationChanged => Icons.tune,
    AuditEventType.credentialAccessed => Icons.lock_open_outlined,
    AuditEventType.credentialAccessDenied => Icons.lock_outline,
    AuditEventType.vaultCreated => Icons.add_moderator_outlined,
    AuditEventType.entryCreated => Icons.add_circle_outline,
    AuditEventType.vaultUpdated ||
    AuditEventType.entryUpdated ||
    AuditEventType.orgUpdated => Icons.edit_outlined,
    AuditEventType.vaultDeleted ||
    AuditEventType.entryDeleted ||
    AuditEventType.agentDeleted ||
    AuditEventType.apikeyDeleted => Icons.delete_outline,
    AuditEventType.vaultExported ||
    AuditEventType.auditExportRequested => Icons.download_outlined,
    AuditEventType.entryShareCreated => Icons.link,
    AuditEventType.entryShareDelivered => Icons.send_outlined,
    AuditEventType.entryShareConfirmed => Icons.visibility_outlined,
    AuditEventType.entryShareProtectionChanged => Icons.shield_outlined,
    AuditEventType.entryShareRevoked ||
    AuditEventType.entryShareEnded ||
    AuditEventType.entryShareSourceAccessRemoved => Icons.link_off,
    AuditEventType.agentEnrolled => Icons.smart_toy_outlined,
    AuditEventType.agentReactivated => Icons.restart_alt,
    AuditEventType.agentSubmissionSubmitted => Icons.move_to_inbox_outlined,
    AuditEventType.agentSubmissionApproved ||
    AuditEventType.accountSetupCompleted => Icons.task_alt,
    AuditEventType.agentSubmissionRewrapped => Icons.sync_lock,
    AuditEventType.agentSubmissionRewrapSourceServed => Icons.outbox_outlined,
    AuditEventType.agentSubmissionRestored ||
    AuditEventType.accountRecoveryCompleted => Icons.restore,
    AuditEventType.agentSubmissionPurged => Icons.delete_forever_outlined,
    AuditEventType.apikeyCreated => Icons.vpn_key_outlined,
    AuditEventType.apikeyActivated => Icons.check_circle_outline,
    AuditEventType.apikeyRevoked => Icons.key_off_outlined,
    AuditEventType.orgCreated => Icons.corporate_fare,
    AuditEventType.userSignedUp => Icons.person_add_alt,
    AuditEventType.orgMemberInvited => Icons.mail_outline,
    AuditEventType.orgInvitationResent => Icons.forward_to_inbox_outlined,
    AuditEventType.orgInvitationCancelled =>
      Icons.cancel_schedule_send_outlined,
    AuditEventType.orgInvitationRoleChanged ||
    AuditEventType.orgMemberRoleChanged => Icons.manage_accounts_outlined,
    AuditEventType.orgMemberJoined => Icons.group_add_outlined,
    AuditEventType.orgMemberRemoved => Icons.person_remove_outlined,
    AuditEventType.mcpToolCalled => Icons.api,
    AuditEventType.mcpToolFailed => Icons.error_outline,
    AuditEventType.mcpToolDenied ||
    AuditEventType.mcpCatalogRejected => Icons.block,
    AuditEventType.mcpConnected => Icons.link,
    AuditEventType.mcpReconnected => Icons.sync,
    AuditEventType.mcpReconnectRequired => Icons.key_off_outlined,
    AuditEventType.mcpReconnectFailed => Icons.sync_problem,
    AuditEventType.mcpTokenRefreshed => Icons.autorenew,
    AuditEventType.mcpCatalogChanged => Icons.difference_outlined,
    AuditEventType.mcpCatalogApproved => Icons.check_circle_outline,
    AuditEventType.mcpSettingsChanged => Icons.settings_outlined,
    AuditEventType.unknown => Icons.info_outline,
  };
}

/// Representative color for an [AuditEventGroup] — drives the legend swatches
/// and the in-sheet group chips. Each is the color of the group's primary
/// (happy-path) event so the swatch reads consistently with the rows: access
/// success (green), grant success (green), creation/lifecycle (blue).
Color auditGroupColor(AuditEventGroup group) {
  return switch (group) {
    AuditEventGroup.credentialAccess => AppColors.positiveAccent,
    AuditEventGroup.grants => AppColors.positiveAccent,
    AuditEventGroup.vaultEntry => AppColors.vaultBlue,
    AuditEventGroup.entrySharing => AppColors.vaultBlue,
    AuditEventGroup.agentLifecycle => AppColors.vaultBlue,
    AuditEventGroup.apiKeys => AppColors.vaultBlue,
    AuditEventGroup.orgAccount => AppColors.vaultBlue,
    AuditEventGroup.mcpServers => AppColors.positiveAccent,
  };
}

/// Material icon for an [AuditEventGroup], used by the quick-filter chips and
/// the legend modal.
IconData auditGroupIcon(AuditEventGroup group) {
  return switch (group) {
    AuditEventGroup.credentialAccess => Icons.vpn_key_outlined,
    AuditEventGroup.grants => Icons.verified_user_outlined,
    AuditEventGroup.vaultEntry => Icons.shield_outlined,
    AuditEventGroup.entrySharing => Icons.link,
    AuditEventGroup.agentLifecycle => Icons.smart_toy_outlined,
    AuditEventGroup.apiKeys => Icons.key_outlined,
    AuditEventGroup.orgAccount => Icons.corporate_fare,
    AuditEventGroup.mcpServers => Icons.dns_outlined,
  };
}

/// Localized label for an [AuditEventGroup] (chip + legend heading).
String auditGroupLabel(AppLocalizations l10n, AuditEventGroup group) {
  return switch (group) {
    AuditEventGroup.credentialAccess => l10n.auditGroupCredentialAccess,
    AuditEventGroup.grants => l10n.auditGroupGrants,
    AuditEventGroup.vaultEntry => l10n.auditGroupVaultEntry,
    AuditEventGroup.entrySharing => l10n.auditGroupEntrySharing,
    AuditEventGroup.agentLifecycle => l10n.auditGroupAgentLifecycle,
    AuditEventGroup.apiKeys => l10n.auditGroupApiKeys,
    AuditEventGroup.orgAccount => l10n.auditGroupOrgAccount,
    AuditEventGroup.mcpServers => l10n.auditGroupMcp,
  };
}

/// Locale-aware date+time for an audit row — e.g. `27.06.2026 10:05` (pl)
/// or `6/27/2026 10:05` (en). Date symbols for the app locales are loaded
/// by `GlobalMaterialLocalizations`, so [localeName] is safe to pass.
String auditTimestamp(DateTime dt, String localeName) {
  return DateFormat.yMd(localeName).add_Hm().format(dt.toLocal());
}

/// Locale-aware date only — used by the filter date-range fields.
String auditDate(DateTime dt, String localeName) {
  return DateFormat.yMd(localeName).format(dt.toLocal());
}

/// Resolves the display name of the actor behind an audit [entry].
///
/// Vault-scoped entries use only locally resolved names and safe opaque-id
/// fallbacks; org-wide audit preserves its existing server presentation.
String auditActorName(
  AppLocalizations l10n,
  AuditLogEntry entry,
  Map<String, String> agentNames,
) {
  if (entry.actorType == AuditActorType.externalRecipient) {
    return l10n.auditActorExternalRecipient;
  }
  final actorName = entry.actorName?.trim();
  // Wire DTOs discard server-provided presentation text before an entry
  // reaches this layer. For local-only rows, `actorName` is therefore the
  // trusted value resolved from the in-memory Vault member directory.
  if (actorName != null && actorName.isNotEmpty) {
    return actorName;
  }
  return switch (entry.actorType) {
    AuditActorType.agent => _agentName(l10n, entry, agentNames),
    AuditActorType.user =>
      entry.localPresentationOnly && entry.userId != null
          ? _shortId(entry.userId!)
          : l10n.auditActorOwner,
    AuditActorType.system => l10n.auditActorSystem,
    AuditActorType.externalRecipient => l10n.auditActorExternalRecipient,
    AuditActorType.unknown => l10n.responseUnknownValue,
  };
}

String _agentName(
  AppLocalizations l10n,
  AuditLogEntry entry,
  Map<String, String> agentNames,
) {
  final localAgentName = entry.agentName?.trim();
  if (localAgentName != null && localAgentName.isNotEmpty) {
    return localAgentName;
  }
  final agentId = entry.agentId;
  if (agentId == null) return l10n.auditActorAgent;
  final cached = agentNames[agentId];
  if (cached != null && cached.isNotEmpty) return cached;
  return _shortId(agentId);
}

/// A run of a composed audit sentence. [bold] marks a resolved name (actor
/// or object) so the row can emphasise it, matching the web panel.
class AuditSentenceSpan {
  const AuditSentenceSpan(this.text, {required this.bold});

  final String text;
  final bool bold;
}

// Private sentinel wrapping the bold (name) runs inside an ICU-substituted
// string so they can be recovered (via split) after interpolation. This keeps
// the full sentence as one translatable ICU template per event (clear word
// order per locale) instead of fragmenting it into prefix/verb/suffix keys.
//
// Robustness: `_splitSentence` could only mis-align if an interpolated value
// itself contained the sentinel, so [_mark] strips it from the value first.
// The sentinel is a NUL control char that never legitimately appears in a
// name/label — the strip is purely defensive against hostile backend input.
const String _boldMark = '\u0000';
String _mark(String value) =>
    '$_boldMark${value.replaceAll(_boldMark, '')}$_boldMark';

/// Composes the "who did what to which object" sentence for an audit [entry]
/// with the web panel wording; every name is marked for bold rendering.
///
/// Returns `null` for unknown events — the row falls back to label + actor.
/// Every name resolves to a human-readable value (server-denormalized
/// `actorName` / `agentName` / `entryLabel`, or `metadata.name`/`keyName`),
/// with a localized generic fallback ("a vault", …) — never an id or a
/// placeholder.
List<AuditSentenceSpan>? auditEventSentence(
  AppLocalizations l10n,
  AuditLogEntry entry,
  Map<String, String> agentNames,
) {
  final unnamed = l10n.auditObjectUnnamed;
  final objName = _objectName(entry);
  final actor = _mark(_sentenceActor(l10n, entry, agentNames));
  final agent = _mark(
    _sentenceAgentName(entry, agentNames) ?? l10n.auditActorAgent,
  );
  final object = _mark(objName ?? unnamed);
  final entryName = _mark(objName ?? unnamed);
  // Vault-wide grants have no Entry; their sentence names the vault.
  final vaultWide =
      entry.entryId == null &&
      (entry.metadata['grantType']?.toLowerCase() == 'full' ||
          entry.vaultId != null);
  final vaultName = _mark(entry.resolvedVaultName ?? objName ?? unnamed);
  final tool = _mark(
    isolatedSuppliedText(entry.mcpTool(entry.metadata['toolRef'] ?? '')),
  );
  final memberName = entry.metadata['memberName']?.trim();
  final member = _mark(
    memberName != null && memberName.isNotEmpty ? memberName : unnamed,
  );

  final String? raw = switch (entry.eventType) {
    AuditEventType.entryShareCreated => l10n.auditSentenceEntryShareCreated(
      actor,
      entryName,
    ),
    AuditEventType.entryShareDelivered => l10n.auditSentenceEntryShareDelivered(
      actor,
      entryName,
    ),
    AuditEventType.entryShareConfirmed => l10n.auditSentenceEntryShareConfirmed(
      actor,
      entryName,
    ),
    AuditEventType.entryShareProtectionChanged =>
      l10n.auditSentenceEntryShareProtectionChanged(actor, entryName),
    AuditEventType.entryShareExpired => l10n.auditSentenceEntryShareExpired(
      entryName,
    ),
    AuditEventType.entryShareRevoked => l10n.auditSentenceEntryShareRevoked(
      actor,
      entryName,
    ),
    AuditEventType.entryShareEnded => l10n.auditSentenceEntryShareEnded(
      actor,
      entryName,
    ),
    AuditEventType.entryShareSourceAccessRemoved =>
      l10n.auditSentenceEntryShareSourceAccessRemoved(entryName),
    AuditEventType.credentialAccessed => l10n.auditSentenceCredentialAccessed(
      agent,
      entryName,
    ),
    AuditEventType.credentialAccessDenied =>
      l10n.auditSentenceCredentialAccessDenied(agent, entryName),
    AuditEventType.grantRequested =>
      vaultWide
          ? l10n.auditSentenceGrantRequestedFull(agent, vaultName)
          : l10n.auditSentenceGrantRequested(agent, entryName),
    AuditEventType.grantCreated =>
      vaultWide
          ? l10n.auditSentenceGrantCreatedFull(agent, vaultName)
          : l10n.auditSentenceGrantCreated(agent, entryName),
    AuditEventType.grantApproved =>
      vaultWide
          ? l10n.auditSentenceGrantApprovedFull(agent, vaultName)
          : l10n.auditSentenceGrantApproved(agent, entryName),
    AuditEventType.grantDenied =>
      vaultWide
          ? l10n.auditSentenceGrantDeniedFull(agent, vaultName)
          : l10n.auditSentenceGrantDenied(agent, entryName),
    AuditEventType.grantRevoked =>
      vaultWide
          ? l10n.auditSentenceGrantRevokedFull(agent, vaultName)
          : l10n.auditSentenceGrantRevoked(agent, entryName),
    AuditEventType.grantConsumed =>
      vaultWide
          ? l10n.auditSentenceGrantConsumedFull(agent, vaultName)
          : l10n.auditSentenceGrantConsumed(agent, entryName),
    AuditEventType.grantExpired =>
      vaultWide
          ? l10n.auditSentenceGrantExpiredFull(agent, vaultName)
          : l10n.auditSentenceGrantExpired(agent, entryName),
    AuditEventType.grantSuperseded => l10n.auditSentenceGrantSuperseded(
      agent,
      entryName,
    ),
    AuditEventType.agentEnrolled => l10n.auditSentenceAgentEnrolled(agent),
    AuditEventType.agentBlocked => l10n.auditSentenceAgentBlocked(actor, agent),
    AuditEventType.agentReactivated => l10n.auditSentenceAgentReactivated(
      actor,
      agent,
    ),
    AuditEventType.agentDeleted => l10n.auditSentenceAgentDeleted(actor, agent),
    AuditEventType.vaultCreated => l10n.auditSentenceVaultCreated(
      actor,
      object,
    ),
    AuditEventType.vaultUpdated => l10n.auditSentenceVaultUpdated(
      actor,
      object,
    ),
    AuditEventType.vaultDeleted => l10n.auditSentenceVaultDeleted(
      actor,
      object,
    ),
    AuditEventType.entryCreated => l10n.auditSentenceEntryCreated(
      actor,
      object,
    ),
    AuditEventType.entryUpdated => l10n.auditSentenceEntryUpdated(
      actor,
      object,
    ),
    AuditEventType.entryDeleted => l10n.auditSentenceEntryDeleted(
      actor,
      object,
    ),
    AuditEventType.apikeyCreated => l10n.auditSentenceApikeyCreated(
      actor,
      object,
    ),
    AuditEventType.apikeyActivated => l10n.auditSentenceApikeyActivated(
      actor,
      object,
    ),
    AuditEventType.apikeyRevoked => l10n.auditSentenceApikeyRevoked(
      actor,
      object,
    ),
    AuditEventType.apikeyDeleted => l10n.auditSentenceApikeyDeleted(
      actor,
      object,
    ),
    AuditEventType.orgCreated => l10n.auditSentenceOrgCreated(actor, object),
    AuditEventType.orgUpdated => l10n.auditSentenceOrgUpdated(actor, object),
    AuditEventType.orgMemberInvited => l10n.auditSentenceOrgMemberInvited(
      actor,
    ),
    AuditEventType.orgInvitationResent => l10n.auditSentenceOrgInvitationResent(
      actor,
    ),
    AuditEventType.orgInvitationCancelled =>
      l10n.auditSentenceOrgInvitationCancelled(actor),
    AuditEventType.orgInvitationRoleChanged =>
      l10n.auditSentenceOrgInvitationRoleChanged(actor),
    AuditEventType.userSignedUp => l10n.auditSentenceUserSignedUp(actor),
    AuditEventType.accountSetupCompleted =>
      l10n.auditSentenceAccountSetupCompleted(actor),
    AuditEventType.accountRecoveryCompleted =>
      l10n.auditSentenceAccountRecoveryCompleted(actor),
    AuditEventType.loginFailed => switch (auditLoginTarget(entry)) {
      final target? => l10n.auditSentenceLoginFailed(_mark(target)),
      null => l10n.auditSentenceLoginFailedUnknownTarget,
    },
    AuditEventType.vaultExported => l10n.auditSentenceVaultExported(
      actor,
      object,
    ),
    AuditEventType.orgMemberJoined => l10n.auditSentenceOrgMemberJoined(member),
    AuditEventType.orgMemberRemoved => l10n.auditSentenceOrgMemberRemoved(
      actor,
      member,
    ),
    AuditEventType.orgMemberRoleChanged =>
      l10n.auditSentenceOrgMemberRoleChanged(actor, member),
    AuditEventType.auditExportRequested =>
      l10n.auditSentenceAuditExportRequested(actor),
    AuditEventType.agentSubmissionSubmitted =>
      l10n.auditSentenceAgentSubmissionSubmitted(agent),
    AuditEventType.agentSubmissionApproved =>
      l10n.auditSentenceAgentSubmissionApproved(actor, agent),
    AuditEventType.agentSubmissionDenied =>
      l10n.auditSentenceAgentSubmissionDenied(actor, agent),
    AuditEventType.agentSubmissionUsed => l10n.auditSentenceAgentSubmissionUsed(
      agent,
      entryName,
    ),
    AuditEventType.agentSubmissionRewrapped =>
      l10n.auditSentenceAgentSubmissionRewrapped(actor, agent),
    AuditEventType.agentSubmissionRewrapSourceServed =>
      l10n.auditSentenceAgentSubmissionRewrapSourceServed(actor, agent),
    AuditEventType.agentSubmissionRestored =>
      l10n.auditSentenceAgentSubmissionRestored(actor, agent),
    AuditEventType.agentSubmissionPurged =>
      l10n.auditSentenceAgentSubmissionPurged(agent),
    AuditEventType.grantUpdated => l10n.auditSentenceGrantUpdated(
      agent,
      entryName,
      _mark(_auditScope(l10n, entry.metadata['scopeKindFrom'])),
      _mark(_auditScope(l10n, entry.metadata['scopeKindTo'])),
    ),
    AuditEventType.mcpToolCalled => l10n.auditSentenceMcpToolCalled(
      agent,
      tool,
    ),
    AuditEventType.mcpToolFailed when _isInterruptedCall(entry) =>
      l10n.auditSentenceMcpToolInterrupted(agent, tool),
    AuditEventType.mcpToolFailed => l10n.auditSentenceMcpToolFailed(
      agent,
      tool,
    ),
    AuditEventType.mcpToolDenied => l10n.auditSentenceMcpToolDenied(
      agent,
      tool,
    ),
    AuditEventType.mcpConnected => l10n.auditSentenceMcpConnected(
      actor,
      entryName,
    ),
    AuditEventType.mcpReconnected => l10n.auditSentenceMcpReconnected(actor),
    AuditEventType.mcpReconnectRequired =>
      l10n.auditSentenceMcpReconnectRequired(entryName),
    AuditEventType.mcpReconnectFailed => l10n.auditSentenceMcpReconnectFailed(
      actor,
      _mark(auditMcpReason(l10n, entry.metadata['code']) ?? unnamed),
    ),
    AuditEventType.mcpTokenRefreshed => l10n.auditSentenceMcpTokenRefreshed(
      actor,
      entryName,
    ),
    AuditEventType.mcpCatalogChanged => l10n.auditSentenceMcpCatalogChanged(
      _mark(auditMcpCatalogSummary(l10n, entry)),
    ),
    AuditEventType.mcpCatalogApproved => l10n.auditSentenceMcpCatalogApproved(
      actor,
      entryName,
    ),
    AuditEventType.mcpCatalogRejected => l10n.auditSentenceMcpCatalogRejected(
      entryName,
      actor,
    ),
    AuditEventType.mcpToolClassificationChanged =>
      l10n.auditSentenceMcpToolClassificationChanged(
        tool,
        _mark(_auditAccess(l10n, entry.metadata['from'])),
        _mark(_auditAccess(l10n, entry.metadata['to'])),
        actor,
      ),
    AuditEventType.mcpSettingsChanged => l10n.auditSentenceMcpSettingsChanged(
      switch (entry.metadata['setting']) {
        'agentsCanReconnect' => l10n.mcpAgentsCanReconnect,
        'autoApproveToolChanges' => l10n.mcpAutoApproveToolChanges,
        final other => other ?? unnamed,
      },
      entry.metadata['enabled'] == 'true'
          ? l10n.auditValueOn
          : l10n.auditValueOff,
      actor,
    ),
    AuditEventType.unknown => null,
  };
  if (raw == null) return null;
  return _splitSentence(raw);
}

List<AuditSentenceSpan> _splitSentence(String raw) {
  final parts = raw.split(_boldMark);
  final spans = <AuditSentenceSpan>[];
  for (var i = 0; i < parts.length; i++) {
    if (parts[i].isEmpty) continue;
    spans.add(AuditSentenceSpan(parts[i], bold: i.isOdd));
  }
  return spans;
}

/// The acting party for a sentence, resolved from local caches.
String _sentenceActor(
  AppLocalizations l10n,
  AuditLogEntry entry,
  Map<String, String> agentNames,
) {
  if (entry.actorType == AuditActorType.externalRecipient) {
    return l10n.auditActorExternalRecipient;
  }
  if (entry.actorType == AuditActorType.system) return l10n.auditActorSystem;
  final actorName = entry.actorName?.trim();
  // See [auditActorName]: local-only rows receive this value exclusively from
  // the unlocked, client-side member directory.
  if (actorName != null && actorName.isNotEmpty) {
    return actorName;
  }
  final agent = _sentenceAgentName(entry, agentNames);
  if (agent != null) return agent;
  if (entry.userId case final id?) {
    return _shortId(id);
  }
  return l10n.auditUserUnknown;
}

/// The agent a sentence is about, from local runtime resolution only.
String? _sentenceAgentName(
  AuditLogEntry entry,
  Map<String, String> agentNames,
) {
  final name = entry.agentName?.trim();
  if (name != null && name.isNotEmpty) return name;
  final id = entry.agentId;
  if (id != null) {
    final cached = agentNames[id]?.trim();
    if (cached != null && cached.isNotEmpty) return cached;
  }
  return null;
}

/// The object name a sentence acts on, with an opaque fallback for purged ids.
String? _objectName(AuditLogEntry entry) {
  final local = entry.resolvedObjectName?.trim();
  if (local != null && local.isNotEmpty) return local;
  if (!entry.localPresentationOnly) {
    final label = entry.entryLabel?.trim();
    if (label != null && label.isNotEmpty) return label;
    final name = entry.metadata['name']?.trim();
    if (name != null && name.isNotEmpty) return name;
    final keyName = entry.metadata['keyName']?.trim();
    if (keyName != null && keyName.isNotEmpty) return keyName;
  }
  final id = entry.entryId ?? entry.vaultId;
  return entry.localPresentationOnly && id != null ? _shortId(id) : null;
}

/// Tool names of one kind of a catalog change, with how many the audit did
/// not list.
({List<String> names, int more}) auditMcpCatalogTools(
  AuditLogEntry entry,
  String kind,
) {
  final refs = (entry.metadata[kind] ?? '')
      .split(',')
      .where((ref) => ref.isNotEmpty)
      .toList();
  final count = int.tryParse(entry.metadata['${kind}Count'] ?? '') ?? 0;
  return (
    names: [for (final ref in refs) entry.mcpTool(ref)],
    more: count > refs.length ? count - refs.length : 0,
  );
}

/// "2 added, 1 changed" for an `mcp.catalog-changed` row.
String auditMcpCatalogSummary(AppLocalizations l10n, AuditLogEntry entry) {
  int count(String kind) =>
      int.tryParse(entry.metadata['${kind}Count'] ?? '') ?? 0;
  return [
    if (count('added') case final n when n > 0) l10n.auditMcpCatalogAdded(n),
    if (count('changed') case final n when n > 0)
      l10n.auditMcpCatalogChanged(n),
    if (count('removed') case final n when n > 0)
      l10n.auditMcpCatalogRemoved(n),
  ].join(', ');
}

/// Why a tool call was blocked or a reconnect failed; unknown codes show
/// as sent.
String? auditMcpReason(AppLocalizations l10n, String? code) => switch (code) {
  // The row's label already says the result is unknown.
  null || 'interrupted' => null,
  'outside-scope' => l10n.auditMcpReasonOutsideScope,
  'catalog-approval-pending' => l10n.auditMcpReasonCatalogApprovalPending,
  'secret-in-arguments' => l10n.auditMcpReasonSecretInArguments,
  'attempt-limit' => l10n.auditMcpReasonAttemptLimit,
  'sign-in-failed' => l10n.auditMcpReasonSignInFailed,
  'sign-in-timeout' => l10n.auditMcpReasonSignInTimeout,
  'provider-error' => l10n.auditMcpReasonProviderError,
  'mcp-pkce-unsupported' => l10n.auditMcpReasonPkceUnsupported,
  'mcp-resource-mismatch' => l10n.auditMcpReasonResourceMismatch,
  'mcp-issuer-mismatch' => l10n.auditMcpReasonIssuerMismatch,
  'mcp-scope-exceeded' => l10n.auditMcpReasonScopeExceeded,
  'mcp-account-mismatch' => l10n.auditMcpReasonAccountMismatch,
  'mcp-account-unverifiable' => l10n.auditMcpReasonAccountUnverifiable,
  'mcp-sign-in-entry-unavailable' => l10n.auditMcpReasonSignInEntryUnavailable,
  final other => other,
};

/// A grant scope kind as the audit stores it, for example `ReadOnly`.
String _auditScope(AppLocalizations l10n, String? value) {
  if (value == null || value.isEmpty) return l10n.auditObjectUnnamed;
  final name = '${value[0].toLowerCase()}${value.substring(1)}';
  return McpScopeKind.values.any((kind) => kind.name == name)
      ? mcpScopeKindLabel(l10n, McpScopeKind.values.byName(name))
      : value;
}

String _auditAccess(AppLocalizations l10n, String? value) =>
    McpToolAccess.values.any((access) => access.name == value)
    ? mcpAccessLabel(l10n, McpToolAccess.values.byName(value!))
    : value ?? l10n.auditObjectUnnamed;

/// The account a failed sign-in targeted: its locally resolved name, else the
/// shortened `targetUserId`.
String? auditLoginTarget(AuditLogEntry entry) {
  if (entry.eventType != AuditEventType.loginFailed) return null;
  final name = entry.resolvedObjectName?.trim();
  if (name != null && name.isNotEmpty) return name;
  final id = entry.metadata['targetUserId']?.trim();
  return id == null || id.isEmpty ? null : _shortId(id);
}

String _shortId(String value) => value.length <= 15
    ? value
    : '${value.substring(0, 8)}…${value.substring(value.length - 6)}';

String? auditMethodLabel(AppLocalizations l10n, String? method) =>
    switch (method?.toLowerCase()) {
      'get' => l10n.auditMethodGet,
      'exec' => l10n.auditMethodExec,
      'inject' => l10n.auditMethodInject,
      _ => null,
    };

IconData? auditMethodIcon(String? method) => switch (method?.toLowerCase()) {
  'get' => Icons.visibility_outlined,
  'exec' => Icons.terminal,
  'inject' => Icons.input,
  _ => null,
};

String auditMetadataValue(String key, String value) =>
    key == 'shareId' ? _shortId(value) : value;

/// Localized message for an [AuditErrorKind]. Keeps user-facing text out
/// of the data/domain layers.
String auditErrorMessage(AppLocalizations l10n, AuditErrorKind kind) {
  return switch (kind) {
    AuditErrorKind.forbidden => l10n.auditErrorForbidden,
    AuditErrorKind.notFound => l10n.auditErrorNotFound,
    AuditErrorKind.networkError => l10n.auditErrorNetwork,
    AuditErrorKind.unknown => l10n.auditErrorGeneric,
  };
}
