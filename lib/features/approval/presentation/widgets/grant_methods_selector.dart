import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_sheet_frame.dart';
import '../../../../core/widgets/sheet_action_buttons.dart';
import '../../../../core/widgets/warning_zone.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../grants/domain/entities/grant_method.dart';
import '../../../grants/presentation/grant_method_label.dart';

/// Compact multi-select for delivery channels — the mobile counterpart of the
/// web dropdown. A single 44px field shows the chosen channels as a summary and
/// opens a picker with one checkable row and description per channel. The
/// Direct warning follows the field and the picker.
class GrantMethodsSelector extends StatelessWidget {
  const GrantMethodsSelector({
    super.key,
    required this.value,
    required this.onChanged,
    this.requested = const [],
    this.allowed,
    this.enabled = true,
  });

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
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final summary = grantMethodsSummary(l10n, value);

    final field = InkWell(
      onTap: enabled ? () => _openPicker(context) : null,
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        field,
        _DirectWarning(visible: value.contains(GrantMethod.get)),
      ],
    );
  }
}

/// Animated Direct warning, shown below the field and inside the picker.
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

/// Bottom-sheet picker: one checkable row + description per method (mirrors the web dropdown's
/// option list), plus the Direct warning. Returns the chosen list on "Done".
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
  late final List<GrantMethod> _selected = List.of(widget.initial);

  void _toggle(GrantMethod m) {
    setState(() {
      if (_selected.contains(m)) {
        _selected.remove(m);
      } else {
        _selected.add(m);
      }
    });
  }

  bool _canSelect(GrantMethod m) => widget.allowed?.contains(m) ?? true;

  bool get _allSelected => kGrantMethodsDisplayOrder.every(_selected.contains);

  // "All" selects the explicit channel set; the grant never stores an
  // open-ended flag, so a channel added later does not widen existing grants.
  void _toggleAll() {
    setState(() {
      final select = !_allSelected;
      _selected.clear();
      if (select) _selected.addAll(kGrantMethodsDisplayOrder);
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;

    return AppSheetFrame(
      title: l10n.approvalMethodsLegend,
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // "All" means every channel, so it is offered only when every
          // channel may be chosen.
          if (kGrantMethodsDisplayOrder.every(_canSelect)) ...[
            _MethodRow(
              label: l10n.approvalMethodAllLabel,
              description: l10n.approvalMethodAllDesc,
              selected: _allSelected,
              brightness: brightness,
              onTap: _toggleAll,
            ),
            Divider(height: 1, color: AppColors.cardBorder(brightness)),
          ],
          for (final m in kGrantMethodsDisplayOrder)
            _MethodRow(
              label: grantMethodLabel(l10n, m),
              description: grantMethodDescription(l10n, m),
              selected: _selected.contains(m),
              warning: m == GrantMethod.get,
              requestedLabel: widget.requested.contains(m)
                  ? l10n.approvalMethodRequested
                  : null,
              brightness: brightness,
              onTap: _canSelect(m) ? () => _toggle(m) : null,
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
    this.requestedLabel,
  });

  final String label;
  final String description;
  final bool selected;
  final bool warning;
  final String? requestedLabel;
  final Brightness brightness;

  /// Null when the channel may not be chosen.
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
    return onTap == null ? Opacity(opacity: 0.4, child: row) : row;
  }
}
