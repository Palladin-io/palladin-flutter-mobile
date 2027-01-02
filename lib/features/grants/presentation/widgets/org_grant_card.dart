import '../../../../core/widgets/inline_link.dart';
import '../../../../core/widgets/status_badge.dart';

import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/card_action_footer.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../agents/presentation/widgets/agent_avatar.dart';
import '../../domain/entities/grant.dart';
import '../grant_method_label.dart';
import 'grant_format.dart';

/// Rich grant card for the Approvals "history" feed — the mobile counterpart
/// of the web `OrgGrantRow`. An agent identity row (avatar + name + status pill
/// + relative time) over a fixed set of detail rows (Entry/Vault · By · Access
/// · contextual Reason) so every card is the same height, then a footer with
/// the available action. Terminal history either offers re-granting, links to
/// the newer active grant, or links to the inactive Agent/context.
class OrgGrantCard extends StatelessWidget {
  const OrgGrantCard({
    super.key,
    required this.grant,
    required this.onRevoke,
    required this.onRegrant,
    required this.onReviewPending,
    required this.onShowActiveGrant,
    this.onViewContext,
    this.isRevoking = false,
    this.vaultAccessible = true,
  });

  /// `false` when the caller is not in the Vault: its names stay unknown and
  /// no action is offered.
  final bool vaultAccessible;
  final Grant grant;
  final VoidCallback onRevoke;
  final VoidCallback onRegrant;
  final VoidCallback onReviewPending;
  final VoidCallback onShowActiveGrant;
  final VoidCallback? onViewContext;
  final bool isRevoking;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final isFull = grant.scope == GrantScope.full;
    final reason = orgGrantContextualReason(l10n, grant);

    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.cardFill(brightness),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.cardBorder(brightness)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _IdentityRow(grant: grant),
            _Divider(brightness: brightness),
            Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: AppSpacing.cardPadding,
                vertical: AppSpacing.md,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (!vaultAccessible)
                    GrantDetailRow(
                      label: l10n.orgGrantRowVault,
                      value: l10n.guardiansForeignVault,
                      maxLines: 2,
                    )
                  else if (isFull)
                    GrantDetailRow(
                      label: l10n.orgGrantRowVault,
                      value: grant.vaultName ?? l10n.approvalVaultUnknown,
                    )
                  else
                    GrantDetailRow(
                      label: l10n.orgGrantRowEntry,
                      value: _entryValue(l10n),
                    ),
                  const SizedBox(height: AppSpacing.innerGap),
                  GrantDetailRow(
                    label: l10n.orgGrantRowActor,
                    value: orgGrantActorName(l10n, grant),
                  ),
                  const SizedBox(height: AppSpacing.innerGap),
                  GrantDetailRow(
                    label: l10n.orgGrantRowAccess,
                    value: orgGrantAccessSummary(l10n, grant),
                  ),
                  if (grant.methods.isNotEmpty) ...[
                    const SizedBox(height: AppSpacing.innerGap),
                    GrantDetailRow(
                      label: l10n.orgGrantRowMethods,
                      value: grantMethodsSummary(l10n, grant.methods),
                    ),
                  ],
                  if (vaultAccessible) ...[
                    const SizedBox(height: AppSpacing.innerGap),
                    GrantDetailRow(label: reason.label, value: reason.text),
                  ],
                ],
              ),
            ),
            if (vaultAccessible)
              _Footer(
                grant: grant,
                isRevoking: isRevoking,
                onRevoke: onRevoke,
                onRegrant: onRegrant,
                onReviewPending: onReviewPending,
                onShowActiveGrant: onShowActiveGrant,
                onViewContext: onViewContext,
                brightness: brightness,
              ),
          ],
        ),
      ),
    );
  }

  String _entryValue(AppLocalizations l10n) {
    final entry = grant.entryLabel ?? l10n.grantEntryUnknown;
    final vault = grant.vaultName;
    return vault != null && vault.isNotEmpty ? '$entry · $vault' : entry;
  }
}

class _IdentityRow extends StatelessWidget {
  const _IdentityRow({required this.grant});

  final Grant grant;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final color = grantStatusColor(grant.status);

    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.cardPadding,
        vertical: AppSpacing.innerGap,
      ),
      child: Row(
        children: [
          AgentAvatar(
            agentId: grant.agentId ?? '',
            name: grant.agentName,
            iconKey: grant.agentIconKey,
            iconColor: grant.agentIconColor,
            size: 28,
          ),
          const SizedBox(width: AppSpacing.innerGap),
          Expanded(
            child: Text(
              grantAgentDisplayName(l10n, grant),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: AppColors.onSurface(brightness),
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          const SizedBox(width: AppSpacing.innerGap),
          _StatusPill(status: grant.status, color: color),
          const SizedBox(width: AppSpacing.innerGap),
          Text(
            grantRelativeTime(l10n, grant.createdAt),
            style: TextStyle(
              color: AppColors.onSurfaceSubtle(brightness),
              fontSize: 10,
            ),
          ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.status, required this.color});
  final GrantStatus status;
  final Color color;
  @override
  Widget build(BuildContext context) => StatusBadge(
    label: grantStatusLabel(AppLocalizations.of(context)!, status),
    color: color,
  );
}

/// One labelled row inside a grant card — muted fixed-width label + a
/// single-line value whose full text shows on long press. Shared by the
/// org-grant (history) card and the notification card so both line up
/// identically (web `DetailRow`).
class GrantDetailRow extends StatelessWidget {
  const GrantDetailRow({
    super.key,
    required this.label,
    required this.value,
    this.maxLines = 1,
    this.valueLeading,
    this.onValueTap,
  });

  /// Labels must fit this width at the default text scale in every language.
  static const double labelWidth = 76;

  final String label;
  final String value;
  final int maxLines;

  /// Small mark before the value, e.g. a website icon.
  final Widget? valueLeading;

  /// Opens what the value names; the value then looks and acts like a link.
  final VoidCallback? onValueTap;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final onTap = onValueTap;
    Widget text = Tooltip(
      message: value,
      excludeFromSemantics: true,
      child: Text(
        value,
        maxLines: maxLines,
        textAlign: TextAlign.end,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: onTap == null
              ? AppColors.onSurfaceMuted(brightness)
              : AppColors.onSurface(brightness),
          fontSize: 11,
          fontWeight: onTap == null ? null : FontWeight.w500,
          height: 1.3,
        ),
      ),
    );
    if (onTap != null) text = InlineLink(onTap: onTap, child: text);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: MediaQuery.textScalerOf(context).scale(labelWidth),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: AppColors.onSurfaceSubtle(brightness),
              fontSize: 11,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        const SizedBox(width: AppSpacing.innerGap),
        Expanded(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (valueLeading != null) ...[
                valueLeading!,
                const SizedBox(width: AppSpacing.xs),
              ],
              Flexible(child: text),
            ],
          ),
        ),
      ],
    );
  }
}

class _Footer extends StatelessWidget {
  const _Footer({
    required this.grant,
    required this.isRevoking,
    required this.onRevoke,
    required this.onRegrant,
    required this.onReviewPending,
    required this.onShowActiveGrant,
    required this.onViewContext,
    required this.brightness,
  });

  final Grant grant;
  final bool isRevoking;
  final VoidCallback onRevoke;
  final VoidCallback onRegrant;
  final VoidCallback onReviewPending;
  final VoidCallback onShowActiveGrant;
  final VoidCallback? onViewContext;
  final Brightness brightness;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    // Actions are driven strictly by the backend capability flags.
    if (grant.status == GrantStatus.pending) {
      return CardActionFooter(
        child: CardFooterAction(
          label: l10n.orgGrantReviewRequest,
          onPressed: onReviewPending,
          color: AppColors.brandRed,
          icon: Icons.fact_check_outlined,
        ),
      );
    }

    if (grant.canRevoke) {
      return CardActionFooter(
        child: CardRevokeButton(
          label: l10n.grantsRevoke,
          busy: isRevoking,
          onPressed: onRevoke,
        ),
      );
    }

    if (grant.canGrantAgain && grant.scope != GrantScope.unknown) {
      return CardActionFooter(
        child: CardFooterAction(
          label: l10n.approvalRegrant,
          onPressed: onRegrant,
          color: AppColors.positiveAccent,
          icon: Icons.check,
        ),
      );
    }

    if (grant.status.isTerminal) {
      final hasActiveCoverage = grant.activeCoveringGrantIds.isNotEmpty;
      return CardActionFooter(
        child: _FooterInfoAction(
          icon: hasActiveCoverage ? Icons.check_circle : Icons.info_outline,
          color: hasActiveCoverage
              ? AppColors.positiveAccent
              : AppColors.onSurfaceSubtle(brightness),
          message: hasActiveCoverage
              ? l10n.orgGrantAlreadyActive
              : l10n.orgGrantRegrantUnavailable,
          actionLabel: hasActiveCoverage
              ? l10n.orgGrantShowActive
              : grant.agentId != null
              ? l10n.orgGrantViewAgent
              : l10n.orgGrantViewVault,
          onPressed: hasActiveCoverage ? onShowActiveGrant : onViewContext,
        ),
      );
    }

    return const SizedBox.shrink();
  }
}

class _FooterInfoAction extends StatelessWidget {
  const _FooterInfoAction({
    required this.icon,
    required this.color,
    required this.message,
    required this.actionLabel,
    required this.onPressed,
  });

  final IconData icon;
  final Color color;
  final String message;
  final String actionLabel;

  /// Null hides the action, e.g. for an Agent the caller may not open.
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: AppSpacing.chipGap),
        Expanded(
          child: Text(
            message,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        if (onPressed != null) ...[
          const SizedBox(width: AppSpacing.chipGap),
          TextButton(
            onPressed: onPressed,
            style: TextButton.styleFrom(
              foregroundColor: AppColors.brandRed,
              minimumSize: const Size(0, 36),
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
            ),
            child: Text(
              actionLabel,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ],
    );
  }
}

class _Divider extends StatelessWidget {
  const _Divider({required this.brightness});

  final Brightness brightness;

  @override
  Widget build(BuildContext context) {
    return Divider(
      height: 1,
      thickness: 1,
      color: AppColors.cardBorder(brightness),
    );
  }
}
