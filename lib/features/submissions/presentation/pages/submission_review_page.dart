import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/utils/secure_clipboard.dart';
import '../../../../core/widgets/app_bar_title.dart';
import '../../../../core/widgets/app_header_surface.dart';
import '../../../../core/widgets/app_screen.dart';
import '../../../../core/widgets/brand_grain_surface.dart';
import '../../../../core/widgets/info_zone.dart';
import '../../../../core/widgets/sheet_action_buttons.dart';
import '../../../../core/widgets/skeleton_box.dart';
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
import '../../domain/repositories/submission_review_repository.dart';

/// Review of one pending Agent submission: identity, the Entry it creates or
/// updates, the proposed values read-only, and a pinned Deny / Approve footer.
class SubmissionReviewPage extends StatefulWidget {
  const SubmissionReviewPage({super.key, required this.submissionId});

  final String submissionId;

  @override
  State<SubmissionReviewPage> createState() => _SubmissionReviewPageState();
}

class _SubmissionReviewPageState extends State<SubmissionReviewPage> {
  late final Future<SubmissionReview> _review =
      getIt<SubmissionReviewRepository>().open(widget.submissionId);
  final _name = TextEditingController();
  final _vaultName = TextEditingController();
  VaultEntity? _vault;
  String? _websiteIcon;
  bool _nameTouched = false;
  bool _busy = false;
  final _revealed = <String>{};

  @override
  void initState() {
    super.initState();
    _review.then((review) async {
      if (!mounted) return;
      _name.text = review.label ?? review.target?.label ?? '';
      final vaults = getIt<VaultListCubit>().state;
      if (vaults is VaultListLoaded && vaults.vaults.isNotEmpty) {
        final wanted = review.target?.vaultId ?? review.suggestedVaultId;
        _setVault(
          vaults.vaults.firstWhere(
            (vault) => vault.id == wanted,
            orElse: () => vaults.vaults.first,
          ),
        );
      }
      // Only the public hostname leaves the device for the icon lookup.
      final asset = await getIt<WebsiteIconService>().ensureOne(review.url);
      if (mounted && asset != null) {
        setState(() => _websiteIcon = asset.reference);
      }
    });
  }

  @override
  void dispose() {
    _name.dispose();
    _vaultName.dispose();
    super.dispose();
  }

  Future<void> _decide(Future<void> Function() action, String message) async {
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
      context.pop();
    } finally {
      if (mounted) setState(() => _busy = false);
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

  void _setVault(VaultEntity vault) => setState(() {
    _vault = vault;
    _vaultName.text = vault.name;
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final repository = getIt<SubmissionReviewRepository>();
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
          onPressed: () => context.pop(),
        ),
        title: AppBarTitle(title: l10n.submissionReviewTitle),
      ),
      body: FutureBuilder<SubmissionReview>(
        future: _review,
        builder: (context, snapshot) {
          final review = snapshot.data;
          if (review == null) {
            return const Padding(
              padding: AppScreen.screenPadding,
              child: SkeletonBox(height: 240),
            );
          }
          final isNew = review.kind == SubmissionKind.newEntry;
          final nameValid = _name.text.trim().isNotEmpty;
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
                              onChooseVault: _busy ? null : _chooseVault,
                            )
                          else ...[
                            _plainRow(
                              l10n.submissionFieldEntry,
                              review.target?.label ?? '',
                              trailing: review.target == null
                                  ? null
                                  : EntryListIcon.reference(
                                      icon: review.target!.icon,
                                      type: EntryType.credential,
                                      vaultId: review.target!.vaultId,
                                      entryId: review.target!.entryId,
                                      size: 36,
                                    ),
                            ),
                            _plainRow(
                              l10n.submissionFieldVault,
                              _vault?.name ?? '',
                              trailing: _vault == null
                                  ? null
                                  : VaultIcon(
                                      icon: _vault!.icon,
                                      color: _vault!.color,
                                      vaultId: _vault!.id,
                                      size: 36,
                                    ),
                            ),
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
                      if (!isNew) ...[
                        const SizedBox(height: AppSpacing.section),
                        InfoZone(
                          heading: l10n.submissionUpdateWarningTitle,
                          child: Text(
                            l10n.submissionUpdateWarning,
                            style: TextStyle(
                              color: AppColors.onSurfaceSubtle(brightness),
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
                onCancel: () => _decide(
                  () => repository.deny(review.submissionId),
                  l10n.submissionDenied,
                ),
                confirmLabel: l10n.approvalApprove,
                confirmColor: AppColors.positiveAccent,
                busy: _busy,
                onConfirm: isNew && (!nameValid || _vault == null)
                    ? null
                    : () => _decide(
                        () => isNew
                            ? repository.approveNewEntry(
                                review.submissionId,
                                label: _name.text.trim(),
                                vaultId: _vault!.id,
                              )
                            : repository.approvePasswordUpdate(
                                review.submissionId,
                              ),
                        l10n.submissionApproved,
                      ),
              ),
            ],
          );
        },
      ),
    );
  }

  List<Widget> _valueRows(AppLocalizations l10n, SubmissionReview review) => [
    if (review.username != null)
      _copyRow(l10n.entryUsernameLabel, review.username!),
    if (review.password != null)
      _secretRow(
        'password',
        review.kind == SubmissionKind.passwordUpdate
            ? l10n.submissionFieldNewPassword
            : l10n.entryPasswordLabel,
        review.password!,
      ),
    if (review.value != null)
      _secretRow('value', l10n.submissionTypeKey, review.value!),
    if (review.url != null) _copyRow(l10n.entryUrlLabel, review.url!),
    if (review.notes != null)
      EntryFieldRow(
        icon: Icons.notes,
        value: review.notes!,
        isMasked: false,
        revealed: true,
        onToggleReveal: null,
        onCopy: null,
        multiline: true,
      ).labeled(l10n.entryNotesLabel),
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
    return AppHeaderSurface(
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
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    SizedBox(
                      height: AppSpacing.controlHeight,
                      child: Center(
                        child: EntryListIcon.reference(
                          icon: websiteIcon,
                          type: review.entryType == SubmissionEntryType.key
                              ? EntryType.key
                              : EntryType.credential,
                          vaultId: vault?.id ?? '',
                          entryId: review.submissionId,
                          size: 40,
                        ),
                      ),
                    ),
                    const SizedBox(width: AppSpacing.md),
                    Expanded(
                      child: OnboardingTextField(
                        controller: name,
                        label: l10n.submissionFieldName,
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
                    ),
                  ],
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
    );
  }
}
