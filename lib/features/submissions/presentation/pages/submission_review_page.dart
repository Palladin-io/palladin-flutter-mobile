import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:intl/intl.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/permissions.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/utils/secure_clipboard.dart';
import '../../../../core/widgets/app_bar_title.dart';
import '../../../../core/widgets/app_header_surface.dart';
import '../../../../core/widgets/app_screen.dart';
import '../../../../core/widgets/app_toggle.dart';
import '../../../../core/widgets/brand_grain_surface.dart';
import '../../../../core/widgets/info_zone.dart';
import '../../../../core/widgets/sheet_action_buttons.dart';
import '../../../../core/widgets/skeleton_box.dart';
import '../../../../core/widgets/warning_zone.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../agents/presentation/widgets/agent_avatar.dart';
import '../../../agents/presentation/widgets/agent_metadata_card.dart';
import '../../../auth/presentation/bloc/auth_bloc.dart';
import '../../../onboarding/presentation/widgets/onboarding_text_field.dart';
import '../../../public_asset_catalog/domain/services/website_icon_service.dart';
import '../../../vault/domain/entities/entry_entity.dart';
import '../../../vault/domain/entities/vault_entity.dart';
import '../../../vault/presentation/cubit/vault_list_cubit.dart';
import '../../../vault/presentation/widgets/choose_entry_vault_sheet.dart';
import '../../../vault/presentation/widgets/entry_field_row.dart';
import '../../../vault/presentation/widgets/entry_list_icon.dart';
import '../../../vault/presentation/widgets/vault_card.dart';
import '../../domain/entities/submission_review.dart';
import '../cubit/submission_review_cubit.dart';
import '../widgets/mcp_submission_review_body.dart';

/// Review of one pending Agent submission: identity, the Entry it creates or
/// updates, the proposed values read-only (secrets masked), the Agent's
/// access and a pinned Deny / Approve footer. Pops with the
/// [SubmissionReviewClosed] outcome.
class SubmissionReviewPage extends StatelessWidget {
  const SubmissionReviewPage({super.key, required this.submissionId});

  final String submissionId;

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) {
        final vaults = getIt<VaultListCubit>().state;
        return getIt<SubmissionReviewCubit>(param1: submissionId)
          ..load(vaults: vaults is VaultListLoaded ? vaults.vaults : const []);
      },
      child: const _SubmissionReviewView(),
    );
  }
}

class _SubmissionReviewView extends StatefulWidget {
  const _SubmissionReviewView();

  @override
  State<_SubmissionReviewView> createState() => _SubmissionReviewViewState();
}

class _SubmissionReviewViewState extends State<_SubmissionReviewView> {
  final _name = TextEditingController();
  final _vaultName = TextEditingController();
  VaultEntity? _vault;
  String? _websiteIcon;
  bool _nameTouched = false;
  bool _grantAgent = true;
  bool _initialized = false;
  final _revealed = <String>{};

  @override
  void dispose() {
    _name.dispose();
    _vaultName.dispose();
    super.dispose();
  }

  Future<void> _onReady(SubmissionReview review) async {
    _name.text = review.label ?? '';
    if (review.kind == SubmissionKind.newEntry) {
      final vaults = getIt<VaultListCubit>().state;
      if (vaults is VaultListLoaded && vaults.vaults.isNotEmpty) {
        _setVault(
          vaults.vaults.firstWhere(
            (vault) => vault.id == review.suggestedVaultId,
            orElse: () => vaults.vaults.first,
          ),
        );
      }
    }
    // Only the public hostname leaves the device for the icon lookup.
    final asset = await getIt<WebsiteIconService>().ensureOne(
      review.mcp?.host ?? review.url,
    );
    if (mounted && asset != null) {
      setState(() => _websiteIcon = asset.reference);
    }
  }

  Future<void> _chooseVault() async {
    final vaults = getIt<VaultListCubit>();
    final auth = context.read<AuthBloc>().state;
    if (auth is AuthAuthenticated) await vaults.loadIfNeeded(auth.privateKey);
    if (!mounted) return;
    final selected = await showModalBottomSheet<VaultEntity>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: AppColors.transparent,
      builder: (sheetContext) => BlocProvider.value(
        value: vaults,
        child: ChooseEntryVaultSheet(
          onCreateFirstVault: () => Navigator.of(sheetContext).pop(),
        ),
      ),
    );
    if (selected != null && mounted) _setVault(selected);
  }

  void _setVault(VaultEntity vault) {
    setState(() {
      _vault = vault;
      _vaultName.text = vault.name;
    });
    final current = context.read<SubmissionReviewCubit>().state;
    // A new MCP server gets access only through its own grant.
    if (current is SubmissionReviewReady && current.review.mcp != null) return;
    context.read<SubmissionReviewCubit>().loadAccess(vault.id);
  }

  void _onState(BuildContext context, SubmissionReviewState state) {
    final l10n = AppLocalizations.of(context)!;
    final messenger = ScaffoldMessenger.of(context);
    void show(String message) => messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
    switch (state) {
      case SubmissionReviewReady(:final review, :final conflict)
          when conflict != null:
        final message = switch (conflict) {
          SubmissionErrorKind.secretNotNfc => l10n.submissionSecretNotNfc,
          SubmissionErrorKind.agentHasAccess => l10n.submissionAgentHasAccess,
          SubmissionErrorKind.staleTarget ||
          SubmissionErrorKind.typeMismatch => null,
          _ => l10n.submissionApproveFailed,
        };
        if (message != null) show(message);
        if (conflict == SubmissionErrorKind.agentHasAccess) {
          final target = review.target;
          final vaultId = target?.vaultId ?? _vault?.id;
          if (vaultId != null) {
            context.read<SubmissionReviewCubit>().loadAccess(
              vaultId,
              entryId: target?.entryId,
            );
          }
        }
      case SubmissionReviewClosed(:final outcome):
        if (outcome == SubmissionReviewOutcome.decidedElsewhere) {
          show(l10n.submissionDecidedElsewhere);
        }
        Navigator.of(context).maybePop(state);
      default:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    return AppScreen.appBar(
      safeAreaBottom: false,
      gapAfterHeader: false,
      appBar: AppBar(
        backgroundColor: AppColors.transparent,
        surfaceTintColor: AppColors.transparent,
        scrolledUnderElevation: 0,
        elevation: 0,
        titleSpacing: 0,
        centerTitle: false,
        iconTheme: IconThemeData(color: AppColors.onSurface(brightness)),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, size: 18),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: AppBarTitle(
          title: switch (context.watch<SubmissionReviewCubit>().state) {
            SubmissionReviewReady(:final review) when review.mcp != null =>
              l10n.mcpReviewSubmissionTitle,
            _ => l10n.submissionReviewTitle,
          },
        ),
      ),
      body: BlocConsumer<SubmissionReviewCubit, SubmissionReviewState>(
        listenWhen: (previous, current) =>
            current is SubmissionReviewClosed ||
            (current is SubmissionReviewReady &&
                (previous is! SubmissionReviewReady ||
                    current.conflict != previous.conflict)),
        listener: (context, state) {
          if (state is SubmissionReviewReady && !_initialized) {
            _initialized = true;
            _onReady(state.review);
          }
          _onState(context, state);
        },
        builder: (context, state) => switch (state) {
          SubmissionReviewReady(review: SubmissionReview(:final mcp?)) =>
            _mcpReady(context, state, mcp),
          SubmissionReviewReady() => _ready(context, state),
          SubmissionReviewUnavailable(:final kind) => _unavailable(
            context,
            kind,
          ),
          _ => const Padding(
            padding: AppScreen.screenPadding,
            child: SkeletonBox(height: 240),
          ),
        },
      ),
    );
  }

  Widget _unavailable(BuildContext context, SubmissionErrorKind kind) {
    final l10n = AppLocalizations.of(context)!;
    final cubit = context.read<SubmissionReviewCubit>();
    final (title, message) = switch (kind) {
      SubmissionErrorKind.approverKeysUnavailable => (
        l10n.submissionApproverKeysTitle,
        l10n.submissionApproverKeysUnavailable,
      ),
      SubmissionErrorKind.unverified => (
        l10n.submissionReviewTitle,
        l10n.submissionUnverified,
      ),
      _ => (l10n.submissionReviewTitle, l10n.submissionLoadFailed),
    };
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.screenH,
              AppSpacing.section,
              AppSpacing.screenH,
              AppSpacing.section,
            ),
            child: WarningZone(title: title, message: message),
          ),
        ),
        SheetActionButtons(
          cancelLabel: l10n.approvalDeny,
          onCancel: cubit.deny,
          confirmLabel: l10n.submissionRetry,
          confirmColor: AppColors.positiveAccent,
          onConfirm: kind == SubmissionErrorKind.unverified
              ? null
              : () => cubit.load(),
        ),
      ],
    );
  }

  Widget _ready(BuildContext context, SubmissionReviewReady state) {
    final l10n = AppLocalizations.of(context)!;
    final cubit = context.read<SubmissionReviewCubit>();
    final review = state.review;
    final isNew = review.kind == SubmissionKind.newEntry;
    final nameValid = _name.text.trim().isNotEmpty;
    final blocked =
        state.conflict == SubmissionErrorKind.staleTarget ||
        state.conflict == SubmissionErrorKind.typeMismatch;
    final canApprove =
        !blocked &&
        state.access != null &&
        (isNew ? review.canCreate && nameValid && _vault != null : true);
    final grant = _grantAgent && state.access == SubmissionAgentAccess.none;
    final target = review.target;
    final rename =
        !isNew &&
            review.label != null &&
            review.label!.trim().isNotEmpty &&
            review.label!.trim() != target?.label
        ? review.label!.trim()
        : null;
    return Column(
      children: [
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.screenH,
              AppSpacing.section,
              AppSpacing.screenH,
              AppSpacing.section,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _AgentCard(review: review),
                if (state.duplicate case final duplicate?) ...[
                  const SizedBox(height: AppSpacing.section),
                  InfoZone(
                    heading: l10n.submissionDuplicate(
                      duplicate.label,
                      duplicate.vaultName,
                    ),
                    child: const SizedBox.shrink(),
                  ),
                ],
                if (blocked) ...[
                  const SizedBox(height: AppSpacing.section),
                  state.conflict == SubmissionErrorKind.staleTarget
                      ? WarningZone(
                          title: l10n.submissionStaleTitle,
                          message: l10n.submissionStale,
                        )
                      : WarningZone(
                          title: l10n.submissionTypeMismatchTitle,
                          message: l10n.submissionTypeMismatch,
                        ),
                ],
                const SizedBox(height: AppSpacing.section),
                AgentMetadataCard(
                  rows: [
                    if (isNew)
                      _EditableBand(
                        review: review,
                        name: _name,
                        nameError: _nameTouched && !nameValid,
                        websiteIcon: _websiteIcon,
                        vault: _vault,
                        vaultName: _vaultName,
                        onNameChanged: () => setState(() {
                          _nameTouched = true;
                        }),
                        onChooseVault: state.busy ? null : _chooseVault,
                      )
                    else ...[
                      _plainRow(
                        l10n.submissionFieldEntry,
                        target?.label ?? l10n.submissionUnknownEntry,
                        trailing: target == null
                            ? null
                            : EntryListIcon.reference(
                                icon: target.icon,
                                type:
                                    review.entryType == SubmissionEntryType.key
                                    ? EntryType.key
                                    : EntryType.credential,
                                vaultId: target.vaultId,
                                entryId: target.entryId,
                                size: 36,
                              ),
                      ),
                      if (rename != null)
                        _plainRow(l10n.submissionFieldNewName, rename),
                      _targetVaultRow(l10n, target),
                    ],
                    ..._valueRows(l10n, review),
                    _plainRow(
                      l10n.notifRowType,
                      review.entryType == SubmissionEntryType.key
                          ? l10n.submissionTypeKey
                          : l10n.submissionTypeCredential,
                    ),
                    _plainRow(
                      l10n.submissionFieldSubmitted,
                      DateFormat.yMMMd(
                        l10n.localeName,
                      ).add_Hm().format(review.createdAt),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpacing.section),
                _AccessZone(
                  agentName: review.agentName,
                  access: state.access,
                  failed: state.accessFailed,
                  grant: _grantAgent,
                  onGrantChanged: state.busy
                      ? null
                      : (value) => setState(() => _grantAgent = value),
                  onRetry: () {
                    final vaultId = target?.vaultId ?? _vault?.id;
                    if (vaultId != null) {
                      cubit.loadAccess(vaultId, entryId: target?.entryId);
                    }
                  },
                ),
                if (!isNew && review.replacesSecret) ...[
                  const SizedBox(height: AppSpacing.section),
                  InfoZone(
                    heading: l10n.submissionUpdateWarningTitle,
                    child: Text(
                      l10n.submissionUpdateWarning,
                      style: TextStyle(
                        color: AppColors.onSurfaceSubtle(
                          Theme.of(context).brightness,
                        ),
                        fontSize: 12,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        SheetActionButtons(
          cancelLabel: l10n.approvalDeny,
          onCancel: state.busy ? null : cubit.deny,
          confirmLabel: l10n.approvalApprove,
          confirmColor: AppColors.positiveAccent,
          busy: state.busy,
          onConfirm: !canApprove
              ? null
              : () => isNew
                    ? cubit.approveNew(
                        label: _name.text.trim(),
                        vaultId: _vault!.id,
                        grantAgent: grant,
                        iconReference: _websiteIcon,
                      )
                    : cubit.approveUpdate(grantAgent: grant),
        ),
      ],
    );
  }

  Widget _mcpReady(
    BuildContext context,
    SubmissionReviewReady state,
    McpSubmission server,
  ) {
    final l10n = AppLocalizations.of(context)!;
    final cubit = context.read<SubmissionReviewCubit>();
    final auth = context.read<AuthBloc>().state;
    const both = Permissions.vaultManage | Permissions.grantManage;
    // Creating the server needs both, as does the access in the same request.
    final canDecide =
        auth is AuthAuthenticated && (auth.permissions & both) == both;
    return McpSubmissionReviewBody(
      review: state.review,
      server: server,
      vault: _vault,
      onChooseVault: _chooseVault,
      busy: state.busy,
      canApprove: canDecide,
      canGrant: canDecide && server.agentCanReceiveAccess,
      onDeny: cubit.deny,
      onApprove: (grant) => cubit.approveMcp(
        vaultId: _vault!.id,
        keyLabel: l10n.mcpReviewKeyName(state.review.label ?? server.host),
        grant: grant,
        iconReference: _websiteIcon,
      ),
    );
  }

  Widget _targetVaultRow(AppLocalizations l10n, SubmissionTargetEntry? target) {
    final vaults = getIt<VaultListCubit>().state;
    final vault = target == null || vaults is! VaultListLoaded
        ? null
        : vaults.vaults
              .where((vault) => vault.id == target.vaultId)
              .firstOrNull;
    return _plainRow(
      l10n.submissionFieldVault,
      vault?.name ?? l10n.submissionUnknownEntry,
      trailing: vault == null
          ? null
          : VaultIcon(
              icon: vault.icon,
              color: vault.color,
              vaultId: vault.id,
              size: 36,
            ),
    );
  }

  List<Widget> _valueRows(AppLocalizations l10n, SubmissionReview review) => [
    if (review.description case final description?)
      _multilineRow(l10n.entryDescriptionLabel, description),
    if (review.username case final username?)
      _copyRow(l10n.entryUsernameLabel, username),
    if (review.password case final password?)
      _secretRow(
        'password',
        review.kind == SubmissionKind.passwordUpdate
            ? l10n.submissionFieldNewPassword
            : l10n.entryPasswordLabel,
        password,
      ),
    if (review.value case final value?)
      _secretRow('value', l10n.submissionFieldValue, value),
    if (review.url case final url?) _copyRow(l10n.entryUrlLabel, url),
    if (review.notes case final notes?)
      _multilineRow(l10n.entryNotesLabel, notes),
    for (final field in review.customFields)
      field.concealed
          ? _secretRow('custom:${field.id}', field.label ?? '', field.value)
          : _copyRow(field.label ?? '', field.value),
  ];

  Widget _plainRow(String label, String value, {Widget? trailing}) =>
      EntryFieldRow(
        icon: Icons.info_outline,
        value: value,
        isMasked: false,
        revealed: true,
        onToggleReveal: null,
        onCopy: null,
        extraTrailing: trailing,
      ).labeled(label);

  Widget _multilineRow(String label, String value) => EntryFieldRow(
    icon: Icons.notes,
    value: value,
    isMasked: false,
    revealed: true,
    onToggleReveal: null,
    onCopy: null,
    multiline: true,
  ).labeled(label);

  Widget _copyRow(String label, String value) => EntryFieldRow(
    icon: Icons.content_copy,
    value: value,
    isMasked: false,
    revealed: true,
    onToggleReveal: null,
    onCopy: () => SecureClipboard.copy(value),
  ).labeled(label);

  Widget _secretRow(String id, String label, String value) => EntryFieldRow(
    icon: Icons.password,
    value: value,
    isMasked: true,
    revealed: _revealed.contains(id),
    onToggleReveal: () => setState(() {
      if (!_revealed.remove(id)) _revealed.add(id);
    }),
    onCopy: () => SecureClipboard.copy(value),
  ).labeled(label);
}

/// What the submitting Agent can access after approval.
class _AccessZone extends StatelessWidget {
  const _AccessZone({
    required this.agentName,
    required this.access,
    required this.failed,
    required this.grant,
    required this.onGrantChanged,
    required this.onRetry,
  });

  final String agentName;
  final SubmissionAgentAccess? access;
  final bool failed;
  final bool grant;
  final ValueChanged<bool>? onGrantChanged;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final style = TextStyle(
      color: AppColors.onSurfaceSubtle(brightness),
      fontSize: 12,
    );
    final Widget child = switch (access) {
      null when !failed => const SkeletonBox(height: 32),
      null => Row(
        children: [
          Expanded(child: Text(l10n.submissionAccessFailed, style: style)),
          TextButton(onPressed: onRetry, child: Text(l10n.submissionRetry)),
        ],
      ),
      SubmissionAgentAccess.fullVault => Text(
        l10n.submissionAccessFull(agentName),
        style: style,
      ),
      SubmissionAgentAccess.entry => Text(
        l10n.submissionAccessEntry(agentName),
        style: style,
      ),
      SubmissionAgentAccess.none => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  l10n.submissionAccessGrant(agentName),
                  style: TextStyle(
                    color: AppColors.onSurface(brightness),
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              AppToggle(value: grant, onChanged: onGrantChanged),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            grant
                ? l10n.submissionAccessDefault
                : l10n.submissionAccessNone(agentName),
            style: style,
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(l10n.submissionCustomFieldsPolicy, style: style),
        ],
      ),
    };
    return InfoZone(heading: l10n.submissionAccessTitle, child: child);
  }
}

/// Identity of the submitting Agent, styled like the Inbox card header.
class _AgentCard extends StatelessWidget {
  const _AgentCard({required this.review});

  final SubmissionReview review;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: AppColors.cardFill(brightness),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.cardBorder(brightness)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.cardPadding),
        child: Row(
          children: [
            AgentAvatar(
              agentId: review.agentId,
              name: review.agentName,
              iconKey: review.agentIconKey,
              iconColor: review.agentIconColor,
              size: 36,
            ),
            const SizedBox(width: AppSpacing.innerGap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    review.agentName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: AppColors.onSurface(brightness),
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xxs),
                  Text(
                    review.kind == SubmissionKind.newEntry
                        ? l10n.submissionHeadlineNew
                        : l10n.submissionHeadlineUpdate,
                    style: TextStyle(
                      color: AppColors.onSurfaceSubtle(brightness),
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Editable header band of the review card for a new Entry: website icon,
/// name and target Vault over the brand navigation wash and grain.
class _EditableBand extends StatelessWidget {
  const _EditableBand({
    required this.review,
    required this.name,
    required this.nameError,
    required this.websiteIcon,
    required this.vault,
    required this.vaultName,
    required this.onNameChanged,
    required this.onChooseVault,
  });

  final SubmissionReview review;
  final TextEditingController name;
  final bool nameError;
  final String? websiteIcon;
  final VaultEntity? vault;
  final TextEditingController vaultName;
  final VoidCallback onNameChanged;
  final VoidCallback? onChooseVault;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final vault = this.vault;
    // The band is the card's first row: it follows the card's top radius and
    // relies on the card's own divider below it.
    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(11)),
      child: AppHeaderSurface(
        showDivider: false,
        child: Stack(
          children: [
            Positioned.fill(
              child: BrandGrainOverlay(
                grain: AppColors.navigationGrain(brightness),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(AppSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  OnboardingTextField(
                    controller: name,
                    label: l10n.submissionFieldName,
                    prefixIcon: Padding(
                      padding: const EdgeInsets.all(AppSpacing.sm),
                      child: EntryListIcon.reference(
                        icon: websiteIcon,
                        type: review.entryType == SubmissionEntryType.key
                            ? EntryType.key
                            : EntryType.credential,
                        vaultId: vault?.id ?? '',
                        entryId: review.submissionId,
                        size: 24,
                      ),
                    ),
                    onChanged: (_) => onNameChanged(),
                    borderColor: nameError ? AppColors.brandRed : null,
                    focusBorderColor: nameError ? AppColors.brandRed : null,
                    feedbackVisible: nameError,
                    feedbackReserveSpace: false,
                    feedbackChild: Text(
                      l10n.submissionNameRequired,
                      style: const TextStyle(
                        color: AppColors.brandRed,
                        fontSize: 11,
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.fieldGap),
                  OnboardingTextField(
                    controller: vaultName,
                    label: l10n.submissionFieldVault,
                    readOnly: true,
                    onTap: onChooseVault,
                    prefixIcon: vault == null
                        ? null
                        : Padding(
                            padding: const EdgeInsets.all(AppSpacing.sm),
                            child: VaultIcon(
                              icon: vault.icon,
                              color: vault.color,
                              vaultId: vault.id,
                              size: 24,
                            ),
                          ),
                    suffixIcon: Icon(
                      Icons.expand_more,
                      size: 18,
                      color: AppColors.onSurfaceSubtle(brightness),
                    ),
                    feedbackReserveSpace: false,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
