import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_dropdown_field.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../domain/entities/mcp_server.dart';
import '../mcp_format.dart';
import 'mcp_tool_browser.dart';

/// Tool scope picker of an `McpAccess` grant, as slivers.
class McpScopeFields extends StatelessWidget {
  const McpScopeFields({
    super.key,
    required this.tools,
    required this.value,
    required this.onChanged,
    this.allowedKinds = McpScopeKind.values,
  });

  final List<McpTool> tools;
  final McpGrantScope value;
  final ValueChanged<McpGrantScope> onChanged;

  /// An approval may only narrow what an Agent asked for.
  final List<McpScopeKind> allowedKinds;

  void _choose(McpScopeKind? kind) {
    if (kind == null || kind == value.kind) return;
    onChanged(
      kind == McpScopeKind.selected
          // Starts from what the current scope covers.
          ? McpGrantScope.selected([
              for (final tool in tools)
                if (value.includes(tool)) tool.name,
            ])
          : McpGrantScope(kind),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.innerGap),
            child: AppDropdownField<McpScopeKind>(
              label: l10n.mcpTabTools,
              value: value.kind,
              items: [
                for (final kind in allowedKinds)
                  DropdownMenuItem(
                    value: kind,
                    child: Text(mcpScopeKindLabel(l10n, kind)),
                  ),
              ],
              onChanged: _choose,
            ),
          ),
        ),
        if (value.kind == McpScopeKind.selected) ...[
          McpToolBrowser(
            tools: tools,
            selection: value.tools,
            onSelectionChanged: (names) =>
                onChanged(McpGrantScope.selected(names)),
          ),
          if (!value.isComplete)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: AppSpacing.innerGap),
                child: Text(
                  l10n.mcpScopeToolsRequired,
                  style: const TextStyle(
                    color: AppColors.brandRed,
                    fontSize: 11,
                  ),
                ),
              ),
            ),
        ] else
          SliverToBoxAdapter(child: _coverage(context, l10n)),
      ],
    );
  }

  Widget _coverage(BuildContext context, AppLocalizations l10n) {
    final style = TextStyle(
      color: AppColors.onSurfaceSubtle(Theme.of(context).brightness),
      fontSize: 12,
    );
    // Read & write also covers tools whose effect nobody stated.
    final unmarked = value.kind == McpScopeKind.readWrite
        ? tools.where((tool) => tool.access == McpToolAccess.unknown).length
        : 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.mcpScopeToolCount(
            tools.where(value.includes).length,
            tools.length,
          ),
          style: style,
        ),
        if (unmarked > 0) ...[
          const SizedBox(height: AppSpacing.xs),
          Text(l10n.mcpUnmarkedTools(unmarked), style: style),
        ],
      ],
    );
  }
}
