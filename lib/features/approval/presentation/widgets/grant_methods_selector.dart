import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_sheet_frame.dart';
import '../../../../core/widgets/sheet_action_buttons.dart';
import '../../../../core/widgets/warning_zone.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../grants/domain/entities/grant_method.dart';
import '../../../grants/presentation/grant_method_label.dart';
import 'grant_segment_button.dart';

/// Delivery selector presentation. Design-only: the owner compares the
/// variants in `design/mobile`; the product uses [list].
enum GrantMethodsLayout { list, inline, chips }

/// "Delivery" heading with an info icon that explains the choice on tap.
class GrantMethodsHeading extends StatelessWidget {
  const GrantMethodsHeading({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final color = AppColors.onSurfaceSubtle(brightness);
    return Row(
      children: [
        Text(
          l10n.approvalMethodsLegend,
          style: TextStyle(
            color: color,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
        Tooltip(
          message: l10n.approvalMethodsInfo,
          triggerMode: TooltipTriggerMode.tap,
          showDuration: const Duration(seconds: 6),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.xs,
              vertical: AppSpacing.xxs,
            ),
            child: Icon(Icons.info_outline, size: 14, color: color),
          ),
        ),
      ],
    );
  }
}

/// Multi-select for delivery channels. "All" selects the explicit set of
/// selectable channels (every channel, or the ones the agent requested); the
/// grant never stores an open-ended flag, so a channel added later does not
/// widen existing grants. The Direct warning follows the control.
class GrantMethodsSelector extends StatelessWidget {
  const GrantMethodsSelector({
    super.key,
    required this.value,
    required this.onChanged,
    this.requested = const [],
    this.allowed,
    this.enabled = true,
  });

  /// Design-only switch set by `design/mobile`; the product keeps [list].
  static GrantMethodsLayout designLayout = GrantMethodsLayout.list;

  final List<GrantMethod> value;
  final List<GrantMethod> requested;

  /// Channels that may be chosen; null means every channel.
  final List<GrantMethod>? allowed;
  final bool enabled;
  final ValueChanged<List<GrantMethod>> onChanged;

  Future<void> _openPicker(BuildContext context) async {
    final result = await showModalBottomSheet<List<GrantMethod>>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _MethodsPickerSheet(
        initial: value,
        requested: requested,
        allowed: allowed,
      ),
    );
    if (result != null) onChanged(result);
  }

  @override
  Widget build(BuildContext context) {
    final choice = _ChannelChoice(allowed);
    final control = switch (designLayout) {
      GrantMethodsLayout.list => _SummaryField(
        summary: grantMethodsSummary(
          AppLocalizations.of(context)!,
          value,
          collapseAll: !choice.restricted,
        ),
        onTap: enabled ? () => _openPicker(context) : null,
      ),
      GrantMethodsLayout.inline => _ChannelRows(
        choice: choice,
        value: value,
        requested: requested,
        onChanged: enabled ? onChanged : null,
      ),
      GrantMethodsLayout.chips => _ChannelChips(
        choice: choice,
        value: value,
        onChanged: enabled ? onChanged : null,
      ),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        control,
        _DirectWarning(visible: value.contains(GrantMethod.get)),
      ],
    );
  }
}

/// Selection rules shared by every presentation.
class _ChannelChoice {
  const _ChannelChoice(this.allowed);

  final List<GrantMethod>? allowed;

  bool get restricted => allowed != null;

  List<GrantMethod> get options => [
    for (final m in kGrantMethodsDisplayOrder)
      if (canSelect(m)) m,
  ];

  bool canSelect(GrantMethod m) => allowed?.contains(m) ?? true;

  bool allSelected(List<GrantMethod> value) =>
      options.isNotEmpty && options.every(value.contains);

  List<GrantMethod> toggleAll(List<GrantMethod> value) =>
      allSelected(value) ? const [] : options;

  List<GrantMethod> toggle(List<GrantMethod> value, GrantMethod m) =>
      value.contains(m) ? [...value.where((v) => v != m)] : [...value, m];

  String allDescription(AppLocalizations l10n) => restricted
      ? l10n.approvalMethodAllRequestedDesc
      : l10n.approvalMethodAllDesc;
}

class _SummaryField extends StatelessWidget {
  const _SummaryField({required this.summary, required this.onTap});

  final String summary;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.md),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppColors.cardBorder(brightness)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                summary.isEmpty ? l10n.approvalMethodsSelect : summary,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: summary.isEmpty
                      ? AppColors.onSurfaceMuted(brightness)
                      : AppColors.onSurface(brightness),
                  fontSize: 13,
                ),
              ),
            ),
            Icon(
              Icons.expand_more,
              size: 18,
              color: AppColors.onSurfaceSubtle(brightness),
            ),
          ],
        ),
      ),
    );
  }
}

/// Animated Direct warning, shown below the control and inside the picker.
class _DirectWarning extends StatelessWidget {
  const _DirectWarning({required this.visible});

  final bool visible;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOut,
      alignment: Alignment.topCenter,
      child: visible
          ? Padding(
              padding: const EdgeInsets.only(top: AppSpacing.innerGap),
              child: WarningZone(
                title: l10n.approvalMethodWarningZone,
                message: l10n.approvalMethodGetWarning,
              ),
            )
          : const SizedBox(width: double.infinity),
    );
  }
}

/// "All" plus one checkable row and description per channel. Used inside the
/// picker sheet and directly in the form.
class _ChannelRows extends StatelessWidget {
  const _ChannelRows({
    required this.choice,
    required this.value,
    required this.requested,
    required this.onChanged,
  });

  final _ChannelChoice choice;
  final List<GrantMethod> value;
  final List<GrantMethod> requested;
  final ValueChanged<List<GrantMethod>>? onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final change = onChanged;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _MethodRow(
          label: l10n.approvalMethodAllLabel,
          description: choice.allDescription(l10n),
          selected: choice.allSelected(value),
          brightness: brightness,
          onTap: change == null ? null : () => change(choice.toggleAll(value)),
        ),
        Divider(height: 1, color: AppColors.cardBorder(brightness)),
        for (final m in kGrantMethodsDisplayOrder)
          _MethodRow(
            label: grantMethodLabel(l10n, m),
            description: grantMethodDescription(l10n, m),
            selected: value.contains(m),
            warning: m == GrantMethod.get,
            requestedLabel: requested.contains(m)
                ? l10n.approvalMethodRequested
                : null,
            brightness: brightness,
            dimmed: !choice.canSelect(m),
            onTap: change == null || !choice.canSelect(m)
                ? null
                : () => change(choice.toggle(value, m)),
          ),
      ],
    );
  }
}

/// Label-only toggles in the access-type button style.
class _ChannelChips extends StatelessWidget {
  const _ChannelChips({
    required this.choice,
    required this.value,
    required this.onChanged,
  });

  final _ChannelChoice choice;
  final List<GrantMethod> value;
  final ValueChanged<List<GrantMethod>>? onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final change = onChanged;
    final chips = <Widget>[
      GrantSegmentButton(
        label: l10n.approvalMethodAllLabel,
        selected: choice.allSelected(value),
        onTap: change == null ? null : () => change(choice.toggleAll(value)),
      ),
      for (final m in kGrantMethodsDisplayOrder)
        Opacity(
          opacity: choice.canSelect(m) ? 1 : 0.4,
          child: GrantSegmentButton(
            label: grantMethodLabel(l10n, m),
            selected: value.contains(m),
            trailing: m == GrantMethod.get
                ? Icon(
                    Icons.warning_amber_rounded,
                    size: 14,
                    color: AppColors.premium(brightness),
                  )
                : null,
            onTap: change == null || !choice.canSelect(m)
                ? null
                : () => change(choice.toggle(value, m)),
          ),
        ),
    ];
    return Column(
      children: [
        for (var i = 0; i < chips.length; i += 2) ...[
          if (i > 0) const SizedBox(height: AppSpacing.innerGap),
          Row(
            children: [
              Expanded(child: chips[i]),
              const SizedBox(width: AppSpacing.innerGap),
              Expanded(
                child: i + 1 < chips.length
                    ? chips[i + 1]
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// Bottom-sheet picker over [_ChannelRows] plus the Direct warning. Returns
/// the chosen list on "Done".
class _MethodsPickerSheet extends StatefulWidget {
  const _MethodsPickerSheet({
    required this.initial,
    required this.requested,
    required this.allowed,
  });

  final List<GrantMethod> initial;
  final List<GrantMethod> requested;
  final List<GrantMethod>? allowed;

  @override
  State<_MethodsPickerSheet> createState() => _MethodsPickerSheetState();
}

class _MethodsPickerSheetState extends State<_MethodsPickerSheet> {
  late List<GrantMethod> _selected = List.of(widget.initial);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AppSheetFrame(
      title: l10n.approvalMethodsLegend,
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ChannelRows(
            choice: _ChannelChoice(widget.allowed),
            value: _selected,
            requested: widget.requested,
            onChanged: (value) => setState(() => _selected = value),
          ),
          _DirectWarning(visible: _selected.contains(GrantMethod.get)),
        ],
      ),
      footer: SheetActionButtons(
        onCancel: () => Navigator.of(context).pop(),
        onConfirm: _selected.isEmpty
            ? null
            : () => Navigator.of(context).pop(_selected),
        confirmLabel: l10n.approvalMethodsDone,
        confirmColor: AppColors.positiveAccent,
      ),
    );
  }
}

class _MethodRow extends StatelessWidget {
  const _MethodRow({
    required this.label,
    required this.description,
    required this.selected,
    required this.brightness,
    required this.onTap,
    this.warning = false,
    this.dimmed = false,
    this.requestedLabel,
  });

  final String label;
  final String description;
  final bool selected;
  final bool warning;
  final bool dimmed;
  final String? requestedLabel;
  final Brightness brightness;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final row = InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.innerGap),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              selected ? Icons.check_box : Icons.check_box_outline_blank,
              size: 20,
              color: selected
                  ? AppColors.positiveAccent
                  : AppColors.onSurfaceSubtle(brightness),
            ),
            const SizedBox(width: AppSpacing.innerGap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        label,
                        style: TextStyle(
                          color: AppColors.onSurface(brightness),
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (warning) ...[
                        const SizedBox(width: AppSpacing.chipGap),
                        Icon(
                          Icons.warning_amber_rounded,
                          size: 14,
                          color: AppColors.premium(brightness),
                        ),
                      ],
                      if (requestedLabel case final requestedLabel?) ...[
                        const SizedBox(width: AppSpacing.chipGap),
                        Text(
                          requestedLabel,
                          style: TextStyle(
                            color: AppColors.onSurfaceSubtle(brightness),
                            fontSize: 9,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xxs),
                  Text(
                    description,
                    style: TextStyle(
                      color: AppColors.onSurfaceMuted(brightness),
                      fontSize: 11,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    return dimmed ? Opacity(opacity: 0.4, child: row) : row;
  }
}
