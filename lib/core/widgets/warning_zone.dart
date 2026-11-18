import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import 'action_zone.dart';

/// Shared security caveat with an amber semantic border and neutral surface.
class WarningZone extends StatelessWidget {
  const WarningZone({super.key, required this.title, required this.message});

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final amber = AppColors.premium(brightness);
    return ActionZone(
      title: title,
      semanticColor: amber,
      child: Text(
        message,
        style: TextStyle(
          color: AppColors.onSurfaceMuted(brightness),
          fontSize: 12,
          height: 1.5,
        ),
      ),
    );
  }
}
