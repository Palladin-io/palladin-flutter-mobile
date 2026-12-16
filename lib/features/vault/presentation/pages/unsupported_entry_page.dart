import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../../../../core/di/injection.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/widgets/action_zone.dart';
import '../../../../core/widgets/app_bar_title.dart';
import '../../../../core/widgets/app_empty_state.dart';
import '../../../../core/widgets/app_screen.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../domain/entities/entry_entity.dart';
import '../cubit/edit_entry_cubit.dart';
import '../widgets/confirm_entry_delete.dart';
import '../widgets/entry_form_utils.dart';
import '../widgets/entry_list_icon.dart';
import 'entry_detail_page.dart';

/// Detail of an Entry whose type this app version does not know. Its secret is
/// never opened, so unknown fields cannot be lost by an edit, copy or share.
class UnsupportedEntryPage extends StatelessWidget {
  const UnsupportedEntryPage({super.key, required this.entry});

  final EntryEntity entry;

  @override
  Widget build(BuildContext context) => BlocProvider<EditEntryCubit>(
    create: (_) => getIt<EditEntryCubit>(),
    child: _UnsupportedEntryView(entry: entry),
  );
}

class _UnsupportedEntryView extends StatelessWidget {
  const _UnsupportedEntryView({required this.entry});

  final EntryEntity entry;

  Future<void> _delete(BuildContext context) async {
    final cubit = context.read<EditEntryCubit>();
    if (!await confirmEntryDelete(context)) return;
    await cubit.deleteEntry(vaultId: entry.vaultId, entryId: entry.id);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return AppScreen.appBar(
      appBar: AppBar(
        backgroundColor: AppColors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: AppColors.transparent,
        centerTitle: false,
        titleSpacing: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, size: 18),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Row(
          children: [
            EntryListIcon(entry: entry, size: 28),
            const SizedBox(width: AppSpacing.innerGap),
            Expanded(child: AppBarTitle(title: entry.label)),
          ],
        ),
      ),
      body: BlocConsumer<EditEntryCubit, EditEntryState>(
        listener: (context, state) {
          if (state is EditEntryDeleted) {
            Navigator.of(context).pop(EntryDetailDeleted(state.entryId));
          } else if (state is EditEntryError) {
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: Text(EntryFormUtils.errorMessage(l10n, state.kind)),
                ),
              );
          }
        },
        builder: (context, state) => Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.screenH,
            0,
            AppSpacing.screenH,
            AppSpacing.section,
          ),
          child: Column(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  child: AppEmptyState(
                    icon: Icons.help_outline,
                    title: l10n.entryTypeUnsupported,
                    hint: l10n.entryUnsupportedUpdate,
                  ),
                ),
              ),
              CompactDangerZone(
                title: l10n.entryDangerZone,
                heading: l10n.entryDeleteAction,
                onPressed: state is EditEntryLoading
                    ? null
                    : () => _delete(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
