import '../widgets/agent_avatar.dart';
import '../widgets/agent_status_badge.dart';
import '../../../../core/widgets/app_record_list.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../../../../config/env_config.dart';
import '../../../../core/di/injection.dart';
import '../../../../core/permissions.dart';
import '../../../../core/router/app_router.dart';
import '../../../../core/widgets/app_fab.dart';
import '../../../auth/presentation/bloc/auth_bloc.dart';
import '../../../vault/data/services/agent_discovery_reconciler.dart';
import '../../data/repositories/agent_pairing_repository.dart';
import '../bloc/agent_pairing_cubit.dart';
import '../widgets/add_agent_sheet.dart';
import '../widgets/agent_pairing_sheet.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_screen.dart';
import '../../../../core/widgets/app_search_field.dart';
import '../../../../core/widgets/fab_registrar.dart';
import '../../../../core/widgets/skeleton_box.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../domain/agent_guardians.dart';
import '../../domain/entities/agent.dart';
import '../bloc/agents_cubit.dart';
import '../widgets/agent_card.dart';
import '../widgets/agent_detail_body.dart';
import '../widgets/agent_format.dart';
import '../widgets/approve_agent_sheet.dart';
import '../widgets/deactivate_agent_sheet.dart';
import 'agent_detail_page.dart';

/// Standalone agents screen — the list of every agent for the
/// organization.
///
/// Reached from the bottom-nav "Agents" tab.
///
/// Provides the singleton [AgentsCubit] via [BlocProvider.value] so the
/// provider never takes ownership (and never calls [close]) when the
/// user switches tabs. [load] is triggered only on the first mount —
/// subsequent tab returns reuse the in-memory state; pull-to-refresh
/// handles explicit refresh.
///
/// Layout adapts to the available width: on a narrow phone the list
/// fills the screen and tapping a row pushes [AgentDetailPage]; on a
/// wide screen (tablet / landscape) a split view shows the master list
/// on the left and the selected agent's detail in a pane on the right.
class AgentsPage extends StatefulWidget {
  const AgentsPage({super.key, this.pairingId});

  /// Browser-pairing request to open in the approval sheet, from
  /// `/agent-pairing/<id>`.
  final String? pairingId;

  @override
  State<AgentsPage> createState() => _AgentsPageInitState();
}

class _AgentsPageInitState extends State<AgentsPage> {
  @override
  void initState() {
    super.initState();
    // First open loads (skeleton); returning to the tab does a quiet refresh
    // so the list reflects agents enrolled meanwhile (mobile has no SignalR —
    // staleness is corrected on focus, on app resume, and on push).
    getIt<AgentsCubit>().refresh();
  }

  @override
  Widget build(BuildContext context) {
    return BlocProvider<AgentsCubit>.value(
      value: getIt<AgentsCubit>(),
      child: _AgentsView(pairingId: widget.pairingId),
    );
  }
}

/// Width at or above which the split view kicks in.
const double _kSplitBreakpoint = 720;

class _AgentsView extends StatefulWidget {
  const _AgentsView({this.pairingId});

  final String? pairingId;

  @override
  State<_AgentsView> createState() => _AgentsViewState();
}

class _AgentsViewState extends State<_AgentsView> {
  /// Agent currently open in the split-view detail pane. Always `null`
  /// on a narrow layout — that layout pushes a full page instead.
  String? _selectedAgentId;

  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  final AgentGuardians? _guardians = AgentGuardians.maybeInstance;
  bool _filtersOpen = false;
  bool _showAll = false;

  /// Cached so [FabRegistrar] does not re-register on every rebuild.
  Widget? _cachedFab;
  String? _openedPairingId;

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      final next = _searchController.text.trim();
      if (next == _query) return;
      setState(() => _query = next);
    });
    _schedulePairing();
  }

  @override
  void didUpdateWidget(_AgentsView oldWidget) {
    super.didUpdateWidget(oldWidget);
    _schedulePairing();
  }

  int get _permissions {
    final auth = context.read<AuthBloc>().state;
    return auth is AuthAuthenticated ? auth.permissions : 0;
  }

  void _schedulePairing() {
    final pairingId = widget.pairingId;
    if (pairingId == null || pairingId == _openedPairingId) return;
    _openedPairingId = pairingId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _openPairing(pairingId);
    });
  }

  Future<void> _openPairing(String pairingId) async {
    final l10n = AppLocalizations.of(context)!;
    final permissions = _permissions;
    final languageCode = Localizations.localeOf(context).languageCode;
    final authBloc = context.read<AuthBloc>();
    final agentId = await AgentPairingSheet.show(
      context,
      createCubit: () => AgentPairingCubit(
        repository: getIt<AgentPairingRepository>(),
        pairingId: pairingId,
        canReadApiKeys: (permissions & Permissions.readApiKey) != 0,
        languageCode: languageCode,
        provisionDiscovery: () async {
          // Needs the unlocked member key; a locked session is healed by the
          // reconciler that runs after the next unlock.
          if (authBloc.state case AuthAuthenticated(
            isVaultLocked: false,
            privateKey: final privateKey?,
          )) {
            await getIt<AgentDiscoveryReconciler>().reconcile(privateKey);
          }
        },
      ),
    );
    if (!mounted) return;
    _openedPairingId = null;
    if (agentId == null) {
      context.go(AppRoutes.agents);
      return;
    }
    getIt<AgentsCubit>().refresh(ensureFresh: true);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(l10n.agentPairingSuccess)));
    context.go(AppRoutes.agentDetail(agentId));
  }

  void _openAddAgent() => AddAgentSheet.show(
    context,
    apiBaseUrl: getIt<EnvConfig>().apiBaseUrl,
    canCreateApiKey: (_permissions & Permissions.writeApiKey) != 0,
  );

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// Administrators start with their own Agents; others only receive Agents
  /// they may see. Pending Agents wait for an administrator.
  List<Agent> _scoped(List<Agent> agents) {
    final guardians = _guardians;
    if (guardians == null || !guardians.isAdministrator || _showAll) {
      return agents;
    }
    return [
      for (final agent in agents)
        if (agent.isPending || guardians.listed(agent.agentId).isMine) agent,
    ];
  }

  List<Agent> _filter(List<Agent> agents) {
    if (_query.isEmpty) return agents;
    final needle = _query.toLowerCase();
    return agents
        .where((a) => (a.name ?? '').toLowerCase().contains(needle))
        .toList(growable: false);
  }

  /// Opens [agentId]. On a wide layout the selection updates the inline
  /// detail pane; on a narrow layout it pushes [AgentDetailPage]. Both
  /// layouts share the singleton [AgentsCubit] so list updates are
  /// immediate — no explicit reload on return is needed.
  Future<void> _openAgent(String agentId, bool isSplit) async {
    if (isSplit) {
      setState(() => _selectedAgentId = agentId);
      return;
    }
    await context.push('/agents/$agentId');
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;

    return BlocBuilder<AgentsCubit, AgentsState>(
      builder: (context, state) {
        final scoped = _scoped(state.agents);
        final total = scoped.length;
        final showSummary = state.status == AgentsStatus.loaded && total > 0;
        return AppScreen.titled(
          title: l10n.agentsScreenTitle,
          subtitle: showSummary
              ? l10n.agentsListSummary(
                  total,
                  scoped.where((agent) => agent.isActive).length,
                )
              : null,
          floatingActionButton: FabRegistrar(
            fab: Permissions.canPairAgent(_permissions)
                ? _cachedFab ??= AppFab.shell(
                    onPressed: _openAddAgent,
                    tooltip: l10n.agentAddTitle,
                  )
                : null,
          ),
          body: LayoutBuilder(
            builder: (context, constraints) {
              final isSplit = constraints.maxWidth >= _kSplitBreakpoint;
              // The split view shows an inline detail pane; the narrow
              // layout pushes a full page, so any stale selection is
              // dropped when we shrink below the breakpoint.
              if (!isSplit && _selectedAgentId != null) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted) {
                    setState(() => _selectedAgentId = null);
                  }
                });
              }
              final list = RefreshIndicator(
                color: AppColors.brandRed,
                backgroundColor: AppColors.cardSurface(brightness),
                onRefresh: () => context.read<AgentsCubit>().load(),
                child: _Body(
                  state: state,
                  selectedAgentId: isSplit ? _selectedAgentId : null,
                  onOpenAgent: (id) => _openAgent(id, isSplit),
                  searchController: _searchController,
                  agents: scoped,
                  filtered: _filter(scoped),
                  guardians: _guardians,
                  filters: _guardians?.isAdministrator ?? false
                      ? (
                          open: _filtersOpen,
                          showAll: _showAll,
                          onToggle: () =>
                              setState(() => _filtersOpen = !_filtersOpen),
                          onChanged: (value) =>
                              setState(() => _showAll = value),
                        )
                      : null,
                ),
              );
              if (!isSplit) return list;
              return Row(
                children: [
                  SizedBox(width: 340, child: list),
                  VerticalDivider(
                    width: 1,
                    thickness: 1,
                    color: AppColors.navBorder(brightness),
                  ),
                  Expanded(child: _SplitDetailPane(agentId: _selectedAgentId)),
                ],
              );
            },
          ),
        );
      },
    );
  }
}

/// Switches between the loading / error / empty / loaded states of the
/// agents list.
///
/// The search bar scrolls **with** the list (canonical Vaults pattern): it is
/// the first sliver of a single [CustomScrollView], so an overscroll/bounce
/// never reveals a background strip between a pinned search bar and a separate
/// scroll area. Only the title stays pinned (via [AppScreen.titled]). The
/// remaining slivers swap per state — skeleton, error card, empty state, or the
/// agent cards — and the whole scroll view drives [RefreshIndicator].
class _Body extends StatelessWidget {
  const _Body({
    required this.state,
    required this.selectedAgentId,
    required this.onOpenAgent,
    required this.searchController,
    required this.agents,
    required this.filtered,
    this.guardians,
    this.filters,
  });

  final AgentsState state;
  final String? selectedAgentId;
  final ValueChanged<String> onOpenAgent;
  final TextEditingController searchController;
  final List<Agent> agents;
  final List<Agent> filtered;
  final AgentGuardians? guardians;
  final _AgentFilters? filters;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        // Search scrolls with the content. Header→search gap (headerGap) is
        // owned by the titled header; search→content gap below is fieldGap.
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.screenH,
              AppSpacing.fieldGap,
              AppSpacing.screenH,
              AppSpacing.fieldGap,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppSearchField(
                  controller: searchController,
                  hint: l10n.agentsSearchHint,
                  filterActive: filters?.open ?? false,
                  onToggleFilter: filters?.onToggle,
                ),
                if (filters case final filters? when filters.open) ...[
                  const SizedBox(height: AppSpacing.innerGap),
                  Wrap(
                    spacing: AppSpacing.chipGap,
                    children: [
                      for (final (label, all) in [
                        (l10n.guardiansMine, false),
                        (l10n.guardiansAll, true),
                      ])
                        ChoiceChip(
                          label: Text(label),
                          selected: filters.showAll == all,
                          onSelected: (_) => filters.onChanged(all),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        ...switch (state.status) {
          AgentsStatus.initial ||
          AgentsStatus.loading => const [_AgentsSkeletonSliver()],
          AgentsStatus.error => [
            _AgentsErrorSliver(
              message: agentsErrorMessage(l10n, state.error!),
              onRetry: () => context.read<AgentsCubit>().load(),
            ),
          ],
          AgentsStatus.loaded => _agentsSlivers(
            context,
            agents: agents,
            filtered: filtered,
            selectedAgentId: selectedAgentId,
            onOpenAgent: onOpenAgent,
          ),
        },
      ],
    );
  }

  String? _ownerName(AppLocalizations l10n, Agent agent) {
    final data = agent.isPending ? null : guardians?.listed(agent.agentId);
    if (data == null || data.isOwner) return null;
    return switch (data.owner) {
      final owner? => owner.name,
      null => l10n.guardiansNoOwner,
    };
  }

  List<Widget> _agentsSlivers(
    BuildContext context, {
    required List<Agent> agents,
    required List<Agent> filtered,
    required String? selectedAgentId,
    required ValueChanged<String> onOpenAgent,
  }) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;

    if (agents.isEmpty && state.agents.isNotEmpty) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: Text(
              l10n.guardiansNoneMine,
              style: TextStyle(
                color: AppColors.onSurfaceSubtle(brightness),
                fontSize: 13,
              ),
            ),
          ),
        ),
      ];
    }
    if (agents.isEmpty) {
      return const [
        SliverFillRemaining(hasScrollBody: false, child: _AgentsEmpty()),
      ];
    }
    if (filtered.isEmpty) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: Text(
              l10n.agentsSearchEmpty,
              style: TextStyle(
                color: AppColors.onSurfaceSubtle(brightness),
                fontSize: 13,
              ),
            ),
          ),
        ),
      ];
    }
    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(
          AppSpacing.screenH,
          0,
          AppSpacing.screenH,
          AppSpacing.section,
        ),
        sliver: AppRecordList(
          itemCount: filtered.length,
          itemBuilder: (_, index) {
            final agent = filtered[index];
            return AgentCard(
              compact: true,
              agent: agent,
              ownerName: _ownerName(l10n, agent),
              selected: agent.agentId == selectedAgentId,
              onTap: () => onOpenAgent(agent.agentId),
            );
          },
        ),
      ),
    ];
  }
}

typedef _AgentFilters = ({
  bool open,
  bool showAll,
  VoidCallback onToggle,
  ValueChanged<bool> onChanged,
});

/// Detail pane of the split view — resolves the selected agent from the
/// [AgentsCubit] and renders [AgentDetailBody], or a prompt when nothing
/// is selected yet.
class _SplitDetailPane extends StatelessWidget {
  const _SplitDetailPane({required this.agentId});

  final String? agentId;

  Future<void> _onApprove(BuildContext context, Agent agent) async {
    final result = await ApproveAgentSheet.show(
      context,
      agentId: agent.agentId,
      agent: agent,
      initialName: agent.name,
      initialType: agent.type,
      keyProtection: agent.keyProtection,
    );
    if (result == null || !context.mounted) return;
    await context.read<AgentsCubit>().approveAgent(
      agent.agentId,
      name: result.name,
      type: result.type,
      iconKey: result.iconKey,
      iconColor: result.iconColor,
    );
  }

  Future<void> _onDeactivate(BuildContext context, Agent agent) async {
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await DeactivateAgentSheet.show(
      context,
      agentDisplayName(l10n, agent),
    );
    if (!confirmed || !context.mounted) return;
    await context.read<AgentsCubit>().deactivateAgent(agent.agentId);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;

    if (agentId == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xxxl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.smart_toy_outlined,
                size: 32,
                color: AppColors.onSurfaceSubtle(brightness),
              ),
              const SizedBox(height: AppSpacing.fieldGap),
              Text(
                l10n.agentsSplitPrompt,
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: AppColors.onSurfaceSubtle(brightness),
                  fontSize: 13,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return BlocConsumer<AgentsCubit, AgentsState>(
      listenWhen: (prev, curr) =>
          prev.mutationError != curr.mutationError &&
          curr.mutationError != null,
      listener: (context, state) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(agentsErrorMessage(l10n, state.mutationError!)),
            ),
          );
        context.read<AgentsCubit>().acknowledgeMutationError();
      },
      builder: (context, state) {
        final agent = state.agentById(agentId!);
        if (agent == null) {
          return Center(
            child: Text(
              l10n.agentsDetailNotFound,
              style: TextStyle(
                color: AppColors.onSurface(brightness),
                fontSize: 14,
              ),
            ),
          );
        }
        return Column(
          children: [
            // Pane title — agent name only. The edit affordance now
            // lives inline inside the Details tab, matching the web
            // panel's split-view detail. Top gap (headerGap) is owned by
            // AppScreen.appBar above the split row.
            Padding(
              padding: const EdgeInsets.fromLTRB(
                AppSpacing.screenH,
                0,
                AppSpacing.screenH,
                0,
              ),
              child: Row(
                children: [
                  AgentAvatar(
                    agentId: agent.agentId,
                    name: agent.name,
                    iconKey: agent.iconKey,
                    iconColor: agent.iconColor,
                    size: 28,
                  ),
                  const SizedBox(width: AppSpacing.innerGap),
                  Expanded(
                    child: Text(
                      agentDisplayName(l10n, agent),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: AppColors.onSurface(brightness),
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.innerGap),
                  AgentStatusBadge(status: agent.status),
                ],
              ),
            ),
            Expanded(
              child: AgentDetailBody(
                agent: agent,
                isMutating: state.mutatingAgentId == agent.agentId,
                onApprove: () => _onApprove(context, agent),
                onDeactivate: () => _onDeactivate(context, agent),
                onReactivate: () =>
                    context.read<AgentsCubit>().reactivateAgent(agent.agentId),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// Empty-state for the agents list.
class _AgentsEmpty extends StatelessWidget {
  const _AgentsEmpty();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    // Non-scrollable content: this sits inside the list's
    // SliverFillRemaining(hasScrollBody: false), and the parent
    // CustomScrollView (AlwaysScrollableScrollPhysics) already drives
    // pull-to-refresh. A nested ListView here gets unbounded height and
    // throws a viewport layout exception.
    return Padding(
      // search → empty-state gap (fieldGap) is owned by the search bar above.
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.screenH,
        0,
        AppSpacing.screenH,
        AppSpacing.screenBottom,
      ),
      // Column (mainAxisSize.max) absorbs the height that
      // SliverFillRemaining(hasScrollBody: false) stretches us to, keeping the
      // card at its natural size and pinned to the top, full width.
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.xxl,
              vertical: 28,
            ),
            decoration: BoxDecoration(
              color: AppColors.cardFill(brightness),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.cardBorder(brightness)),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.smart_toy_outlined,
                  size: 32,
                  color: AppColors.onSurfaceSubtle(brightness),
                ),
                const SizedBox(height: AppSpacing.fieldGap),
                Text(
                  l10n.agentsEmpty,
                  style: TextStyle(
                    color: AppColors.onSurface(brightness),
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  l10n.agentsEmptyHint,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.onSurfaceSubtle(brightness),
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Animated skeleton placeholder shown while the agents list loads, as a
/// sliver so it lives in the same scroll view as the (scrolling) search bar.
class _AgentsSkeletonSliver extends StatelessWidget {
  const _AgentsSkeletonSliver();

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      // search → first skeleton gap (fieldGap) is owned by the search bar.
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.screenH,
        0,
        AppSpacing.screenH,
        AppSpacing.screenBottom,
      ),
      sliver: SliverList.list(
        children: List.generate(
          4,
          (i) => Padding(
            padding: const EdgeInsets.only(bottom: AppSpacing.cardGap),
            child: SkeletonBox(
              height: 66,
              delay: Duration(milliseconds: i * 80),
            ),
          ),
        ),
      ),
    );
  }
}

/// Inline error card for a failed agents-list load, with a retry button —
/// rendered as a sliver below the (scrolling) search bar.
class _AgentsErrorSliver extends StatelessWidget {
  const _AgentsErrorSliver({required this.message, required this.onRetry});

  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    return SliverPadding(
      // search → error card gap (fieldGap) is owned by the search bar.
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.screenH,
        0,
        AppSpacing.screenH,
        AppSpacing.screenBottom,
      ),
      sliver: SliverList.list(
        children: [
          Container(
            padding: const EdgeInsets.all(AppSpacing.lg),
            decoration: BoxDecoration(
              color: AppColors.cardFill(brightness),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.cardBorder(brightness)),
            ),
            child: Column(
              children: [
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.onSurface(brightness),
                    fontSize: 13,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
                TextButton(
                  onPressed: onRetry,
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.brandRed,
                  ),
                  child: Text(l10n.agentsRetry),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
