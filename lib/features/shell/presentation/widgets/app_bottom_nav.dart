import '../../../../core/theme/app_theme.dart';
import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/brand_grain_surface.dart';
import '../../../../l10n/generated/app_localizations.dart';

/// Persistent bottom navigation — five equal slots: Entries, Agents, Home
/// (the app logo, slightly larger and poking above the bar), Inbox,
/// Settings. All labels share one baseline at the bottom; the bigger Home
/// logo extends upward into the small overhang above the bar.
class AppBottomNav extends StatelessWidget {
  const AppBottomNav({
    super.key,
    required this.currentIndex,
    required this.onTap,
    this.agentsBadgeCount = 0,
    this.inboxBadgeCount = 0,
  });

  final int currentIndex;
  final ValueChanged<int> onTap;

  /// Agents awaiting approval — shown as a badge on the Agents tab.
  final int agentsBadgeCount;

  /// All unread business notifications — shown as a badge on the Inbox tab.
  final int inboxBadgeCount;

  static const int tabEntries = 0;
  static const int tabAgents = 1;
  static const int tabHome = 2;
  static const int tabInbox = 3;
  static const int tabSettings = 4;

  static const double _barHeight = 58;
  // Headroom above the bar that the larger Home logo pokes into.
  static const double shieldOverhang = 14;
  static const double _logoSize = 44; // grows upward only (labels stay aligned)

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final bottomInset = MediaQuery.of(context).viewPadding.bottom;

    return SizedBox(
      // Keep the raised shield inside the space reserved for navigation.
      height: _barHeight + shieldOverhang + bottomInset,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // Bar background, anchored to the bottom.
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              height: _barHeight + bottomInset,
              decoration: BoxDecoration(
                color: brightness == Brightness.light
                    ? AppColors.navBackground(brightness)
                    : null,
                gradient: brightness == Brightness.dark
                    ? AppColors.navigationGradient(brightness, bottom: true)
                    : null,
              ),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: brightness == Brightness.dark
                      ? AppColors.navigationLogoGlow
                      : null,
                ),
                child: BrandGrainOverlay(
                  grain: AppColors.navigationGrain(brightness),
                  centeredAtShield: true,
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            top: shieldOverhang,
            child: Divider(
              height: 1,
              thickness: 1,
              color: AppColors.navBorder(brightness),
            ),
          ),
          // Items — overflow [shieldOverhang] px above the bar so the Home logo
          // pokes upward, while every label stays bottom-aligned on the bar.
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            bottom: bottomInset,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                _NavItem(
                  label: l10n.vaultTabEntries,
                  icon: Icons.key_outlined,
                  activeIcon: Icons.key,
                  selected: currentIndex == tabEntries,
                  onTap: () => onTap(tabEntries),
                ),
                _NavItem(
                  label: l10n.navAgents,
                  icon: Icons.smart_toy_outlined,
                  activeIcon: Icons.smart_toy,
                  selected: currentIndex == tabAgents,
                  onTap: () => onTap(tabAgents),
                  badgeCount: agentsBadgeCount,
                ),
                _NavItem(
                  label: l10n.navHome,
                  iconWidget: Image.asset(
                    'assets/images/logo.png',
                    height: _logoSize,
                    width: _logoSize,
                    fit: BoxFit.contain,
                  ),
                  selected: currentIndex == tabHome,
                  onTap: () => onTap(tabHome),
                ),
                _NavItem(
                  label: l10n.navInbox,
                  icon: Icons.notifications_outlined,
                  activeIcon: Icons.notifications,
                  selected: currentIndex == tabInbox,
                  onTap: () => onTap(tabInbox),
                  badgeCount: inboxBadgeCount,
                ),
                _NavItem(
                  label: l10n.navSettings,
                  icon: Icons.settings_outlined,
                  activeIcon: Icons.settings,
                  selected: currentIndex == tabSettings,
                  onTap: () => onTap(tabSettings),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A single bottom-nav slot. Content is bottom-aligned so labels share one
/// baseline across slots regardless of icon size. Pass [icon]/[activeIcon]
/// (Material glyph) or a custom [iconWidget] (the Home logo).
class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
    this.activeIcon,
    this.iconWidget,
    this.badgeCount = 0,
  });

  final String label;
  final IconData? icon;
  final IconData? activeIcon;
  final Widget? iconWidget;
  final bool selected;
  final VoidCallback onTap;
  final int badgeCount;

  @override
  Widget build(BuildContext context) {
    final color = selected ? AppColors.brandRed : AppColors.textTertiary;
    Widget iconChild =
        iconWidget ??
        Icon(selected ? (activeIcon ?? icon) : icon, size: 24, color: color);
    if (badgeCount > 0) {
      iconChild = Badge.count(
        count: badgeCount,
        backgroundColor: AppColors.brandRed,
        textColor: AppColors.onBrandRed,
        child: iconChild,
      );
    }
    return Expanded(
      child: InkResponse(
        onTap: onTap,
        highlightShape: BoxShape.circle,
        radius: 28,
        overlayColor: AppTheme.tabOverlay(Theme.of(context).brightness),
        child: Padding(
          padding: const EdgeInsets.only(bottom: AppSpacing.innerGap),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              iconChild,
              const SizedBox(height: AppSpacing.xs),
              Text(
                label,
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w500,
                  color: color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
