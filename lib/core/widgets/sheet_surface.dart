import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';

/// Shared sheet chrome that fills its host's bounded height, or with
/// [fitContent] takes only the height its body needs within that bound.
/// The host owns height constraints, routing and modal semantics.
class SheetSurface extends StatelessWidget {
  const SheetSurface({
    super.key,
    required this.title,
    required this.child,
    this.onClose,
    this.showClose = false,
    this.fitContent = false,
    this.showDivider = false,
  });
  final String title;
  final Widget child;
  final VoidCallback? onClose;
  final bool showClose;
  final bool fitContent;

  /// Full-width header separator, the same line [AppHeaderSurface] draws.
  final bool showDivider;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 640),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: AppColors.modalBackground(brightness),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: AppColors.navBorder(brightness)),
          ),
          child: Column(
            mainAxisSize: fitContent ? MainAxisSize.min : MainAxisSize.max,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                decoration: showDivider
                    ? BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: AppColors.cardBorder(brightness),
                          ),
                        ),
                      )
                    : null,
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.screenH,
                  AppSpacing.lg,
                  AppSpacing.screenH,
                  AppSpacing.sm,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Semantics(
                        header: true,
                        child: Text(
                          title,
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    if (showClose)
                      IconButton(
                        tooltip: MaterialLocalizations.of(
                          context,
                        ).closeButtonTooltip,
                        onPressed: onClose,
                        icon: const Icon(Icons.close),
                      ),
                  ],
                ),
              ),
              if (fitContent)
                Flexible(child: child)
              else
                Expanded(child: child),
            ],
          ),
        ),
      ),
    );
  }
}
