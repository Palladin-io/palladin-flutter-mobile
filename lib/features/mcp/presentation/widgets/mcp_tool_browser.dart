import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_record_list.dart';
import '../../../../core/widgets/app_search_field.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../domain/entities/mcp_server.dart';
import '../mcp_format.dart';
import 'mcp_tool_row.dart';

/// Tool catalog as slivers with lazy rows; a catalog holds up to 1000 tools
/// with long descriptions. Long catalogs get search and an access filter.
class McpToolBrowser extends StatefulWidget {
  const McpToolBrowser({
    super.key,
    required this.tools,
    this.skippedToolCount = 0,
    this.onOpen,
  });

  final List<McpTool> tools;
  final int skippedToolCount;

  /// Opens the classification of a tool.
  final ValueChanged<McpTool>? onOpen;

  // Short catalogs read better as a plain list (web and extension parity).
  static const browseThreshold = 8;

  @override
  State<McpToolBrowser> createState() => _McpToolBrowserState();
}

class _McpToolBrowserState extends State<McpToolBrowser> {
  final _search = TextEditingController();
  final _access = <McpToolAccess>{};
  bool _filtersVisible = false;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Recently touched tools first, then catalog order.
  List<McpTool> get _ordered => [
    ...widget.tools.where((tool) => tool.recentChange != null),
    ...widget.tools.where((tool) => tool.recentChange == null),
  ];

  List<McpTool> _matching(List<McpTool> tools) {
    final needle = _search.text.trim().toLowerCase();
    return tools
        .where(
          (tool) =>
              (_access.isEmpty || _access.contains(tool.access)) &&
              (needle.isEmpty ||
                  tool.name.toLowerCase().contains(needle) ||
                  tool.description.toLowerCase().contains(needle)),
        )
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final caption = TextStyle(
      color: AppColors.onSurfaceSubtle(Theme.of(context).brightness),
      fontSize: 12,
    );
    final browsing = widget.tools.length > McpToolBrowser.browseThreshold;
    final shown = _matching(_ordered);
    return SliverMainAxisGroup(
      slivers: [
        if (browsing)
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ..._filters(l10n),
                const SizedBox(height: AppSpacing.fieldGap),
                Text(
                  l10n.mcpToolsShown(shown.length, widget.tools.length),
                  style: caption,
                ),
                const SizedBox(height: AppSpacing.innerGap),
              ],
            ),
          ),
        if (shown.isEmpty)
          SliverToBoxAdapter(
            child: Text(
              widget.tools.isEmpty
                  ? l10n.mcpToolCount(0)
                  : l10n.mcpToolsNoMatches,
              style: caption,
            ),
          )
        else
          AppRecordList(
            itemCount: shown.length,
            itemBuilder: (_, index) {
              final tool = shown[index];
              return McpToolRow(
                key: ValueKey(tool.name),
                tool: tool,
                onTap: switch (widget.onOpen) {
                  null => null,
                  final open => () => open(tool),
                },
              );
            },
          ),
        if (widget.skippedToolCount > 0)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: AppSpacing.innerGap),
              child: Text(
                l10n.mcpToolsSkipped(widget.skippedToolCount),
                style: caption,
              ),
            ),
          ),
      ],
    );
  }

  List<Widget> _filters(AppLocalizations l10n) => [
    AppSearchField(
      controller: _search,
      hint: l10n.mcpToolsSearch,
      onChanged: (_) => setState(() {}),
      filterActive: _filtersVisible || _access.isNotEmpty,
      onToggleFilter: () => setState(() => _filtersVisible = !_filtersVisible),
    ),
    if (_filtersVisible) ...[
      const SizedBox(height: AppSpacing.innerGap),
      Wrap(
        spacing: AppSpacing.chipGap,
        runSpacing: AppSpacing.chipGap,
        children: [
          for (final access in McpToolAccess.values)
            FilterChip(
              selected: _access.contains(access),
              label: Text(mcpAccessLabel(l10n, access)),
              onSelected: (on) => setState(
                () => on ? _access.add(access) : _access.remove(access),
              ),
            ),
        ],
      ),
    ],
  ];
}
