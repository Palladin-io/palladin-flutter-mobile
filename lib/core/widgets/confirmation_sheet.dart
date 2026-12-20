import 'package:flutter/material.dart';
import '../theme/app_colors.dart';
import 'app_sheet_frame.dart';
import 'sheet_action_buttons.dart';

/// Shared confirmation layout; owners supply copy and retain mutation handling.
class ConfirmationSheet extends StatelessWidget {
  const ConfirmationSheet({
    super.key,
    required this.title,
    required this.message,
    required this.confirmLabel,
    required this.cancelLabel,
    this.choice,
    this.canConfirm = true,
  });
  final String title;
  final String message;
  final String confirmLabel;
  final String cancelLabel;

  /// A decision the owner requires below the message.
  final Widget? choice;
  final bool canConfirm;
  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return AppSheetFrame(
      title: title,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            message,
            style: TextStyle(
              fontSize: 13,
              height: 1.4,
              color: AppColors.onSurfaceMuted(brightness),
            ),
          ),
          ?choice,
        ],
      ),
      footer: SheetActionButtons(
        onCancel: () => Navigator.of(context).pop(false),
        onConfirm: canConfirm ? () => Navigator.of(context).pop(true) : null,
        confirmLabel: confirmLabel,
        cancelLabel: cancelLabel,
        confirmColor: AppColors.primaryAction,
        equalActions: true,
      ),
    );
  }
}
