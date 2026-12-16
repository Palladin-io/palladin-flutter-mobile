import 'package:flutter/material.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_menu_sheet.dart';
import '../../../../core/widgets/app_sheet_frame.dart';
import '../../../../core/widgets/sheet_action_buttons.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../domain/agent_guardians.dart';
import '../../domain/entities/agent.dart';
import '../bloc/agents_cubit.dart';
import '../widgets/agent_avatar.dart';
import '../widgets/agent_format.dart';
import '../widgets/agent_metadata_card.dart';
import 'guardian_rows.dart';
import 'guardian_sheets.dart';

/// Confirms removing a member and decides what happens to the Agents they own.
class RemoveMemberSheet extends StatefulWidget {
  const RemoveMemberSheet({
    super.key,
    required this.guardians,
    required this.person,
  });

  final AgentGuardians guardians;
  final GuardianPerson person;

  /// Resolves to `true` after the member was removed.
  static Future<bool> show(
    BuildContext context,
    AgentGuardians guardians,
    GuardianPerson person,
  ) async =>
      await showGuardianSheet<bool>(
        context,
        RemoveMemberSheet(guardians: guardians, person: person),
      ) ??
      false;

  @override
  State<RemoveMemberSheet> createState() => _RemoveMemberSheetState();
}

class _RemoveMemberSheetState extends State<RemoveMemberSheet> {
  late final _agents = [
    for (final agent in widget.guardians.ownedBy(widget.person.id))
      if (agent.isActive) agent,
  ];
  final _successors = <String, GuardianPerson>{};

  RevokedAccess _remove({bool dryRun = false}) => widget.guardians.removeMember(
    widget.person.id,
    {for (final entry in _successors.entries) entry.key: entry.value.id},
    dryRun: dryRun,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final sole = widget.guardians.soleVaultCount(widget.person.id);
    return AppSheetFrame(
      title: l10n.guardiansRemoveMember,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AgentMetadataCard(
            rows: [
              GuardianRow(
                leading: GuardianAvatar(person: widget.person),
                title: widget.person.name,
              ),
            ],
          ),
          if (_agents.isNotEmpty) ...[
            GuardianSectionLabel(l10n.guardiansMemberAgents, gapAbove: true),
            AgentMetadataCard(
              rows: [for (final agent in _agents) _agentRow(l10n, agent)],
            ),
          ],
          if (sole > 0)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.section),
              child: GuardianRiskZone(
                title: l10n.guardiansSoleTitle(sole),
                text: l10n.guardiansSoleBody,
              ),
            )
          else
            RevokedAccessZone(revoked: _remove(dryRun: true)),
        ],
      ),
      footer: SheetActionButtons(
        onCancel: () => Navigator.of(context).pop(false),
        onConfirm: sole > 0
            ? null
            : () {
                _remove();
                getIt<AgentsCubit>().refresh(ensureFresh: true);
                Navigator.of(context).pop(true);
              },
        cancelLabel: l10n.vaultCancel,
        confirmLabel: l10n.guardiansRemove,
        confirmColor: AppColors.primaryAction,
        equalActions: true,
      ),
    );
  }

  Widget _agentRow(AppLocalizations l10n, Agent agent) {
    final successor = _successors[agent.agentId];
    return GuardianRow(
      leading: AgentAvatar(
        agentId: agent.agentId,
        name: agent.name,
        iconKey: agent.iconKey,
        iconColor: agent.iconColor,
      ),
      title: agentDisplayName(l10n, agent),
      subtitle: successor == null
          ? l10n.guardiansDeactivate
          : l10n.guardiansOwnerNamed(guardianName(l10n, successor)),
      subtitleColor: successor == null ? AppColors.brandRed : null,
      trailing: Icon(
        Icons.expand_more,
        size: 20,
        color: AppColors.onSurfaceSubtle(Theme.of(context).brightness),
      ),
      onTap: () => _choose(l10n, agent),
    );
  }

  Future<void> _choose(AppLocalizations l10n, Agent agent) async {
    const deactivate = '';
    final people = [
      for (final person in widget.guardians.members)
        if (person.id != widget.person.id) person,
    ];
    final choice = await showAppMenuSheet<String>(
      context: context,
      title: agentDisplayName(l10n, agent),
      items: [
        AppMenuItem(
          value: deactivate,
          icon: Icons.block,
          label: l10n.guardiansDeactivate,
          danger: true,
        ),
        for (final person in people)
          AppMenuItem(
            value: person.id,
            icon: Icons.person_outline,
            label: l10n.guardiansOwnerNamed(guardianName(l10n, person)),
          ),
      ],
    );
    if (choice == null || !mounted) return;
    setState(() {
      _successors.remove(agent.agentId);
      for (final person in people) {
        if (person.id == choice) _successors[agent.agentId] = person;
      }
    });
  }
}
