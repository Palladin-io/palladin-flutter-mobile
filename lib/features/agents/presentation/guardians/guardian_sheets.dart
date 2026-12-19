import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/action_zone.dart';
import '../../../../core/widgets/app_action_footer.dart';
import '../../../../core/widgets/app_search_field.dart';
import '../../../../core/widgets/app_sheet_frame.dart';
import '../../../../core/widgets/primary_button.dart';
import '../../../../core/widgets/sheet_action_buttons.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../vault/domain/entities/vault_entity.dart';
import '../../domain/agent_guardians.dart';
import '../widgets/agent_metadata_card.dart';
import 'guardian_rows.dart';

Future<T?> showGuardianSheet<T>(BuildContext context, Widget sheet) =>
    showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      useSafeArea: true,
      backgroundColor: AppColors.transparent,
      builder: (_) => sheet,
    );

/// Red security note kept next to the sheet actions.
class GuardianRiskZone extends StatelessWidget {
  const GuardianRiskZone({
    super.key,
    required this.title,
    required this.text,
    this.action,
    this.maxLines,
  });

  final String title;
  final String text;

  /// Bounds a long list of names pinned next to the actions.
  final int? maxLines;

  /// Opens more detail, next to the title.
  final Widget? action;

  @override
  Widget build(BuildContext context) => ActionZone(
    title: title,
    semanticColor: AppColors.brandRed,
    trailing: action,
    child: Text(
      text,
      maxLines: maxLines,
      overflow: maxLines == null ? null : TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 13,
        height: 1.4,
        color: AppColors.onSurfaceMuted(Theme.of(context).brightness),
      ),
    ),
  );
}

/// Names of the access a change revokes, then a count for foreign Vaults.
String revokedAccessText(AppLocalizations l10n, RevokedAccess revoked) => [
  // Each Entry is named once even when several Agents lose access to it.
  ...{...revoked.names},
  if (revoked.foreign > 0) l10n.guardiansRevokedForeign(revoked.foreign),
].join(', ');

/// Sheet actions with consequences pinned above them, so a long list cannot
/// scroll the warning out of view.
class GuardianSheetFooter extends StatelessWidget {
  const GuardianSheetFooter({
    super.key,
    required this.zone,
    required this.actions,
  });

  /// [zone] for the access a change revokes; none when nothing is revoked.
  static Widget? revokedZone(AppLocalizations l10n, RevokedAccess revoked) =>
      revoked.count == 0
      ? null
      : GuardianRiskZone(
          title: l10n.guardiansRevoked(revoked.count),
          text: revokedAccessText(l10n, revoked),
          maxLines: 2,
        );

  final Widget? zone;
  final Widget actions;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (zone != null)
        Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.screenH,
            vertical: AppSpacing.md,
          ),
          child: zone,
        ),
      actions,
    ],
  );
}

/// Confirms a change of one Vault or person and lists the revoked access.
class GuardianConfirmSheet extends StatelessWidget {
  const GuardianConfirmSheet({
    super.key,
    required this.title,
    required this.subject,
    required this.revoked,
    required this.confirmLabel,
  });

  final String title;
  final Widget subject;
  final RevokedAccess revoked;
  final String confirmLabel;

  @override
  Widget build(BuildContext context) => AppSheetFrame(
    title: title,
    body: AgentMetadataCard(rows: [subject]),
    footer: GuardianSheetFooter(
      zone: GuardianSheetFooter.revokedZone(
        AppLocalizations.of(context)!,
        revoked,
      ),
      actions: SheetActionButtons(
        onCancel: () => Navigator.of(context).pop(false),
        onConfirm: () => Navigator.of(context).pop(true),
        cancelLabel: AppLocalizations.of(context)!.vaultCancel,
        confirmLabel: confirmLabel,
        confirmColor: AppColors.primaryAction,
        equalActions: true,
      ),
    ),
  );
}

/// Member picker; resolves to the confirmed people.
class MemberPickerSheet extends PickerSheet<GuardianPerson> {
  MemberPickerSheet({
    super.key,
    required super.title,
    required super.confirmLabel,
    required List<GuardianPerson> people,
    super.multiple,
    super.details,
    super.revokedBy,
  }) : super(
         items: people,
         label: (l10n, person) => guardianName(l10n, person),
         leading: (person) => GuardianAvatar(person: person),
         searchHint: (l10n) => l10n.guardiansSearch,
         emptyText: (l10n) => l10n.guardiansNoPeople,
       );
}

/// Searchable picker of people or Vaults; resolves to the confirmed items.
class PickerSheet<T> extends StatefulWidget {
  const PickerSheet({
    super.key,
    required this.title,
    required this.confirmLabel,
    required this.items,
    required this.label,
    required this.leading,
    required this.searchHint,
    required this.emptyText,
    this.multiple = false,
    this.details,
    this.revokedBy,
  });

  final String title;

  /// Depends on the choice: some choices need another step.
  final String Function(List<T> chosen) confirmLabel;
  final List<T> items;
  final String Function(AppLocalizations l10n, T item) label;
  final Widget Function(T item) leading;
  final String Function(AppLocalizations l10n) searchHint;
  final String Function(AppLocalizations l10n) emptyText;
  final bool multiple;

  /// What a single choice changes.
  final Widget Function(T item)? details;

  /// Access revoked by the choice itself, when no later step shows it.
  final RevokedAccess Function(T item)? revokedBy;

  @override
  State<PickerSheet<T>> createState() => _PickerSheetState<T>();
}

class _PickerSheetState<T> extends State<PickerSheet<T>> {
  static const _searchThreshold = 5;

  final _search = TextEditingController();
  final _selected = <T>{};

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _toggle(T item) => setState(() {
    if (_selected.remove(item)) return;
    if (!widget.multiple) _selected.clear();
    _selected.add(item);
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final needle = _search.text.trim().toLowerCase();
    final items = [
      for (final item in widget.items)
        if (widget.label(l10n, item).toLowerCase().contains(needle)) item,
    ];
    final (on, off) = widget.multiple
        ? (Icons.check_box, Icons.check_box_outline_blank)
        : (Icons.radio_button_checked, Icons.radio_button_unchecked);
    return AppSheetFrame(
      title: widget.title,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.items.length > _searchThreshold) ...[
            AppSearchField(
              controller: _search,
              hint: widget.searchHint(l10n),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: AppSpacing.fieldGap),
          ],
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.xxl),
              child: Text(
                widget.emptyText(l10n),
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: AppColors.onSurfaceMuted(brightness),
                ),
              ),
            )
          else
            AgentMetadataCard(
              rows: [
                for (final item in items)
                  Semantics(
                    inMutuallyExclusiveGroup: !widget.multiple,
                    selected: _selected.contains(item),
                    child: GuardianRow(
                      leading: widget.leading(item),
                      title: widget.label(l10n, item),
                      trailing: Icon(
                        _selected.contains(item) ? on : off,
                        size: 22,
                        color: _selected.contains(item)
                            ? AppColors.brandRed
                            : AppColors.onSurfaceSubtle(brightness),
                      ),
                      onTap: () => _toggle(item),
                    ),
                  ),
              ],
            ),
          if (widget.details case final details? when _selected.isNotEmpty) ...[
            const SizedBox(height: AppSpacing.section),
            details(_selected.first),
          ],
        ],
      ),
      footer: GuardianSheetFooter(
        zone: switch (widget.revokedBy) {
          final revokedBy? when _selected.isNotEmpty =>
            GuardianSheetFooter.revokedZone(l10n, revokedBy(_selected.first)),
          _ => null,
        },
        actions: SheetActionButtons(
          onCancel: () => Navigator.of(context).pop(),
          onConfirm: _selected.isEmpty
              ? null
              : () => Navigator.of(context).pop(_selected.toList()),
          cancelLabel: l10n.vaultCancel,
          confirmLabel: widget.confirmLabel(_selected.toList()),
          confirmColor: AppColors.primaryAction,
          equalActions: true,
        ),
      ),
    );
  }
}

/// Toggles for the caller's Vaults; resolves to the hidden Vault ids.
///
/// With [newcomers] it confirms what they may learn through the Agent.
/// Without them it edits a choice that a later approval applies.
class VisibleVaultsSheet extends StatefulWidget {
  const VisibleVaultsSheet({
    super.key,
    required this.vaults,
    this.hidden = const {},
    this.lockedRows = const [],
    this.othersRows = const [],
    this.subtitles = const {},
    this.newcomers = const [],
    this.revokedBy,
    this.confirmLabel,
  });

  final List<VaultEntity> vaults;
  final Set<String> hidden;

  /// The caller's Vaults that only other guardians show.
  final List<Widget> lockedRows;

  /// Guardians with Vaults the caller is not in.
  final List<Widget> othersRows;

  /// Who else shows each Vault, by Vault id.
  final Map<String, String> subtitles;
  final List<GuardianPerson> newcomers;
  final RevokedAccess Function(Set<String> hidden)? revokedBy;
  final String? confirmLabel;

  @override
  State<VisibleVaultsSheet> createState() => _VisibleVaultsSheetState();
}

class _VisibleVaultsSheetState extends State<VisibleVaultsSheet> {
  static const _bulkThreshold = 5;

  late final _hidden = {...widget.hidden};

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final newcomers = widget.newcomers;
    final anyOwnShown = _hidden.length < widget.vaults.length;
    return AppSheetFrame(
      title: l10n.guardiansVisibleVaults,
      headerTrailing: widget.vaults.length < _bulkThreshold
          ? null
          : GuardianRowAction(
              label: anyOwnShown
                  ? l10n.guardiansHideAll
                  : l10n.guardiansShowAll,
              onPressed: () => setState(
                () => anyOwnShown
                    ? _hidden.addAll(widget.vaults.map((vault) => vault.id))
                    : _hidden.clear(),
              ),
            ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.vaults.isNotEmpty || widget.lockedRows.isNotEmpty)
            AgentMetadataCard(
              rows: [
                for (final vault in widget.vaults)
                  VaultVisibilityRow(
                    vault: vault,
                    shown: !_hidden.contains(vault.id),
                    subtitle: widget.subtitles[vault.id],
                    onChanged: (shown) => setState(
                      () => shown
                          ? _hidden.remove(vault.id)
                          : _hidden.add(vault.id),
                    ),
                  ),
                ...widget.lockedRows,
              ],
            ),
          if (widget.othersRows.isNotEmpty) ...[
            GuardianSectionLabel(
              l10n.guardiansOtherVaults,
              gapAbove:
                  widget.vaults.isNotEmpty || widget.lockedRows.isNotEmpty,
            ),
            AgentMetadataCard(rows: widget.othersRows),
          ],
        ],
      ),
      footer: newcomers.isEmpty
          ? AppActionFooter(
              child: PrimaryButton(
                label: l10n.apiKeysDone,
                onPressed: () => Navigator.of(context).pop(_hidden),
              ),
            )
          : _confirmation(
              l10n,
              anyOwnShown ||
                  widget.lockedRows.isNotEmpty ||
                  widget.othersRows.isNotEmpty,
            ),
    );
  }

  Widget _confirmation(AppLocalizations l10n, bool anyVisible) {
    final revoked = widget.revokedBy!(_hidden);
    return GuardianSheetFooter(
      zone: !anyVisible
          ? GuardianSheetFooter.revokedZone(l10n, revoked)
          : GuardianRiskZone(
              title: l10n.guardiansNamesRiskTitle,
              text: [
                l10n.guardiansNamesRisk(
                  widget.newcomers.length,
                  widget.newcomers.map((person) => person.name).join(', '),
                ),
                if (revoked.count > 0)
                  '${l10n.guardiansRevoked(revoked.count)} '
                      '(${revokedAccessText(l10n, revoked)})',
              ].join('\n'),
            ),
      actions: SheetActionButtons(
        onCancel: () => Navigator.of(context).pop(),
        onConfirm: () => Navigator.of(context).pop(_hidden),
        cancelLabel: l10n.vaultCancel,
        confirmLabel: widget.confirmLabel!,
        confirmColor: AppColors.primaryAction,
        equalActions: true,
      ),
    );
  }
}

/// Rotation advice for Vaults the Agent no longer sees; rotation runs on the web.
class RotationAdviceSheet extends StatelessWidget {
  const RotationAdviceSheet({
    super.key,
    required this.agentName,
    required this.vaults,
  });

  final String agentName;
  final List<VaultEntity> vaults;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AppSheetFrame(
      title: l10n.guardiansRotationTitle,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AgentMetadataCard(
            rows: [
              for (final vault in vaults)
                VaultVisibilityRow(vault: vault, shown: false),
            ],
          ),
          const SizedBox(height: AppSpacing.section),
          Text(
            l10n.guardiansRotationBody(vaults.length, agentName),
            style: TextStyle(
              fontSize: 13,
              height: 1.4,
              color: AppColors.onSurfaceMuted(Theme.of(context).brightness),
            ),
          ),
        ],
      ),
      footer: AppActionFooter(
        child: PrimaryButton(
          label: l10n.apiKeysDone,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
    );
  }
}
