import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/icon_color_browser_sheet.dart';
import '../../../../core/widgets/icon_picker_grid.dart'
    show IconChoiceTile, IconPickerGrid, IconMoreTile, IconPresetTile;
import '../../../../l10n/generated/app_localizations.dart';
import 'agent_avatar.dart';
import 'agent_format.dart';

/// Agent preset icon grid plus the "more" tile opening the full icon browser.
/// Shared by Agent approval and browser-pairing approval.
class AgentIconPicker extends StatelessWidget {
  const AgentIconPicker({
    super.key,
    required this.selected,
    required this.selectedColor,
    required this.onChanged,
    this.allowCustomImage = true,
    this.allowColorChoice = true,
    this.initials,
  });

  final String? selected;
  final Color selectedColor;
  final void Function(String? iconKey, Color color) onChanged;

  /// Pairing has no Agent id to upload against yet, so it offers presets only.
  final bool allowCustomImage;

  /// False where the owner cannot persist a colour (pairing approval): the
  /// browser offers icons only and each preset keeps its own colour.
  final bool allowColorChoice;

  /// Adds a leading default tile showing the Agent's initials avatar; it is
  /// selected while no icon is chosen and selecting it clears the icon.
  final ({String agentId, String? name})? initials;

  Future<void> _openBrowser(BuildContext context) async {
    final l10n = AppLocalizations.of(context)!;
    final result = await IconColorBrowserSheet.show(
      context,
      icons: agentIconAll
          .map(
            (name) => (
              name: name,
              icon: agentIconData(name),
              paletteColor: agentIconColor(name),
            ),
          )
          .toList(),
      colorOptions: allowColorChoice ? agentColorOptions : const [],
      initialIconKey: selected,
      initialColor: selectedColor,
      title: l10n.agentIconBrowserTitle,
      confirmLabel: l10n.agentIconChoose,
      onPickCustom: allowCustomImage ? _pickCustomImage : null,
    );
    if (result == null) return;
    onChanged(result.iconKey, result.color);
  }

  static Future<String?> _pickCustomImage() async {
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 512,
      maxHeight: 512,
      imageQuality: 85,
    );
    return file == null ? null : 'file://${file.path}';
  }

  @override
  Widget build(BuildContext context) {
    final presets = agentIconOptions;
    final current = selected;
    // Custom images are never injected into the preset grid.
    final isCustomUrl =
        current != null &&
        (current.startsWith('file://') ||
            current.startsWith('https://') ||
            current.startsWith('http://'));
    // A browser-picked glyph replaces the last preset so "more" stays last.
    final effectivePresets =
        !isCustomUrl && current != null && !presets.contains(current)
        ? [...presets.sublist(0, presets.length - 1), current]
        : presets;

    final grid = IconPickerGrid(
      itemCount: effectivePresets.length,
      itemBuilder: (i, _) {
        final iconKey = effectivePresets[i];
        return IconPresetTile(
          icon: agentIconData(iconKey),
          paletteColor: agentIconColor(iconKey),
          isSelected: current == iconKey,
          selectedColor: selectedColor,
          onTap: () => current == iconKey
              ? onChanged(null, selectedColor)
              : onChanged(iconKey, agentIconColor(iconKey)),
        );
      },
      leadingTile: switch (initials) {
        (:final agentId, :final name) => IconChoiceTile(
          isSelected: current == null,
          onTap: () => onChanged(null, selectedColor),
          builder: (size) =>
              AgentAvatar(agentId: agentId, name: name, size: size),
        ),
        null => null,
      },
      moreTile: IconMoreTile(onTap: () => _openBrowser(context)),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          AppLocalizations.of(context)!.agentIconLabel,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: AppColors.onSurfaceMuted(Theme.of(context).brightness),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        grid,
      ],
    );
  }
}
