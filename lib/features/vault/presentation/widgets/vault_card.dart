import 'package:flutter/material.dart';

import '../../../../core/widgets/entity_icon_frame.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../public_asset_catalog/presentation/widgets/public_asset_image.dart';
import '../../domain/entities/vault_entity.dart';
import '../../data/services/encrypted_presentation_asset_service.dart';
import 'encrypted_asset_image.dart';
import 'vault_visuals.dart';

/// Shared Vault identity row for the library and Vault chooser.
class VaultCard extends StatelessWidget {
  const VaultCard({
    super.key,
    required this.vault,
    required this.onTap,
    this.compact = false,
    this.detail,
    this.trailing,
  });

  final bool compact;

  final VaultEntity vault;
  final VoidCallback? onTap;

  /// Follows the Entry count in the meta line.
  final String? detail;

  /// Replaces the chevron.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;

    final row = Material(
      color: AppColors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(compact ? 0 : 12),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.cardPadding,
            vertical: AppSpacing.lg,
          ),
          child: _CardHeader(
            vaultName: vault.name,
            entryCount: vault.entryCount,
            vault: vault,
            l10n: l10n,
            detail: detail,
            trailing: trailing,
          ),
        ),
      ),
    );
    if (compact) return row;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.cardFill(brightness),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.cardBorder(brightness)),
      ),
      child: row,
    );
  }
}

class _CardHeader extends StatelessWidget {
  const _CardHeader({
    required this.vaultName,
    required this.entryCount,
    required this.vault,
    required this.l10n,
    required this.detail,
    required this.trailing,
  });

  final String? detail;
  final Widget? trailing;
  final String vaultName;
  final int entryCount;
  final VaultEntity vault;
  final AppLocalizations l10n;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        VaultIcon(icon: vault.icon, color: vault.color, vaultId: vault.id),
        const SizedBox(width: AppSpacing.fieldGap),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                vaultName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: AppColors.onSurface(brightness),
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  height: 1.2,
                ),
              ),
              const SizedBox(height: AppSpacing.xs),
              Text(
                [l10n.vaultEntryCount(entryCount), ?detail].join(' · '),
                style: TextStyle(
                  color: AppColors.onSurfaceSubtle(brightness),
                  fontSize: 12,
                  height: 1.2,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: AppSpacing.innerGap),
        trailing ??
            Icon(
              Icons.chevron_right,
              size: 18,
              color: AppColors.onSurfaceSubtle(brightness),
            ),
      ],
    );
  }
}

/// A Vault's uploaded image, or its preset glyph in its colour.
class VaultIcon extends StatelessWidget {
  const VaultIcon({
    super.key,
    required this.icon,
    required this.color,
    required this.vaultId,
    this.size = 40,
    this.framed = true,
  });

  final String? icon;
  final String? color;
  final String vaultId;
  final double size;

  /// `false` renders the bare image or glyph for audit chips.
  final bool framed;

  @override
  Widget build(BuildContext context) {
    final accent = VaultVisuals.colorFor(color);
    final reference = icon;
    final glyph = EntityIconFrame(
      size: size,
      color: accent,
      framed: framed,
      child: Icon(
        VaultVisuals.isCustomUrl(reference)
            ? Icons.shield
            : VaultVisuals.iconFor(reference),
        color: accent,
        size: framed ? size / 2 : size,
      ),
    );
    if (reference?.startsWith('public-asset:') ?? false) {
      return EntityIconFrame(
        size: size,
        framed: framed,
        image: PublicAssetImage(
          reference: reference!,
          width: size,
          height: size,
          fallback: glyph,
        ),
      );
    }
    if (reference?.startsWith('asset:') ?? false) {
      return EntityIconFrame(
        size: size,
        framed: framed,
        image: EncryptedAssetImage(
          reference: reference!,
          target: PresentationAssetTarget.vault,
          vaultId: vaultId,
          width: size,
          height: size,
          fallback: glyph,
        ),
      );
    }
    return glyph;
  }
}
