import 'dart:io';

import 'package:flutter/material.dart';

import '../../../../core/widgets/entity_icon_frame.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../public_asset_catalog/presentation/widgets/public_asset_image.dart';
import 'vault_visuals.dart';

/// The entry icon shown inline beside the Label field (mockup parity),
/// sized to the input height ([AppSpacing.controlHeight]) so it lines up
/// with the label field next to it. Tapping it opens the icon + color
/// browser. Renders a custom uploaded image (file:// while pending,
/// https:// once uploaded) edge to edge, or the preset glyph on the shared frame.
class EntryIconTile extends StatelessWidget {
  const EntryIconTile({
    super.key,
    required this.icon,
    required this.accentColor,
    required this.onTap,
  });

  /// Icon name (preset) or a `file://` / `https://` URL (custom).
  final String icon;
  final Color accentColor;
  final VoidCallback onTap;

  static const double _size = AppSpacing.controlHeight;

  @override
  Widget build(BuildContext context) {
    final image = _image();
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(EntityIconFrame.radius),
      child: image == null
          ? _framedGlyph()
          : EntityIconFrame(size: _size, image: image),
    );
  }

  Widget? _image() {
    if (icon.startsWith('public-asset:')) {
      return PublicAssetImage(
        reference: icon,
        width: _size,
        height: _size,
        fallback: _framedGlyph(),
      );
    }
    if (icon.startsWith('file://')) {
      return Image.file(
        File(icon.substring(7)),
        width: _size,
        height: _size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _framedGlyph(),
      );
    }
    return null;
  }

  Widget _framedGlyph() =>
      EntityIconFrame(size: _size, color: accentColor, child: _glyph());

  Widget _glyph() =>
      Icon(EntryVisuals.iconFor(icon), size: 18, color: accentColor);
}
