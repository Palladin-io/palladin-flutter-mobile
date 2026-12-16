import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_fonts.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/status_badge.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../domain/entities/mcp_server.dart';
import '../mcp_format.dart';

/// One tool: monospace name, one chip and the description. A recent change
/// takes the place of the access class, which the classification sheet shows.
class McpToolRow extends StatelessWidget {
  const McpToolRow({super.key, required this.tool, this.onTap});

  final McpTool tool;

  /// Null for a member who may not classify, and while a write is on its way.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    return Material(
      color: AppColors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.md,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Name and badge share the first line so the description keeps
              // the full row width.
              Row(
                children: [
                  Expanded(
                    child: Text(
                      tool.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppColors.onSurface(brightness),
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        fontFamily: AppFonts.monospace,
                        fontFamilyFallback: AppFonts.monospaceFallback,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.innerGap),
                  _badge(l10n, brightness),
                ],
              ),
              if (tool.description.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  tool.description,
                  style: TextStyle(
                    color: AppColors.onSurfaceSubtle(brightness),
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
              ],
              if (tool.descriptionReduced) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  l10n.mcpToolTextReduced,
                  style: TextStyle(
                    color: AppColors.onSurfaceMuted(brightness),
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _badge(AppLocalizations l10n, Brightness brightness) =>
      switch (tool.recentChange) {
        McpToolRecentChange.added => StatusBadge(
          label: l10n.mcpRecentNew,
          color: AppColors.vaultBlue,
        ),
        McpToolRecentChange.changed => StatusBadge(
          label: l10n.mcpCatalogChanged,
          color: AppColors.change(brightness),
        ),
        null => McpAccessBadge(access: tool.access),
      };
}

class McpAccessBadge extends StatelessWidget {
  const McpAccessBadge({super.key, required this.access});

  final McpToolAccess access;

  @override
  Widget build(BuildContext context) => StatusBadge(
    label: mcpAccessLabel(AppLocalizations.of(context)!, access),
    color: mcpAccessColor(access, Theme.of(context).brightness),
  );
}
