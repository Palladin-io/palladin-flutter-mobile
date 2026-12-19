import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_empty_state.dart';
import '../../../../core/widgets/app_fab.dart';
import '../../../../core/widgets/app_record_list.dart';
import '../../../../core/widgets/app_search_field.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../vault/domain/entities/vault_entity.dart';
import '../../../vault/presentation/widgets/vault_card.dart';
import '../../domain/agent_guardians.dart';
import '../../domain/entities/agent.dart';
import '../widgets/agent_metadata_card.dart';
import 'guardian_flows.dart';
import 'guardian_rows.dart';
import 'guardian_sheets.dart';

/// Owner and guardians of an Agent, shown first in its details.
class GuardiansSection extends StatefulWidget {
  const GuardiansSection({
    super.key,
    required this.guardians,
    required this.agent,
  });

  final AgentGuardians guardians;
  final Agent agent;

  @override
  State<GuardiansSection> createState() => _GuardiansSectionState();
}

class _GuardiansSectionState extends State<GuardiansSection> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final guardians = widget.guardians;
    final data = guardians.of(widget.agent.agentId);
    final flows = GuardianFlows(context, guardians, widget.agent);
    final owner = data.owner;
    final everyone = {?owner?.id, for (final p in data.guardians) p.id};
    final canAdd = data.isOwner && everyone.length < guardians.members.length;
    final query = _search.text.trim().toLowerCase();
    bool matches(GuardianPerson person) =>
        '${guardianName(l10n, person)} '
                '${person.email}'
            .toLowerCase()
            .contains(query);
    final showOwner = owner == null ? query.isEmpty : matches(owner);
    String meta(GuardianPerson person, String role) =>
        '${person.email} · $role';
    final list = ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        AppSpacing.screenH,
        AppSpacing.section,
        AppSpacing.screenH,
        canAdd ? AppFab.scrollClearance(context) : AppSpacing.section,
      ),
      children: [
        AppSearchField(
          controller: _search,
          hint: l10n.guardiansSearch,
          onChanged: (_) => setState(() {}),
          trailing: Tooltip(
            richMessage: hintSpan([
              (title: l10n.guardiansOwner, body: l10n.guardiansRoleOwnerHint),
              (
                title: l10n.guardiansGuardian,
                body: l10n.guardiansRoleGuardianHint,
              ),
            ]),
            triggerMode: TooltipTriggerMode.tap,
            showDuration: const Duration(seconds: 10),
            child: const Icon(
              Icons.info_outline,
              size: 18,
              color: AppColors.textTertiaryMobile,
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.fieldGap),
        AgentMetadataCard(
          rows: [
            if (showOwner)
              GuardianRow(
                leading: owner == null
                    ? Icon(
                        Icons.person_off_outlined,
                        color: AppColors.premium(brightness),
                      )
                    : GuardianAvatar(person: owner),
                title: owner == null
                    ? l10n.guardiansNoOwner
                    : guardianName(l10n, owner),
                subtitle: owner == null
                    ? null
                    : meta(owner, l10n.guardiansOwner),
                trailing: data.canManage
                    ? GuardianIconAction(
                        icon: owner == null
                            ? Icons.manage_accounts_outlined
                            : Icons.swap_horiz,
                        tooltip: owner == null
                            ? l10n.guardiansSetOwner
                            : l10n.guardiansTransfer,
                        onPressed: flows.changeOwner,
                      )
                    : null,
              ),
            for (final person in data.guardians)
              if (matches(person))
                GuardianRow(
                  leading: GuardianAvatar(person: person),
                  title: guardianName(l10n, person),
                  subtitle: meta(person, l10n.guardiansGuardian),
                  trailing: person.id == guardians.me.id
                      ? GuardianIconAction(
                          icon: Icons.logout,
                          tooltip: l10n.guardiansResign,
                          danger: true,
                          onPressed: () => flows.removeGuardian(person),
                        )
                      : data.canManage
                      ? GuardianIconAction(
                          icon: Icons.person_remove_outlined,
                          tooltip: l10n.guardiansRemove,
                          danger: true,
                          onPressed: () => flows.removeGuardian(person),
                        )
                      : null,
                ),
          ],
        ),
      ],
    );
    if (!canAdd) return list;
    return Stack(
      children: [
        Positioned.fill(child: list),
        Positioned(
          right: AppSpacing.screenH,
          bottom: AppFab.overlayInset(context),
          child: AppFab(
            onPressed: flows.addGuardians,
            tooltip: l10n.guardiansAdd,
          ),
        ),
      ],
    );
  }
}

/// The caller's Vaults with their visibility, then counts for other people.
class AgentVaultsTab extends StatefulWidget {
  const AgentVaultsTab({
    super.key,
    required this.guardians,
    required this.agent,
  });

  final AgentGuardians guardians;
  final Agent agent;

  @override
  State<AgentVaultsTab> createState() => _AgentVaultsTabState();
}

class _AgentVaultsTabState extends State<AgentVaultsTab> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final data = widget.guardians.of(widget.agent.agentId);
    final flows = GuardianFlows(context, widget.guardians, widget.agent);
    final own = [
      for (final item in data.vaults)
        if (item.isVisible) item,
    ];
    final canAdd = data.isMine && data.vaults.any((item) => !item.isVisible);
    final query = _search.text.trim().toLowerCase();
    final shown = [
      for (final item in own)
        if (item.vault.name.toLowerCase().contains(query)) item,
    ];
    final list = CustomScrollView(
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
            child: AppSearchField(
              controller: _search,
              hint: l10n.vaultSearchHint,
              onChanged: (_) => setState(() {}),
            ),
          ),
        ),
        if (shown.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: AppEmptyState(
              icon: own.isEmpty ? Icons.shield_outlined : Icons.search,
              title: own.isEmpty
                  ? l10n.guardiansNoVisibleVaults
                  : l10n.vaultSearchEmpty,
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              AppSpacing.screenH,
              AppSpacing.section,
              AppSpacing.screenH,
              canAdd ? AppFab.scrollClearance(context) : AppSpacing.section,
            ),
            sliver: AppRecordList(
              itemCount: shown.length,
              itemBuilder: (context, index) {
                final item = shown[index];
                return VaultCard(
                  compact: true,
                  vault: item.vault,
                  detail: _subtitle(l10n, item),
                  onTap: null,
                  trailing: data.isMine && item.shownByMe
                      ? GuardianIconAction(
                          icon: Icons.visibility_off_outlined,
                          tooltip: l10n.guardiansHide,
                          onPressed: () =>
                              flows.setVaultShown(item.vault, false),
                        )
                      : const SizedBox.shrink(),
                );
              },
            ),
          ),
      ],
    );
    if (!canAdd) return list;
    return Stack(
      children: [
        Positioned.fill(child: list),
        Positioned(
          right: AppSpacing.screenH,
          bottom: AppFab.overlayInset(context),
          child: AppFab(
            onPressed: flows.showVaults,
            tooltip: l10n.guardiansShowVaults,
          ),
        ),
      ],
    );
  }

  static String? _subtitle(AppLocalizations l10n, GuardedVault item) {
    final others = cappedNames(l10n, item.shownByOthers.map((p) => p.name));
    final parts = [
      if (item.accessCount > 0) l10n.guardiansAccessCount(item.accessCount),
      if (others.isNotEmpty)
        item.shownByMe
            ? l10n.guardiansShownAlsoBy(item.shownByOthers.length, others)
            : l10n.guardiansShownBy(item.shownByOthers.length, others),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }
}

/// Owner and visible Vaults in an approval sheet. The choice is kept by
/// [AgentGuardians.hideOnApproval] until the approval succeeds.
class ApprovalOwnershipCard extends StatefulWidget {
  const ApprovalOwnershipCard({
    super.key,
    required this.guardians,
    this.agentId,
  });

  final AgentGuardians guardians;

  /// A pending Agent another member paired keeps that member as its owner.
  final String? agentId;

  @override
  State<ApprovalOwnershipCard> createState() => _ApprovalOwnershipCardState();
}

class _ApprovalOwnershipCardState extends State<ApprovalOwnershipCard> {
  Set<String> _hidden = const {};

  @override
  void initState() {
    super.initState();
    widget.guardians.hideOnApproval(const {});
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final vaults = widget.guardians.myVaults;
    final shown = vaults.length - _hidden.length;
    final owner = switch (widget.agentId) {
      final agentId? => widget.guardians.pairedBy(agentId),
      null => null,
    };
    if (owner != null && owner.id != widget.guardians.me.id) {
      return AgentMetadataCard(
        rows: [
          AgentMetadataRow(
            label: l10n.guardiansOwner,
            value: guardianName(l10n, owner),
          ),
        ],
      );
    }
    return AgentMetadataCard(
      rows: [
        AgentMetadataRow(
          label: l10n.guardiansOwner,
          value: guardianName(l10n, widget.guardians.me),
        ),
        Material(
          color: AppColors.transparent,
          child: InkWell(
            onTap: () => _edit(vaults),
            child: Row(
              children: [
                Expanded(
                  child: AgentMetadataRow(
                    label: l10n.guardiansVisibleVaults,
                    value: shown == 0
                        ? l10n.guardiansVaultsNone
                        : shown == vaults.length
                        ? l10n.guardiansVaultsAll(shown)
                        : l10n.guardiansVaultsSome(shown, vaults.length),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: AppSpacing.lg),
                  child: Icon(
                    Icons.chevron_right,
                    size: 20,
                    color: AppColors.onSurfaceSubtle(
                      Theme.of(context).brightness,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _edit(List<VaultEntity> vaults) async {
    final hidden = await showGuardianSheet<Set<String>>(
      context,
      VisibleVaultsSheet(vaults: vaults, hidden: _hidden),
    );
    if (hidden == null || !mounted) return;
    widget.guardians.hideOnApproval(hidden);
    setState(() => _hidden = hidden);
  }
}
