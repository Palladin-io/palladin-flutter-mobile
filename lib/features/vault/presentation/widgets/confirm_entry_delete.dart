import 'package:flutter/material.dart';

import '../../../../core/utils/supplied_text.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/action_zone.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../mcp/domain/entities/mcp_dependencies.dart';
import '../../domain/entities/entry_entity.dart';

/// Asks before an Entry moves to Recently Deleted. [mcpDependencies] names the
/// MCP servers a Key or sign-in Credential serves.
Future<bool> confirmEntryDelete(
  BuildContext context, {
  EntryType? type,
  McpDependencies? mcpDependencies,
}) async {
  final l10n = AppLocalizations.of(context)!;
  final brightness = Theme.of(context).brightness;
  return await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: AppColors.modalBackground(brightness),
          title: Text(
            l10n.entryDeleteTitle,
            style: TextStyle(color: AppColors.onSurface(brightness)),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.entryDeleteConfirm,
                style: TextStyle(
                  color: AppColors.onSurfaceMuted(brightness),
                  fontSize: 13,
                  height: 1.4,
                ),
              ),
              if (mcpDependencies != null && !mcpDependencies.isEmpty) ...[
                const SizedBox(height: AppSpacing.lg),
                _McpDependencyZone(type: type, dependencies: mcpDependencies),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(
                l10n.vaultCancel,
                style: TextStyle(color: AppColors.onSurfaceMuted(brightness)),
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(
                l10n.entryDeleteAction,
                style: const TextStyle(color: AppColors.brandRed),
              ),
            ),
          ],
        ),
      ) ??
      false;
}

class _McpDependencyZone extends StatelessWidget {
  const _McpDependencyZone({required this.type, required this.dependencies});

  final EntryType? type;
  final McpDependencies dependencies;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final style = TextStyle(
      color: AppColors.onSurface(brightness),
      fontSize: 13,
      height: 1.4,
    );
    return ActionZone(
      title: type == EntryType.credential
          ? l10n.mcpDependentsSignIn
          : l10n.mcpDependentsKey,
      semanticColor: AppColors.brandRed,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final name in dependencies.serverNames)
            Text(isolatedSuppliedText(name), style: style),
          if (dependencies.unchecked)
            Text(
              l10n.mcpDependentsUnchecked,
              style: style.copyWith(
                color: AppColors.onSurfaceMuted(brightness),
              ),
            ),
        ],
      ),
    );
  }
}
