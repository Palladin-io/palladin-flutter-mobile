import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/entity_icon_frame.dart';

import '../../../public_asset_catalog/presentation/widgets/public_asset_image.dart';
import '../../data/services/encrypted_presentation_asset_service.dart';
import '../../domain/entities/entry_entity.dart';
import 'encrypted_asset_image.dart';
import 'vault_visuals.dart';

/// Authenticated encrypted/custom or immutable public icon with a local glyph fallback.
class EntryListIcon extends StatelessWidget {
  EntryListIcon({
    super.key,
    required EntryEntity entry,
    this.size = 40,
    this.framed = true,
  }) : icon = entry.icon,
       type = entry.type,
       vaultId = entry.vaultId,
       entryId = entry.id;

  /// Icon for an Entry known only by its member-index icon reference.
  const EntryListIcon.reference({
    super.key,
    required this.icon,
    required this.type,
    required this.vaultId,
    required this.entryId,
    this.size = 40,
    this.framed = true,
  });

  final String? icon;
  final EntryType type;
  final String vaultId;
  final String entryId;
  final double size;

  /// `false` renders the bare image or glyph for audit chips.
  final bool framed;

  @override
  Widget build(BuildContext context) {
    final icon = this.icon;

    if (icon?.startsWith('asset:') ?? false) {
      return EntityIconFrame(
        size: size,
        framed: framed,
        image: EncryptedAssetImage(
          reference: icon!,
          target: PresentationAssetTarget.entry,
          vaultId: vaultId,
          entryId: entryId,
          width: size,
          height: size,
          fallback: _presetIcon(null),
        ),
      );
    }

    if (icon?.startsWith('public-asset:') ?? false) {
      return EntityIconFrame(
        size: size,
        framed: framed,
        image: PublicAssetImage(
          reference: icon!,
          width: size,
          height: size,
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
    if (type == EntryType.unsupported) {
      return Builder(
        builder: (context) => _glyph(
          EntryVisuals.unsupportedIcon,
          AppColors.onSurfaceSubtle(Theme.of(context).brightness),
        ),
      );
    }
    final choices = EntryVisuals.iconChoices;
    final fallbackName = switch (type) {
      EntryType.key => choices.first.name,
      EntryType.credential => 'lock',
      EntryType.script => 'terminal',
      EntryType.creditCard => 'credit_card',
      EntryType.passkey => 'passkey',
      EntryType.bankAccount => 'account_balance',
      EntryType.unsupported => choices.first.name,
    };
    // MemberIndex references carry the `builtin:` prefix; secrets do not.
    final glyph = name?.startsWith('builtin:') ?? false
        ? name!.substring(8)
        : name;
    final choice = choices.firstWhere(
      (c) => c.name == (glyph ?? fallbackName),
      orElse: () => choices.firstWhere(
        (c) => c.name == fallbackName,
        orElse: () => choices.first,
      ),
    );
    return _glyph(choice.icon, choice.paletteColor);
  }

  Widget _glyph(IconData icon, Color color) => EntityIconFrame(
    size: size,
    color: color,
    framed: framed,
    child: Icon(icon, size: framed ? size / 2 : size, color: color),
  );
}
