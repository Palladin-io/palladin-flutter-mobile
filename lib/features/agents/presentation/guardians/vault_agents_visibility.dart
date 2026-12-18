import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_sheet_frame.dart';
import '../../../../core/widgets/app_toggle.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../vault/domain/entities/vault_entity.dart';
import '../../domain/agent_guardians.dart';
import '../widgets/agent_avatar.dart';
import '../widgets/agent_format.dart';
import '../widgets/agent_metadata_card.dart';
import 'guardian_flows.dart';
import 'guardian_rows.dart';
import 'guardian_sheets.dart';

/// "Visible to agents" summary on a Vault: the caller's Agents that see it.
/// Renders nothing for a person who looks after no Agent.
class VaultAgentsVisibility extends StatelessWidget {
  const VaultAgentsVisibility({super.key, required this.vaultId});

  final String vaultId;

  @override
  Widget build(BuildContext context) {
    final guardians = AgentGuardians.maybeInstance;
    if (guardians == null) return const SizedBox.shrink();
    return ListenableBuilder(
      listenable: guardians,
      builder: (context, _) {
        final l10n = AppLocalizations.of(context)!;
        final items = guardians.agentsForVault(vaultId);
        if (items.isEmpty) return const SizedBox.shrink();
        final shown = items.where((item) => item.vault.isVisible).length;
        return Padding(
          padding: const EdgeInsets.only(top: AppSpacing.section),
          child: AgentMetadataCard(
            rows: [
              GuardianRow(
                leading: const Icon(Icons.smart_toy_outlined, size: 22),
                title: l10n.guardiansVisibleTo,
                subtitle: shown == items.length
                    ? l10n.guardiansVaultsAll(shown)
                    : l10n.guardiansVaultsSome(shown, items.length),
                trailing: Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: AppColors.onSurfaceSubtle(
                    Theme.of(context).brightness,
                  ),
                ),
                onTap: () => showGuardianSheet<void>(
                  context,
                  _VaultAgentsSheet(
                    guardians: guardians,
                    vault: items.first.vault.vault,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _VaultAgentsSheet extends StatelessWidget {
  const _VaultAgentsSheet({required this.guardians, required this.vault});

  final AgentGuardians guardians;
  final VaultEntity vault;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: guardians,
    builder: (context, _) {
      final l10n = AppLocalizations.of(context)!;
      final items = guardians.agentsForVault(vault.id);
      final hidden = [
        for (final item in items)
          if (!item.vault.shownByMe) item,
      ];
      return AppSheetFrame(
        title: l10n.guardiansVisibleTo,
        subtitle: Text(vault.name),
        // Showing adds nothing to revoke, so it may apply to all at once.
        headerTrailing: hidden.isEmpty
            ? null
            : GuardianRowAction(
                label: l10n.guardiansShowToAll,
                onPressed: () {
                  for (final item in hidden) {
                    guardians.setVaultShown(item.agent.agentId, vault.id, true);
                  }
                },
              ),
        body: AgentMetadataCard(
          rows: [
            for (final item in items)
              MergeSemantics(
                child: Semantics(
                  toggled: item.vault.shownByMe,
                  child: GuardianRow(
                    leading: AgentAvatar(
                      agentId: item.agent.agentId,
                      name: item.agent.name,
                      iconKey: item.agent.iconKey,
                      iconColor: item.agent.iconColor,
                    ),
                    title: agentDisplayName(l10n, item.agent),
                    subtitle: _subtitle(l10n, item.vault),
                    trailing: IgnorePointer(
                      child: AppToggle(
                        value: item.vault.shownByMe,
                        onChanged: (_) {},
                      ),
                    ),
                    onTap: () => GuardianFlows(
                      context,
                      guardians,
                      item.agent,
                    ).setVaultShown(vault, !item.vault.shownByMe),
                  ),
                ),
              ),
          ],
        ),
      );
    },
  );

  static String? _subtitle(AppLocalizations l10n, GuardedVault item) {
    final others = item.shownByOthers.map((person) => person.name).join(', ');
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
