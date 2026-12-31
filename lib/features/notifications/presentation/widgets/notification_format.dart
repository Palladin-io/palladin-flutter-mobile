import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../agents/presentation/widgets/agent_format.dart';
import '../../../grants/domain/entities/grant_method.dart';
import '../../../grants/presentation/grant_method_label.dart';
import '../../../grants/presentation/widgets/grant_format.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../domain/entities/inbox_notification.dart';
import '../../domain/exceptions/notification_center_exceptions.dart';

/// Presentation-layer i18n + formatting for inbox notifications.
///
/// The backend sends a `titleKey` + `metadata` (names + ids, no secrets); the
/// client renders the localized copy here. New/unknown types fall back to a
/// generic title so a future backend type never breaks the list.

/// Resolves the localized title for a notification from its [titleKey],
/// substituting names from [metadata]. Falls back to a humanized type.
/// The notification types offered in the multi-select filter, in display order.
const notificationFilterTypes = <String>[
  'submission_pending',
  'grant_pending',
  'agent_pending',
  'credential_stale',
  'submission_approved',
  'submission_denied',
  'grant_approved',
  'grant_denied',
  'grant_revoked',
  'agent_approved',
  'agent_deactivated',
  'entry_share_received',
];

/// Localized type name for a raw type string — used by the filter chips so
/// they share the exact capitalized type titles used on the cards.
String notificationTypeName(AppLocalizations l10n, String type) {
  switch (type) {
    case 'grant_pending':
      return l10n.notifTitleGrantPending;
    case 'agent_pending':
      return l10n.notifTitleAgentPending;
    case 'agent_approved':
      return l10n.notifTitleAgentApproved;
    case 'agent_deactivated':
      return l10n.notifTitleAgentDeactivated;
    case 'grant_revoked':
      return l10n.notifTitleGrantRevoked;
    case 'grant_approved':
      return l10n.notifTitleGrantApproved;
    case 'grant_denied':
      return l10n.notifTitleGrantDenied;
    case 'credential_stale':
      return l10n.notifTitleCredentialStale;
    case 'entry_share_received':
      return l10n.notifTitleEntryShareReceived;
    case 'submission_pending':
      return l10n.notifTitleSubmissionPending;
    case 'submission_resolved':
      return l10n.notifTitleSubmissionResolved;
    case 'submission_approved':
      return l10n.notifTitleSubmissionApproved;
    case 'submission_denied':
      return l10n.notifTitleSubmissionDenied;
    case 'mcp_catalog_pending':
      return l10n.notifTitleMcpCatalogPending;
    case 'mcp_reconnect_required':
      return l10n.notifTitleMcpReconnectRequired;
    case 'mcp_reconnected':
      return l10n.notifTitleMcpReconnected;
    case 'key_rotation_required':
      return l10n.guardiansRotationTitle;
    default:
      return _humanize(type);
  }
}

/// Card title — a capitalized, sentence-case **type name** (e.g. "New agent",
/// "Access request"). The agent name moves to the subtitle.
String notificationTitle(AppLocalizations l10n, InboxNotification n) =>
    notificationTypeName(l10n, n.type);

/// Subtitle under the type title, split around the Agent name so the card can
/// emphasize and link it. [agent] is null when the subtitle names no Agent.
/// Agent-centric cards fall back to "Unknown agent" when the name is empty;
/// the others use the softer "An agent".
({String before, String? agent, String after}) notificationSubtitle(
  AppLocalizations l10n,
  InboxNotification n,
) {
  final name = _str(n, 'agentName');
  final agent = name ?? l10n.notifUnnamedAgent;
  ({String before, String? agent, String after}) around(
    String Function(String agent) text, [
    String? label,
  ]) {
    const mark = '\u0000';
    final parts = text(mark).split(mark);
    return (before: parts.first, agent: label ?? agent, after: parts.last);
  }

  ({String before, String? agent, String after}) plain(String text) =>
      (before: text, agent: null, after: '');

  switch (n.type) {
    case 'entry_share_received':
      return plain(l10n.notifSubEntryShareReceived);
    case 'grant_pending':
      return around(l10n.notifSubGrantPending);
    case 'agent_pending':
      return around(l10n.notifSubAgentPending, name ?? l10n.notifUnknownAgent);
    case 'agent_approved':
    case 'agent_deactivated':
      return around(l10n.notifSubAgentApproved, name ?? l10n.notifUnknownAgent);
    case 'credential_stale':
      return around(l10n.notifSubCredentialStale);
    case 'submission_pending':
    case 'submission_approved':
    case 'submission_denied':
      return around(l10n.notifSubSubmissionPending);
    case 'submission_resolved':
    case 'grant_revoked':
    case 'grant_approved':
    case 'grant_denied':
      return around(l10n.notifSubGrantUpdate);
    case 'key_rotation_required':
      return around(l10n.guardiansRotationSubtitle);
    case 'mcp_catalog_pending':
      return name == null
          ? plain(l10n.notifSubMcpServer)
          : around(l10n.notifSubMcpCatalogPending);
    case 'mcp_reconnect_required':
      return name == null
          ? plain(l10n.notifSubMcpServer)
          : around(l10n.notifSubMcpReconnectRequired);
    case 'mcp_reconnected':
      return name == null
          ? plain(l10n.notifSubMcpServer)
          : around(l10n.notifSubMcpReconnected);
    default:
      return plain('');
  }
}

/// What a card row's value opens when the target is known.
enum NotificationRowLink { agent, entry }

/// One detail row of a notification card.
class NotificationRow {
  const NotificationRow(
    this.label,
    this.value, {
    this.link,
    this.isWebsite = false,
  });

  final String label;
  final String value;
  final NotificationRowLink? link;

  /// The value is a website host and may carry its icon.
  final bool isWebsite;
}

/// Detail rows shown inside the card body, label → value.
///
/// Every card renders EXACTLY 4 rows with a fixed label set per type, so all
/// cards line up at the same height. A missing value shows the "—" placeholder
/// rather than dropping the row, and never an id.
List<NotificationRow> notificationRows(
  AppLocalizations l10n,
  InboxNotification n,
) {
  final dash = l10n.notifPlaceholder;
  NotificationRow row(String label, String key) =>
      NotificationRow(label, _str(n, key) ?? dash);

  final vault = _str(n, 'vaultName');
  final entry = _str(n, 'entryLabel');
  final entryLink = entry == null ? null : NotificationRowLink.entry;
  final entryAndVault = NotificationRow(
    l10n.notifRowEntry,
    [entry ?? dash, ?vault].join(' · '),
    link: entryLink,
  );
  final username = row(l10n.notifRowUsername, 'entryUsername');
  final vaultRow = row(l10n.orgGrantRowVault, 'vaultName');
  final reason = row(l10n.notifRowReason, 'reason');
  final by = row(l10n.notifRowBy, 'actorName');
  final hostIp = NotificationRow(l10n.notifRowHostIp, _hostIp(n) ?? dash);

  NotificationRow methods() {
    final parsed = parseGrantMethods(_str(n, 'methods'));
    return parsed.isEmpty
        ? row(l10n.notifRowMethods, 'methods')
        : NotificationRow(
            l10n.notifRowMethods,
            grantMethodsSummary(l10n, parsed),
          );
  }

  NotificationRow agent() => NotificationRow(
    l10n.notifRowAgent,
    _str(n, 'agentName') ?? l10n.notifUnknownAgent,
    link: NotificationRowLink.agent,
  );
  NotificationRow agentType() => NotificationRow(
    l10n.notifRowType,
    agentTypeLabel(l10n, _str(n, 'agentType')) ?? dash,
  );
  NotificationRow proposal() => NotificationRow(
    l10n.notifRowProposal,
    switch (_str(n, 'submissionKind')) {
      'update' || '2' => l10n.submissionKindUpdate,
      'new' || '1' => l10n.submissionKindNew,
      _ => dash,
    },
  );
  NotificationRow website() => NotificationRow(
    l10n.notifRowWebsite,
    _str(n, 'submissionSite') ?? _str(n, 'entryHost') ?? dash,
    isWebsite: true,
  );
  NotificationRow server() =>
      NotificationRow(l10n.notifRowServer, entry ?? dash, link: entryLink);

  return switch (n.type) {
    'entry_share_received' => [
      NotificationRow(l10n.notifRowEntry, entry ?? dash, link: entryLink),
      username,
      vaultRow,
      NotificationRow(
        l10n.notifRowReceived,
        DateFormat.yMMMd(l10n.localeName).format(n.occurredAt.toLocal()),
      ),
    ],
    'grant_pending' => [entryAndVault, username, methods(), reason],
    'grant_approved' => [entryAndVault, methods(), reason, by],
    'grant_denied' => [
      entryAndVault,
      methods(),
      row(l10n.notifRowReason, 'denyReason'),
      by,
    ],
    'agent_pending' => [
      agent(),
      agentType(),
      row(l10n.notifRowHost, 'host'),
      row(l10n.notifRowIp, 'ip'),
    ],
    'agent_approved' ||
    'agent_deactivated' => [agent(), agentType(), hostIp, by],
    'credential_stale' => [
      entryAndVault,
      username,
      NotificationRow(l10n.notifRowReason, switch (_str(n, 'errorHint')) {
        'login_rejected' => l10n.notifFailureLoginRejected,
        'auth_failed' => l10n.notifFailureAuthFailed,
        'manual' => l10n.notifFailureManual,
        _ => dash,
      }),
      hostIp,
    ],
    'submission_pending' || 'submission_resolved' => [
      entryAndVault,
      proposal(),
      NotificationRow(l10n.notifRowType, switch (_str(
        n,
        'submissionEntryType',
      )) {
        'key' => l10n.submissionTypeKey,
        'credential' => l10n.submissionTypeCredential,
        _ => dash,
      }),
      website(),
    ],
    'submission_approved' ||
    'submission_denied' => [entryAndVault, proposal(), website(), by],
    'key_rotation_required' => [
      row(l10n.notifRowRemoved, 'agentName'),
      row(l10n.guardiansVaultsTab, 'rotationVaults'),
      NotificationRow(l10n.notifRowReady, dash),
      NotificationRow(l10n.notifRowTip, l10n.guardiansRotationWeb),
    ],
    'mcp_catalog_pending' => [
      server(),
      row(l10n.notifRowHost, 'entryHost'),
      NotificationRow(l10n.notifRowChanges, dash),
      vaultRow,
    ],
    'mcp_reconnect_required' || 'mcp_reconnected' => [
      server(),
      row(l10n.notifRowHost, 'entryHost'),
      NotificationRow(
        l10n.notifRowStatus,
        n.type == 'mcp_reconnected'
            ? l10n.notifMcpStatusConnected
            : l10n.notifMcpStatusReconnect,
      ),
      vaultRow,
    ],
    _ => [entryAndVault, username, reason, by],
  };
}

/// Combines host + IP into one "host · ip" value, or whichever is present.
String? _hostIp(InboxNotification n) {
  final parts = [?_str(n, 'host'), ?_str(n, 'ip')];
  return parts.isEmpty ? null : parts.join(' · ');
}

/// Relative "5 min" style timestamp — reuses the grants formatter.
String notificationRelativeTime(AppLocalizations l10n, InboxNotification n) =>
    grantRelativeTime(l10n, n.occurredAt);

/// Website icon reference (`public-asset:`) shown before the submission host;
/// resolved on-device from the verified payload's public hostname.
String? notificationSubmissionSiteIcon(InboxNotification n) =>
    n.type.startsWith('submission_') ? _str(n, 'submissionSiteIcon') : null;

/// Leading glyph for a notification type.
IconData notificationIcon(InboxNotification n) {
  switch (n.type) {
    case 'entry_share_received':
      return Icons.check_circle_outline;
    case 'grant_pending':
    case 'grant_approved':
    case 'grant_revoked':
    case 'grant_denied':
      return Icons.vpn_key_outlined;
    case 'agent_pending':
    case 'agent_approved':
    case 'agent_deactivated':
      return Icons.smart_toy_outlined;
    case 'credential_stale':
      return Icons.error_outline;
    case 'key_rotation_required':
      return Icons.lock_reset;
    case 'mcp_catalog_pending':
    case 'mcp_reconnect_required':
    case 'mcp_reconnected':
      return Icons.dns_outlined;
    default:
      return Icons.notifications_outlined;
  }
}

/// Tint color for the leading glyph chip only (NOT a card accent border —
/// cards share a uniform border/background). Security-critical stale = red,
/// agents = teal, grants = blue.
Color notificationGlyphTint(InboxNotification n) {
  if (n.type == 'entry_share_received') return AppColors.positiveAccent;
  if (n.type == 'credential_stale') return AppColors.brandRed;
  if (n.type == 'agent_pending' || n.type == 'agent_approved') {
    return AppColors.positiveAccent;
  }
  return AppColors.vaultBlue;
}

/// True when the card's header should render the real agent avatar (matching
/// the Agents list) instead of a generic glyph chip. Every agent-bearing type
/// qualifies; only `credential_stale` and unknown types keep the glyph.
bool notificationUsesAgentAvatar(InboxNotification n) {
  switch (n.type) {
    case 'grant_pending':
    case 'grant_approved':
    case 'grant_revoked':
    case 'grant_denied':
    case 'agent_pending':
    case 'agent_approved':
    case 'agent_deactivated':
    case 'submission_pending':
    case 'submission_resolved':
    case 'submission_approved':
    case 'submission_denied':
      return true;
    default:
      return false;
  }
}

/// The agent's icon key from metadata (`agentIconKey`) — a Material icon name
/// or an uploaded image URL — used to render [AgentAvatar] exactly like the
/// Agents list. Null when the backend sent none.
String? notificationAgentIconKey(InboxNotification n) =>
    _str(n, 'agentIconKey');

/// The agent's display name from metadata, or null.
String? notificationAgentName(InboxNotification n) => _str(n, 'agentName');

/// The agent's id from metadata — seeds [AgentAvatar]'s deterministic tint so
/// the color matches the Agents list. Falls back to an empty string.
String notificationAgentId(InboxNotification n) => _str(n, 'agentId') ?? '';

/// The agent's custom icon color from metadata (`agentIconColor`, hex string)
/// — passed straight to [AgentAvatar] so a custom-colored agent looks 1:1 with
/// the Agents list. Null when the backend sent none; the avatar then degrades
/// to its deterministic per-icon / per-id tint.
String? notificationAgentIconColor(InboxNotification n) =>
    _str(n, 'agentIconColor');

sealed class NotificationDestination {
  const NotificationDestination();
}

final class NotificationRouteDestination extends NotificationDestination {
  const NotificationRouteDestination(this.route);

  final String route;
}

final class NotificationEntryDestination extends NotificationDestination {
  const NotificationEntryDestination(
    this.vaultId,
    this.entryId, {
    this.openAgentsTab = false,
  });

  final String vaultId;
  final String entryId;
  final bool openAgentsTab;
}

/// Uses authoritative structural metadata, never the supplied actionDeepLink.
NotificationDestination? notificationDeepLink(InboxNotification n) {
  switch (n.type) {
    case 'agent_pending':
    case 'agent_approved':
    case 'agent_deactivated':
    case 'agent_reactivated':
      final agentId = _str(n, 'agentId');
      return agentId == null
          ? null
          : NotificationRouteDestination(AppRoutes.agentDetail(agentId));
    case 'grant_pending':
    case 'grant_approved':
    case 'grant_expired':
    case 'grant_denied':
    case 'grant_revoked':
      final vaultId = _str(n, 'vaultId');
      if (vaultId == null) return null;
      switch (n.metadata['grantType']) {
        case 'full':
        case 2:
          return NotificationRouteDestination(AppRoutes.vaultAgents(vaultId));
        case 'granular':
        case 'scriptExecution':
        case 1:
        case 3:
          final entryId = _str(n, 'entryId');
          return entryId == null
              ? null
              : NotificationEntryDestination(
                  vaultId,
                  entryId,
                  openAgentsTab:
                      n.type != 'grant_approved' && n.type != 'grant_expired',
                );
        default:
          return null;
      }
    case 'credential_stale':
    case 'submission_approved':
    case 'mcp_catalog_pending':
    case 'mcp_reconnect_required':
    case 'mcp_reconnected':
      final vaultId = _str(n, 'vaultId');
      final entryId = _str(n, 'entryId');
      return vaultId == null || entryId == null
          ? null
          : NotificationEntryDestination(vaultId, entryId);
    default:
      return null;
  }
}

/// The kind of surface a notification's "View" link points at — drives the
/// contextual footer label (View Agent / View Access / View Entry).
enum NotificationViewTarget { agent, access, entry, sharing }

/// Classifies a notification's deep-link target so the "View" footer can carry
/// a contextual label instead of a generic "View". Derives the target from the
/// Classification is derived only from the allowlisted notification [type].
/// Unknown types have no footer.
NotificationViewTarget? notificationViewTarget(InboxNotification n) {
  switch (n.type) {
    case 'entry_share_received':
      return NotificationViewTarget.sharing;
    case 'agent_pending':
    case 'agent_approved':
    case 'agent_deactivated':
      return NotificationViewTarget.agent;
    case 'grant_pending':
    case 'grant_denied':
    case 'grant_revoked':
      return NotificationViewTarget.access;
    case 'grant_approved':
    case 'grant_expired':
      return switch (n.metadata['grantType']) {
        'granular' ||
        'scriptExecution' ||
        1 ||
        3 => NotificationViewTarget.entry,
        _ => NotificationViewTarget.access,
      };
    case 'credential_stale':
    case 'submission_approved':
    case 'mcp_catalog_pending':
    case 'mcp_reconnect_required':
    case 'mcp_reconnected':
      return NotificationViewTarget.entry;
    default:
      return null;
  }
}

/// Localized contextual "View" label for a notification's footer link.
String notificationViewLabel(AppLocalizations l10n, NotificationViewTarget t) {
  return switch (t) {
    NotificationViewTarget.agent => l10n.inboxViewAgent,
    NotificationViewTarget.access => l10n.inboxViewAccess,
    NotificationViewTarget.entry => l10n.inboxViewEntry,
    NotificationViewTarget.sharing => l10n.inboxViewSharing,
  };
}

/// Localized error copy for the inbox.
String notificationErrorMessage(
  AppLocalizations l10n,
  NotificationCenterErrorKind kind,
) {
  return switch (kind) {
    NotificationCenterErrorKind.forbidden => l10n.inboxErrorForbidden,
    NotificationCenterErrorKind.networkError => l10n.inboxErrorNetwork,
    NotificationCenterErrorKind.serverError ||
    NotificationCenterErrorKind.unknown => l10n.inboxErrorUnknown,
  };
}

// ── helpers ─────────────────────────────────────────────────────────────

String? _str(InboxNotification n, String key) {
  final value = n.metadata[key];
  return value is String && value.trim().isNotEmpty ? value.trim() : null;
}

String _humanize(String type) {
  return type
      .replaceAll(RegExp(r'[_-]+'), ' ')
      .split(' ')
      .where((part) => part.isNotEmpty)
      .map((part) => '${part[0].toUpperCase()}${part.substring(1)}')
      .join(' ');
}
