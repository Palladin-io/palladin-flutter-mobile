import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/router/app_router.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../notifications/presentation/cubit/notification_center_cubit.dart';
import '../../../vault/domain/entities/vault_entity.dart';
import '../../domain/agent_guardians.dart';
import '../../domain/entities/agent.dart';
import '../bloc/agents_cubit.dart';
import '../widgets/agent_avatar.dart';
import '../widgets/agent_format.dart';
import '../widgets/agent_metadata_card.dart';
import 'guardian_rows.dart';
import 'guardian_sheets.dart';

/// Guardian actions: each collects the person's decision, applies it once and
/// recommends rotation when active access was revoked.
class GuardianFlows {
  const GuardianFlows(this.context, this.guardians, this.agent);

  final BuildContext context;
  final AgentGuardians guardians;
  final Agent agent;

  AppLocalizations get _l10n => AppLocalizations.of(context)!;

  Future<void> addGuardians() async {
    final current = guardians.of(agent.agentId);
    final taken = {
      ?current.owner?.id,
      for (final person in current.guardians) person.id,
    };
    await _choosePeople(
      current,
      title: _l10n.guardiansAdd,
      confirmLabel: _l10n.guardiansAddConfirm,
      multiple: true,
      people: [
        for (final person in guardians.members)
          if (!taken.contains(person.id)) person,
      ],
      apply: (people, hidden, dryRun) => guardians.addGuardians(
        agent.agentId,
        [for (final person in people) person.id],
        hiddenVaultIds: hidden,
        dryRun: dryRun,
      ),
    );
  }

  Future<void> changeOwner() async {
    final current = guardians.of(agent.agentId);
    final owner = current.owner;
    await _choosePeople(
      current,
      title: owner == null
          ? _l10n.guardiansSetOwner
          : _l10n.guardiansChangeOwner,
      confirmLabel: owner == null
          ? _l10n.guardiansSetOwner
          : _l10n.guardiansTransfer,
      people: [
        for (final person in guardians.members)
          if (person.id != owner?.id) person,
      ],
      details: owner == null ? null : (person) => _handover(owner, person),
      apply: (people, hidden, dryRun) => guardians.changeOwner(
        agent.agentId,
        people.single.id,
        hiddenVaultIds: hidden,
        dryRun: dryRun,
      ),
    );
  }

  Widget _handover(GuardianPerson owner, GuardianPerson next) {
    final shown = guardians.vaultsShownBy(agent.agentId, next.id);
    return AgentMetadataCard(
      rows: [
        AgentMetadataRow(
          label: _l10n.guardiansPreviousOwner,
          value: '${owner.name} · ${_l10n.guardiansGuardian}',
        ),
        AgentMetadataRow(
          label: _l10n.guardiansNewOwnerVaults,
          value: shown == 0
              ? _l10n.guardiansVaultsHidden
              : _l10n.guardiansVaultCount(shown),
        ),
      ],
    );
  }

  Future<void> removeGuardian(GuardianPerson person) async {
    final resigning = person.id == guardians.me.id;
    final confirmed = await showGuardianSheet<bool>(
      context,
      GuardianConfirmSheet(
        title: resigning
            ? _l10n.guardiansResignTitle
            : _l10n.guardiansRemoveTitle,
        subject: resigning
            ? GuardianRow(
                leading: AgentAvatar(
                  agentId: agent.agentId,
                  name: agent.name,
                  iconKey: agent.iconKey,
                  iconColor: agent.iconColor,
                ),
                title: agentDisplayName(_l10n, agent),
              )
            : GuardianRow(
                leading: GuardianAvatar(person: person),
                title: person.name,
              ),
        revoked: guardians.removeGuardian(
          agent.agentId,
          person.id,
          dryRun: true,
        ),
        confirmLabel: resigning ? _l10n.guardiansResign : _l10n.guardiansRemove,
      ),
    );
    if (confirmed != true) return;
    await _finish(() => guardians.removeGuardian(agent.agentId, person.id));
  }

  Future<void> setVaultShown(VaultEntity vault, bool shown) async {
    RevokedAccess change({bool dryRun = false}) =>
        guardians.setVaultShown(agent.agentId, vault.id, shown, dryRun: dryRun);
    final revoked = change(dryRun: true);
    if (revoked.count > 0) {
      final confirmed = await showGuardianSheet<bool>(
        context,
        GuardianConfirmSheet(
          title: _l10n.guardiansHide,
          subject: VaultVisibilityRow(vault: vault, shown: false),
          revoked: revoked,
          confirmLabel: _l10n.guardiansHide,
        ),
      );
      if (confirmed != true) return;
    }
    await _finish(change);
  }

  /// Picks people and, while one person looks after the Agent, confirms the
  /// visible Vaults, because the next person can learn Entry names through it.
  Future<void> _choosePeople(
    AgentGuardianship current, {
    required String title,
    required String confirmLabel,
    required List<GuardianPerson> people,
    required RevokedAccess Function(
      List<GuardianPerson> people,
      Set<String> hidden,
      bool dryRun,
    )
    apply,
    bool multiple = false,
    Widget Function(GuardianPerson person)? details,
  }) async {
    final confirmsVaults =
        current.owner != null &&
        current.guardians.isEmpty &&
        current.hasVisibleVaults;
    final chosen = await showGuardianSheet<List<GuardianPerson>>(
      context,
      MemberPickerSheet(
        title: title,
        confirmLabel: confirmsVaults ? _l10n.guardiansNext : confirmLabel,
        people: people,
        multiple: multiple,
        details: details,
      ),
    );
    if (chosen == null || !context.mounted) return;
    var hidden = const <String>{};
    if (confirmsVaults) {
      final confirmed = await showGuardianSheet<Set<String>>(
        context,
        VisibleVaultsSheet(
          vaults: [
            for (final item in current.vaults)
              if (item.isVisible) item.vault,
          ],
          foreign: current.otherVaults.firstOrNull,
          newcomers: chosen,
          revokedBy: (hidden) => apply(chosen, hidden, true),
          confirmLabel: confirmLabel,
        ),
      );
      if (confirmed == null) return;
      hidden = confirmed;
    }
    await _finish(() => apply(chosen, hidden, false));
  }

  Future<void> _finish(RevokedAccess Function() apply) async {
    if (!context.mounted) return;
    final name = agentDisplayName(_l10n, agent);
    // Stepping down can remove the Agent page below; the advice outlives it.
    final root = Navigator.of(context, rootNavigator: true);
    final router = GoRouter.maybeOf(context);
    final agents = getIt<AgentsCubit>();
    final revoked = apply();
    await agents.refresh(ensureFresh: true);
    await getIt<NotificationCenterCubit>().refresh();
    if (agents.state.agentById(agent.agentId) == null) {
      router?.go(AppRoutes.agents);
    }
    if (revoked.ownVaults.isEmpty || !root.mounted) return;
    await showGuardianSheet<void>(
      root.context,
      RotationAdviceSheet(agentName: name, vaults: revoked.ownVaults),
    );
  }
}
