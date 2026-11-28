import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../public_asset_catalog/presentation/widgets/public_asset_image.dart';
import 'agent_format.dart';

/// Circular agent avatar shared in style and precedence with web and the
/// browser extension: an uploaded `public-asset:` icon (neutral border), then
/// the chosen glyph in [iconColor] or its default colour, then initials (or a
/// `smart_toy` glyph when unnamed) tinted deterministically from [agentId].
/// The fill stays neutral; only the glyph/initials and the 1.5dp border carry
/// the agent colour.
class AgentAvatar extends StatelessWidget {
  const AgentAvatar({
    super.key,
    required this.agentId,
    required this.name,
    this.iconKey,
    this.iconColor,
    this.size = 40,
  });

  /// Server-issued id — seeds the deterministic tint for the initials avatar.
  final String agentId;

  /// Agent display name, or `null` when unnamed.
  final String? name;

  /// Material icon name chosen for the agent, e.g. `"terminal"`, or an
  /// uploaded `public-asset:` reference.
  final String? iconKey;

  /// Hex color string (e.g. `"#10B981"`) for the glyph. Overrides
  /// [agentIconColor]'s per-icon default when set.
  final String? iconColor;

  /// Diameter of the circle in logical pixels.
  final double size;

  static const double _borderWidth = 1.5;

  static Color? _parseHex(String? hex) {
    if (hex == null || hex.isEmpty) return null;
    final cleaned = hex.startsWith('#') ? hex.substring(1) : hex;
    final value = int.tryParse(cleaned, radix: 16);
    if (value == null) return null;
    return Color(cleaned.length == 6 ? 0xFF000000 | value : value);
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final key = iconKey ?? '';
    if (key.startsWith('public-asset:')) {
      final imageSize = size * 0.625;
      return _frame(
        brightness,
        AppColors.cardBorder(brightness),
        ClipOval(
          child: PublicAssetImage(
            reference: key,
            width: imageSize,
            height: imageSize,
            fallback: _initials(),
          ),
        ),
      );
    }
    // A server-supplied URL must not make viewers fetch arbitrary hosts or
    // read local files; icon keys are plain glyph names.
    if (key.isNotEmpty && !key.contains(':')) {
      final color = _parseHex(iconColor) ?? agentIconColor(key);
      return _frame(
        brightness,
        color,
        Icon(agentIconData(key), size: size * 0.5, color: color),
      );
    }
    return _frame(brightness, agentAvatarColor(agentId), _initials());
  }

  Widget _frame(Brightness brightness, Color border, Widget child) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: AppColors.cardFill(brightness),
        border: Border.all(color: border, width: _borderWidth),
      ),
      child: child,
    );
  }

  Widget _initials() {
    final color = agentAvatarColor(agentId);
    final initials = agentInitials(name);
    if (initials.isEmpty) {
      return Icon(Icons.smart_toy_outlined, size: size * 0.5, color: color);
    }
    return Text(
      initials,
      style: TextStyle(
        color: color,
        fontSize: size * 0.36,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.2,
      ),
    );
  }
}

/// Small status dot — green for active, amber for pending, slate for
/// deactivated. Used on the agent list card.
class AgentStatusDot extends StatelessWidget {
  const AgentStatusDot({super.key, required this.color, this.size = 8});

  final Color color;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(shape: BoxShape.circle, color: color),
    );
  }
}

/// Resolves the semantic colour for an agent status.
///
/// Shared by [AgentStatusDot] and the status badge so the dot and pill
/// never drift apart.
Color agentStatusColor(bool isActive, bool isPending) {
  if (isActive) return AppColors.positiveAccent;
  if (isPending) return AppColors.strengthFair;
  return AppColors.vaultSlate;
}
