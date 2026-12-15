import 'package:palladin_crypto/palladin_crypto.dart' as core;
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_sheet_frame.dart';
import '../../../../core/widgets/sheet_action_buttons.dart';
import '../../../../core/widgets/warning_zone.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../agents/presentation/widgets/agent_key_protection_row.dart';
import '../../../auth/presentation/bloc/auth_bloc.dart';
import '../../../grants/domain/entities/grant_method.dart';
import '../../../vault/domain/entities/entry_entity.dart';
import '../../../vault/presentation/passkey_subtitle.dart';
import '../../../vault/presentation/widgets/entry_field_row.dart';
import '../cubit/grant_approval_cubit.dart';
import 'approval_format.dart';
import 'grant_limit_selector.dart';
import 'grant_methods_selector.dart';

/// Bottom sheet to approve a pending GRANULAR grant — the mobile counterpart of
/// the web `ApproveGrantDialog`. The owner picks an access policy (Time / Uses /
/// Lifetime) and confirms; the in-memory private key is read from the unlocked
/// auth state and handed to the cubit, which produces the zero-knowledge
/// envelope and submits it. Resolves to `true` once approved.
class ApproveGrantSheet extends StatelessWidget {
  const ApproveGrantSheet({super.key, required this.grant});

  final PendingGrant grant;

  static Future<bool?> show(BuildContext context, PendingGrant grant) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      builder: (_) => BlocProvider<GrantApprovalCubit>(
        create: (_) => getIt<GrantApprovalCubit>(param1: grant),
        child: ApproveGrantSheet(grant: grant),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _ApproveSheetBody(grant: grant);
}

class _ApproveSheetBody extends StatefulWidget {
  const _ApproveSheetBody({required this.grant});

  final PendingGrant grant;

  @override
  State<_ApproveSheetBody> createState() => _ApproveSheetBodyState();
}

class _ApproveSheetBodyState extends State<_ApproveSheetBody>
    with WidgetsBindingObserver {
  late GrantApprovalCubit _approvalCubit;
  late AuthBloc _authBloc;

  GrantLimit _limit = GrantExpiry(
    DateTime.now().add(const Duration(hours: 24)),
  );

  // Pre-select what the agent requested; fall back to the privacy-preserving
  // default when the request predates the methods feature.
  late List<GrantMethod> _methods = widget.grant.requestedMethods.isNotEmpty
      ? List.of(widget.grant.requestedMethods)
      : List.of(kDefaultGrantMethods);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadReview());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _approvalCubit = context.read<GrantApprovalCubit>();
    _authBloc = context.read<AuthBloc>();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!mounted) return;
    if (state == AppLifecycleState.resumed) {
      // The decrypted review is deliberately wiped whenever the app loses
      // focus. Re-open it from the in-memory key on resume; otherwise the
      // sheet remains visible with a permanently disabled Approve button.
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadReview());
      return;
    }
    _approvalCubit.clearReview();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _approvalCubit.clearReview();
    super.dispose();
  }

  core.SecretKeyHandle? _privateKey() {
    final auth = _authBloc.state;
    if (auth is AuthAuthenticated && !auth.isVaultLocked) {
      return auth.privateKey;
    }
    return null;
  }

  void _loadReview() {
    if (!mounted) return;
    final cubit = _approvalCubit;
    if (cubit.state.review != null ||
        cubit.state.status == GrantApprovalStatus.reviewing ||
        cubit.state.status == GrantApprovalStatus.submitting) {
      return;
    }
    final key = _privateKey();
    if (key == null) {
      cubit.reportVaultLocked();
    } else {
      cubit.loadReview(key);
    }
  }

  void _onApprove() {
    final review = _approvalCubit.state.review;
    final key = _privateKey();
    if (key == null) {
      _approvalCubit.reportVaultLocked();
      return;
    }
    final methods = review?.entryType == EntryType.passkey
        ? const [GrantMethod.inject]
        : _methods;
    if (methods.isEmpty || review == null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              AppLocalizations.of(context)!.approvalMethodNoneSelected,
            ),
          ),
        );
      return;
    }
    _approvalCubit.approve(
      privateKey: key,
      limit: _limit,
      methods: methods,
      fieldIds: review.fields.map((field) => field.id).toList(growable: false),
      reviewedEntryRevision: review.entryRevision,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final grant = widget.grant;

    return BlocConsumer<GrantApprovalCubit, GrantApprovalState>(
      listenWhen: (p, c) =>
          p.status != c.status &&
          (c.status == GrantApprovalStatus.done ||
              c.status == GrantApprovalStatus.error),
      listener: (context, state) {
        if (state.status == GrantApprovalStatus.done) {
          Navigator.of(context).pop(true);
        } else if (state.status == GrantApprovalStatus.error) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(content: Text(approvalErrorMessage(l10n, state.error!))),
            );
          context.read<GrantApprovalCubit>().acknowledgeError();
        }
      },
      builder: (context, state) {
        final review = state.review;
        final passkey = review?.entryType == EntryType.passkey;
        return AppSheetFrame(
          title: l10n.approvalApproveTitle,
          subtitle: _Subtitle(
            grant: grant,
            entryLabel: review?.entryLabel,
            agentName: review?.agentName,
            passkeyAccount: review?.passkeyAccount,
          ),
          body: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (grant.agentKeyProtection case final protection?) ...[
                _KeyProtection(text: agentKeyProtectionText(l10n, protection)),
                const SizedBox(height: AppSpacing.lg),
              ],
              if (state.status == GrantApprovalStatus.reviewing) ...[
                const Center(child: CircularProgressIndicator()),
                const SizedBox(height: AppSpacing.lg),
              ],
              if (review != null) ...[
                Text(
                  l10n.approvalSummaryReason,
                  style: TextStyle(
                    color: AppColors.onSurfaceSubtle(brightness),
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: AppSpacing.innerGap),
                Text(review.reason),
                const SizedBox(height: AppSpacing.lg),
              ],
              Text(
                l10n.approvalAccessType,
                style: TextStyle(
                  color: AppColors.onSurfaceSubtle(brightness),
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: AppSpacing.innerGap),
              GrantLimitSelector(
                value: _limit,
                enabled: !state.isSubmitting,
                onChanged: (l) => setState(() => _limit = l),
              ),
              const SizedBox(height: AppSpacing.lg),
              Text(
                l10n.approvalMethodsLegend,
                style: TextStyle(
                  color: AppColors.onSurfaceSubtle(brightness),
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: AppSpacing.innerGap),
              GrantMethodsSelector(
                value: passkey ? const [GrantMethod.inject] : _methods,
                requested: grant.requestedMethods,
                enabled: !state.isSubmitting,
                fixedLabel: passkey ? l10n.passkeyInjectLabel : null,
                onChanged: (m) => setState(() => _methods = m),
              ),
              if (passkey) ...[
                const SizedBox(height: AppSpacing.lg),
                WarningZone(
                  title: l10n.approvalMethodWarningZone,
                  message: l10n.passkeyAgentWarning,
                ),
              ],
            ],
          ),
          footer: SheetActionButtons(
            onCancel: () => Navigator.of(context).pop(),
            onConfirm: review == null ? null : _onApprove,
            confirmLabel: state.isSubmitting
                ? l10n.approvalApproving
                : l10n.approvalApprove,
            confirmColor: AppColors.positiveAccent,
            busy: state.isSubmitting,
          ),
        );
      },
    );
  }
}

/// "Grant {agent} access to {entry} in {vault}." with the names emphasised,
/// mirroring the web approve dialog's subtitle.
class _Subtitle extends StatelessWidget {
  const _Subtitle({
    required this.grant,
    this.entryLabel,
    this.agentName,
    this.passkeyAccount,
  });

  final PendingGrant grant;
  final String? entryLabel;
  final String? agentName;

  /// Tells apart several passkeys stored for the same service.
  final String? passkeyAccount;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final base = TextStyle(
      color: AppColors.onSurfaceMuted(brightness),
      fontSize: 12,
      height: 1.45,
    );
    final strong = TextStyle(
      color: AppColors.onSurface(brightness),
      fontSize: 12,
      height: 1.45,
      fontWeight: FontWeight.w700,
    );
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: '${l10n.approvalApproveSubGrant} ', style: base),
          TextSpan(
            text: agentName ?? pendingAgentDisplayName(l10n, grant),
            style: strong,
          ),
          TextSpan(text: ' ${l10n.approvalApproveSubAccessTo} ', style: base),
          TextSpan(
            text: entryLabel ?? pendingEntryLabel(l10n, grant),
            style: strong,
          ),
          if (passkeyAccount case final account?)
            TextSpan(
              text: ', ${passkeySubtitle(l10n, account)}',
              style: strong,
            ),
          TextSpan(text: ' ${l10n.approvalApproveSubIn} ', style: base),
          TextSpan(
            text: grant.vaultName ?? l10n.approvalVaultUnknown,
            style: strong,
          ),
          TextSpan(text: '.', style: base),
        ],
      ),
    );
  }
}

class _KeyProtection extends StatelessWidget {
  const _KeyProtection({required this.text});

  final ({String label, String value, String hint}) text;

  @override
  Widget build(BuildContext context) {
    return AgentKeyProtectionHint(
      hint: text.hint,
      child: EntryFieldRow(
        icon: Icons.info_outline,
        value: text.value,
        isMasked: false,
        revealed: true,
        onToggleReveal: null,
        onCopy: null,
      ).labeled(text.label),
    );
  }
}
