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
    this.selection,
    this.onSelectionChanged,
  });

  final List<McpTool> tools;
  final int skippedToolCount;

  /// Opens the classification of a tool.
  final ValueChanged<McpTool>? onOpen;

  /// Names of the chosen tools; turns rows into a checklist.
  final List<String>? selection;
  final ValueChanged<List<String>>? onSelectionChanged;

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

  /// Recently touched tools first; a checklist keeps catalog order.
  List<McpTool> get _ordered => widget.selection != null
      ? widget.tools
      : [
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

  /// Keeps catalog order and leaves out tools the server no longer offers.
  void _select(Iterable<McpTool> tools, bool checked) {
    final names = tools.map((tool) => tool.name).toSet();
    final current = widget.selection!.toSet();
    final next = checked ? current.union(names) : current.difference(names);
    widget.onSelectionChanged!([
      for (final tool in widget.tools)
        if (next.contains(tool.name)) tool.name,
    ]);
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
    final selection = widget.selection?.toSet();
    final count = l10n.mcpToolsShown(shown.length, widget.tools.length);
    return SliverMainAxisGroup(
      slivers: [
        if (browsing || selection != null)
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (browsing) ...[
                  ..._filters(l10n),
                  const SizedBox(height: AppSpacing.fieldGap),
                ],
                Text(
                  selection == null
                      ? count
                      : '${l10n.mcpScopeSelected(selection.length)} · $count',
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
            itemCount: shown.length + (selection == null ? 0 : 1),
            itemBuilder: (_, row) {
              if (selection != null && row == 0) {
                return _selectAll(l10n, shown, selection);
              }
              final tool = shown[selection == null ? row : row - 1];
              if (selection != null) {
                final selected = selection.contains(tool.name);
                return McpToolRow(
                  key: ValueKey(tool.name),
                  tool: tool,
                  selected: selected,
                  onTap: () => _select([tool], !selected),
                );
              }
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

  Widget _selectAll(
    AppLocalizations l10n,
    List<McpTool> shown,
    Set<String> selection,
  ) => Material(
    color: AppColors.transparent,
    child: CheckboxListTile(
      value: shown.every((tool) => selection.contains(tool.name)),
      onChanged: (checked) => _select(shown, checked ?? false),
      controlAffinity: ListTileControlAffinity.leading,
      dense: true,
      title: Text(
        l10n.mcpToolsSelectAll,
        style: TextStyle(
          color: AppColors.onSurfaceMuted(Theme.of(context).brightness),
          fontSize: 13,
        ),
      ),
    ),
  );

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
