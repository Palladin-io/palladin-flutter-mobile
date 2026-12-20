import 'package:flutter/material.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_search_field.dart';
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
  List<Agent> get _agents => [
    for (final item in _plan?.ownedAgents ?? const [])
      if (!item.agent.isDeactivated) item.agent,
  ];

  /// Next owner per Agent; absent deactivates.
  final _owners = <String, GuardianPerson>{};
  bool _eachOpen = false;
  final _eachSearch = TextEditingController();

  @override
  void dispose() {
    _eachSearch.dispose();
    super.dispose();
  }

  Map<String, String> get _successors => {
    for (final entry in _owners.entries) entry.key: entry.value.id,
  };

  /// The last preview stays on screen while the next one loads.
  MemberRemovalPreview? _plan;
  String? _previewKey;

  /// The choice [_plan] describes; Confirm waits until it is the current one.
  String? _planKey;
  Object? _error;
  bool _busy = false;

  void _preview() {
    final key = [
      for (final entry in _owners.entries) '${entry.key}:${entry.value.id}',
    ].join(',');
    if (key == _previewKey) return;
    _previewKey = key;
    _error = null;
    widget.guardians
        .previewMemberRemoval(widget.person.id, _successors)
        .then(
          (plan) {
            if (!mounted || _previewKey != key) return;
            setState(() {
              _plan = plan;
              _planKey = key;
            });
          },
          onError: (Object error) {
            if (mounted && _previewKey == key) setState(() => _error = error);
          },
        );
  }

  Future<void> _confirm() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.guardians.removeMember(widget.person.id, _successors);
    } on Exception catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = error;
        });
      }
      return;
    }
    getIt<AgentsCubit>().refresh(ensureFresh: true);
    if (mounted) Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    _preview();
    final plan = _plan;
    final revoked = plan?.revoked ?? noRevokedAccess;
    final perAgent = <String, int>{
      for (final item in plan?.ownedAgents ?? const [])
        item.agent.agentId: item.revokedCount,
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
            GuardianSectionLabel(
              l10n.guardiansAgentsSection,
              gapAbove: true,
              hint: [
                (
                  title: l10n.guardiansAgentsSection,
                  body: l10n.guardiansRemoveAgentsHint,
                ),
              ],
            ),
            AgentMetadataCard(
              rows: _agents.length <= _collapseAbove
                  ? rows
                  : [_allRow(l10n), _eachRow(l10n, perAgent)],
            ),
          ],
          if (_vaultsCard(l10n, revoked) case final card?) ...[
            GuardianSectionLabel(
              l10n.guardiansVaultsTab,
              gapAbove: true,
              hint: [
                (
                  title: l10n.guardiansVaultsTab,
                  body: l10n.guardiansRemoveVaultsHint,
                ),
              ],
            ),
            card,
          ],
          const SizedBox(height: AppSpacing.section),
        ],
      ),
      footer: GuardianSheetFooter(
        zone: _error == null ? null : GuardianPreviewError(error: _error),
        actions: SheetActionButtons(
          onCancel: () => Navigator.of(context).pop(false),
          // Removal is confirmed only against the preview of the current
          // choice, never a stale or failed one.
          onConfirm: _busy || _error != null || _planKey != _previewKey
              ? null
              : _confirm,
          busy: _busy,
          cancelLabel: l10n.vaultCancel,
          confirmLabel: l10n.guardiansRemove,
          confirmColor: AppColors.primaryAction,
          equalActions: true,
        ),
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
  Widget _eachRow(AppLocalizations l10n, Map<String, int> perAgent) {
    final query = _eachSearch.text.trim().toLowerCase();
    final rows = [
      for (final agent in _agents)
        if (agentDisplayName(l10n, agent).toLowerCase().contains(query))
          _agentRow(l10n, agent, perAgent),
    ];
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
              if (_eachOpen) ...[
                divider,
                Padding(
                  padding: _rowPadding,
                  child: AppSearchField(
                    controller: _eachSearch,
                    hint: l10n.agentsSearchHint,
                    onChanged: (_) => setState(() {}),
                  ),
                ),
                FilterTransition(
                  rows: _eachSearch.text.trim().toLowerCase(),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final row in rows) ...[divider, row],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// Access revoked from other people's Vaults, then the Vaults that go with
  /// this person.
  Widget? _vaultsCard(AppLocalizations l10n, RevokedAccess revoked) {
    final solo = _plan?.deletedVaultCount ?? 0;
    if (revoked.count == 0 && solo == 0) return null;
    final names = cappedNames(l10n, {...revoked.names}, max: 10);
    return AgentMetadataCard(
      rows: [
        if (revoked.count > 0)
          GuardianValueRow(
            label: l10n.guardiansRevokedLabel,
            value: '${revoked.count}',
            valueColor: AppColors.brandRed,
            details: [
              if (names.isNotEmpty) names,
              if (revoked.foreignVaults > 0)
                l10n.guardiansLosesForeignVaults(revoked.foreignVaults),
            ].join('\n'),
          ),
        if (solo > 0)
          GuardianValueRow(
            label: l10n.guardiansPersonOnlyVaultsLabel,
            value: '$solo',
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
    return cappedNames(l10n, separator: ' · ', [
      for (final MapEntry(key: owner, value: count) in counts.entries)
        '${owner == null ? l10n.guardiansDeactivate : owner.name}: $count',
    ]);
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
      for (final person in _plan?.ownerCandidates ?? const <GuardianPerson>[])
        if (person.id != widget.person.id) person,
    ];
    final chosen = await showGuardianSheet<List<String>>(
      context,
      PickerSheet<String>(
        title: title,
        confirmLabel: null,
        items: [deactivate, for (final person in people) person.id],
        label: (l10n, id) => id == deactivate
            ? l10n.guardiansDeactivate
            : l10n.guardiansOwnerNamed(
                guardianName(
                  l10n,
                  people.firstWhere((person) => person.id == id),
                ),
              ),
        leading: (id) => id == deactivate
            ? const Icon(Icons.block, color: AppColors.brandRed)
            : GuardianAvatar(
                person: people.firstWhere((person) => person.id == id),
              ),
        searchHint: (l10n) => l10n.guardiansSearch,
        emptyText: (l10n) => l10n.guardiansNoPeople,
      ),
    );
    final choice = chosen?.firstOrNull;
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
    final valueStyle = labelStyle.copyWith(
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
