import 'package:flutter/material.dart';

import '../theme/app_colors.dart';

/// Shared identity tile for Agents, Entries and Vaults, matching web and the
/// browser extension: neutral fill, 10dp radius and a 1.5dp border in the
/// glyph or initials colour. An [image] fills the tile without a border.
class EntityIconFrame extends StatelessWidget {
  const EntityIconFrame({
    super.key,
    required this.size,
    this.color,
    this.image,
    this.child,
    this.framed = true,
  });

  final double size;

  /// Glyph or initials colour; also colours the border. Ignored for images.
  final Color? color;

  /// Uploaded image or favicon rendered edge to edge.
  final Widget? image;

  final Widget? child;

  /// `false` drops the fill and border for inline marks such as audit chips.
  final bool framed;

  static const double radius = 10;
  static const double borderWidth = 1.5;

  @override
  Widget build(BuildContext context) {
    if (image != null) {
      return SizedBox.square(
        dimension: size,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(framed ? radius : size / 4),
          child: image,
        ),
      );
    }
    if (!framed) {
      return SizedBox.square(
        dimension: size,
        child: Center(child: child),
      );
    }
    final brightness = Theme.of(context).brightness;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppColors.cardFill(brightness),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: color ?? AppColors.cardBorder(brightness),
          width: borderWidth,
        ),
      ),
      child: child,
    );
  }
}
