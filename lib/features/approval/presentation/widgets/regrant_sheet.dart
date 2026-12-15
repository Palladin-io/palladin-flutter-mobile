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
import '../../../auth/presentation/bloc/auth_bloc.dart';
import '../../../grants/domain/entities/grant.dart';
import '../../../grants/presentation/widgets/grant_format.dart';
import '../../../vault/data/services/member_sync_service.dart';
import '../../../vault/domain/entities/entry_entity.dart';
import '../../../vault/presentation/passkey_subtitle.dart';
import '../cubit/regrant_cubit.dart';
import 'approval_format.dart';
import 'grant_limit_selector.dart';
import 'grant_methods_selector.dart';

/// Bottom sheet to re-grant ("Grant again") a terminal grant — the mobile
/// counterpart of the web `GrantAgainDialog`. Same policy picker + footer as
/// the approve sheet; on confirm it re-produces the zero-knowledge envelope(s)
/// and POSTs a fresh grant. Resolves to `true` once granted.
class RegrantSheet extends StatelessWidget {
  const RegrantSheet({super.key, required this.grant, this.passkeyAccount});

  final Grant grant;

  /// Account of a passkey Entry, which allows Inject only; null otherwise.
  final String? passkeyAccount;

  /// A grant carries no Entry type, so it comes from the unlocked local index.
  static String? _passkeyAccount(Grant grant) {
    if (!getIt.isRegistered<MemberIndexReader>()) return null;
    final entry = getIt<MemberIndexReader>()
        .entries(grant.vaultId)
        .where((entry) => entry.entryId == grant.entryId)
        .firstOrNull;
    return entry?.entryType == EntryType.passkey.toWire()
        ? entry!.username ?? ''
        : null;
  }

  static Future<bool?> show(BuildContext context, Grant grant) {
    final agentId = grant.agentId;
    if (agentId == null) {
      throw StateError('Agent re-grant requires an Agent');
    }
    final previousScope = grant.entryScopes
        .where((scope) => scope.entryId == grant.entryId)
        .firstOrNull;
    final RegrantArgs args = switch ((grant.scope, grant.entryId)) {
      (GrantScope.full, _) => FullRegrantArgs(
        vaultId: grant.vaultId,
        agentId: agentId,
      ),
      (GrantScope.granular, final String entryId) => GranularRegrantArgs(
        vaultId: grant.vaultId,
        agentId: agentId,
        entryId: entryId,
        selectedFieldIds: previousScope?.fieldSelectionMode == 'all'
            ? null
            : (previousScope?.fieldSelectionMode == 'selected'
                      ? previousScope?.selectedFieldIds
                      : null) ??
                  previousScope?.fieldIds ??
                  const [],
      ),
      (GrantScope.scriptExecution, final String entryId) =>
        ScriptExecutionRegrantArgs(
          vaultId: grant.vaultId,
          agentId: agentId,
          scriptEntryId: entryId,
        ),
      _ => throw StateError('Entry-scoped re-grant requires an Entry'),
    };
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      builder: (_) => BlocProvider<RegrantCubit>(
        create: (_) => getIt<RegrantCubit>(param1: args),
        child: RegrantSheet(
          grant: grant,
          passkeyAccount: _passkeyAccount(grant),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) =>
      _RegrantSheetBody(grant: grant, passkeyAccount: passkeyAccount);
}

class _RegrantSheetBody extends StatefulWidget {
  const _RegrantSheetBody({required this.grant, this.passkeyAccount});

  final Grant grant;
  final String? passkeyAccount;

  @override
  State<_RegrantSheetBody> createState() => _RegrantSheetBodyState();
}

class _RegrantSheetBodyState extends State<_RegrantSheetBody> {
  GrantLimit _limit = GrantExpiry(DateTime.now().add(const Duration(days: 1)));

  // Pre-select the methods the original grant carried; fall back to the
  // privacy-preserving default when the source grant predates the feature.
  late List<GrantMethod> _methods = _isScriptExecution
      ? const [GrantMethod.exec]
      : _isPasskey
      ? const [GrantMethod.inject]
      : widget.grant.methods.isNotEmpty
      ? List.of(widget.grant.methods)
      : List.of(kDefaultGrantMethods);

  bool get _isPasskey => widget.passkeyAccount != null;

  bool get _isScriptExecution =>
      widget.grant.scope == GrantScope.scriptExecution;

  core.SecretKeyHandle? _privateKey() {
    final auth = context.read<AuthBloc>().state;
    if (auth is AuthAuthenticated && !auth.isVaultLocked) {
      return auth.privateKey;
    }
    return null;
  }

  void _onConfirm() {
    final key = _privateKey();
    if (key == null) {
      context.read<RegrantCubit>().reportVaultLocked();
      return;
    }
    if (_methods.isEmpty) {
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
    context.read<RegrantCubit>().submit(
      privateKey: key,
      limit: _limit,
      methods: _methods,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;

    return BlocConsumer<RegrantCubit, RegrantState>(
      listenWhen: (p, c) =>
          p.status != c.status &&
          (c.status == RegrantStatus.done || c.status == RegrantStatus.error),
      listener: (context, state) {
        if (state.status == RegrantStatus.done) {
          Navigator.of(context).pop(true);
        } else if (state.status == RegrantStatus.error) {
          ScaffoldMessenger.of(context)
            ..hideCurrentSnackBar()
            ..showSnackBar(
              SnackBar(content: Text(approvalErrorMessage(l10n, state.error!))),
            );
          context.read<RegrantCubit>().acknowledgeError();
        }
      },
      builder: (context, state) {
        return AppSheetFrame(
          title: l10n.approvalRegrantTitle,
          subtitle: _Subtitle(
            grant: widget.grant,
            passkeyAccount: widget.passkeyAccount,
          ),
          body: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.grant.scope == GrantScope.full) ...[
                WarningZone(
                  title: l10n.grantAccessFullTrustTitle,
                  message: l10n.grantAccessFullTrustBody,
                ),
                const SizedBox(height: AppSpacing.lg),
              ],
              if (_isScriptExecution) ...[
                WarningZone(
                  title: l10n.grantAccessScriptTrustTitle,
                  message: l10n.grantAccessScriptTrustBody,
                ),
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
                value: _isScriptExecution ? const [GrantMethod.exec] : _methods,
                enabled: !state.isSubmitting && !_isScriptExecution,
                fixedLabel: _isPasskey ? l10n.passkeyInjectLabel : null,
                onChanged: (m) => setState(() => _methods = m),
              ),
              if (_isPasskey) ...[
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
            onConfirm: _onConfirm,
            confirmLabel: state.isSubmitting
                ? l10n.approvalRegranting
                : l10n.approvalRegrant,
            confirmColor: AppColors.positiveAccent,
            busy: state.isSubmitting,
          ),
        );
      },
    );
  }
}

class _Subtitle extends StatelessWidget {
  const _Subtitle({required this.grant, this.passkeyAccount});

  final Grant grant;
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
    final target = grant.scope == GrantScope.full
        ? l10n.grantScopeFull
        : (grant.entryLabel ?? l10n.grantEntryUnknown);
    return Text.rich(
      TextSpan(
        children: [
          TextSpan(text: '${l10n.approvalApproveSubGrant} ', style: base),
          TextSpan(text: grantAgentDisplayName(l10n, grant), style: strong),
          TextSpan(text: ' ${l10n.approvalApproveSubAccessTo} ', style: base),
          TextSpan(text: target, style: strong),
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
