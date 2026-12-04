import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/app_bar_title.dart';
import '../../../../core/widgets/app_screen.dart';
import '../../../../core/widgets/fab_registrar.dart';
import '../../../../core/widgets/sheet_action_buttons.dart';
import '../../../../core/widgets/warning_zone.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../auth/presentation/bloc/auth_bloc.dart';
import '../../../vault/presentation/widgets/entry_field_row.dart';
import '../../data/datasources/qr_sign_in_remote_datasource.dart';
import '../cubit/qr_sign_in_approval_cubit.dart';
import '../widgets/transfer_widgets.dart';

/// Approves a browser sign-in whose `palladin-qr-sign-in:v1:` code was
/// scanned from Settings › Devices. Reachable only from the unlocked shell.
class QrSignInApprovePage extends StatelessWidget {
  const QrSignInApprovePage({super.key, required this.scanned});

  final String scanned;

  @override
  Widget build(BuildContext context) {
    final auth = context.read<AuthBloc>().state;
    final accountId = auth is AuthAuthenticated ? auth.userId : '';
    return BlocProvider(
      create: (_) =>
          getIt<QrSignInApprovalCubit>(param1: accountId)..onScanned(scanned),
      child: const QrSignInApproveView(),
    );
  }
}

class QrSignInApproveView extends StatelessWidget {
  const QrSignInApproveView({super.key});

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final state = context.watch<QrSignInApprovalCubit>().state;
    final cubit = context.read<QrSignInApprovalCubit>();
    return AppScreen.appBar(
      floatingActionButton: const FabRegistrar(fab: null),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        scrolledUnderElevation: 0,
        titleSpacing: 0,
        centerTitle: false,
        iconTheme: IconThemeData(color: AppColors.onSurface(brightness)),
        title: AppBarTitle(title: l10n.qrSignInTitle),
      ),
      body: switch (state) {
        QrSignInApprovalLoading() => const Center(
          child: CircularProgressIndicator(color: AppColors.brandRed),
        ),
        QrSignInApprovalCompare(:final requester, :final sas, :final busy) =>
          _CompareBody(
            requester: requester,
            sas: sas,
            busy: busy,
            onApprove: () => cubit.approve(l10n.qrSignInVerifyReason),
            onReject: cubit.reject,
          ),
        QrSignInApprovalApproved() => TransferStatusView(
          icon: Icons.check_circle_outline,
          iconColor: AppColors.positiveAccent,
          title: l10n.qrSignInApprovedTitle,
          actionLabel: l10n.deviceTransferDone,
          onAction: () => context.pop(),
        ),
        QrSignInApprovalRejected() => TransferStatusView(
          icon: Icons.block_outlined,
          iconColor: AppColors.brandRed,
          title: l10n.qrSignInRejectedTitle,
          message: l10n.qrSignInNothingSent,
          actionLabel: l10n.deviceTransferDone,
          onAction: () => context.pop(),
        ),
        QrSignInApprovalFailed(:final failure) => TransferStatusView(
          icon: failure == DeviceTransferFailure.expired
              ? Icons.timer_off_outlined
              : Icons.error_outline,
          iconColor: AppColors.brandRed,
          title: transferFailureTitle(l10n, failure),
          message: transferFailureMessage(l10n, failure),
          actionLabel: l10n.deviceTransferDone,
          onAction: () => context.pop(),
        ),
      },
    );
  }
}

class _CompareBody extends StatelessWidget {
  const _CompareBody({
    required this.requester,
    required this.sas,
    required this.busy,
    required this.onApprove,
    required this.onReject,
  });

  final QrSignInRequester requester;
  final String sas;
  final bool busy;
  final VoidCallback onApprove;
  final VoidCallback onReject;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.screenH,
              0,
              AppSpacing.screenH,
              AppSpacing.section,
            ),
            children: [
              _RequesterCard(requester: requester),
              const SizedBox(height: AppSpacing.section),
              SasCodeCard(label: l10n.deviceTransferCodeOnThisPhone, code: sas),
              const SizedBox(height: AppSpacing.section),
              WarningZone(
                title: l10n.qrSignInWarningTitle,
                message: l10n.qrSignInWarning,
              ),
            ],
          ),
        ),
        SheetActionButtons(
          onCancel: onReject,
          onConfirm: onApprove,
          cancelLabel: l10n.deviceTransferReject,
          confirmLabel: l10n.deviceTransferApprove,
          confirmColor: AppColors.positiveAccent,
          busy: busy,
          equalActions: true,
        ),
      ],
    );
  }
}

class _RequesterCard extends StatelessWidget {
  const _RequesterCard({required this.requester});

  final QrSignInRequester requester;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;
    final createdAt = requester.createdAt;
    final rows = [
      (l10n.qrSignInBrowser, requester.browser),
      (l10n.qrSignInSystem, requester.os),
      (l10n.qrSignInNetwork, requester.location),
      (
        l10n.qrSignInTime,
        createdAt == null
            ? null
            : DateFormat.yMMMd(Localizations.localeOf(context).toString())
                  .add_Hm()
                  .format(createdAt.toLocal()),
      ),
    ];
    return Container(
      decoration: BoxDecoration(
        color: AppColors.cardFill(brightness),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.cardBorder(brightness)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (index, (label, value)) in rows.indexed) ...[
            if (index > 0)
              Divider(
                height: 1,
                thickness: 1,
                color: AppColors.cardBorder(brightness),
              ),
            EntryFieldRow(
              icon: Icons.info_outline,
              // The backend reports unrecognized browsers and systems as
              // "Unknown"; show the localized word instead.
              value: value == null || value == 'Unknown'
                  ? l10n.qrSignInUnknown
                  : value,
              isMasked: false,
              revealed: true,
              onToggleReveal: null,
              onCopy: null,
            ).labeled(label),
          ],
        ],
      ),
    );
  }
}
