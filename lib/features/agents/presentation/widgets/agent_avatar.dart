import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/entity_icon_frame.dart';
import '../../../public_asset_catalog/presentation/widgets/public_asset_image.dart';
import 'agent_format.dart';

/// Agent identity tile shared in style and precedence with web and the
/// browser extension: an uploaded `public-asset:` icon edge to edge, then the
/// chosen glyph in [iconColor] or its default colour, then initials (or a
/// `smart_toy` glyph when unnamed) tinted deterministically from [agentId].
class AgentAvatar extends StatelessWidget {
  const AgentAvatar({
    super.key,
    required this.agentId,
    required this.name,
    this.iconKey,
    this.iconColor,
    this.size = 40,
    this.framed = true,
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

  /// Tile edge in logical pixels.
  final double size;

  /// `false` renders the bare image, glyph or initials for audit chips.
  final bool framed;

  double get _glyphSize => framed ? size * 0.5 : size;

  static Color? _parseHex(String? hex) {
    if (hex == null || hex.isEmpty) return null;
    final cleaned = hex.startsWith('#') ? hex.substring(1) : hex;
    final value = int.tryParse(cleaned, radix: 16);
    if (value == null) return null;
    return Color(cleaned.length == 6 ? 0xFF000000 | value : value);
  }

  @override
  Widget build(BuildContext context) {
    final key = iconKey ?? '';
    if (key.startsWith('public-asset:')) {
      return EntityIconFrame(
        size: size,
        framed: framed,
        image: PublicAssetImage(
          reference: key,
          width: size,
          height: size,
          fallback: _initialsTile(),
        ),
      );
    }
    // A server-supplied URL must not make viewers fetch arbitrary hosts or
    // read local files; icon keys are plain glyph names.
    if (key.isNotEmpty && !key.contains(':')) {
      final color = _parseHex(iconColor) ?? agentIconColor(key);
      return EntityIconFrame(
        size: size,
        color: color,
        framed: framed,
        child: Icon(agentIconData(key), size: _glyphSize, color: color),
      );
    }
    return _initialsTile();
  }

  Widget _initialsTile() {
    final color = agentAvatarColor(agentId);
    final initials = agentInitials(name);
    final text = Text(
      initials,
      maxLines: 1,
      style: TextStyle(
        color: color,
        fontSize: framed ? size * 0.36 : size * 0.7,
        fontWeight: FontWeight.w700,
        letterSpacing: framed ? 0.2 : 0,
        height: framed ? null : 1,
      ),
    );
    return EntityIconFrame(
      size: size,
      color: color,
      framed: framed,
      child: initials.isEmpty
          ? Icon(Icons.smart_toy_outlined, size: _glyphSize, color: color)
          : framed
          ? text
          : FittedBox(fit: BoxFit.scaleDown, child: text),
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
