import '../../../../core/widgets/app_fab.dart';
import 'package:flutter/material.dart';

import '../../../../core/theme/app_spacing.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../agents/domain/agent_guardians.dart';
import '../../../agents/presentation/guardians/vault_agents_visibility.dart';
import '../../../grants/presentation/widgets/context_grants_tab.dart';

/// Shows grants scoped to the current Vault.
class VaultAgentsTab extends StatelessWidget {
  const VaultAgentsTab({super.key, required this.vaultId});

  final String vaultId;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final grants = ContextGrantsTab(
      vaultId: vaultId,
      emptyTitle: l10n.vaultAgentsEmptyTitle,
      emptyHint: l10n.vaultAgentsEmptyHint,
      contentPadding: EdgeInsets.fromLTRB(
        0,
        AppSpacing.section,
        0,
        AppFab.scrollClearance(context),
      ),
    );
    if (AgentGuardians.maybeInstance == null) return grants;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        VaultAgentsVisibility(vaultId: vaultId),
        Expanded(child: grants),
      ],
    );
  }
}
