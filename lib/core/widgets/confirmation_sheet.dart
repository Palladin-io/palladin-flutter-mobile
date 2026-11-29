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
  });
  final String title;
  final String message;
  final String confirmLabel;
  final String cancelLabel;
  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return AppSheetFrame(
      title: title,
      body: Text(
        message,
        style: TextStyle(
          fontSize: 13,
          height: 1.4,
          color: AppColors.onSurfaceMuted(brightness),
        ),
      ),
      footer: SheetActionButtons(
        onCancel: () => Navigator.of(context).pop(false),
        onConfirm: () => Navigator.of(context).pop(true),
        confirmLabel: confirmLabel,
        cancelLabel: cancelLabel,
        confirmColor: AppColors.primaryAction,
        equalActions: true,
      ),
    );
  }
}
