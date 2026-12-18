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

  late final _agents = widget.guardians.ownedBy(widget.person.id);

  /// Chosen next owner per Agent; `null` deactivates, absent is not chosen.
  final _choices = <String, GuardianPerson?>{};
  bool _eachOpen = false;

  bool get _allChosen =>
      _agents.every((agent) => _choices.containsKey(agent.agentId));

  RevokedAccess _remove({bool dryRun = false}) =>
      widget.guardians.removeMember(widget.person.id, {
        for (final MapEntry(key: agentId, value: owner) in _choices.entries)
          if (owner != null) agentId: owner.id,
      }, dryRun: dryRun);

  /// Access of Agents without a choice is not counted yet.
  RevokedAccess _counted(RevokedAccess all) {
    final byAgent = [
      for (final item in all.byAgent)
        if (_choices.containsKey(item.agentId) ||
            !_agents.any((agent) => agent.agentId == item.agentId))
          item,
    ];
    return (
      names: [for (final item in byAgent) ...item.names],
      foreign: byAgent.fold(0, (sum, item) => sum + item.foreign),
      hiddenVaults: const [],
      byAgent: byAgent,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final sole = widget.guardians.soleVaultCount(widget.person.id);
    final revoked = sole > 0 ? null : _counted(_remove(dryRun: true));
    final perAgent = <String, int>{
      for (final item in revoked?.byAgent ?? const [])
        item.agentId: item.names.length + item.foreign,
    };
    final rows = [
      for (final agent in _agents) _agentRow(l10n, agent, perAgent),
    ];
    return AppSheetFrame(
      title: l10n.guardiansRemoveMember,
      bodyPadding: const EdgeInsets.fromLTRB(
        AppSpacing.screenH,
        AppSpacing.lg,
        AppSpacing.screenH,
        0,
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AgentMetadataCard(
            rows: [
              GuardianRow(
                leading: GuardianAvatar(person: widget.person),
                title: widget.person.name,
                subtitle: _agents.isEmpty
                    ? null
                    : l10n.guardiansOwnerOf(_agents.length),
              ),
            ],
          ),
          if (_agents.isNotEmpty) ...[
            GuardianSectionLabel(l10n.guardiansAgentsSection, gapAbove: true),
            AgentMetadataCard(
              rows: _agents.length <= _collapseAbove
                  ? rows
                  : [_allRow(l10n), _eachRow(l10n, rows)],
            ),
          ],
          if (_vaultsCard(l10n, sole, revoked) case final card?) ...[
            GuardianSectionLabel(l10n.guardiansVaultsTab, gapAbove: true),
            card,
          ],
          const SizedBox(height: AppSpacing.section),
        ],
      ),
      footer: SheetActionButtons(
        onCancel: () => Navigator.of(context).pop(false),
        onConfirm: sole > 0 || !_allChosen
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

  static const _rowPadding = EdgeInsets.symmetric(
    horizontal: AppSpacing.lg,
    vertical: AppSpacing.md,
  );

  Widget _allRow(AppLocalizations l10n) => _ChoiceRow(
    label: l10n.guardiansAllChoice,
    value: _commonChoice(l10n),
    valueColor: _choiceColor(_commonOwner),
    icon: Icons.expand_more,
    padding: _rowPadding,
    onTap: () => _choose(
      l10n,
      l10n.guardiansAgentsSection,
      (choice) => setState(() {
        for (final agent in _agents) {
          _choices[agent.agentId] = choice;
        }
      }),
    ),
  );

  /// The per-Agent rows open inside the same card; the sheet grows smoothly.
  Widget _eachRow(AppLocalizations l10n, List<Widget> rows) {
    final divider = Divider(
      height: 1,
      color: AppColors.cardBorder(Theme.of(context).brightness),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _ChoiceRow(
          label: l10n.guardiansOneByOne,
          value: _distribution(l10n),
          icon: Icons.expand_more,
          expanded: _eachOpen,
          padding: _rowPadding,
          onTap: () => setState(() => _eachOpen = !_eachOpen),
        ),
        AnimatedSize(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_eachOpen)
                for (final row in rows) ...[divider, row],
            ],
          ),
        ),
      ],
    );
  }

  /// Revoked access, or the Vaults that would lose their last member.
  Widget? _vaultsCard(AppLocalizations l10n, int sole, RevokedAccess? revoked) {
    final (title, count, text) = sole > 0
        ? (l10n.guardiansSoleTitle(sole), '$sole', l10n.guardiansSoleBody)
        : revoked!.count == 0
        ? (null, null, null)
        : (
            l10n.guardiansRevoked(revoked.count),
            '${revoked.count}',
            {...revoked.names}.join(', '),
          );
    final foreign = sole > 0 ? 0 : revoked!.foreign;
    if (title == null) return null;
    final brightness = Theme.of(context).brightness;
    // Only the number is red.
    final head = title.substring(0, title.length - count!.length);
    return AgentMetadataCard(
      rows: [
        Padding(
          padding: _rowPadding,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text.rich(
                TextSpan(
                  text: head,
                  children: [
                    TextSpan(
                      text: count,
                      style: const TextStyle(color: AppColors.brandRed),
                    ),
                  ],
                ),
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppColors.onSurface(brightness),
                ),
              ),
              if (text!.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  text,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.4,
                    color: AppColors.onSurfaceMuted(brightness),
                  ),
                ),
              ],
              if (foreign > 0) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(
                  l10n.guardiansOthersNoAccess(foreign),
                  style: TextStyle(
                    fontSize: 12,
                    color: AppColors.onSurfaceSubtle(brightness),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// Labels a choice; [chosen] is false while the Agent has none.
  String _choiceLabel(
    AppLocalizations l10n,
    GuardianPerson? owner, {
    bool chosen = true,
  }) => !chosen
      ? l10n.guardiansPickOwner
      : owner == null
      ? l10n.guardiansDeactivate
      : l10n.guardiansOwnerNamed(guardianName(l10n, owner));

  /// Deactivation in red, a missing choice in the warning accent.
  Color? _choiceColor(({bool chosen, GuardianPerson? owner})? choice) =>
      switch (choice) {
        (chosen: false, owner: _) => AppColors.premium(
          Theme.of(context).brightness,
        ),
        (chosen: true, owner: null) => AppColors.brandRed,
        _ => null,
      };

  ({bool chosen, GuardianPerson? owner}) _choiceOf(Agent agent) => (
    chosen: _choices.containsKey(agent.agentId),
    owner: _choices[agent.agentId],
  );

  /// The one choice all Agents share, or `null` when they differ.
  ({bool chosen, GuardianPerson? owner})? get _commonOwner {
    final choices = {for (final agent in _agents) _choiceOf(agent)};
    return choices.length == 1 ? choices.single : null;
  }

  String _commonChoice(AppLocalizations l10n) => switch (_commonOwner) {
    final common? => _choiceLabel(l10n, common.owner, chosen: common.chosen),
    null => l10n.guardiansMixed,
  };

  /// How many Agents go where, e.g. "Piotr Nowak: 19 · Bez wyboru: 1".
  String _distribution(AppLocalizations l10n) {
    final counts = <({bool chosen, GuardianPerson? owner}), int>{};
    for (final agent in _agents) {
      counts.update(_choiceOf(agent), (count) => count + 1, ifAbsent: () => 1);
    }
    return [
      for (final MapEntry(key: choice, value: count) in counts.entries)
        '${switch (choice) {
          (chosen: false, owner: _) => l10n.guardiansUnchosen,
          (chosen: true, owner: null) => l10n.guardiansDeactivate,
          (chosen: true, owner: final owner?) => owner.name,
        }}: $count',
    ].join(' · ');
  }

  Widget _chevron(BuildContext context) => Icon(
    Icons.expand_more,
    size: 20,
    color: AppColors.onSurfaceSubtle(Theme.of(context).brightness),
  );

  Widget _agentRow(
    AppLocalizations l10n,
    Agent agent,
    Map<String, int> perAgent,
  ) {
    final choice = _choiceOf(agent);
    final revoked = perAgent[agent.agentId] ?? 0;
    return GuardianRow(
      leading: AgentAvatar(
        agentId: agent.agentId,
        name: agent.name,
        iconKey: agent.iconKey,
        iconColor: agent.iconColor,
      ),
      title: agentDisplayName(l10n, agent),
      subtitle: [
        _choiceLabel(l10n, choice.owner, chosen: choice.chosen),
        if (revoked > 0) l10n.guardiansRevoked(revoked),
      ].join(' · '),
      subtitleColor: _choiceColor(choice),
      trailing: _chevron(context),
      onTap: () => _choose(
        l10n,
        agentDisplayName(l10n, agent),
        (owner) => setState(() => _choices[agent.agentId] = owner),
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

/// Compact choice row in the section label rhythm: label, chevron and the
/// Compact choice row in the section label rhythm: label, chevron and the
/// current value, which moves under the label when both do not fit.
class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    required this.label,
    required this.value,
    required this.icon,
    required this.padding,
    required this.onTap,
    this.valueColor,
    this.expanded,
  });

  final String label;
  final String value;
  final Color? valueColor;
  final IconData icon;
  final EdgeInsets padding;
  final VoidCallback onTap;

  /// Set for a row that expands content below it; turns the chevron.
  final bool? expanded;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final labelStyle = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      color: AppColors.onSurface(brightness),
    );
    final valueStyle = TextStyle(
      fontSize: 12,
      color: valueColor ?? AppColors.onSurfaceMuted(brightness),
    );
    final head = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(child: Text(label, maxLines: 1, style: labelStyle)),
        const SizedBox(width: AppSpacing.xs),
        AnimatedRotation(
          turns: expanded == true ? 0.5 : 0,
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          child: Icon(
            icon,
            size: 16,
            color: AppColors.onSurfaceSubtle(brightness),
          ),
        ),
      ],
    );
    return Semantics(
      button: true,
      expanded: expanded,
      label: '$label: $value',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: padding,
          child: LayoutBuilder(
            builder: (context, constraints) {
              if (_fits(
                context,
                constraints.maxWidth,
                labelStyle,
                valueStyle,
              )) {
                return Row(
                  children: [
                    head,
                    const SizedBox(width: AppSpacing.innerGap),
                    Expanded(
                      child: Text(
                        value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.end,
                        style: valueStyle,
                      ),
                    ),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  head,
                  const SizedBox(height: AppSpacing.xxs),
                  Text(value, style: valueStyle),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  /// Label, chevron and the whole value on one line.
  bool _fits(
    BuildContext context,
    double width,
    TextStyle labelStyle,
    TextStyle valueStyle,
  ) {
    double measure(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final result = painter.width;
      painter.dispose();
      return result;
    }

    return measure(label, labelStyle) +
            AppSpacing.xs +
            16 +
            AppSpacing.innerGap +
            measure(value, valueStyle) <=
        width;
  }
}
