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
      builder: (context, _) => FutureBuilder(
        future: guardians.agentsForVault(vaultId),
        builder: (context, snapshot) {
          final l10n = AppLocalizations.of(context)!;
          final items = snapshot.data ?? const [];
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
      ),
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
    builder: (context, _) => FutureBuilder(
      future: guardians.agentsForVault(vault.id),
      builder: (context, snapshot) {
        final l10n = AppLocalizations.of(context)!;
        // Agents that do not see the Vault yet come first.
        final items = [
          for (final visible in [false, true])
            for (final item in snapshot.data ?? const [])
              if (item.vault.isVisible == visible) item,
        ];
        return AppSheetFrame(
          title: l10n.guardiansVisibleTo,
          subtitle: Text(vault.name),
          scrollable: false,
          bodyPadding: guardianSheetBodyPadding.copyWith(
            bottom: AppSpacing.lg + MediaQuery.viewPaddingOf(context).bottom,
          ),
          body: GuardianSearch(
            hint: l10n.agentsSearchHint,
            builder: (context, matches) {
              final rows = [
                for (final item in items)
                  if (matches(agentDisplayName(l10n, item.agent)))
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
              ];
              return rows.isEmpty ? null : AgentMetadataCard(rows: rows);
            },
          ),
        );
      },
    ),
  );

  static String? _subtitle(AppLocalizations l10n, GuardedVault item) {
    final others = cappedNames(
      l10n,
      item.shownByOthers.map((person) => person.name),
    );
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
