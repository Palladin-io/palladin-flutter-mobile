import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/status_badge.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../domain/entities/mcp_server.dart';
import '../cubit/mcp_server_states_cubit.dart';

/// List rows stay quiet while healthy; Reconnect wins over Catalog change.
class McpAttentionBadge extends StatefulWidget {
  const McpAttentionBadge({
    super.key,
    required this.states,
    required this.entryId,
  });

  final McpServerStatesCubit states;
  final String entryId;

  @override
  State<McpAttentionBadge> createState() => _McpAttentionBadgeState();
}

class _McpAttentionBadgeState extends State<McpAttentionBadge> {
  @override
  void initState() {
    super.initState();
    widget.states.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return BlocSelector<
      McpServerStatesCubit,
      Map<String, McpServerAttention>,
      McpServerAttention?
    >(
      bloc: widget.states,
      selector: (states) => states[widget.entryId],
      builder: (context, attention) => switch (attention) {
        null => const SizedBox.shrink(),
        McpServerAttention.reconnectRequired => Padding(
          padding: const EdgeInsetsDirectional.only(start: AppSpacing.innerGap),
          child: StatusBadge(
            label: l10n.mcpChipReconnect,
            color: AppColors.brandRed,
          ),
        ),
        McpServerAttention.catalogChange => Padding(
          padding: const EdgeInsetsDirectional.only(start: AppSpacing.innerGap),
          child: StatusBadge(
            label: l10n.mcpChipCatalogChange,
            color: AppColors.vaultPeach,
          ),
        ),
      },
    );
  }
}
