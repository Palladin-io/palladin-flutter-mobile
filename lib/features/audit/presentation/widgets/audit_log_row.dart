import 'package:flutter/material.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/status_badge.dart';
import '../../../../core/widgets/sheet_surface.dart';
import '../../../vault/presentation/widgets/entry_field_row.dart';
import '../../../grants/presentation/widgets/grant_format.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../domain/entities/audit_log_entry.dart';
import '../audit_log_format.dart';

/// A single audit log row: the full event sentence (up to two lines), then one
/// line of chips that collapses into "+N", and the time. Access chips (event,
/// method) carry a semantic accent; context chips stay neutral. The Reason chip
/// expands the agent's reason in place; tapping the row opens the details
/// sheet. All values are metadata only — never secrets.
class AuditLogRow extends StatefulWidget {
  const AuditLogRow({
    super.key,
    required this.entry,
    required this.agentNames,
    this.showDivider = true,
  });

  final AuditLogEntry entry;
  final bool showDivider;
  final Map<String, String> agentNames;

  @override
  State<AuditLogRow> createState() => _AuditLogRowState();
}

class _AuditLogRowState extends State<AuditLogRow> {
  bool _chipsExpanded = false;
  bool _reasonOpen = false;

  @override
  void initState() {
    super.initState();
    PaintingBinding.instance.systemFonts.addListener(_fontsChanged);
  }

  void _fontsChanged() => setState(() {});

  @override
  void dispose() {
    PaintingBinding.instance.systemFonts.removeListener(_fontsChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final entry = widget.entry;
    final sentence = auditEventSentence(l10n, entry, widget.agentNames);
    final actor = auditActorName(l10n, entry, widget.agentNames);
    final reason = entry.agentReason;
    final hasReason = reason != null && reason.isNotEmpty;

    return Material(
      color: AppColors.transparent,
      child: InkWell(
        onTap: () => _showDetails(context, sentence, actor),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.cardPadding,
            vertical: AppSpacing.md,
          ),
          decoration: BoxDecoration(
            border: Border(
              bottom: widget.showDivider
                  ? BorderSide(color: AppColors.cardBorder(brightness))
                  : BorderSide.none,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (sentence != null)
                Text.rich(
                  _sentenceText(sentence, brightness, actor),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                )
              else
                Text(
                  '${auditEventLabel(l10n, entry.eventType, entry.rawEventType)} · $actor',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: AppColors.onSurface(brightness),
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              const SizedBox(height: AppSpacing.innerGap),
              _chipRow(context, _chips(context)),
              if (hasReason)
                AnimatedSize(
                  duration: _motion(context),
                  curve: Curves.easeOut,
                  alignment: Alignment.topCenter,
                  child: _reasonOpen
                      ? Padding(
                          padding: const EdgeInsets.only(top: AppSpacing.innerGap),
                          child: _ReasonPanel(
                            label: _reasonLabel(l10n, entry),
                            reason: reason,
                          ),
                        )
                      : const SizedBox(width: double.infinity),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Duration _motion(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context)
      ? Duration.zero
      : const Duration(milliseconds: 200);

  List<_AuditChip> _chips(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final entry = widget.entry;
    final muted = AppColors.onSurfaceMuted(brightness);
    final method = entry.metadata['method'];
    final methodLabel = auditMethodLabel(l10n, method);
    final agentLabel = entry.agentName ?? widget.agentNames[entry.agentId];
    final hasReason = entry.agentReason?.isNotEmpty == true;
    return [
      _AuditChip(
        auditEventLabel(l10n, entry.eventType, entry.rawEventType),
        auditEventColor(entry.eventType),
      ),
      if (hasReason)
        _AuditChip(
          l10n.auditDetailReason,
          _reasonOpen ? AppColors.onSurface(brightness) : muted,
          icon: _reasonOpen ? Icons.expand_less : Icons.chat_bubble_outline,
          onTap: () => setState(() => _reasonOpen = !_reasonOpen),
        ),
      if (methodLabel != null)
        _AuditChip(
          methodLabel,
          auditMethodColor(method, brightness) ?? muted,
          icon: auditMethodIcon(method),
        ),
      if (entry.entryLabel?.isNotEmpty == true) _AuditChip(entry.entryLabel!, muted),
      if (entry.resolvedVaultName?.isNotEmpty == true)
        _AuditChip(entry.resolvedVaultName!, muted),
      if (agentLabel?.isNotEmpty == true) _AuditChip(agentLabel!, muted),
    ];
  }

  Widget _chipRow(BuildContext context, List<_AuditChip> chips) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final entry = widget.entry;
    final date = grantRelativeTime(l10n, entry.occurredAt);
    final dateStyle = Theme.of(
      context,
    ).textTheme.bodyMedium!.copyWith(fontSize: 11, inherit: false);
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: date, style: dateStyle),
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
          maxLines: 1,
        )..layout();
        final dateWidth = (painter.width.ceilToDouble() + 1).clamp(
          0.0,
          constraints.maxWidth * 0.4,
        );
        painter.dispose();
        final available =
            constraints.maxWidth - dateWidth - AppSpacing.innerGap;
        final widths = [
          for (final chip in chips)
            StatusBadge.naturalWidth(context, chip.label) +
                (chip.icon == null ? 0 : 18),
        ];
        var visible = chips.length;
        double needed(int count) =>
            widths.take(count).fold(0.0, (sum, width) => sum + width) +
            AppSpacing.chipGap * (count - 1);
        while (visible > 1 &&
            needed(visible) +
                    (visible < chips.length ? 32 + AppSpacing.chipGap : 0) >
                available) {
          visible--;
        }
        final hidden = chips.length - visible;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Row(
                    children: [
                      for (var i = 0; i < visible; i++) ...[
                        if (i > 0) const SizedBox(width: AppSpacing.chipGap),
                        if (visible == 1)
                          Flexible(child: chips[i].build())
                        else
                          chips[i].build(),
                      ],
                      if (hidden > 0) ...[
                        const SizedBox(width: AppSpacing.chipGap),
                        SizedBox(
                          width: 32,
                          child: Tooltip(
                            message: _chipsExpanded
                                ? l10n.entryShowLess
                                : l10n.entryShowMore,
                            child: TextButton(
                              onPressed: () => setState(
                                () => _chipsExpanded = !_chipsExpanded,
                              ),
                              style: TextButton.styleFrom(
                                foregroundColor: AppColors.onSurfaceMuted(
                                  brightness,
                                ),
                                minimumSize: const Size(32, 32),
                                padding: EdgeInsets.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                              ),
                              child: _chipsExpanded
                                  ? const Icon(Icons.expand_less, size: 16)
                                  : Text(
                                      '+$hidden',
                                      style: const TextStyle(fontSize: 11),
                                    ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: AppSpacing.innerGap),
                SizedBox(
                  width: dateWidth,
                  child: Tooltip(
                    message: auditTimestamp(
                      entry.occurredAt,
                      Localizations.localeOf(context).toString(),
                    ),
                    child: Text(
                      date,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.right,
                      style: dateStyle.copyWith(
                        color: AppColors.onSurfaceSubtle(brightness),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            AnimatedSize(
              duration: _motion(context),
              curve: Curves.easeOut,
              alignment: Alignment.topCenter,
              child: _chipsExpanded && hidden > 0
                  ? Padding(
                      padding: const EdgeInsets.only(top: AppSpacing.chipGap),
                      child: Wrap(
                        spacing: AppSpacing.chipGap,
                        runSpacing: AppSpacing.chipGap,
                        children: [
                          for (final chip in chips.skip(visible)) chip.build(),
                        ],
                      ),
                    )
                  : const SizedBox(width: double.infinity),
            ),
          ],
        );
      },
    );
  }

  void _showDetails(
    BuildContext context,
    List<AuditSentenceSpan>? sentence,
    String actor,
  ) {
    final entry = widget.entry;
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final title = auditEventLabel(l10n, entry.eventType, entry.rawEventType);
    final agentLabel = entry.agentName ?? widget.agentNames[entry.agentId];
    final method = auditMethodLabel(l10n, entry.metadata['method']);
    final scope = switch (entry.metadata['grantType']?.toLowerCase()) {
      'full' => l10n.auditScopeVault,
      'granular' => l10n.auditScopeEntry,
      _ => null,
    };
    final rows = <(String, String)>[
      (
        l10n.auditDetailWhen,
        auditTimestamp(entry.occurredAt, Localizations.localeOf(context).toString()),
      ),
      if (agentLabel?.isNotEmpty == true) (l10n.auditDetailAgent, agentLabel!),
      if (entry.entryLabel?.isNotEmpty == true)
        (l10n.auditDetailEntry, entry.entryLabel!),
      if (entry.entryCurrentLogin != null)
        (l10n.auditDetailCurrentLogin, entry.entryCurrentLogin!),
      if (entry.resolvedVaultName?.isNotEmpty == true)
        (l10n.auditDetailVault, entry.resolvedVaultName!),
      if (method != null) (l10n.auditDetailMethod, method),
      if (scope != null) (l10n.auditDetailScope, scope),
      if (entry.metadata['shareId'] case final shareId?)
        (l10n.auditDetailSharing, auditMetadataValue('shareId', shareId)),
    ];
    final reason = entry.agentReason;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.transparent,
      builder: (sheetContext) => SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.65,
        child: SheetSurface(
          title: title,
          showClose: true,
          onClose: () => Navigator.pop(sheetContext),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.screenH,
              AppSpacing.xs,
              AppSpacing.screenH,
              AppSpacing.section,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (sentence != null)
                  Text.rich(_sentenceText(sentence, brightness, actor))
                else
                  Text('$title · $actor'),
                if (reason != null && reason.isNotEmpty) ...[
                  const SizedBox(height: AppSpacing.section),
                  _DetailCard(
                    children: [
                      EntryFieldRow(
                        icon: Icons.chat_bubble_outline,
                        value: reason,
                        isMasked: false,
                        revealed: true,
                        onToggleReveal: null,
                        onCopy: null,
                        multiline: true,
                      ).labeled(_reasonLabel(l10n, entry)),
                    ],
                  ),
                ],
                const SizedBox(height: AppSpacing.section),
                _DetailCard(
                  children: [
                    for (final (label, value) in rows)
                      EntryFieldRow(
                        icon: Icons.info_outline,
                        value: value,
                        isMasked: false,
                        revealed: true,
                        onToggleReveal: null,
                        onCopy: null,
                      ).labeled(label),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _reasonLabel(AppLocalizations l10n, AuditLogEntry entry) =>
      entry.eventType == AuditEventType.credentialAccessed
      ? l10n.auditReasonAccess
      : l10n.auditReasonRequest;

  /// Builds the composed sentence as a [TextSpan], emphasising the marked
  /// name runs (actor / object) in bold — matching the web panel.
  TextSpan _sentenceText(
    List<AuditSentenceSpan> spans,
    Brightness brightness,
    String actor,
  ) {
    return TextSpan(
      style: TextStyle(
        color: AppColors.onSurfaceMuted(brightness),
        fontSize: 14,
        height: 1.45,
        fontWeight: FontWeight.w400,
      ),
      children: [
        for (final span in spans)
          TextSpan(
            text: span.text,
            style: span.bold
                ? TextStyle(
                    fontWeight: span.text == actor
                        ? FontWeight.w400
                        : FontWeight.w600,
                    color: span.text == actor
                        ? AppColors.onSurfaceMuted(brightness)
                        : AppColors.onSurface(brightness),
                  )
                : null,
          ),
      ],
    );
  }

}

class _AuditChip {
  const _AuditChip(this.label, this.color, {this.icon, this.onTap});

  final String label;
  final Color color;
  final IconData? icon;
  final VoidCallback? onTap;

  Widget build() {
    final badge = StatusBadge(label: label, color: color, icon: icon);
    if (onTap == null) return badge;
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: badge,
      ),
    );
  }
}

class _ReasonPanel extends StatelessWidget {
  const _ReasonPanel({required this.label, required this.reason});

  final String label;
  final String reason;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.inputFill(brightness),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.cardBorder(brightness)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              color: AppColors.onSurfaceSubtle(brightness),
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            reason,
            style: TextStyle(
              color: AppColors.onSurface(brightness),
              fontSize: 13,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }
}

/// Read-only labeled rows on one neutral surface with full-width separators,
/// matching the other mobile Details screens.
class _DetailCard extends StatelessWidget {
  const _DetailCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return Container(
      decoration: BoxDecoration(
        color: AppColors.cardFill(brightness),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.cardBorder(brightness)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                thickness: 1,
                color: AppColors.cardBorder(brightness),
              ),
            children[i],
          ],
        ],
      ),
    );
  }
}
