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

  /// Deactivated Agents are deleted with their owner, without a choice.
  late final _agents = [
    for (final agent in widget.guardians.ownedBy(widget.person.id))
      if (!agent.isDeactivated) agent,
  ];

  /// Next owner per Agent; absent deactivates.
  final _owners = <String, GuardianPerson>{};
  bool _eachOpen = false;

  RevokedAccess _remove({bool dryRun = false}) => widget.guardians.removeMember(
    widget.person.id,
    {for (final entry in _owners.entries) entry.key: entry.value.id},
    dryRun: dryRun,
  );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final revoked = _remove(dryRun: true);
    final perAgent = <String, int>{
      for (final item in revoked.byAgent)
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
          if (_vaultsCard(l10n, revoked) case final card?) ...[
            GuardianSectionLabel(l10n.guardiansVaultsTab, gapAbove: true),
            card,
          ],
          const SizedBox(height: AppSpacing.section),
        ],
      ),
      footer: SheetActionButtons(
        onCancel: () => Navigator.of(context).pop(false),
        onConfirm: () {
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
    valueColor: _owners.isEmpty ? AppColors.brandRed : null,
    icon: Icons.expand_more,
    padding: _rowPadding,
    onTap: () => _choose(
      l10n,
      l10n.guardiansAgentsSection,
      (choice) => setState(() {
        _owners.clear();
        if (choice != null) {
          for (final agent in _agents) {
            _owners[agent.agentId] = choice;
          }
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
  /// At most three names, then "+N", so a long list cannot stretch the row.
  static String _capped(
    AppLocalizations l10n,
    List<String> names,
    String separator,
  ) => [
    names.take(3).join(separator),
    if (names.length > 3) l10n.guardiansMoreCount(names.length - 3),
  ].join('\u00A0'); // "+N" never wraps away from the last name.

  /// Access revoked from other people's Vaults, then the Vaults that go with
  /// this person.
  Widget? _vaultsCard(AppLocalizations l10n, RevokedAccess revoked) {
    final solo = widget.guardians.personOnlyVaultCount(widget.person.id);
    if (revoked.count == 0 && solo == 0) return null;
    final brightness = Theme.of(context).brightness;
    final titleStyle = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      color: AppColors.onSurface(brightness),
    );
    // Only the number is red.
    Widget title(String text, int count) => Text.rich(
      TextSpan(
        text: text.substring(0, text.length - '$count'.length),
        children: [
          TextSpan(
            text: '$count',
            style: const TextStyle(color: AppColors.brandRed),
          ),
        ],
      ),
      style: titleStyle,
    );
    final names = _capped(l10n, [
      ...{...revoked.names},
    ], ', ');
    return AgentMetadataCard(
      rows: [
        if (revoked.count > 0)
          Padding(
            padding: _rowPadding,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                title(l10n.guardiansRevoked(revoked.count), revoked.count),
                if (names.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    names,
                    style: TextStyle(
                      fontSize: 12,
                      height: 1.4,
                      color: AppColors.onSurfaceMuted(brightness),
                    ),
                  ),
                ],
              ],
            ),
          ),
        if (solo > 0)
          Padding(
            padding: _rowPadding,
            child: Row(
              children: [
                Expanded(
                  child: title(l10n.guardiansPersonOnlyVaults(solo), solo),
                ),
                Tooltip(
                  message: l10n.guardiansPersonOnlyVaultsHint,
                  triggerMode: TooltipTriggerMode.tap,
                  showDuration: const Duration(seconds: 8),
                  child: Padding(
                    padding: const EdgeInsets.all(AppSpacing.sm),
                    child: Icon(
                      Icons.info_outline,
                      size: 18,
                      color: AppColors.onSurfaceSubtle(brightness),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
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
    return _capped(l10n, [
      for (final MapEntry(key: owner, value: count) in counts.entries)
        '${owner == null ? l10n.guardiansDeactivate : owner.name}: $count',
    ], ' · ');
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
