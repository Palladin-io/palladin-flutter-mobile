import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/sheet_action_buttons.dart';
import '../../../../core/widgets/app_sheet_frame.dart';
import '../../../../core/widgets/app_toggle.dart';
import '../../../../core/widgets/info_zone.dart';
import '../../../../core/widgets/warning_zone.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../auth/presentation/bloc/auth_bloc.dart';
import '../../data/export/export_models.dart';
import '../../domain/entities/entry_entity.dart';
import '../../domain/entities/member_index_entry.dart';
import '../cubit/export_cubit.dart';

/// Bottom sheet that exports a vault to a plaintext CSV/JSON file.
///
/// Flow: pick a format → read the plaintext-secrets warning → confirm →
/// the [ExportCubit] reveals + serializes + shares. Resolves to `true`
/// when the export reached the share sheet.
class ExportSheet extends StatelessWidget {
  const ExportSheet({
    super.key,
    required this.vaultId,
    required this.vaultName,
    this.scope = const [],
  });

  final String vaultId;
  final String vaultName;


  /// Type and lifecycle of every Entry, to count what the chosen format and
  /// scope leave out. Metadata only.
  final List<(EntryType, MemberEntryState)> scope;

  static Future<bool?> show(
    BuildContext context, {
    required String vaultId,
    required String vaultName,
    List<(EntryType, MemberEntryState)> scope = const [],
  }) {
    return showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      useRootNavigator: true,
      builder: (_) => ExportSheet(
        vaultId: vaultId,
        vaultName: vaultName,
        scope: scope,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return BlocProvider<ExportCubit>(
      create: (_) => getIt<ExportCubit>(),
      child: _ExportSheetView(
        vaultId: vaultId,
        vaultName: vaultName,
        scope: scope,
      ),
    );
  }
}

class _ExportSheetView extends StatefulWidget {
  const _ExportSheetView({
    required this.vaultId,
    required this.vaultName,
    required this.scope,
  });

  final String vaultId;
  final String vaultName;
  final List<(EntryType, MemberEntryState)> scope;

  @override
  State<_ExportSheetView> createState() => _ExportSheetViewState();
}

class _ExportSheetViewState extends State<_ExportSheetView> {
  ExportFormat _format = ExportFormat.csv;
  bool _includeArchived = false;
  bool _includeDeleted = false;
  bool _includeHistory = false;

  Iterable<EntryType> get _scopedTypes => widget.scope
      .where(
        (entry) => switch (entry.$2) {
          MemberEntryState.active => true,
          MemberEntryState.archived => _includeArchived,
          MemberEntryState.deleted => _includeDeleted,
          MemberEntryState.unknown => false,
        },
      )
      .map((entry) => entry.$1);

  int get _passkeyCount =>
      _scopedTypes.where((type) => type == EntryType.passkey).length;

  /// Entries CXF cannot carry: everything but logins and passkeys.
  int get _otherCount => _scopedTypes
      .where((type) => type != EntryType.passkey && type != EntryType.credential)
      .length;

  Rect? _shareOrigin() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  Future<void> _confirm() async {
    final auth = context.read<AuthBloc>().state;
    final l10n = AppLocalizations.of(context)!;
    if (auth is! AuthAuthenticated ||
        auth.isVaultLocked ||
        auth.privateKey == null) {
      _snack(l10n.exportErrorCrypto);
      return;
    }
    final origin = _shareOrigin();
    await context.read<ExportCubit>().export(
      vaultId: widget.vaultId,
      vaultName: widget.vaultName,
      options: ExportOptions(
        format: _format,
        includeArchived: _includeArchived,
        includeDeleted: _includeDeleted,
        includeHistory: _includeHistory,
      ),
      privateKey: auth.privateKey!,
      sharePositionOrigin: origin,
    );
  }

  void _snack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;

    return BlocListener<ExportCubit, ExportState>(
      listener: (context, state) {
        if (state is ExportSuccess) {
          Navigator.of(context).pop(true);
          _snack(
            [
              l10n.exportSuccess(state.entryCount),
              if (state.format == ExportFormat.csv && state.passkeyCount > 0)
                l10n.exportPasskeysOmitted(state.passkeyCount),
              if (state.unsupportedCount > 0)
                state.format == ExportFormat.cxf
                    ? l10n.exportCxfOmitted(state.unsupportedCount)
                    : l10n.exportUnsupportedSkipped(state.unsupportedCount),
            ].join('. '),
          );
        } else if (state is ExportFailure) {
          _snack(
            state.unsupportedCount > 0
                ? l10n.exportUnsupportedSkipped(state.unsupportedCount)
                : _errorMessage(l10n, state.reason),
          );
        }
      },
      child: BlocBuilder<ExportCubit, ExportState>(
        builder: (context, state) {
          final busy = state is ExportInProgress;
          return AppSheetFrame(
            title: l10n.exportTitle,
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _FormatOption(
                  label: l10n.exportFormatCsv,
                  hint: l10n.exportCsvHint,
                  selected: _format == ExportFormat.csv,
                  onTap: busy
                      ? null
                      : () => setState(() => _format = ExportFormat.csv),
                ),
                const SizedBox(height: AppSpacing.cardGap),
                _FormatOption(
                  label: l10n.exportFormatJson,
                  hint: l10n.exportJsonHint,
                  selected: _format == ExportFormat.json,
                  onTap: busy
                      ? null
                      : () => setState(() => _format = ExportFormat.json),
                ),
                const SizedBox(height: AppSpacing.cardGap),
                _FormatOption(
                  label: l10n.exportFormatCxf,
                  hint: l10n.exportCxfHint,
                  selected: _format == ExportFormat.cxf,
                  onTap: busy
                      ? null
                      : () => setState(() => _format = ExportFormat.cxf),
                ),
                if (_format == ExportFormat.csv && _passkeyCount > 0) ...[
                  const SizedBox(height: AppSpacing.cardGap),
                  InfoZone(
                    heading: l10n.exportPasskeysOmitted(_passkeyCount),
                  ),
                ],
                if (_format == ExportFormat.cxf && _otherCount > 0) ...[
                  const SizedBox(height: AppSpacing.cardGap),
                  InfoZone(heading: l10n.exportCxfOmitted(_otherCount)),
                ],
                const SizedBox(height: AppSpacing.section),
                _ScopeOption(
                  label: l10n.exportIncludeArchived,
                  value: _includeArchived,
                  onChanged: busy
                      ? null
                      : (value) => setState(() => _includeArchived = value),
                ),
                const SizedBox(height: AppSpacing.innerGap),
                _ScopeOption(
                  label: l10n.exportIncludeDeleted,
                  value: _includeDeleted,
                  onChanged: busy
                      ? null
                      : (value) => setState(() => _includeDeleted = value),
                ),
                const SizedBox(height: AppSpacing.innerGap),
                _ScopeOption(
                  label: l10n.exportIncludeHistory,
                  value: _includeHistory,
                  onChanged: busy
                      ? null
                      : (value) => setState(() => _includeHistory = value),
                ),
                const SizedBox(height: AppSpacing.section),
                WarningZone(
                  title: l10n.exportWarningTitle,
                  message:
                      '${l10n.exportWarningBody}\n\n${l10n.exportDeletionDisclosure}',
                ),
              ],
            ),
            footer: SheetActionButtons(
              onCancel: () {
                context.read<ExportCubit>().cancel();
                Navigator.of(context).pop(false);
              },
              onConfirm: busy ? null : _confirm,
              confirmLabel: l10n.exportConfirm,
              confirmColor: AppColors.brandRed,
              busy: busy,
            ),
          );
        },
      ),
    );
  }

  String _errorMessage(AppLocalizations l10n, ExportErrorKind reason) =>
      switch (reason) {
        ExportErrorKind.empty => l10n.exportEmpty,
        ExportErrorKind.locked ||
        ExportErrorKind.cancelled => l10n.exportErrorCrypto,
        ExportErrorKind.network => l10n.exportErrorNetwork,
        ExportErrorKind.tooLarge => l10n.exportErrorTooLarge,
        ExportErrorKind.corrupt ||
        ExportErrorKind.staging => l10n.exportErrorUnknown,
      };
}

class _ScopeOption extends StatelessWidget {
  const _ScopeOption({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: Text(label)),
      AppToggle(value: value, onChanged: onChanged),
    ],
  );
}

class _FormatOption extends StatelessWidget {
  const _FormatOption({
    required this.label,
    required this.hint,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String hint;
  final bool selected;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.cardPadding),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          color: selected
              ? AppColors.brandRed.withValues(alpha: 0.08)
              : AppColors.cardFill(brightness),
          border: Border.all(
            color: selected
                ? AppColors.brandRed
                : AppColors.cardBorder(brightness),
          ),
        ),
        child: Row(
          children: [
            Icon(
              selected
                  ? Icons.radio_button_checked
                  : Icons.radio_button_unchecked,
              size: 20,
              color: selected
                  ? AppColors.brandRed
                  : AppColors.onSurfaceSubtle(brightness),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    label,
                    style: TextStyle(
                      color: AppColors.onSurface(brightness),
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: AppSpacing.xxs),
                  Text(
                    hint,
                    style: TextStyle(
                      color: AppColors.onSurfaceMuted(brightness),
                      fontSize: 12,
                      height: 1.3,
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
