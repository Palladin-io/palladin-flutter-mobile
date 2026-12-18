import 'package:flutter/material.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/app_form_section.dart';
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

/// Confirms removing a member and decides what happens to the Agents they own:
/// one choice for all of them, changed one by one when needed.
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
  /// Above this, single Agents hide behind the shared choice.
  static const _collapseAbove = 3;

  late final _agents = [
    for (final agent in widget.guardians.ownedBy(widget.person.id))
      if (agent.isActive) agent,
  ];

  /// `null` deactivates.
  GuardianPerson? _all;
  final _single = <String, GuardianPerson?>{};

  GuardianPerson? _successor(Agent agent) =>
      _single.containsKey(agent.agentId) ? _single[agent.agentId] : _all;

  RevokedAccess _remove({bool dryRun = false}) =>
      widget.guardians.removeMember(widget.person.id, {
        for (final agent in _agents)
          if (_successor(agent) case final successor?)
            agent.agentId: successor.id,
      }, dryRun: dryRun);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final sole = widget.guardians.soleVaultCount(widget.person.id);
    final revoked = sole > 0 ? null : _remove(dryRun: true);
    final rows = [for (final agent in _agents) _agentRow(l10n, agent)];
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
            if (_agents.length == 1)
              AgentMetadataCard(rows: rows)
            else ...[
              AgentMetadataCard(
                rows: [
                  GuardianRow(
                    leading: const Icon(Icons.smart_toy_outlined, size: 22),
                    title: l10n.guardiansAllAgents(_agents.length),
                    subtitle: _choiceLabel(l10n, _all),
                    subtitleColor: _all == null ? AppColors.brandRed : null,
                    trailing: _chevron(context),
                    onTap: () => _choose(
                      l10n,
                      l10n.guardiansAllAgents(_agents.length),
                      (choice) => setState(() {
                        _all = choice;
                        _single.clear();
                      }),
                    ),
                  ),
                ],
              ),
              if (_agents.length > _collapseAbove)
                AppFormSection(
                  label: l10n.guardiansOneByOne,
                  summary: _single.isEmpty
                      ? ''
                      : l10n.guardiansChangedCount(_single.length),
                  showCollapsedDivider: false,
                  showExpandedDivider: false,
                  child: AgentMetadataCard(rows: rows),
                )
              else ...[
                GuardianSectionLabel(l10n.guardiansOneByOne, gapAbove: true),
                AgentMetadataCard(rows: rows),
              ],
            ],
          ],
        ],
      ),
      footer: GuardianSheetFooter(
        zone: sole > 0
            ? GuardianRiskZone(
                title: l10n.guardiansSoleTitle(sole),
                text: l10n.guardiansSoleBody,
              )
            : _revokedZone(l10n, revoked!),
        actions: SheetActionButtons(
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
      ),
    );
  }

  /// One total; the per-Agent breakdown opens on demand.
  Widget? _revokedZone(AppLocalizations l10n, RevokedAccess revoked) {
    if (revoked.count == 0) return null;
    if (revoked.byAgent.length < 2) {
      return GuardianSheetFooter.revokedZone(l10n, revoked);
    }
    return GuardianRiskZone(
      title: l10n.guardiansRevoked(revoked.count),
      text: l10n.guardiansRevokedAgents(revoked.byAgent.length),
      action: GuardianRowAction(
        label: l10n.guardiansShowDetails,
        onPressed: () => showGuardianSheet<void>(
          context,
          _RevokedBreakdownSheet(
            revoked: revoked,
            agents: {for (final agent in _agents) agent.agentId: agent},
          ),
        ),
      ),
    );
  }

  String _choiceLabel(AppLocalizations l10n, GuardianPerson? successor) =>
      successor == null
      ? l10n.guardiansDeactivate
      : l10n.guardiansOwnerNamed(guardianName(l10n, successor));

  Widget _chevron(BuildContext context) => Icon(
    Icons.expand_more,
    size: 20,
    color: AppColors.onSurfaceSubtle(Theme.of(context).brightness),
  );

  Widget _agentRow(AppLocalizations l10n, Agent agent) {
    final successor = _successor(agent);
    return GuardianRow(
      leading: AgentAvatar(
        agentId: agent.agentId,
        name: agent.name,
        iconKey: agent.iconKey,
        iconColor: agent.iconColor,
      ),
      title: agentDisplayName(l10n, agent),
      subtitle: _choiceLabel(l10n, successor),
      subtitleColor: successor == null ? AppColors.brandRed : null,
      trailing: _chevron(context),
      onTap: () => _choose(
        l10n,
        agentDisplayName(l10n, agent),
        (choice) => setState(() {
          if (choice == _all) {
            _single.remove(agent.agentId);
          } else {
            _single[agent.agentId] = choice;
          }
        }),
      ),
    );
  }

  Future<void> _choose(
    AppLocalizations l10n,
    String title,
    ValueChanged<GuardianPerson?> onChosen,
  ) async {
    const deactivate = '';
    final people = [
      for (final person in widget.guardians.members)
        if (person.id != widget.person.id) person,
    ];
    final choice = await showAppMenuSheet<String>(
      context: context,
      title: title,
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
    onChosen(people.where((person) => person.id == choice).firstOrNull);
  }
}

class _RevokedBreakdownSheet extends StatelessWidget {
  const _RevokedBreakdownSheet({required this.revoked, required this.agents});

  final RevokedAccess revoked;
  final Map<String, Agent> agents;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AppSheetFrame(
      title: l10n.guardiansRevoked(revoked.count),
      showClose: true,
      onClose: () => Navigator.of(context).pop(),
      body: AgentMetadataCard(
        rows: [
          for (final item in revoked.byAgent)
            if (agents[item.agentId] case final agent?)
              GuardianRow(
                leading: AgentAvatar(
                  agentId: agent.agentId,
                  name: agent.name,
                  iconKey: agent.iconKey,
                  iconColor: agent.iconColor,
                ),
                title: agentDisplayName(l10n, agent),
                subtitle: revokedAccessText(l10n, (
                  names: item.names,
                  foreign: item.foreign,
                  hiddenVaults: const [],
                  byAgent: const [],
                )),
              ),
        ],
      ),
    );
  }
}
