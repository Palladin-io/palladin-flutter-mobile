import 'package:flutter/material.dart';

import '../../l10n/generated/app_localizations.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import 'app_action_footer.dart';
import 'approve_action_button.dart';

/// Standard Cancel + Confirm footer for modal bottom sheets.
///
/// Composes the shared [AppActionFooter] band with a Cancel + Confirm row
/// (44dp, 1:2 widths). Place it in `AppSheetFrame.footer`; the frame owns the
/// keyboard inset and the footer owns the bottom safe area.
class SheetActionButtons extends StatelessWidget {
  const SheetActionButtons({
    super.key,
    required this.onCancel,
    required this.onConfirm,
    required this.confirmLabel,
    required this.confirmColor,
    this.cancelLabel,
    this.busy = false,
    this.equalActions = false,
    this.confirmIcon = Icons.check_circle_outline,
  });

  /// Tapped on the Cancel button. Pass `null` while [busy] to disable it.
  final VoidCallback? onCancel;

  /// Tapped on the Confirm button. Pass `null` while [busy] to disable it.
  final VoidCallback? onConfirm;

  final String confirmLabel;
  final Color confirmColor;

  /// Defaults to the shared "Cancel" string when omitted.
  final String? cancelLabel;

  /// Shows a spinner on Confirm and disables both buttons.
  final bool busy;

  /// Equal widths and natural equal heights (at least 44) for scaled labels;
  /// Confirm retains its primary styling.
  final bool equalActions;

  /// Icon of a positive Confirm; `null` shows the label alone.
  final IconData? confirmIcon;

  static const double _height = 44;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;

    final actions = Row(
      crossAxisAlignment: equalActions
          ? CrossAxisAlignment.stretch
          : CrossAxisAlignment.center,
      children: [
        Expanded(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: _height,
              maxHeight: equalActions ? double.infinity : _height,
            ),
            child: OutlinedButton(
              onPressed: busy ? null : onCancel,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.onSurfaceMuted(brightness),
                side: BorderSide(color: AppColors.cardBorder(brightness)),
                padding: EdgeInsets.zero,
                minimumSize: equalActions ? Size.zero : null,
                tapTargetSize: equalActions
                    ? MaterialTapTargetSize.shrinkWrap
                    : null,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: Text(
                cancelLabel ?? l10n.approvalCancel,
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.md),
        Expanded(
          flex: equalActions ? 1 : 2,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: _height,
              maxHeight: equalActions ? double.infinity : _height,
            ),
            child: confirmColor == AppColors.positiveAccent
                ? ApproveActionButton(
                    label: confirmLabel,
                    onPressed: onConfirm,
                    icon: confirmIcon,
                    isLoading: busy,
                    transparent: true,
                  )
                : FilledButton(
                    onPressed: busy ? null : onConfirm,
                    style: FilledButton.styleFrom(
                      backgroundColor: confirmColor,
                      foregroundColor: AppColors.onBrandRed,
                      padding: EdgeInsets.zero,
                      minimumSize: equalActions ? Size.zero : null,
                      tapTargetSize: equalActions
                          ? MaterialTapTargetSize.shrinkWrap
                          : null,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: busy
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.onBrandRed,
                            ),
                          )
                        : Text(
                            confirmLabel,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                  ),
          ),
        ),
      ],
    );
    return AppActionFooter(
      child: equalActions ? IntrinsicHeight(child: actions) : actions,
    );
  }
}
