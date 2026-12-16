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
