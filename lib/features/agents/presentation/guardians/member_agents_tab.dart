import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/router/app_router.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_empty_state.dart';
import '../../../../core/widgets/app_record_list.dart';
import '../../../../core/widgets/app_search_field.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../domain/agent_guardians.dart';
import '../../domain/entities/agent.dart';
import '../widgets/agent_card.dart';
import '../widgets/agent_format.dart';

/// Agents a team member owns or guards.
class MemberAgentsTab extends StatefulWidget {
  const MemberAgentsTab({
    super.key,
    required this.guardians,
    required this.userId,
  });

  final AgentGuardians guardians;
  final String userId;

  @override
  State<MemberAgentsTab> createState() => _MemberAgentsTabState();
}

class _MemberAgentsTabState extends State<MemberAgentsTab> {
  final _search = TextEditingController();
  bool _filtersOpen = false;

  /// Null shows every status.
  AgentStatus? _status;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return ListenableBuilder(
      listenable: Listenable.merge([widget.guardians, _search]),
      builder: (context, _) {
        final all = widget.guardians.agentsOf(widget.userId);
        final query = _search.text.trim().toLowerCase();
        final shown = [
          for (final item in all)
            if ((_status == null || item.agent.status == _status) &&
                agentDisplayName(
                  l10n,
                  item.agent,
                ).toLowerCase().contains(query))
              item,
        ];
        return CustomScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.screenH,
                AppSpacing.section,
                AppSpacing.screenH,
                0,
              ),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppSearchField(
                      controller: _search,
                      hint: l10n.agentsSearchHint,
                      filterActive: _filtersOpen,
                      onToggleFilter: () =>
                          setState(() => _filtersOpen = !_filtersOpen),
                    ),
                    if (_filtersOpen) ...[
                      const SizedBox(height: AppSpacing.innerGap),
                      Wrap(
                        spacing: AppSpacing.chipGap,
                        children: [
                          for (final (label, status) in [
                            (l10n.guardiansAll, null),
                            (l10n.agentsStatusActive, AgentStatus.active),
                            (l10n.agentsStatusPending, AgentStatus.pending),
                            (
                              l10n.agentsStatusDeactivated,
                              AgentStatus.deactivated,
                            ),
                          ])
                            ChoiceChip(
                              label: Text(label),
                              selected: _status == status,
                              onSelected: (_) =>
                                  setState(() => _status = status),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
            if (shown.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: AppEmptyState(
                  icon: all.isEmpty ? Icons.smart_toy_outlined : Icons.search,
                  title: all.isEmpty
                      ? l10n.teamMemberAgentsEmpty
                      : l10n.searchResultsEmpty,
                ),
              )
            else
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.screenH,
                  AppSpacing.section,
                  AppSpacing.screenH,
                  AppSpacing.screenBottom,
                ),
                sliver: AppRecordList(
                  itemCount: shown.length,
                  itemBuilder: (context, index) {
                    final item = shown[index];
                    return AgentCard(
                      compact: true,
                      agent: item.agent,
                      role: item.isOwner
                          ? l10n.guardiansOwner
                          : l10n.guardiansGuardian,
                      onTap: widget.guardians.canOpen(item.agent.agentId)
                          ? () => context.push(
                              AppRoutes.agentDetail(item.agent.agentId),
                            )
                          : null,
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }
}
