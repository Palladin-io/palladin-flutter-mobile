import 'package:flutter/material.dart';

import '../../../../core/utils/supplied_text.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_fonts.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/status_badge.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../domain/entities/mcp_server.dart';
import '../mcp_format.dart';

/// One tool: monospace name, one chip and the description. A recent change
/// takes the place of the access class, except in a checklist, where the class
/// decides what an Agent may do.
class McpToolRow extends StatelessWidget {
  const McpToolRow({
    super.key,
    required this.tool,
    this.onTap,
    this.selected,
    this.change,
  });

  final McpTool tool;

  /// Shown instead of any other chip in a pending catalog change.
  final McpCatalogChangeKind? change;

  /// Adds a checkbox, which [onTap] toggles.
  final bool? selected;

  /// Null for a member who may not act, and while a write is on its way.
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final selected = this.selected;
    final content = _content(l10n, brightness);
    return Material(
      color: AppColors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.md,
          ),
          child: selected == null
              ? content
              : Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox.square(
                      dimension: 24,
                      child: Checkbox(
                        value: selected,
                        onChanged: onTap == null ? null : (_) => onTap!(),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(child: content),
                  ],
                ),
        ),
      ),
    );
  }

  Widget _content(AppLocalizations l10n, Brightness brightness) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      // Name and badge share the first line so the description keeps
      // the full row width.
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            // Two tools must not look the same because their ends are cut.
            child: Text(
              isolatedSuppliedText(tool.name),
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
          isolatedSuppliedText(tool.description),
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
  );

  Widget _badge(AppLocalizations l10n, Brightness brightness) {
    if (change case final change?) return McpChangeBadge(change: change);
    return switch (selected == null ? tool.recentChange : null) {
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
}

class McpChangeBadge extends StatelessWidget {
  const McpChangeBadge({super.key, required this.change});

  final McpCatalogChangeKind change;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    return switch (change) {
      McpCatalogChangeKind.added => StatusBadge(
        label: l10n.mcpCatalogAdded,
        color: AppColors.vaultBlue,
      ),
      McpCatalogChangeKind.changed => StatusBadge(
        label: l10n.mcpCatalogChanged,
        color: AppColors.change(brightness),
      ),
      McpCatalogChangeKind.removed => StatusBadge(
        label: l10n.mcpCatalogRemoved,
        color: AppColors.onSurfaceSubtle(brightness),
      ),
    };
  }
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
