import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/widgets/app_sheet_frame.dart';
import '../../../../core/widgets/sheet_action_buttons.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../cubit/grant_approval_cubit.dart';
import 'approval_format.dart';

/// No-secret bottom sheet for denying a pending grant.
class DenyGrantSheet extends StatelessWidget {
  const DenyGrantSheet({super.key, required this.grant});

  final PendingGrant grant;

  static Future<bool?> show(BuildContext context, PendingGrant grant) {
    return showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      builder: (_) => BlocProvider<GrantApprovalCubit>(
        create: (_) => getIt<GrantApprovalCubit>(param1: grant),
        child: DenyGrantSheet(grant: grant),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _DenySheetBody(grant: grant);
}

class _DenySheetBody extends StatefulWidget {
  const _DenySheetBody({required this.grant});

  final PendingGrant grant;

  @override
  State<_DenySheetBody> createState() => _DenySheetBodyState();
}

class _DenySheetBodyState extends State<_DenySheetBody> {
  void _onDeny() => context.read<GrantApprovalCubit>().deny();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final brightness = Theme.of(context).brightness;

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
        return AppSheetFrame(
          title: l10n.approvalDenyTitle(
            pendingAgentDisplayName(l10n, widget.grant),
          ),
          body: Text(
            l10n.approvalDenyText,
            style: TextStyle(
              color: AppColors.onSurfaceMuted(brightness),
              fontSize: 12,
              height: 1.45,
            ),
          ),
          footer: SheetActionButtons(
            onCancel: () => Navigator.of(context).pop(),
            onConfirm: _onDeny,
            confirmLabel: state.isSubmitting
                ? l10n.approvalDenying
                : l10n.approvalDeny,
            confirmColor: AppColors.brandRed,
            busy: state.isSubmitting,
          ),
        );
      },
    );
  }
}
