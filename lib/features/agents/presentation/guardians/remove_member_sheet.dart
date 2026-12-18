import 'package:flutter/material.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_menu_sheet.dart';
import '../../../../core/widgets/app_sheet_frame.dart';
import '../../../../core/widgets/app_toggle.dart';
import '../../../../core/widgets/app_segmented_control.dart';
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

part 'remove_member_variants.dart';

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

  /// Next owner per Agent; absent deactivates.
  final _owners = <String, GuardianPerson>{};
  bool _eachOpen = false;

  // Variant state for the design review sheets.
  bool _stepTwo = false;
  bool _radioTransfer = false;
  bool _defaultApplied = false;

  RevokedAccess _remove({bool dryRun = false}) => widget.guardians.removeMember(
    widget.person.id,
    {for (final entry in _owners.entries) entry.key: entry.value.id},
    dryRun: dryRun,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    if (widget.guardians.removalVariant == 10) _defaultToMe();
    final sole = widget.guardians.soleVaultCount(widget.person.id);
    final revoked = sole > 0 ? null : _remove(dryRun: true);
    final perAgent = <String, int>{
      for (final item in revoked?.byAgent ?? const [])
        item.agentId: item.names.length + item.foreign,
    };
    if (widget.guardians.removalVariant case final variant
        when variant > 0 && _agents.isNotEmpty) {
      return _variant(variant, l10n, sole, revoked, perAgent);
    }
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
              ),
            ],
          ),
          if (_agents.isNotEmpty) ...[
            GuardianSectionLabel(
              l10n.guardiansMemberOwnedBy(widget.person.name, _agents.length),
              gapAbove: true,
            ),
            if (_agents.length <= _collapseAbove)
              AgentMetadataCard(rows: rows)
            else ...[
              _ChoiceRow(
                leading: _AgentStack(agents: _agents),
                leadingWidth: _AgentStack.marksWidth(_agents),
                leadingText: _AgentStack.moreText(_agents),
                label: l10n.guardiansAgentsChoice,
                value: _commonChoice(l10n),
                valueColor: _owners.isEmpty ? AppColors.brandRed : null,
                icon: Icons.expand_more,
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                onTap: () => _choose(
                  l10n,
                  l10n.guardiansMemberOwnedBy(
                    widget.person.name,
                    _agents.length,
                  ),
                  (choice) => setState(() {
                    _owners.clear();
                    if (choice != null) {
                      for (final agent in _agents) {
                        _owners[agent.agentId] = choice;
                      }
                    }
                  }),
                ),
              ),
              _ChoiceRow(
                label: l10n.guardiansOneByOne,
                value: _distribution(l10n),
                icon: Icons.expand_more,
                expanded: _eachOpen,
                padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
                onTap: () => setState(() => _eachOpen = !_eachOpen),
              ),
              // The sheet grows with the list, so its actions move smoothly.
              AnimatedSize(
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 220),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: _eachOpen
                    ? Padding(
                        padding: const EdgeInsets.symmetric(
                          vertical: AppSpacing.xs,
                        ),
                        child: AgentMetadataCard(rows: rows),
                      )
                    : const SizedBox(width: double.infinity),
              ),
            ],
          ],
          // With the footer's own top padding this keeps one section gap
          // above the pinned zone; a collapsed header already ends in it.
          if (_agents.length <= _collapseAbove)
            const SizedBox(height: AppSpacing.xs),
        ],
      ),
      footer: GuardianSheetFooter(
        zone: sole > 0
            ? GuardianRiskZone(
                title: l10n.guardiansSoleTitle(sole),
                text: l10n.guardiansSoleBody,
              )
            : _consequences(l10n, revoked!),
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

  /// What the current choices do; only the lines that are not zero.
  Widget? _consequences(AppLocalizations l10n, RevokedAccess revoked) {
    final deactivated = _agents
        .where(
          (agent) =>
              !_owners.containsKey(agent.agentId) && !agent.isDeactivated,
        )
        .length;
    final lines = [
      if (deactivated > 0) l10n.guardiansToDeactivate(deactivated),
      if (_owners.isNotEmpty) l10n.guardiansHandedOver(_owners.length),
      if (revoked.count > 0) l10n.guardiansRevoked(revoked.count),
    ];
    if (lines.isEmpty) return null;
    return GuardianRiskZone(
      title: lines.first,
      text: [
        ...lines.skip(1),
        if (revoked.count > 0) revokedAccessText(l10n, revoked),
      ].join('\n'),
      maxLines: 3,
    );
  }

  String _choiceLabel(AppLocalizations l10n, GuardianPerson? owner) =>
      owner == null
      ? l10n.guardiansDeactivate
      : l10n.guardiansOwnerNamed(guardianName(l10n, owner));

  String _commonChoice(AppLocalizations l10n) {
    final choices = {for (final agent in _agents) _owners[agent.agentId]};
    return choices.length == 1
        ? _choiceLabel(l10n, choices.single)
        : l10n.guardiansMixed;
  }

  /// How many Agents go where, e.g. "Piotr Nowak: 19 · Dezaktywuj: 1".
  String _distribution(AppLocalizations l10n) {
    final counts = <GuardianPerson?, int>{};
    for (final agent in _agents) {
      counts.update(
        _owners[agent.agentId],
        (count) => count + 1,
        ifAbsent: () => 1,
      );
    }
    return [
      for (final MapEntry(key: owner, value: count) in counts.entries)
        '${owner == null ? l10n.guardiansDeactivate : owner.name}: $count',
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
    final owner = _owners[agent.agentId];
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
        _choiceLabel(l10n, owner),
        if (revoked > 0) l10n.guardiansRevoked(revoked),
      ].join(' · '),
      subtitleColor: owner == null ? AppColors.brandRed : null,
      trailing: _chevron(context),
      onTap: () => _choose(
        l10n,
        agentDisplayName(l10n, agent),
        (choice) => setState(
          () => choice == null
              ? _owners.remove(agent.agentId)
              : _owners[agent.agentId] = choice,
        ),
      ),
    );
  }

  void _update(VoidCallback change) => setState(change);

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

/// The first few Agents and how many more, so the shared choice reads as
/// these Agents.
class _AgentStack extends StatelessWidget {
  const _AgentStack({required this.agents, this.compact = false});

  static const _shown = 3;
  static const _size = 22.0;
  static const _step = 14.0;

  final List<Agent> agents;

  /// Fits the 40dp leading slot of a row, without the count.
  final bool compact;

  static double marksWidth(List<Agent> agents) =>
      _size + _step * (agents.length.clamp(1, _shown) - 1) + AppSpacing.xs;

  static String? moreText(List<Agent> agents) =>
      agents.length > _shown ? '+${agents.length - _shown}' : null;

  @override
  Widget build(BuildContext context) {
    final first = agents.take(_shown).toList();
    final more = compact ? 0 : agents.length - first.length;
    final size = compact ? 20.0 : _size;
    final step = compact ? 10.0 : _step;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: size + step * (first.length - 1),
          height: size,
          child: Stack(
            children: [
              for (final (index, agent) in first.indexed)
                Positioned(
                  left: step * index,
                  child: AgentAvatar(
                    agentId: agent.agentId,
                    name: agent.name,
                    iconKey: agent.iconKey,
                    iconColor: agent.iconColor,
                    size: size,
                  ),
                ),
            ],
          ),
        ),
        if (more > 0) ...[
          const SizedBox(width: AppSpacing.xs),
          Text(
            '+$more',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: AppColors.onSurfaceMuted(Theme.of(context).brightness),
            ),
          ),
        ],
      ],
    );
  }
}

/// Compact choice row in the section label rhythm: label, chevron and the
/// current value, which moves under the label when both do not fit.
class _ChoiceRow extends StatelessWidget {
  const _ChoiceRow({
    required this.label,
    required this.value,
    required this.icon,
    required this.padding,
    required this.onTap,
    this.leading,
    this.leadingWidth,
    this.leadingText,
    this.valueColor,
    this.expanded,
  });

  final String label;
  final String value;
  final Color? valueColor;
  final IconData icon;
  final EdgeInsets padding;
  final VoidCallback onTap;
  final Widget? leading;

  /// Width of [leading] apart from its [leadingText], for the fit check.
  final double? leadingWidth;
  final String? leadingText;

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
        if (leading != null) ...[
          leading!,
          const SizedBox(width: AppSpacing.innerGap),
        ],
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
              final valueText = Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: valueStyle,
              );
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
                    Expanded(child: valueText),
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

  /// Leading marks, label, chevron and the whole value on one line.
  bool _fits(
    BuildContext context,
    double width,
    TextStyle labelStyle,
    TextStyle valueStyle,
  ) {
    final scaler = MediaQuery.textScalerOf(context);
    double measure(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(
          text: text,
          style: DefaultTextStyle.of(context).style.merge(style),
        ),
        textDirection: Directionality.of(context),
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final result = painter.width;
      painter.dispose();
      return result;
    }

    final marks = leadingWidth;
    return (marks == null
                ? 0
                : marks +
                      measure(leadingText ?? '', labelStyle) +
                      AppSpacing.innerGap) +
            measure(label, labelStyle) +
            AppSpacing.xs +
            16 +
            AppSpacing.innerGap +
            measure(value, valueStyle) <=
        width;
  }
}
