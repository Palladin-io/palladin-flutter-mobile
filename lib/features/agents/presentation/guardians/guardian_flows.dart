import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/router/app_router.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../notifications/presentation/cubit/notification_center_cubit.dart';
import '../../../vault/domain/entities/vault_entity.dart';
import '../../../vault/presentation/widgets/vault_card.dart';
import '../../domain/agent_guardians.dart';
import '../../domain/entities/agent.dart';
import '../../domain/exceptions/agents_exceptions.dart';
import '../bloc/agents_cubit.dart';
import '../widgets/agent_avatar.dart';
import '../widgets/agent_format.dart';
import '../widgets/agent_metadata_card.dart';
import 'guardian_rows.dart';
import 'guardian_sheets.dart';

/// Guardian actions: each collects the person's decision, applies it once and
/// recommends rotation of the Vaults the Agent no longer sees.
class GuardianFlows {
  const GuardianFlows(this.context, this.guardians, this.agent);

  final BuildContext context;
  final AgentGuardians guardians;
  final Agent agent;

  AppLocalizations get _l10n => AppLocalizations.of(context)!;

  /// Runs a request; on failure tells the person why and returns `null`, so
  /// no step continues without the answer it depends on.
  Future<T?> _reporting<T>(Future<T> request) async {
    try {
      return await request;
    } on Exception catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                error is AgentsException
                    ? agentsErrorMessage(_l10n, error.kind)
                    : _l10n.settingsErrorUnknown,
              ),
            ),
          );
      }
      return null;
    }
  }

  Future<void> addGuardians() async {
    final current = guardians.of(agent.agentId);
    final people = await _reporting(
      guardians.candidates(agent.agentId, owner: false),
    );
    if (people == null || !context.mounted) return;
    await _choosePeople(
      current,
      title: _l10n.guardiansAdd,
      confirmLabel: _l10n.guardiansAddConfirm,
      multiple: true,
      confirmsVaults: (_) => current.guardians.isEmpty,
      people: people,
      apply: (people, hidden, dryRun) => guardians.addGuardians(
        agent.agentId,
        [for (final person in people) person.id],
        hiddenVaultIds: hidden,
        dryRun: dryRun,
      ),
    );
  }

  /// The owner hands the Agent over and stays a guardian. An administrator
  /// replaces the owner, who leaves together with the Vaults only they showed.
  Future<void> changeOwner() async {
    final current = guardians.of(agent.agentId);
    final owner = current.owner;
    final handsOver = current.isOwner;
    final guardianIds = {for (final person in current.guardians) person.id};
    final people = await _reporting(
      guardians.candidates(agent.agentId, owner: true),
    );
    if (people == null || !context.mounted) return;
    // One count per candidate, kept while the picker rebuilds.
    final counts = <String, Future<int>>{};
    await _choosePeople(
      current,
      title: owner == null
          ? _l10n.guardiansSetOwner
          : _l10n.guardiansChangeOwner,
      confirmLabel: owner == null
          ? _l10n.guardiansSetOwner
          : _l10n.guardiansTransfer,
      people: people,
      confirmsVaults: (chosen) =>
          handsOver && !guardianIds.contains(chosen.single.id),
      details: owner == null
          ? null
          : (person) => _handover(
              owner,
              counts.putIfAbsent(
                person.id,
                () => guardians.nextOwnerVaultCount(agent.agentId, person.id),
              ),
              handsOver: handsOver,
            ),
      revokedBy: handsOver
          ? null
          : (person) =>
                guardians.reassignOwner(agent.agentId, person.id, dryRun: true),
      apply: (people, hidden, dryRun) => handsOver
          ? guardians.handOver(
              agent.agentId,
              people.single.id,
              hiddenVaultIds: hidden,
              dryRun: dryRun,
            )
          : guardians.reassignOwner(
              agent.agentId,
              people.single.id,
              dryRun: dryRun,
            ),
    );
  }

  Widget _handover(
    GuardianPerson owner,
    Future<int> nextOwnerVaults, {
    required bool handsOver,
  }) => FutureBuilder<int>(
    future: nextOwnerVaults,
    builder: (context, snapshot) => AgentMetadataCard(
      rows: [
        AgentMetadataRow(
          label: handsOver
              ? _l10n.guardiansPreviousOwner
              : _l10n.guardiansLosesCare,
          value: handsOver
              ? '${owner.name} · ${_l10n.guardiansGuardian}'
              : owner.name,
        ),
        AgentMetadataRow(
          label: _l10n.guardiansNewOwnerVaults,
          value: switch (snapshot.data) {
            null => '…',
            0 => _l10n.guardiansVaultsHidden,
            final shown => _l10n.guardiansVaultCount(shown),
          },
        ),
      ],
    ),
  );

  Future<void> removeGuardian(GuardianPerson person) async {
    final resigning = person.id == guardians.me.id;
    final revoked = await _reporting(
      guardians.removeGuardian(agent.agentId, person.id, dryRun: true),
    );
    if (revoked == null || !context.mounted) return;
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
        revoked: revoked,
        confirmLabel: resigning ? _l10n.guardiansResign : _l10n.guardiansRemove,
      ),
    );
    if (confirmed != true) return;
    await _finish(() => guardians.removeGuardian(agent.agentId, person.id));
  }

  /// Shows the caller's Vaults the Agent does not see yet.
  Future<void> showVaults() async {
    final hidden = [
      for (final item in guardians.of(agent.agentId).vaults)
        if (!item.isVisible) item.vault,
    ];
    final chosen = await showGuardianSheet<List<VaultEntity>>(
      context,
      PickerSheet<VaultEntity>(
        title: _l10n.agentsTabVisibleVaults,
        confirmLabel: (_) => _l10n.guardiansShowVaults,
        items: hidden,
        multiple: true,
        label: (_, vault) => vault.name,
        leading: (vault) =>
            VaultIcon(icon: vault.icon, color: vault.color, vaultId: vault.id),
        searchHint: (l10n) => l10n.vaultSearchHint,
        emptyText: (l10n) => l10n.vaultSearchEmpty,
      ),
    );
    if (chosen == null || chosen.isEmpty) return;
    // Showing a Vault never revokes access.
    await _finish(() async {
      for (final vault in chosen.skip(1)) {
        await guardians.setVaultShown(agent.agentId, vault.id, true);
      }
      return guardians.setVaultShown(agent.agentId, chosen.first.id, true);
    });
  }

  Future<void> setVaultShown(VaultEntity vault, bool shown) async {
    Future<RevokedAccess> change({bool dryRun = false}) =>
        guardians.setVaultShown(agent.agentId, vault.id, shown, dryRun: dryRun);
    final revoked = await _reporting(change(dryRun: true));
    if (revoked == null || !context.mounted) return;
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

  /// Picks people and, when [confirmsVaults], lets the owner confirm the
  /// visible Vaults, because a newcomer can learn Entry names through the Agent.
  Future<void> _choosePeople(
    AgentGuardianship current, {
    required String title,
    required String confirmLabel,
    required List<GuardianPerson> people,
    required bool Function(List<GuardianPerson> chosen) confirmsVaults,
    required Future<RevokedAccess> Function(
      List<GuardianPerson> people,
      Set<String> hidden,
      bool dryRun,
    )
    apply,
    bool multiple = false,
    Widget Function(GuardianPerson person)? details,
    Future<RevokedAccess> Function(GuardianPerson person)? revokedBy,
  }) async {
    final anyVisible =
        current.otherVaults.isNotEmpty ||
        current.vaults.any((item) => item.isVisible);
    bool needsVaults(List<GuardianPerson> chosen) =>
        anyVisible && confirmsVaults(chosen);
    final chosen = await showGuardianSheet<List<GuardianPerson>>(
      context,
      MemberPickerSheet(
        title: title,
        confirmLabel: (chosen) => chosen.isNotEmpty && needsVaults(chosen)
            ? _l10n.guardiansNext
            : confirmLabel,
        people: people,
        multiple: multiple,
        details: details,
        revokedBy: revokedBy,
      ),
    );
    if (chosen == null || !context.mounted) return;
    var hidden = const <String>{};
    if (needsVaults(chosen)) {
      String names(GuardedVault item) =>
          cappedNames(_l10n, item.shownByOthers.map((person) => person.name));
      final confirmed = await showGuardianSheet<Set<String>>(
        context,
        VisibleVaultsSheet(
          vaults: [
            for (final item in current.vaults)
              if (item.shownByMe) item.vault,
          ],
          subtitles: {
            for (final item in current.vaults)
              if (item.shownByMe && item.shownByOthers.isNotEmpty)
                item.vault.id: _l10n.guardiansShownAlsoBy(
                  item.shownByOthers.length,
                  names(item),
                ),
          },
          locked: [
            for (final item in current.vaults)
              if (!item.shownByMe && item.isVisible)
                (
                  vault: item.vault,
                  subtitle: _l10n.guardiansShownBy(
                    item.shownByOthers.length,
                    names(item),
                  ),
                ),
          ],
          others: current.otherVaults,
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

  Future<void> _finish(Future<RevokedAccess> Function() apply) async {
    if (!context.mounted) return;
    final name = agentDisplayName(_l10n, agent);
    // Stepping down can remove the Agent page below; the advice outlives it.
    final root = Navigator.of(context, rootNavigator: true);
    final router = GoRouter.maybeOf(context);
    final agents = getIt<AgentsCubit>();
    final revoked = await _reporting(apply());
    if (revoked == null) return;
    await agents.refresh(ensureFresh: true);
    await getIt<NotificationCenterCubit>().refresh();
    if (agents.state.agentById(agent.agentId) == null) {
      router?.go(AppRoutes.agents);
    }
    if (revoked.hiddenVaults.isEmpty || !root.mounted) return;
    await showGuardianSheet<void>(
      root.context,
      RotationAdviceSheet(agentName: name, vaults: revoked.hiddenVaults),
    );
  }
}
