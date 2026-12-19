import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/status_badge.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../vault/domain/entities/vault_entity.dart';
import '../../domain/agent_guardians.dart';
import '../../domain/entities/agent.dart';
import '../widgets/agent_metadata_card.dart';
import 'guardian_flows.dart';
import 'guardian_rows.dart';
import 'guardian_sheets.dart';

/// Owner and guardians of an Agent, shown first in its details.
class GuardiansSection extends StatelessWidget {
  const GuardiansSection({
    super.key,
    required this.guardians,
    required this.agent,
  });

  final AgentGuardians guardians;
  final Agent agent;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final data = guardians.of(agent.agentId);
    final flows = GuardianFlows(context, guardians, agent);
    final owner = data.owner;
    final everyone = {?owner?.id, for (final p in data.guardians) p.id};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(child: GuardianSectionLabel(l10n.guardiansTitle)),
            Tooltip(
              message: l10n.guardiansRolesHint,
              triggerMode: TooltipTriggerMode.tap,
              showDuration: const Duration(seconds: 10),
              child: Padding(
                padding: const EdgeInsets.only(
                  left: AppSpacing.sm,
                  bottom: AppSpacing.innerGap,
                ),
                child: Icon(
                  Icons.info_outline,
                  size: 18,
                  color: AppColors.onSurfaceSubtle(brightness),
                ),
              ),
            ),
          ],
        ),
        AgentMetadataCard(
          rows: [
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
              badge: owner == null
                  ? null
                  : StatusBadge(
                      label: l10n.guardiansOwner,
                      color: AppColors.onSurfaceMuted(brightness),
                    ),
              trailing: data.canManage
                  ? GuardianRowAction(
                      label: owner == null
                          ? l10n.guardiansSetOwner
                          : l10n.guardiansTransfer,
                      onPressed: flows.changeOwner,
                    )
                  : null,
            ),
            for (final person in data.guardians)
              GuardianRow(
                leading: GuardianAvatar(person: person),
                title: guardianName(l10n, person),
                badge: StatusBadge(
                  label: l10n.guardiansGuardian,
                  color: AppColors.onSurfaceMuted(brightness),
                ),
                trailing: person.id == guardians.me.id
                    ? GuardianRowAction(
                        label: l10n.guardiansResign,
                        danger: true,
                        onPressed: () => flows.removeGuardian(person),
                      )
                    : data.canManage
                    ? GuardianRowAction(
                        label: l10n.guardiansRemove,
                        danger: true,
                        onPressed: () => flows.removeGuardian(person),
                      )
                    : null,
              ),
            if (data.isOwner && everyone.length < guardians.members.length)
              GuardianRow(
                leading: Icon(
                  Icons.person_add_alt_outlined,
                  size: 20,
                  color: AppColors.onSurface(brightness),
                ),
                title: l10n.guardiansAdd,
                onTap: flows.addGuardians,
              ),
          ],
        ),
      ],
    );
  }
}

/// The caller's Vaults with their visibility, then counts for other people.
class AgentVaultsTab extends StatelessWidget {
  const AgentVaultsTab({
    super.key,
    required this.guardians,
    required this.agent,
  });

  final AgentGuardians guardians;
  final Agent agent;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final data = guardians.of(agent.agentId);
    final flows = GuardianFlows(context, guardians, agent);
    final own = [
      for (final item in data.vaults)
        if (data.isMine || item.isVisible) item,
    ];
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.screenH,
        vertical: AppSpacing.section,
      ),
      children: [
        if (own.isNotEmpty)
          AgentMetadataCard(
            rows: [
              for (final item in own)
                VaultVisibilityRow(
                  vault: item.vault,
                  shown: item.shownByMe,
                  subtitle: _subtitle(l10n, item),
                  onChanged: data.isMine
                      ? (shown) => flows.setVaultShown(item.vault, shown)
                      : null,
                ),
            ],
          ),
        if (data.otherVaults.isNotEmpty) ...[
          GuardianSectionLabel(
            l10n.guardiansOtherVaults,
            gapAbove: own.isNotEmpty,
          ),
          AgentMetadataCard(
            rows: [
              for (final item in data.otherVaults)
                GuardianRow(
                  leading: GuardianAvatar(person: item.person),
                  title: item.person.name,
                  subtitle: l10n.guardiansVaultCount(item.count),
                ),
            ],
          ),
        ],
        if (own.isEmpty && data.otherVaults.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacing.xxxl),
            child: Text(
              l10n.guardiansNoVisibleVaults,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: AppColors.onSurfaceMuted(Theme.of(context).brightness),
              ),
            ),
          ),
      ],
    );
  }

  static String? _subtitle(AppLocalizations l10n, GuardedVault item) {
    final others = item.shownByOthers.map((p) => p.name).join(', ');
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
