import 'package:flutter/material.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/app_record_list.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../vault/domain/entities/entry_entity.dart';
import '../../vault/presentation/widgets/entries_list_view.dart';
import '../../vault/presentation/widgets/entry_list_card.dart';

/// Android: passkeys matching one sign-in request, on the same list as
/// `AutoFillRequestPage`. One tap on an unlocked session signs in.
class PasskeyPickerPage extends StatefulWidget {
  const PasskeyPickerPage({
    super.key,
    required this.passkeys,
    required this.onSelect,
  });

  final List<EntryEntity> passkeys;
  final ValueChanged<EntryEntity> onSelect;

  @override
  State<PasskeyPickerPage> createState() => _PasskeyPickerPageState();
}

class _PasskeyPickerPageState extends State<PasskeyPickerPage> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return EntriesListView(
      title: l10n.passkeySignInTitle,
      count: widget.passkeys.length,
      search: _search,
      onSearchChanged: (_) {},
      showSearch: false,
      actions: [
        IconButton(
          tooltip: l10n.vaultCancel,
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ],
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.screenH,
            0,
            AppSpacing.screenH,
            AppSpacing.section,
          ),
          sliver: AppRecordList(
            itemCount: widget.passkeys.length,
            itemBuilder: (_, index) {
              final entry = widget.passkeys[index];
              return EntryListCard.selection(
                compact: true,
                key: ValueKey((entry.vaultId, entry.id)),
                entry: entry,
                onSelect: () => widget.onSelect(entry),
              );
            },
          ),
        ),
      ],
    );
  }
}
