import 'package:flutter/material.dart';

import '../../../../core/theme/app_spacing.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../domain/entities/entry_entity.dart';

/// Type chips revealed by the search field's `tune` toggle on Entry lists.
class EntryTypeFilter extends StatelessWidget {
  const EntryTypeFilter({
    super.key,
    required this.selected,
    required this.onSelected,
  });

  /// Null shows every type.
  final EntryType? selected;
  final ValueChanged<EntryType?> onSelected;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Wrap(
      spacing: AppSpacing.chipGap,
      runSpacing: AppSpacing.chipGap,
      children: [
        for (final option in <(EntryType?, String)>[
          (null, l10n.entryArchiveAllTypes),
          (EntryType.credential, l10n.entryFilterCredentials),
          (EntryType.passkey, l10n.entryFilterPasskeys),
          (EntryType.key, l10n.entryFilterKeys),
          (EntryType.script, l10n.entryFilterScripts),
          (EntryType.creditCard, l10n.entryFilterCreditCards),
          (EntryType.bankAccount, l10n.entryFilterBankAccounts),
        ])
          ChoiceChip(
            selected: selected == option.$1,
            label: Text(option.$2),
            onSelected: (_) => onSelected(option.$1),
          ),
      ],
    );
  }
}
