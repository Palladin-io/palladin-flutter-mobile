import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_search_field.dart';
import '../../../../core/widgets/app_toggle.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../vault/domain/entities/vault_entity.dart';
import '../../../vault/presentation/widgets/vault_card.dart';
import '../../domain/agent_guardians.dart';

/// A bold heading on its own line above its description.
typedef HintBlock = ({String title, String body});

/// Blocks separated by an empty line, for a tap-to-explain tooltip.
TextSpan hintSpan(List<HintBlock> blocks) => TextSpan(
  children: [
    for (final (index, block) in blocks.indexed) ...[
      if (index > 0) const TextSpan(text: '\n\n'),
      TextSpan(
        text: '${block.title}\n',
        style: const TextStyle(fontWeight: FontWeight.w700),
      ),
      TextSpan(text: block.body),
    ],
  ],
);

/// At most [max] names, then "+N", so a long list cannot stretch a line.
String cappedNames(
  AppLocalizations l10n,
  Iterable<String> names, {
  String separator = ', ',
  int max = 3,
}) {
  final all = names.toList();
  return [
    all.take(max).join(separator),
    if (all.length > max) l10n.guardiansMoreCount(all.length - max),
  ].join('\u00A0'); // "+N" never wraps away from the last name.
}

/// Fades and resizes a filtered list when its rows change.
class FilterTransition extends StatelessWidget {
  const FilterTransition({super.key, required this.rows, required this.child});

  /// Identifies the visible rows; a change starts the transition.
  final Object rows;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 180);
    return AnimatedSize(
      duration: duration,
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: AnimatedSwitcher(
        duration: duration,
        layoutBuilder: (current, previous) => Stack(
          alignment: Alignment.topCenter,
          children: [...previous, ?current],
        ),
        child: KeyedSubtree(key: ValueKey(rows), child: child),
      ),
    );
  }
}

/// Search above a list that may hold any number of items.
class GuardianSearch extends StatefulWidget {
  const GuardianSearch({super.key, required this.hint, required this.builder});

  final String hint;

  /// Builds the filtered list; null when nothing matches.
  final Widget? Function(BuildContext context, bool Function(String) matches)
  builder;

  @override
  State<GuardianSearch> createState() => _GuardianSearchState();
}

class _GuardianSearchState extends State<GuardianSearch> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final list = widget.builder(
      context,
      (text) => text.toLowerCase().contains(query),
    );
    // The search stays pinned; only the list scrolls below it.
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppSearchField(
          controller: _search,
          hint: widget.hint,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: AppSpacing.fieldGap),
        Flexible(
          child: SingleChildScrollView(
            child: FilterTransition(
              rows: _search.text.trim().toLowerCase(),
              child:
                  list ??
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: AppSpacing.xxl,
                    ),
                    child: Text(
                      AppLocalizations.of(context)!.searchResultsEmpty,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: AppColors.onSurfaceMuted(
                          Theme.of(context).brightness,
                        ),
                      ),
                    ),
                  ),
            ),
          ),
        ),
      ],
    );
  }
}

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
  });

  final Widget leading;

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
                      Text(
                        title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppColors.onSurface(brightness),
                        ),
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
    // The directory may not have resolved the name yet.
    child: person.name.trim().isEmpty
        ? const Icon(Icons.person_outline, size: 18)
        : Text(person.name.trim().characters.first.toUpperCase()),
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

  /// Opens on tap from an info icon after the label.
  final List<HintBlock>? hint;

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
      // Label, info icon, then a rule to the edge, as in the web SectionHeader.
      child: Row(
        children: [
          label,
          if (hint case final hint?)
            Tooltip(
              richMessage: hintSpan(hint),
              triggerMode: TooltipTriggerMode.tap,
              showDuration: const Duration(seconds: 10),
              // Web SectionHeader: gap-2 (8 px) between the label and its hint.
              child: Padding(
                padding: const EdgeInsets.only(
                  left: AppSpacing.innerGap,
                  right: AppSpacing.xs,
                ),
                child: Icon(
                  Icons.info_outline,
                  size: 16,
                  color: AppColors.onSurfaceSubtle(brightness),
                ),
              ),
            ),
          const SizedBox(width: AppSpacing.innerGap),
          Expanded(
            child: Divider(height: 1, color: AppColors.cardBorder(brightness)),
          ),
        ],
      ),
    );
  }
}

/// Label on the left and its value on the right, in the same style; the
/// value can open a tap tooltip with details.
class GuardianValueRow extends StatelessWidget {
  const GuardianValueRow({
    super.key,
    required this.label,
    required this.value,
    this.valueColor,
    this.details,
  });

  final String label;
  final String value;
  final Color? valueColor;
  final String? details;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      color: AppColors.onSurface(Theme.of(context).brightness),
    );
    final valueText = Text(value, style: style.copyWith(color: valueColor));
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.lg,
        vertical: AppSpacing.md,
      ),
      child: Row(
        children: [
          Expanded(child: Text(label, style: style)),
          const SizedBox(width: AppSpacing.innerGap),
          switch (details) {
            null => valueText,
            final details => Tooltip(
              message: details,
              triggerMode: TooltipTriggerMode.tap,
              showDuration: const Duration(seconds: 10),
              child: valueText,
            ),
          },
        ],
      ),
    );
  }
}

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

/// Compact text action, e.g. in a sheet header.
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
