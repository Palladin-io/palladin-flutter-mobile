import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import 'app_header_surface.dart';
import 'brand_grain_surface.dart';
import 'sheet_drag_handle.dart';

/// Canonical modal bottom-sheet chrome, the mobile counterpart of the web
/// `DialogSurface`: drag handle, title header with a bottom separator, an
/// internally scrolling body and an optional pinned `AppActionFooter` (or
/// `SheetActionButtons`, which composes it).
class AppSheetFrame extends StatelessWidget {
  const AppSheetFrame({
    super.key,
    required this.title,
    required this.body,
    this.subtitle,
    this.footer,
    this.showClose = false,
    this.onClose,
    this.headerTrailing,
    this.bodyPadding = const EdgeInsets.fromLTRB(
      AppSpacing.screenH,
      AppSpacing.lg,
      AppSpacing.screenH,
      AppSpacing.xl,
    ),
    this.scrollable = true,
  });

  final String title;
  final Widget? subtitle;
  final Widget body;

  /// Pinned below the body; it owns the bottom safe area. Without a footer a
  /// scrolling body is padded by the safe area.
  final Widget? footer;

  /// Shows a close icon in the header; a null [onClose] disables it (busy).
  final bool showClose;
  final VoidCallback? onClose;

  /// Extra header action placed before the close icon.
  final Widget? headerTrailing;
  final EdgeInsets bodyPadding;

  /// False when [body] manages its own scrolling (e.g. a list or grid) and
  /// bottom safe area.
  final bool scrollable;

  static const double _pinnedHeaderMinHeight = 360;
  static const _viewportKey = ValueKey('app-sheet-viewport');
  static const _bodyKey = ValueKey('app-sheet-body');

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    // A pinned footer owns the bottom safe area; a non-scrolling body owns its
    // whole viewport, including any footer or list padding it builds itself.
    final bottomInset = footer == null && scrollable
        ? MediaQuery.viewPaddingOf(context).bottom
        : 0.0;
    final paddedBody = Padding(
      padding: bodyPadding.copyWith(bottom: bodyPadding.bottom + bottomInset),
      child: body,
    );
    final header = [
      AppHeaderSurface(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Center(child: SheetDragHandle()),
            _SheetHeader(
              title: title,
              subtitle: subtitle,
              trailing: headerTrailing,
              showClose: showClose,
              onClose: onClose,
            ),
          ],
        ),
      ),
    ];
    final media = MediaQuery.of(context);
    // Large text plus keyboard on a short screen would leave no body viewport
    // below a pinned header, so the header scrolls with the body instead.
    final compact =
        scrollable &&
        media.size.height - media.viewInsets.bottom <
            _pinnedHeaderMinHeight * media.textScaler.scale(1);
    final sheet = Material(
      color: AppColors.modalBackground(brightness),
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!compact) ...header,
          Flexible(
            key: _viewportKey,
            // Header and footer surfaces are opaque, so grain is painted only
            // behind the body; its own repaint boundary survives scrolling.
            child: Stack(
              children: [
                Positioned.fill(
                  child: BrandGrainOverlay(
                    grain: AppColors.canvasGrain(brightness),
                  ),
                ),
                scrollable
                    // A stable Column with a keyed body keeps form drafts and
                    // focus when the header moves in or out of the scroll view.
                    ? SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (compact) ...header,
                            KeyedSubtree(key: _bodyKey, child: paddedBody),
                          ],
                        ),
                      )
                    : paddedBody,
              ],
            ),
          ),
          ?footer,
        ],
      ),
    );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: sheet,
    );
  }
}

class _SheetHeader extends StatelessWidget {
  const _SheetHeader({
    required this.title,
    this.subtitle,
    this.trailing,
    required this.showClose,
    this.onClose,
  });

  final String title;
  final Widget? subtitle;
  final Widget? trailing;
  final bool showClose;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.screenH,
        AppSpacing.xs,
        !showClose && trailing == null ? AppSpacing.screenH : AppSpacing.sm,
        AppSpacing.md,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: TextStyle(
                      color: AppColors.onSurface(brightness),
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      height: 1.2,
                    ),
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: AppSpacing.sm),
                  DefaultTextStyle.merge(
                    style: TextStyle(
                      color: AppColors.onSurfaceMuted(brightness),
                      fontSize: 13,
                      height: 1.4,
                    ),
                    child: subtitle!,
                  ),
                ],
              ],
            ),
          ),
          ?trailing,
          if (showClose)
            IconButton(
              tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
              onPressed: onClose,
              visualDensity: VisualDensity.compact,
              icon: Icon(
                Icons.close,
                size: 20,
                color: AppColors.onSurfaceSubtle(brightness),
              ),
            ),
        ],
      ),
    );
  }
}
