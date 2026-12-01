import 'dart:io';

import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import 'entity_icon_frame.dart';

/// Responsive two-row icon grid.
///
/// Measures its available width via [LayoutBuilder], then derives the
/// number of columns so that tiles of [tileSize] fit with [gap] spacing.
/// Always renders exactly two rows. The last slot is reserved for
/// [moreTile] when one is provided; remaining slots show preset items via
/// [itemBuilder].
class IconPickerGrid extends StatelessWidget {
  const IconPickerGrid({
    super.key,
    required this.itemCount,
    required this.itemBuilder,
    this.leadingTile,
    this.moreTile,
    this.tileSize = 40.0,
    this.gap = 10.0,
  });

  /// Number of preset icon items.
  final int itemCount;

  /// Builds a preset tile for the given index (0-based).
  /// [isLast] is true when this is the last visible preset slot — use it
  /// to inject the custom image tile without needing to know [visiblePresets].
  final Widget Function(int index, bool isLast) itemBuilder;

  /// Optional first tile (e.g. upload circle). Occupies slot 0.
  final Widget? leadingTile;

  /// Optional last tile (e.g. "..." browser button). Occupies the final
  /// slot of the second row. When null, the grid ends after all items
  /// (or after two rows, whichever comes first).
  final Widget? moreTile;

  final double tileSize;
  final double gap;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final available = constraints.maxWidth;
        final cols = ((available + gap) / (tileSize + gap)).floor().clamp(
          3,
          12,
        );
        final totalSlots = cols * 2;

        final leadingCount = leadingTile != null ? 1 : 0;
        final moreCount = moreTile != null ? 1 : 0;

        final presetSlots = totalSlots - leadingCount - moreCount;
        final visiblePresets = itemCount.clamp(0, presetSlots);

        final totalItems = leadingCount + visiblePresets + moreCount;

        return GridView.builder(
          shrinkWrap: true,
          padding: EdgeInsets.zero,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
            crossAxisSpacing: gap,
            mainAxisSpacing: gap,
            childAspectRatio: 1,
          ),
          itemCount: totalItems,
          itemBuilder: (_, index) {
            if (leadingTile != null && index == 0) return leadingTile!;
            final presetIndex = index - leadingCount;
            if (presetIndex < visiblePresets) {
              return itemBuilder(
                presetIndex,
                presetIndex == visiblePresets - 1,
              );
            }
            return moreTile!;
          },
        );
      },
    );
  }
}

/// Selection ring shared by every picker tile: a neutral 2dp outline drawn
/// outside the tile, inside a constant inset so selecting never resizes it.
class _ChoiceRing extends StatelessWidget {
  const _ChoiceRing({required this.selected, required this.child});

  final bool selected;
  final Widget child;

  static const double inset = 3;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(EntityIconFrame.radius + inset),
        border: Border.all(
          color: selected
              ? AppColors.onSurface(brightness)
              : Colors.transparent,
          width: 2,
        ),
      ),
      child: Padding(padding: const EdgeInsets.all(inset), child: child),
    );
  }
}

/// Selectable picker slot for an owner-rendered identity (e.g. an initials
/// avatar). Shares the ring and tap target of every other picker tile.
class IconChoiceTile extends StatelessWidget {
  const IconChoiceTile({
    super.key,
    required this.isSelected,
    required this.onTap,
    required this.builder,
  });

  final bool isSelected;
  final VoidCallback onTap;

  /// Builds the identity at the available tile [size].
  final Widget Function(double size) builder;

  @override
  Widget build(BuildContext context) => _ChoiceRing(
    selected: isSelected,
    child: _TapTile(
      onTap: onTap,
      child: LayoutBuilder(
        builder: (_, constraints) => builder(constraints.biggest.shortestSide),
      ),
    ),
  );
}

/// Icon picker tile — mirrors [EntityIconFrame] so a choice looks like its
/// result: neutral fill and a border in the glyph colour. Selection adds the
/// shared neutral ring; it never tints the fill.
class IconPresetTile extends StatelessWidget {
  const IconPresetTile({
    super.key,
    required this.icon,
    required this.paletteColor,
    required this.isSelected,
    required this.selectedColor,
    required this.onTap,
  });

  final IconData icon;
  final Color paletteColor;
  final bool isSelected;
  final Color selectedColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = isSelected ? selectedColor : paletteColor;
    return IconChoiceTile(
      isSelected: isSelected,
      onTap: onTap,
      builder: (size) => EntityIconFrame(
        size: size,
        color: color,
        child: Icon(icon, size: 20, color: color),
      ),
    );
  }
}

/// Tile showing a custom uploaded image (file:// or https://) edge to edge.
/// Replaces the last preset slot when a custom URL is active so the "more"
/// tile always stays at the end.
class ImagePresetTile extends StatelessWidget {
  const ImagePresetTile({
    super.key,
    required this.imageUrl,
    required this.selectedColor,
    required this.onTap,
    this.isSelected = true,
    this.size = 40.0,
  });

  final String imageUrl;
  final Color selectedColor;
  final VoidCallback onTap;
  final bool isSelected;
  final double size;

  @override
  Widget build(BuildContext context) {
    Widget fallback(BuildContext _, Object _, StackTrace? _) =>
        Icon(Icons.image, size: size * 0.5, color: selectedColor);
    final img = imageUrl.startsWith('file://')
        ? Image.file(
            File(imageUrl.substring(7)),
            fit: BoxFit.cover,
            errorBuilder: fallback,
          )
        : Image.network(imageUrl, fit: BoxFit.cover, errorBuilder: fallback);
    return _ChoiceRing(
      selected: isSelected,
      child: _TapTile(
        onTap: onTap,
        child: LayoutBuilder(
          builder: (_, constraints) => EntityIconFrame(
            size: constraints.biggest.shortestSide.isFinite
                ? constraints.biggest.shortestSide
                : size,
            image: img,
          ),
        ),
      ),
    );
  }
}

/// Trailing "more" tile — neutral frame that opens the full icon browser.
class IconMoreTile extends StatelessWidget {
  const IconMoreTile({super.key, required this.onTap, this.semanticLabel});

  final VoidCallback onTap;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return Semantics(
      label: semanticLabel,
      button: true,
      child: _ChoiceRing(
        selected: false,
        child: _TapTile(
          onTap: onTap,
          child: LayoutBuilder(
            builder: (_, constraints) => EntityIconFrame(
              size: constraints.biggest.shortestSide,
              child: Icon(
                Icons.more_horiz,
                size: 20,
                color: AppColors.onSurfaceMuted(brightness),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TapTile extends StatelessWidget {
  const _TapTile({required this.onTap, required this.child});

  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(EntityIconFrame.radius),
        child: child,
      ),
    );
  }
}
