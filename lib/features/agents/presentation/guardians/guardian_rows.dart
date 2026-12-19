import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_toggle.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../vault/domain/entities/vault_entity.dart';
import '../../../vault/presentation/widgets/vault_card.dart';
import '../../domain/agent_guardians.dart';

String guardianName(AppLocalizations l10n, GuardianPerson person) =>
    person.id == AgentGuardians.maybeInstance?.me.id
    ? l10n.guardiansYou(person.name)
    : person.name;

/// Person, Vault or Agent row with a vertically centered trailing control.
class GuardianRow extends StatelessWidget {
  const GuardianRow({
    super.key,
    required this.leading,
    required this.title,
    this.subtitle,
    this.subtitleColor,
    this.trailing,
    this.onTap,
    this.badge,
  });

  final Widget leading;

  /// Short label next to the title, e.g. a role.
  final Widget? badge;
  final String title;
  final String? subtitle;
  final Color? subtitleColor;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return Material(
      color: AppColors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.lg,
            vertical: AppSpacing.md,
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Row(
              children: [
                SizedBox.square(dimension: 40, child: leading),
                const SizedBox(width: AppSpacing.md),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              title,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: AppColors.onSurface(brightness),
                              ),
                            ),
                          ),
                          if (badge != null) ...[
                            const SizedBox(width: AppSpacing.innerGap),
                            badge!,
                          ],
                        ],
                      ),
                      if (subtitle != null) ...[
                        const SizedBox(height: AppSpacing.xxs),
                        Text(
                          subtitle!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12,
                            color:
                                subtitleColor ??
                                AppColors.onSurfaceMuted(brightness),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: AppSpacing.innerGap),
                  trailing!,
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class GuardianAvatar extends StatelessWidget {
  const GuardianAvatar({super.key, required this.person});

  final GuardianPerson person;

  @override
  Widget build(BuildContext context) => CircleAvatar(
    backgroundColor: AppColors.vaultBlue.withValues(alpha: 0.16),
    foregroundColor: AppColors.vaultBlue,
    child: Text(person.name.characters.first.toUpperCase()),
  );
}

/// Vault identity with an optional visibility toggle on the whole row.
class VaultVisibilityRow extends StatelessWidget {
  const VaultVisibilityRow({
    super.key,
    required this.vault,
    required this.shown,
    this.subtitle,
    this.subtitleColor,
    this.onChanged,
  });

  final VaultEntity vault;
  final bool shown;
  final String? subtitle;
  final Color? subtitleColor;

  /// `null` renders the row without a toggle.
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final row = GuardianRow(
      leading: VaultIcon(
        icon: vault.icon,
        color: vault.color,
        vaultId: vault.id,
      ),
      title: vault.name,
      subtitle: subtitle,
      subtitleColor: subtitleColor,
      trailing: onChanged == null
          ? null
          : IgnorePointer(
              child: AppToggle(value: shown, onChanged: (_) {}),
            ),
      onTap: onChanged == null ? null : () => onChanged!(!shown),
    );
    return onChanged == null
        ? row
        : MergeSemantics(
            child: Semantics(toggled: shown, child: row),
          );
  }
}

class GuardianSectionLabel extends StatelessWidget {
  const GuardianSectionLabel(
    this.text, {
    super.key,
    this.gapAbove = false,
    this.hint,
  });

  final String text;

  /// Opens on tap from an info icon at the end of the label.
  final String? hint;

  /// Adds the section gap when another card precedes the label.
  final bool gapAbove;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final label = Text(
      text,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w600,
        color: AppColors.onSurface(brightness),
      ),
    );
    return Padding(
      padding: EdgeInsets.only(
        top: gapAbove ? AppSpacing.section : 0,
        bottom: AppSpacing.innerGap,
      ),
      child: switch (hint) {
        null => label,
        final hint => Row(
          children: [
            Flexible(child: label),
            Tooltip(
              message: hint,
              triggerMode: TooltipTriggerMode.tap,
              showDuration: const Duration(seconds: 10),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xs),
                child: Icon(
                  Icons.info_outline,
                  size: 16,
                  color: AppColors.onSurfaceSubtle(brightness),
                ),
              ),
            ),
          ],
        ),
      },
    );
  }
}

/// Compact text action at the end of a guardian row.
/// Compact icon action at the end of a guardian row, as in Vault members.
class GuardianIconAction extends StatelessWidget {
  const GuardianIconAction({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.danger = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool danger;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: tooltip,
    icon: Icon(icon),
    color: danger
        ? AppColors.brandRed
        : AppColors.onSurface(Theme.of(context).brightness),
    onPressed: onPressed,
  );
}

class GuardianRowAction extends StatelessWidget {
  const GuardianRowAction({
    super.key,
    required this.label,
    required this.onPressed,
    this.danger = false,
  });

  final String label;
  final VoidCallback onPressed;
  final bool danger;

  @override
  Widget build(BuildContext context) => TextButton(
    onPressed: onPressed,
    style: TextButton.styleFrom(
      foregroundColor: danger
          ? AppColors.brandRed
          : AppColors.onSurface(Theme.of(context).brightness),
      minimumSize: const Size(
        AppSpacing.controlHeight,
        AppSpacing.controlHeight,
      ),
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
      textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
    ),
    child: Text(label),
  );
}
