import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_action_footer.dart';
import '../../../../core/widgets/app_search_field.dart';
import '../../../../core/widgets/app_sheet_frame.dart';
import '../../../../core/widgets/primary_button.dart';
import '../../../../core/widgets/sheet_action_buttons.dart';
import '../../../../core/widgets/warning_zone.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../vault/domain/entities/vault_entity.dart';
import '../../domain/agent_guardians.dart';
import '../../domain/exceptions/agents_exceptions.dart';
import '../widgets/agent_format.dart';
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

/// What the Agent loses: Entries by name, at most three, then a count of
/// Vaults the caller is not in.
String revokedAccessMessage(AppLocalizations l10n, RevokedAccess revoked) => [
  // Each Entry is named once even when several Agents lose access to it.
  if (revoked.names.isNotEmpty)
    l10n.guardiansLosesEntries(cappedNames(l10n, {...revoked.names})),
  if (revoked.foreignVaults > 0)
    l10n.guardiansLosesForeignVaults(revoked.foreignVaults),
].join('\n');

/// Equal gaps from the header to the body, the body to a pinned warning and
/// the warning to the actions.
const guardianSheetBodyPadding = EdgeInsets.fromLTRB(
  AppSpacing.screenH,
  AppSpacing.lg,
  AppSpacing.screenH,
  AppSpacing.lg,
);

/// Footer of a change that has a preview: the zone shows what the preview
/// reports and Confirm stays disabled until it has arrived. A failed preview
/// shows its error and keeps Confirm disabled, so nothing is changed blind.
class PreviewGatedFooter extends StatelessWidget {
  const PreviewGatedFooter({
    super.key,
    required this.preview,
    required this.actions,
    this.zone,
  });

  /// `null` when the change has nothing to preview.
  final Future<RevokedAccess>? preview;
  final Widget Function(bool previewReady) actions;

  /// Replaces the default revoked-access zone.
  final Widget? Function(RevokedAccess revoked)? zone;

  @override
  Widget build(BuildContext context) {
    final preview = this.preview;
    if (preview == null) {
      return GuardianSheetFooter(zone: null, actions: actions(true));
    }
    return FutureBuilder<RevokedAccess>(
      future: preview,
      builder: (context, snapshot) {
        final l10n = AppLocalizations.of(context)!;
        // A new preview keeps the previous result while it waits.
        final done = snapshot.connectionState == ConnectionState.done;
        final revoked = done ? snapshot.data : null;
        return GuardianSheetFooter(
          zone: done && snapshot.hasError
              ? GuardianPreviewError(error: snapshot.error)
              : revoked == null
              ? null
              : zone != null
              ? zone!(revoked)
              : GuardianSheetFooter.revokedZone(l10n, revoked),
          actions: actions(revoked != null),
        );
      },
    );
  }
}

/// Why a preview failed; the change cannot be confirmed without it.
class GuardianPreviewError extends StatelessWidget {
  const GuardianPreviewError({super.key, required this.error});

  final Object? error;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Text(switch (error) {
      AgentsException(:final kind) => agentsErrorMessage(l10n, kind),
      _ => l10n.settingsErrorUnknown,
    }, style: const TextStyle(fontSize: 12, color: AppColors.brandRed));
  }
}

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
      // Titles are uppercase like every WarningZone in the product.
      : WarningZone(
          title: l10n.guardiansRevoked(revoked.count).toUpperCase(),
          message: revokedAccessMessage(l10n, revoked),
        );

  final Widget? zone;
  final Widget actions;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (zone != null)
        // The body ends one gap above; the same gap separates the footer.
        Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.screenH,
            0,
            AppSpacing.screenH,
            AppSpacing.lg,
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
    bodyPadding: guardianSheetBodyPadding,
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

  /// Depends on the choice: some choices need another step. Without it a
  /// single choice applies on tap.
  final String Function(List<T> chosen)? confirmLabel;
  final List<T> items;
  final String Function(AppLocalizations l10n, T item) label;
  final Widget Function(T item) leading;
  final String Function(AppLocalizations l10n) searchHint;
  final String Function(AppLocalizations l10n) emptyText;
  final bool multiple;

  /// What a single choice changes.
  final Widget Function(T item)? details;

  /// Access revoked by the choice itself, when no later step shows it.
  final Future<RevokedAccess> Function(T item)? revokedBy;

  @override
  State<PickerSheet<T>> createState() => _PickerSheetState<T>();
}

class _PickerSheetState<T> extends State<PickerSheet<T>> {
  final _search = TextEditingController();
  final _selected = <T>{};

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<RevokedAccess>? _previewFuture;
  T? _previewOf;

  /// One preview per chosen item, kept while the sheet rebuilds.
  Future<RevokedAccess>? _preview() {
    final revokedBy = widget.revokedBy;
    if (revokedBy == null || _selected.isEmpty) return null;
    final item = _selected.first;
    if (_previewFuture == null || _previewOf != item) {
      _previewOf = item;
      _previewFuture = revokedBy(item);
    }
    return _previewFuture;
  }

  void _toggle(T item) => setState(() {
    if (widget.confirmLabel == null) {
      Navigator.of(context).pop([item]);
      return;
    }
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
      bodyPadding: guardianSheetBodyPadding,
      // The search stays pinned; only the list scrolls below it.
      scrollable: false,
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AppSearchField(
            controller: _search,
            hint: widget.searchHint(l10n),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: AppSpacing.fieldGap),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  FilterTransition(
                    rows: Object.hashAll(items),
                    child: items.isEmpty
                        ? Padding(
                            padding: const EdgeInsets.symmetric(
                              vertical: AppSpacing.xxl,
                            ),
                            child: Text(
                              widget.emptyText(l10n),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 13,
                                color: AppColors.onSurfaceMuted(brightness),
                              ),
                            ),
                          )
                        : AgentMetadataCard(
                            rows: [
                              for (final item in items)
                                Semantics(
                                  inMutuallyExclusiveGroup: !widget.multiple,
                                  selected: _selected.contains(item),
                                  child: GuardianRow(
                                    leading: widget.leading(item),
                                    title: widget.label(l10n, item),
                                    trailing: widget.confirmLabel == null
                                        ? null
                                        : Icon(
                                            _selected.contains(item) ? on : off,
                                            size: 22,
                                            color: _selected.contains(item)
                                                ? AppColors.brandRed
                                                : AppColors.onSurfaceSubtle(
                                                    brightness,
                                                  ),
                                          ),
                                    onTap: () => _toggle(item),
                                  ),
                                ),
                            ],
                          ),
                  ),
                  if (widget.details case final details?
                      when _selected.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.section),
                    details(_selected.first),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
      footer: switch (widget.confirmLabel) {
        null => null,
        final confirmLabel => PreviewGatedFooter(
          preview: _preview(),
          actions: (previewReady) => SheetActionButtons(
            onCancel: () => Navigator.of(context).pop(),
            onConfirm: _selected.isEmpty || !previewReady
                ? null
                : () => Navigator.of(context).pop(_selected.toList()),
            cancelLabel: l10n.vaultCancel,
            confirmLabel: widget.multiple && _selected.isNotEmpty
                ? l10n.guardiansConfirmCount(
                    confirmLabel(_selected.toList()),
                    _selected.length,
                  )
                : confirmLabel(_selected.toList()),
            confirmColor: AppColors.primaryAction,
            equalActions: true,
          ),
        ),
      },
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
    this.locked = const [],
    this.others = const [],
    this.subtitles = const {},
    this.newcomers = const [],
    this.revokedBy,
    this.confirmLabel,
  });

  final List<VaultEntity> vaults;
  final Set<String> hidden;

  /// The caller's Vaults that only other guardians show.
  final List<({VaultEntity vault, String subtitle})> locked;

  /// Guardians with Vaults the caller is not in.
  final List<({GuardianPerson person, int count})> others;

  /// Who else shows each Vault, by Vault id.
  final Map<String, String> subtitles;
  final List<GuardianPerson> newcomers;
  final Future<RevokedAccess> Function(Set<String> hidden)? revokedBy;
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
      bodyPadding: guardianSheetBodyPadding,
      scrollable: false,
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
      body: GuardianSearch(
        hint: l10n.vaultSearchHint,
        builder: (context, matches) {
          final own = [
            for (final vault in widget.vaults)
              if (matches(vault.name))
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
            for (final item in widget.locked)
              if (matches(item.vault.name))
                VaultVisibilityRow(
                  vault: item.vault,
                  shown: true,
                  subtitle: item.subtitle,
                ),
          ];
          final others = [
            for (final item in widget.others)
              if (matches(item.person.name))
                GuardianRow(
                  leading: GuardianAvatar(person: item.person),
                  title: item.person.name,
                  subtitle: l10n.guardiansVaultCount(item.count),
                ),
          ];
          if (own.isEmpty && others.isEmpty) return null;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (own.isNotEmpty) AgentMetadataCard(rows: own),
              if (others.isNotEmpty) ...[
                GuardianSectionLabel(
                  l10n.guardiansOtherVaults,
                  gapAbove: own.isNotEmpty,
                ),
                AgentMetadataCard(rows: others),
              ],
            ],
          );
        },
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
                  widget.locked.isNotEmpty ||
                  widget.others.isNotEmpty,
            ),
    );
  }

  Future<RevokedAccess>? _preview;
  String? _previewKey;

  /// The preview follows the hidden Vaults; an unchanged choice reuses it.
  Future<RevokedAccess> _previewFor(Set<String> hidden) {
    final key = (hidden.toList()..sort()).join(',');
    if (_previewKey != key || _preview == null) {
      _previewKey = key;
      _preview = widget.revokedBy!(hidden);
    }
    return _preview!;
  }

  Widget _confirmation(AppLocalizations l10n, bool anyVisible) {
    final preview = _previewFor(_hidden);
    return PreviewGatedFooter(
      key: ValueKey(_previewKey),
      preview: preview,
      zone: anyVisible
          ? (revoked) => WarningZone(
              title: l10n.guardiansNamesRiskTitle.toUpperCase(),
              message: [
                l10n.guardiansNamesRisk(
                  widget.newcomers.length,
                  cappedNames(l10n, widget.newcomers.map((p) => p.name)),
                ),
                if (revoked.count > 0) revokedAccessMessage(l10n, revoked),
              ].join('\n'),
            )
          : null,
      actions: (previewReady) => SheetActionButtons(
        onCancel: () => Navigator.of(context).pop(),
        onConfirm: previewReady
            ? () => Navigator.of(context).pop(_hidden)
            : null,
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
      scrollable: false,
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: GuardianSearch(
              hint: l10n.vaultSearchHint,
              builder: (context, matches) {
                final rows = [
                  for (final vault in vaults)
                    if (matches(vault.name))
                      VaultVisibilityRow(vault: vault, shown: false),
                ];
                return rows.isEmpty ? null : AgentMetadataCard(rows: rows);
              },
            ),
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
