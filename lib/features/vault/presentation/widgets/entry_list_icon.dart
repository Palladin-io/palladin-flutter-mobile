import 'package:flutter/material.dart';

import '../../../../core/widgets/entity_icon_frame.dart';

import '../../../public_asset_catalog/presentation/widgets/public_asset_image.dart';
import '../../data/services/encrypted_presentation_asset_service.dart';
import '../../domain/entities/entry_entity.dart';
import 'encrypted_asset_image.dart';
import 'vault_visuals.dart';

/// Authenticated encrypted/custom or immutable public icon with a local glyph fallback.
class EntryListIcon extends StatelessWidget {
  const EntryListIcon({super.key, required this.entry});

  final EntryEntity entry;

  static const double _size = 40;

  @override
  Widget build(BuildContext context) {
    final icon = entry.icon;

    if (icon?.startsWith('asset:') ?? false) {
      return EntityIconFrame(
        size: _size,
        image: EncryptedAssetImage(
          reference: icon!,
          target: PresentationAssetTarget.entry,
          vaultId: entry.vaultId,
          entryId: entry.id,
          width: _size,
          height: _size,
          fallback: _presetIcon(null),
        ),
      );
    }

    if (icon?.startsWith('public-asset:') ?? false) {
      return EntityIconFrame(
        size: _size,
        image: PublicAssetImage(
          reference: icon!,
          width: _size,
          height: _size,
          fallback: _presetIcon(null),
        ),
      );
    }

    if (!EntryVisuals.isCustomUrl(icon)) {
      return _presetIcon(icon);
    }

    return _presetIcon(null);
  }

  Widget _presetIcon(String? name) {
    final choices = EntryVisuals.iconChoices;
    final fallbackName = switch (entry.type) {
      EntryType.key => choices.first.name,
      EntryType.credential => 'lock',
      EntryType.script => 'terminal',
      EntryType.creditCard => 'credit_card',
    };
    final choice = choices.firstWhere(
      (c) => c.name == (name ?? fallbackName),
      orElse: () => choices.firstWhere(
        (c) => c.name == fallbackName,
        orElse: () => choices.first,
      ),
    );
    final iconColor = choice.paletteColor;
    return EntityIconFrame(
      size: _size,
      color: iconColor,
      child: Icon(choice.icon, size: 20, color: iconColor),
    );
  }
}
