import 'dart:ui';

import '../../../core/utils/supplied_text.dart';
import '../../../core/theme/app_colors.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../domain/entities/mcp_server.dart';
import '../domain/exceptions/mcp_exceptions.dart';

String mcpErrorMessage(AppLocalizations l10n, McpErrorKind kind) =>
    switch (kind) {
      McpErrorKind.notFound => l10n.entryErrorNotFound,
      McpErrorKind.forbidden => l10n.entryErrorForbidden,
      McpErrorKind.changed => l10n.mcpErrorChanged,
      McpErrorKind.locked || McpErrorKind.unknown => l10n.entryErrorUnknown,
      McpErrorKind.unverified => l10n.mcpErrorUnverified,
      McpErrorKind.behind => l10n.mcpErrorBehind,
      McpErrorKind.recipientChanged => l10n.mcpAgentKeyChangedAny,
      McpErrorKind.expired => l10n.mcpGrantExpired,
      McpErrorKind.rotationPending => l10n.mcpRotationPending,
      McpErrorKind.accessNotEnded => l10n.mcpAccessNotEnded,
      McpErrorKind.extraHeadersUndecided => l10n.mcpErrorExtraHeadersUndecided,
      McpErrorKind.signInNotCompleted => l10n.mcpAddNotCompleted,
      McpErrorKind.signInUnavailable => l10n.mcpErrorSignInUnavailable,
      McpErrorKind.networkError => l10n.errorCannotConnectToServer,
    };

String mcpAuthLabel(AppLocalizations l10n, McpAuthKind kind) => switch (kind) {
  McpAuthKind.oauth => l10n.mcpAuthOauth,
  McpAuthKind.apiKey => l10n.mcpAuthApiKey,
};

String mcpStatusLabel(AppLocalizations l10n, McpConnectionStatus status) =>
    switch (status) {
      McpConnectionStatus.connected => l10n.mcpStatusConnected,
      McpConnectionStatus.reconnectRecommended =>
        l10n.mcpStatusReconnectRecommended,
      McpConnectionStatus.reconnectRequired => l10n.mcpStatusReconnectRequired,
    };

String mcpAccessLabel(AppLocalizations l10n, McpToolAccess access) =>
    switch (access) {
      McpToolAccess.read => l10n.mcpAccessRead,
      McpToolAccess.write => l10n.mcpAccessWrite,
      McpToolAccess.destructive => l10n.mcpAccessDestructive,
      McpToolAccess.unknown => l10n.mcpAccessUnknown,
    };

/// Read and Unknown stay neutral; Unknown is told apart by its label.
Color mcpAccessColor(McpToolAccess access, Brightness brightness) =>
    switch (access) {
      McpToolAccess.read => AppColors.onSurfaceMuted(brightness),
      McpToolAccess.write => AppColors.change(brightness),
      McpToolAccess.destructive => AppColors.brandRed,
      McpToolAccess.unknown => AppColors.onSurfaceSubtle(brightness),
    };

String mcpScopeKindLabel(AppLocalizations l10n, McpScopeKind kind) =>
    switch (kind) {
      McpScopeKind.all => l10n.mcpScopeAll,
      McpScopeKind.readOnly => l10n.mcpScopeReadOnly,
      McpScopeKind.readWrite => l10n.mcpScopeReadWrite,
      McpScopeKind.selected => l10n.mcpScopeSelectedOption,
    };

/// "All tools", "Read only", "Read & write" or "2 selected · tool, tool".
String mcpScopeSummary(AppLocalizations l10n, McpGrantScope scope) =>
    scope.kind == McpScopeKind.selected
    ? '${l10n.mcpScopeSelected(scope.tools.length)} · ${scope.tools.map(isolatedSuppliedText).join(', ')}'
    : mcpScopeKindLabel(l10n, scope.kind);
