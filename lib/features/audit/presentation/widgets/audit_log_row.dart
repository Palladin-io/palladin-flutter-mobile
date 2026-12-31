import 'package:flutter/material.dart';

import 'package:go_router/go_router.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_fonts.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/action_zone.dart';
import '../../../../core/widgets/status_badge.dart';
import '../../../../core/widgets/app_sheet_frame.dart';
import '../../../../core/utils/supplied_text.dart';
import '../../../agents/presentation/widgets/agent_avatar.dart';
import '../../../api_keys/presentation/widgets/api_key_format.dart';
import '../../../vault/domain/entities/entry_entity.dart';
import '../../../vault/presentation/widgets/entry_list_icon.dart';
import '../../../vault/presentation/widgets/vault_card.dart';
import '../../../vault/presentation/widgets/entry_field_row.dart';
import '../../../grants/presentation/widgets/grant_format.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../domain/entities/audit_log_entry.dart';
import '../../domain/entities/mcp_call_details.dart';
import '../../../notifications/data/services/notification_presentation_resolver.dart';
import '../../../vault/presentation/pages/entry_detail_page.dart';
import '../audit_filters.dart';
import '../audit_log_format.dart';
import '../pages/global_audit_log_page.dart';

/// A single audit log row: the event sentence (up to two lines), then one line
/// of chips that collapses into "+N", and the time. Only the event chip
/// carries a semantic colour; Agent, Entry and Vault chips show the resource's
/// own icon. The Reason chip comes last, folds into "+N" like the others and
/// expands the agent's reason in place; an MCP call's details chip does the
/// same for its tool and arguments. Tapping the row opens the details sheet.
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
  bool _mcpDetailsOpen = false;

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
    final mcpDetails = entry.mcpCallDetails;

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
                  _sentenceText(sentence, brightness),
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
              _chipRow(context, [
                ..._chips(context),
                ?_reasonChip(context),
                ?_mcpDetailsChip(context),
              ]),
              if (hasReason)
                AnimatedSize(
                  duration: _motion(context),
                  curve: Curves.easeOut,
                  alignment: Alignment.topCenter,
                  child: _reasonOpen
                      ? Padding(
                          padding: const EdgeInsets.only(
                            top: AppSpacing.innerGap,
                          ),
                          child: _ReasonZone(
                            heading: _reasonLabel(l10n, entry),
                            reason: reason,
                          ),
                        )
                      : const SizedBox(width: double.infinity),
                ),
              if (mcpDetails != null)
                AnimatedSize(
                  duration: _motion(context),
                  curve: Curves.easeOut,
                  alignment: Alignment.topCenter,
                  child: _mcpDetailsOpen
                      ? Padding(
                          padding: const EdgeInsets.only(
                            top: AppSpacing.innerGap,
                          ),
                          child: _McpCallZone(details: mcpDetails),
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
    final loginTarget = auditLoginTarget(entry);
    final method = entry.metadata['method'];
    final methodLabel = auditMethodLabel(l10n, method);
    final agentLabel = entry.agentName ?? widget.agentNames[entry.agentId];
    final actor = auditActorName(l10n, entry, widget.agentNames);
    final memberName = entry.metadata['memberName'];
    final role = _roleValue(entry);
    final keyName = _apiKeyName(entry);
    final export = _exportLabel(l10n, entry);
    final agentMark = entry.agentId == null
        ? null
        : AgentAvatar(
            agentId: entry.agentId!,
            name: agentLabel,
            iconKey: entry.agentIconKey,
            iconColor: entry.agentIconColor,
            size: _markSize,
            framed: false,
          );
    final entryMark = entry.entryIcon == null || entry.entryId == null
        ? null
        : EntryListIcon.reference(
            icon: entry.entryIcon,
            type: EntryType.key,
            vaultId: entry.vaultId ?? '',
            entryId: entry.entryId!,
            size: _markSize,
            framed: false,
          );
    final vaultMark = entry.vaultIcon == null || entry.vaultId == null
        ? null
        : VaultIcon(
            icon: entry.vaultIcon,
            color: entry.vaultColor,
            vaultId: entry.vaultId!,
            size: _markSize,
            framed: false,
          );
    return [
      _AuditChip(
        auditEventLabel(l10n, entry.eventType, entry.rawEventType),
        auditEventColor(entry.eventType),
        icon: auditEventIcon(entry.eventType),
      ),
      // Fixed order by chip type on every platform: agent, account, people,
      // entry, login, vault, attributes; the reason stays last.
      if (entry.actorType == AuditActorType.agent)
        _AuditChip(actor, muted, icon: _agentIcon, leading: agentMark)
      else if (agentLabel?.isNotEmpty == true)
        _AuditChip(agentLabel!, muted, icon: _agentIcon, leading: agentMark),
      if (loginTarget != null) _AuditChip(loginTarget, muted, icon: _userIcon),
      ...switch (entry.actorType) {
        AuditActorType.user => [_AuditChip(actor, muted, icon: _userIcon)],
        AuditActorType.system => [
          _AuditChip(actor, muted, icon: Icons.settings_outlined),
        ],
        AuditActorType.externalRecipient => [
          _AuditChip(actor, muted, icon: Icons.link),
        ],
        AuditActorType.agent || AuditActorType.unknown => const <_AuditChip>[],
      },
      if (memberName?.isNotEmpty == true && memberName != actor)
        _AuditChip(memberName!, muted, icon: _userIcon),
      if (entry.entryLabel?.isNotEmpty == true)
        _AuditChip(
          entry.entryLabel!,
          muted,
          icon: Icons.key_outlined,
          leading: entryMark,
        ),
      if (entry.entryCurrentLogin?.isNotEmpty == true)
        _AuditChip(
          entry.entryCurrentLogin!,
          muted,
          icon: Icons.alternate_email,
        ),
      if (entry.resolvedVaultName?.isNotEmpty == true)
        _AuditChip(
          entry.resolvedVaultName!,
          muted,
          icon: Icons.shield_outlined,
          leading: vaultMark,
        ),
      if (entry.metadata['grantType']?.toLowerCase() == 'full')
        _AuditChip(l10n.auditScopeVault, muted, icon: Icons.layers_outlined),
      if (methodLabel != null)
        _AuditChip(methodLabel, muted, icon: auditMethodIcon(method)),
      if (keyName != null)
        _AuditChip(keyName, muted, icon: Icons.vpn_key_outlined),
      if (role != null)
        _AuditChip(role, muted, icon: Icons.manage_accounts_outlined),
      if (export != null)
        _AuditChip(export, muted, icon: Icons.download_outlined),
    ];
  }

  _AuditChip? _reasonChip(BuildContext context) {
    if (widget.entry.agentReason?.isNotEmpty != true) return null;
    final brightness = Theme.of(context).brightness;
    return _AuditChip(
      AppLocalizations.of(context)!.auditDetailReason,
      _reasonOpen
          ? AppColors.onSurface(brightness)
          : AppColors.onSurfaceMuted(brightness),
      icon: _reasonOpen ? Icons.expand_less : Icons.chat_bubble_outline,
      onTap: () => setState(() => _reasonOpen = !_reasonOpen),
    );
  }

  _AuditChip? _mcpDetailsChip(BuildContext context) {
    if (widget.entry.mcpCallDetails == null) return null;
    final brightness = Theme.of(context).brightness;
    return _AuditChip(
      AppLocalizations.of(context)!.auditMcpCallDetails,
      _mcpDetailsOpen
          ? AppColors.onSurface(brightness)
          : AppColors.onSurfaceMuted(brightness),
      icon: _mcpDetailsOpen ? Icons.expand_less : Icons.data_object,
      onTap: () => setState(() => _mcpDetailsOpen = !_mcpDetailsOpen),
    );
  }

  static const _agentIcon = Icons.smart_toy_outlined;

  /// Identity marks are slightly larger than the 12dp chip glyphs so images
  /// and initials stay legible.
  static const double _markSize = 14;
  static const _userIcon = Icons.person_outline;

  String? _apiKeyName(AuditLogEntry entry) {
    if (entry.eventType.group != AuditEventGroup.apiKeys) return null;
    final name = entry.metadata['keyName']?.trim();
    return name == null || name.isEmpty ? null : name;
  }

  /// The role an invitation or membership change is about; a change shows
  /// the previous role first.
  String? _roleValue(AuditLogEntry entry) {
    final role = (entry.metadata['newRoles'] ?? entry.metadata['role'])?.trim();
    if (role == null || role.isEmpty) return null;
    final previous =
        (entry.metadata['oldRoles'] ?? entry.metadata['previousRole'])?.trim();
    return previous == null || previous.isEmpty || previous == role
        ? role
        : '$previous → $role';
  }

  String? _exportLabel(AppLocalizations l10n, AuditLogEntry entry) {
    return switch (entry.eventType) {
      AuditEventType.vaultExported => switch (int.tryParse(
        entry.metadata['entryCount'] ?? '',
      )) {
        final count? => l10n.auditExportEntryCount(count),
        null => null,
      },
      AuditEventType.auditExportRequested =>
        entry.metadata['filtersUsed']?.toLowerCase() == 'true'
            ? l10n.auditExportFiltered
            : l10n.auditExportFull,
      _ => null,
    };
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
            StatusBadge.naturalWidth(context, chip.label) + chip.markWidth,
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
    final actorFilter = switch (entry.actorType) {
      AuditActorType.agent when entry.agentId != null => AuditLogFilter(
        agentIds: {entry.agentId!},
      ),
      AuditActorType.user when entry.userId != null => AuditLogFilter(
        userIds: {entry.userId!},
      ),
      _ => null,
    };
    // Each follow-up closes the sheet first so it never stacks over the
    // destination screen.
    VoidCallback? then(void Function() open) => () {
      Navigator.of(context, rootNavigator: true).pop();
      open();
    };
    final fields = <_DetailField>[
      _DetailField(
        l10n.auditDetailWho,
        actor,
        onTap: actorFilter == null
            ? null
            : then(() => GlobalAuditLogPage.push(this.context, actorFilter)),
      ),
      _DetailField(
        l10n.auditDetailEvent,
        title,
        onTap: entry.eventType == AuditEventType.unknown
            ? null
            : then(
                () => GlobalAuditLogPage.push(
                  this.context,
                  AuditLogFilter(groups: {entry.eventType.group}),
                ),
              ),
      ),
      if (agentLabel?.isNotEmpty == true &&
          entry.actorType != AuditActorType.agent)
        _DetailField(
          l10n.auditDetailAgent,
          agentLabel!,
          onTap: then(() => this.context.push('/agents/${entry.agentId}')),
        ),
      if (auditLoginTarget(entry) case final target?)
        _DetailField(l10n.auditDetailAccount, target),
      if (entry.metadata['memberName'] case final member?
          when member.isNotEmpty)
        _DetailField(l10n.auditDetailMember, member),
      if (_roleValue(entry) case final role?)
        _DetailField(l10n.auditDetailRole, role),
      if (entry.entryLabel?.isNotEmpty == true)
        _DetailField(
          l10n.auditDetailEntry,
          entry.entryLabel!,
          onTap: entry.vaultId == null || entry.entryId == null
              ? null
              : then(() => _openEntry(entry.vaultId!, entry.entryId!)),
        ),
      if (entry.entryCurrentLogin case final login? when login.isNotEmpty)
        _DetailField(l10n.auditDetailLogin, l10n.auditLoginCurrent(login)),
      if (entry.resolvedVaultName?.isNotEmpty == true)
        _DetailField(
          l10n.auditDetailVault,
          entry.resolvedVaultName!,
          onTap: entry.vaultId == null
              ? null
              : then(() => this.context.push('/vaults/${entry.vaultId}')),
        ),
      if (method != null) _DetailField(l10n.auditDetailMethod, method),
      if (scope != null) _DetailField(l10n.auditDetailScope, scope),
      if (_apiKeyName(entry) case final keyName?)
        _DetailField(
          l10n.auditDetailApiKey,
          switch (entry.metadata['keySuffix']) {
            final suffix? when suffix.isNotEmpty =>
              '$keyName · ${maskedApiKey(suffix)}',
            _ => keyName,
          },
        ),
      if (_exportLabel(l10n, entry) case final export?)
        _DetailField(l10n.auditDetailExport, export),
      if (entry.metadata['shareId'] case final shareId?)
        _DetailField(
          l10n.auditDetailSharing,
          auditMetadataValue('shareId', shareId),
        ),
      if (entry.metadata['ipAddress'] case final ip? when ip.isNotEmpty)
        _DetailField(l10n.auditDetailIpAddress, ip),
      if (entry.metadata['hostname'] case final host? when host.isNotEmpty)
        _DetailField(l10n.auditDetailHost, host),
      _DetailField(
        l10n.auditDetailWhen,
        auditTimestamp(
          entry.occurredAt,
          Localizations.localeOf(context).toString(),
        ),
      ),
    ];
    final reason = entry.agentReason;
    final mcpDetails = entry.mcpCallDetails;
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: AppColors.transparent,
      builder: (sheetContext) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.85,
        ),
        child: AppSheetFrame(
          title: title,
          showClose: true,
          onClose: () => Navigator.pop(sheetContext),
          bodyPadding: const EdgeInsets.fromLTRB(
            AppSpacing.screenH,
            AppSpacing.section,
            AppSpacing.screenH,
            AppSpacing.section,
          ),
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (sentence != null)
                Text.rich(_sentenceText(sentence, brightness))
              else
                Text('$title · $actor'),
              if (reason != null && reason.isNotEmpty) ...[
                const SizedBox(height: AppSpacing.section),
                _ReasonZone(heading: _reasonLabel(l10n, entry), reason: reason),
              ],
              if (mcpDetails != null) ...[
                const SizedBox(height: AppSpacing.section),
                _McpCallZone(details: mcpDetails),
              ],
              const SizedBox(height: AppSpacing.section),
              // "When" always spans the full width so the exact timestamp
              // is never cut to half the sheet.
              _DetailCard(
                rows: [
                  for (var i = 0; i < fields.length - 1; i += 2)
                    [
                      fields[i].build(context),
                      if (i + 1 < fields.length - 1)
                        fields[i + 1].build(context),
                    ],
                  [fields.last.build(context)],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openEntry(String vaultId, String entryId) async {
    final resolved = await getIt<NotificationPresentationResolver>()
        .resolveEntry(vaultId, entryId);
    if (!mounted) return;
    if (resolved == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(AppLocalizations.of(context)!.entryErrorNotFound),
        ),
      );
      return;
    }
    await EntryDetailPage.push(context, entry: resolved);
  }

  String _reasonLabel(AppLocalizations l10n, AuditLogEntry entry) =>
      entry.eventType == AuditEventType.credentialAccessed
      ? l10n.auditReasonAccess
      : l10n.auditReasonRequest;

  /// Builds the composed sentence as a [TextSpan], emphasising the marked
  /// name runs in bold — matching the web panel.
  TextSpan _sentenceText(List<AuditSentenceSpan> spans, Brightness brightness) {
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
                    fontWeight: FontWeight.w600,
                    color: AppColors.onSurface(brightness),
                  )
                : null,
          ),
      ],
    );
  }
}

class _AuditChip {
  const _AuditChip(
    this.label,
    this.color, {
    this.icon,
    this.leading,
    this.onTap,
  });

  final String label;
  final Color color;
  final IconData? icon;

  /// Resource identity mark shown instead of [icon], e.g. an agent avatar.
  final Widget? leading;

  final VoidCallback? onTap;

  /// Leading mark plus its gap, optional separator and a rounding allowance.
  double get markWidth =>
      (leading != null
          ? _AuditLogRowState._markSize + AppSpacing.xs + 2
          : icon == null
          ? 0
          : 18) +
      (leading != null || icon != null ? StatusBadge.separatorWidth : 0);

  Widget build() {
    final badge = StatusBadge(
      label: label,
      color: color,
      icon: icon,
      leading: leading,
      separated: true,
    );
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

/// The agent's reason as an informational zone, shared by the row and the
/// details sheet.
class _ReasonZone extends StatelessWidget {
  const _ReasonZone({required this.heading, required this.reason});

  final String heading;
  final String reason;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return ActionZone(
      title: AppLocalizations.of(context)!.auditDetailsZone,
      heading: heading,
      semanticColor: AppColors.onSurface(brightness),
      headingColor: AppColors.onSurfaceMuted(brightness),
      borderColor: AppColors.cardBorder(brightness),
      child: Text(
        reason,
        style: TextStyle(
          color: AppColors.onSurface(brightness),
          fontSize: 13,
          height: 1.45,
        ),
      ),
    );
  }
}

/// An MCP call's tool and arguments as plain monospace text, shared by the
/// row and the details sheet.
class _McpCallZone extends StatelessWidget {
  const _McpCallZone({required this.details});

  final McpCallDetails details;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final labelStyle = TextStyle(
      color: AppColors.onSurfaceSubtle(brightness),
      fontSize: 11,
    );
    final valueStyle = TextStyle(
      color: AppColors.onSurface(brightness),
      fontFamily: AppFonts.monospace,
      fontFamilyFallback: AppFonts.monospaceFallback,
      fontSize: 12,
      height: 1.45,
    );
    return ActionZone(
      title: l10n.auditDetailsZone,
      heading: l10n.auditMcpCallDetails,
      semanticColor: AppColors.onSurface(brightness),
      headingColor: AppColors.onSurfaceMuted(brightness),
      borderColor: AppColors.cardBorder(brightness),
      child: switch (details) {
        OpenedMcpCallDetails(:final tool, :final arguments, :final truncated) =>
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.auditDetailMcpTool, style: labelStyle),
              const SizedBox(height: AppSpacing.xxs),
              Text(isolatedSuppliedText(tool), style: valueStyle),
              const SizedBox(height: AppSpacing.innerGap),
              Text(l10n.auditMcpArguments, style: labelStyle),
              const SizedBox(height: AppSpacing.xxs),
              Text(isolatedSuppliedText(arguments), style: valueStyle),
              if (truncated) ...[
                const SizedBox(height: AppSpacing.xs),
                Text(l10n.auditMcpArgumentsTruncated, style: labelStyle),
              ],
            ],
          ),
        UnavailableMcpCallDetails() => Text(
          l10n.auditMcpCallDetailsUnavailable,
          style: TextStyle(
            color: AppColors.onSurfaceMuted(brightness),
            fontSize: 13,
          ),
        ),
      },
    );
  }
}

/// One labeled value in the details grid. Fields with [onTap] lead to the
/// related screen or to the log narrowed to that value.
class _DetailField {
  const _DetailField(this.label, this.value, {this.onTap});

  final String label;
  final String value;
  final VoidCallback? onTap;

  Widget build(BuildContext context) {
    final row = EntryFieldRow(
      icon: Icons.info_outline,
      value: value,
      isMasked: false,
      revealed: true,
      onToggleReveal: null,
      onCopy: null,
      extraTrailing: onTap == null
          ? null
          : Icon(
              Icons.chevron_right,
              size: 18,
              color: AppColors.onSurfaceSubtle(Theme.of(context).brightness),
            ),
    ).labeled(label);
    if (onTap == null) return row;
    return Semantics(
      button: true,
      child: InkWell(onTap: onTap, child: row),
    );
  }
}

/// Read-only labeled values on one neutral surface with full-width
/// separators, two per row, matching the other mobile Details screens.
class _DetailCard extends StatelessWidget {
  const _DetailCard({required this.rows});

  final List<List<Widget>> rows;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final divider = AppColors.cardBorder(brightness);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: AppColors.cardFill(brightness),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: divider),
      ),
      child: Material(
        color: AppColors.transparent,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < rows.length; i++) ...[
              if (i > 0) Divider(height: 1, thickness: 1, color: divider),
              // A lone last field skips the intrinsic pass, which its
              // LayoutBuilder does not support.
              if (rows[i].length == 1)
                rows[i].single
              else
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var j = 0; j < rows[i].length; j++) ...[
                        if (j > 0)
                          VerticalDivider(
                            width: 1,
                            thickness: 1,
                            color: divider,
                          ),
                        Expanded(child: rows[i][j]),
                      ],
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
