part of 'remove_member_sheet.dart';

/// Alternative layouts of the removal sheet for the owner's design review
/// (`?variant=1..10`). They share the choices, removal and revoked access.
extension _RemovalVariants on _RemoveMemberSheetState {
  Widget _variant(
    int variant,
    AppLocalizations l10n,
    int sole,
    RevokedAccess? revoked,
    Map<String, int> perAgent,
  ) {
    final count = _agents.length;
    final person = AgentMetadataCard(
      rows: [
        GuardianRow(
          leading: GuardianAvatar(person: widget.person),
          title: widget.person.name,
        ),
      ],
    );
    Widget? zone = sole > 0
        ? GuardianRiskZone(
            title: l10n.guardiansSoleTitle(sole),
            text: l10n.guardiansSoleBody,
          )
        : GuardianSheetFooter.revokedZone(l10n, revoked!);
    Widget? subtitle;
    var confirmLabel = l10n.guardiansRemove;
    VoidCallback? confirm = sole > 0 ? null : _confirmRemoval;
    final List<Widget> body;
    switch (variant) {
      case 1:
        body = [
          person,
          _gap,
          AgentMetadataCard(
            rows: [_commonRow(l10n, l10n.guardiansAgentsN(count))],
          ),
          Align(
            alignment: Alignment.centerRight,
            child: GuardianRowAction(
              label: l10n.guardiansChangeEach,
              onPressed: () => _openEach(l10n, perAgent),
            ),
          ),
        ];
      case 2:
        final handing = _handOverTarget;
        body = [
          person,
          _gap,
          AgentMetadataCard(
            rows: [
              GuardianRow(
                leading: const Icon(Icons.swap_horiz, size: 22),
                title: l10n.guardiansHandOverAgents,
                subtitle: l10n.guardiansAgentsCount(count),
                trailing: IgnorePointer(
                  child: AppToggle(value: handing != null, onChanged: (_) {}),
                ),
                onTap: () => handing != null
                    ? _setAll(null)
                    : _pickPerson(l10n, l10n.guardiansNewAgentsOwner),
              ),
              if (handing != null) _ownerRow(l10n, handing),
            ],
          ),
        ];
      case 3:
        final handing = _handOverTarget;
        body = [
          person,
          _gap,
          GuardianSectionLabel(l10n.guardiansAgentsN(count)),
          AppSegmentedControl<bool>(
            value: handing != null,
            options: [
              AppSegment(value: false, label: l10n.guardiansDeactivate),
              AppSegment(value: true, label: l10n.guardiansTransfer),
            ],
            onChanged: (transfer) => transfer
                ? _pickPerson(l10n, l10n.guardiansNewAgentsOwner)
                : _setAll(null),
          ),
          if (handing != null) ...[
            _gap,
            AgentMetadataCard(rows: [_ownerRow(l10n, handing)]),
          ],
        ];
      case 4:
        body = [
          person,
          _gap,
          AgentMetadataCard(
            rows: [
              GuardianRow(
                leading: Center(
                  child: _AgentStack(agents: _agents, compact: true),
                ),
                title: l10n.guardiansAgentsCount(count),
                subtitle: _commonChoice(l10n),
                subtitleColor: _owners.isEmpty ? AppColors.brandRed : null,
                trailing: _chevron(context),
                onTap: () => _openEach(l10n, perAgent, withCommon: true),
              ),
            ],
          ),
        ];
      case 5:
        body = [
          person,
          _gap,
          AgentMetadataCard(
            rows: [
              _commonRow(l10n, l10n.guardiansAgentsN(count)),
              for (final agent in _agents.take(3))
                _agentRow(l10n, agent, perAgent),
              if (count > 3)
                GuardianRow(
                  leading: const Icon(Icons.more_horiz, size: 22),
                  title: l10n.guardiansShowAllCount(count),
                  onTap: () => _openEach(l10n, perAgent),
                ),
            ],
          ),
        ];
      case 6 when !_stepTwo:
        body = [person];
        zone = sole > 0 ? zone : null;
        confirmLabel = l10n.guardiansNext;
        confirm = sole > 0 ? null : () => _update(() => _stepTwo = true);
      case 6:
        subtitle = Text(widget.person.name);
        body = [
          AgentMetadataCard(
            rows: [_commonRow(l10n, l10n.guardiansAgentsN(count))],
          ),
        ];
      case 7:
        final handing = _handOverTarget;
        final transfer = handing != null || _radioTransfer;
        body = [
          person,
          _gap,
          AgentMetadataCard(
            rows: [
              _radioRow(
                l10n.guardiansDeactivateAgentsN(count),
                selected: !transfer,
                onTap: () => _update(() {
                  _radioTransfer = false;
                  _owners.clear();
                }),
              ),
            ],
          ),
          _gap,
          AgentMetadataCard(
            rows: [
              _radioRow(
                l10n.guardiansHandOverAgentsN(count),
                selected: transfer,
                onTap: () => _pickPerson(l10n, l10n.guardiansNewAgentsOwner),
              ),
              if (handing != null) _ownerRow(l10n, handing),
            ],
          ),
        ];
      case 8:
        body = [person];
        if (sole == 0) {
          final handing = _handOverTarget;
          zone = GuardianRiskZone(
            title: handing == null
                ? l10n.guardiansToDeactivate(_deactivatedCount)
                : l10n.guardiansHandedOver(_owners.length),
            text: [
              if (handing != null) l10n.guardiansOwnerNamed(handing.name),
              if (revoked!.count > 0) l10n.guardiansRevoked(revoked.count),
            ].join('\n'),
            action: GuardianRowAction(
              label: l10n.guardiansChangeAction,
              onPressed: () =>
                  _choose(l10n, l10n.guardiansAgentsN(count), _setAll),
            ),
          );
        }
      case 9:
        subtitle = Text(
          '${widget.person.name} · ${l10n.guardiansAgentsCount(count)}',
        );
        body = const [];
        final row = Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.screenH),
          child: AgentMetadataCard(
            rows: [_commonRow(l10n, l10n.guardiansAgentsN(count))],
          ),
        );
        return _sheet(
          l10n,
          subtitle: subtitle,
          body: body,
          footerTop: row,
          zone: zone,
          confirmLabel: confirmLabel,
          confirm: confirm,
        );
      default:
        final owner = _handOverTarget;
        body = [
          person,
          _gap,
          AgentMetadataCard(
            rows: [
              GuardianRow(
                leading: const Icon(Icons.person_outline, size: 22),
                title: l10n.guardiansNewAgentsOwner,
                subtitle: owner != null
                    ? guardianName(l10n, owner)
                    : _commonChoice(l10n),
                subtitleColor: _owners.isEmpty ? AppColors.brandRed : null,
                trailing: _chevron(context),
                onTap: () =>
                    _choose(l10n, l10n.guardiansNewAgentsOwner, _setAll),
              ),
            ],
          ),
        ];
    }
    return _sheet(
      l10n,
      subtitle: subtitle,
      body: body,
      zone: zone,
      confirmLabel: confirmLabel,
      confirm: confirm,
    );
  }

  Widget get _gap => const SizedBox(height: AppSpacing.section);

  /// The single person all Agents go to, or `null`.
  GuardianPerson? get _handOverTarget {
    final owners = {for (final agent in _agents) _owners[agent.agentId]};
    return owners.length == 1 ? owners.single : null;
  }

  int get _deactivatedCount => _agents
      .where(
        (agent) => !_owners.containsKey(agent.agentId) && !agent.isDeactivated,
      )
      .length;

  void _setAll(GuardianPerson? owner) => _update(() {
    _owners.clear();
    if (owner != null) {
      for (final agent in _agents) {
        _owners[agent.agentId] = owner;
      }
    }
  });

  /// Variant 10 starts with the person who removes as the new owner.
  void _defaultToMe() {
    if (_defaultApplied) return;
    _defaultApplied = true;
    for (final agent in _agents) {
      _owners[agent.agentId] = widget.guardians.me;
    }
  }

  void _confirmRemoval() {
    _remove();
    getIt<AgentsCubit>().refresh(ensureFresh: true);
    Navigator.of(context).pop(true);
  }

  Future<void> _pickPerson(AppLocalizations l10n, String title) async {
    final people = [
      for (final person in widget.guardians.members)
        if (person.id != widget.person.id) person,
    ];
    final choice = await showAppMenuSheet<String>(
      context: context,
      title: title,
      items: [
        for (final person in people)
          AppMenuItem(
            value: person.id,
            icon: Icons.person_outline,
            label: guardianName(l10n, person),
          ),
      ],
    );
    final owner = people.where((person) => person.id == choice).firstOrNull;
    if (owner == null || !mounted) return;
    _radioTransfer = true;
    _setAll(owner);
  }

  Widget _commonRow(AppLocalizations l10n, String title) => GuardianRow(
    leading: const Icon(Icons.smart_toy_outlined, size: 22),
    title: title,
    subtitle: _commonChoice(l10n),
    subtitleColor: _owners.isEmpty ? AppColors.brandRed : null,
    trailing: _chevron(context),
    onTap: () => _choose(l10n, title, _setAll),
  );

  Widget _ownerRow(AppLocalizations l10n, GuardianPerson owner) => GuardianRow(
    leading: GuardianAvatar(person: owner),
    title: guardianName(l10n, owner),
    subtitle: l10n.guardiansNewAgentsOwner,
    trailing: _chevron(context),
    onTap: () => _pickPerson(l10n, l10n.guardiansNewAgentsOwner),
  );

  Widget _radioRow(
    String title, {
    required bool selected,
    required VoidCallback onTap,
  }) {
    final brightness = Theme.of(context).brightness;
    return Semantics(
      inMutuallyExclusiveGroup: true,
      selected: selected,
      child: GuardianRow(
        leading: Icon(
          selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
          size: 22,
          color: selected
              ? AppColors.brandRed
              : AppColors.onSurfaceSubtle(brightness),
        ),
        title: title,
        onTap: onTap,
      ),
    );
  }

  /// Every Agent with its own choice, in a sheet of its own.
  Future<void> _openEach(
    AppLocalizations l10n,
    Map<String, int> perAgent, {
    bool withCommon = false,
  }) => showGuardianSheet<void>(
    context,
    StatefulBuilder(
      builder: (sheetContext, setSheet) {
        // The rows read and change the removal sheet's choices.
        void refresh(VoidCallback change) {
          _update(change);
          setSheet(() {});
        }

        return AppSheetFrame(
          title: l10n.guardiansMemberOwnedBy(
            widget.person.name,
            _agents.length,
          ),
          showClose: true,
          onClose: () => Navigator.of(sheetContext).pop(),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (withCommon) ...[
                AgentMetadataCard(
                  rows: [
                    GuardianRow(
                      leading: const Icon(Icons.smart_toy_outlined, size: 22),
                      title: l10n.guardiansAgentsChoice,
                      subtitle: _commonChoice(l10n),
                      subtitleColor: _owners.isEmpty
                          ? AppColors.brandRed
                          : null,
                      trailing: _chevron(context),
                      onTap: () => _choose(
                        l10n,
                        l10n.guardiansAgentsChoice,
                        (owner) => refresh(() {
                          _owners.clear();
                          if (owner != null) {
                            for (final agent in _agents) {
                              _owners[agent.agentId] = owner;
                            }
                          }
                        }),
                      ),
                    ),
                  ],
                ),
                _gap,
              ],
              AgentMetadataCard(
                rows: [
                  for (final agent in _agents)
                    GuardianRow(
                      leading: AgentAvatar(
                        agentId: agent.agentId,
                        name: agent.name,
                        iconKey: agent.iconKey,
                        iconColor: agent.iconColor,
                      ),
                      title: agentDisplayName(l10n, agent),
                      subtitle: _choiceLabel(l10n, _owners[agent.agentId]),
                      subtitleColor: _owners[agent.agentId] == null
                          ? AppColors.brandRed
                          : null,
                      trailing: _chevron(context),
                      onTap: () => _choose(
                        l10n,
                        agentDisplayName(l10n, agent),
                        (owner) => refresh(
                          () => owner == null
                              ? _owners.remove(agent.agentId)
                              : _owners[agent.agentId] = owner,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    ),
  );

  Widget _sheet(
    AppLocalizations l10n, {
    required Widget? subtitle,
    required List<Widget> body,
    required Widget? zone,
    required String confirmLabel,
    required VoidCallback? confirm,
    Widget? footerTop,
  }) => AppSheetFrame(
    title: l10n.guardiansRemoveMember,
    subtitle: subtitle,
    bodyPadding: body.isEmpty
        ? EdgeInsets.zero
        : const EdgeInsets.fromLTRB(
            AppSpacing.screenH,
            AppSpacing.lg,
            AppSpacing.screenH,
            AppSpacing.xs,
          ),
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: body,
    ),
    footer: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (footerTop != null) ...[
          const SizedBox(height: AppSpacing.md),
          footerTop,
        ],
        GuardianSheetFooter(
          zone: zone,
          actions: SheetActionButtons(
            onCancel: () => Navigator.of(context).pop(false),
            onConfirm: confirm,
            cancelLabel: l10n.vaultCancel,
            confirmLabel: confirmLabel,
            confirmColor: AppColors.primaryAction,
            equalActions: true,
          ),
        ),
      ],
    ),
  );
}
