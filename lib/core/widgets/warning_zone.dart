import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import 'action_zone.dart';

/// Amber counterpart of the Danger Zone: neutral card, amber outline and an
/// inline "Warning Zone | title" heading above the message.
class WarningZone extends StatelessWidget {
  const WarningZone({super.key, this.title, required this.message});

  /// Specific heading after the label; omit when it would only say "Warning".
  final String? title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final amber = AppColors.premium(brightness);
    return ActionZone(
      title: AppLocalizations.of(context)!.warningZoneTitle,
      heading: title,
      semanticColor: amber,
      titleFontSize: 12,
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      child: Text(
        message,
        style: TextStyle(
          color: AppColors.onSurfaceMuted(brightness),
          fontSize: 12,
          height: 1.4,
        ),
      ),
    );
  }
}

/// A form field followed by an amber warning toggle. The [warning] stays
/// collapsed until the toggle is tapped and disappears with the toggle when
/// [warning] becomes null, so a risky choice reopens collapsed.
class WarningZoneField extends StatefulWidget {
  const WarningZoneField({super.key, required this.field, this.warning});

  final Widget field;
  final WarningZone? warning;

  @override
  State<WarningZoneField> createState() => _WarningZoneFieldState();
}

class _WarningZoneFieldState extends State<WarningZoneField> {
  bool _open = false;

  @override
  void didUpdateWidget(WarningZoneField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.warning == null) _open = false;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final warning = widget.warning;
    final visible = _open ? warning : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: widget.field),
            if (warning != null) ...[
              const SizedBox(width: AppSpacing.xs),
              IconButton(
                onPressed: () => setState(() => _open = !_open),
                tooltip: _open ? l10n.warningZoneHide : l10n.warningZoneShow,
                constraints: const BoxConstraints.tightFor(
                  width: 48,
                  height: 48,
                ),
                padding: EdgeInsets.zero,
                icon: Icon(
                  Icons.warning_amber_rounded,
                  size: 22,
                  color: AppColors.premium(Theme.of(context).brightness),
                ),
              ),
            ],
          ],
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          alignment: Alignment.topCenter,
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: visible == null
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(top: AppSpacing.innerGap),
                    child: visible,
                  ),
          ),
        ),
      ],
    );
  }
}
