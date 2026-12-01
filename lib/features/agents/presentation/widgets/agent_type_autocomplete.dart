import 'package:flutter/material.dart';

import '../../../../core/widgets/app_autocomplete_field.dart';
import '../../../../l10n/generated/app_localizations.dart';
import 'agent_format.dart';

/// Agent type combobox over [AppAutocompleteField]: built-in types are
/// suggested by their localized name and free text is kept as a custom type.
/// Mirrors the web panel's `AgentTypeCombobox`.
class AgentTypeAutocomplete extends StatelessWidget {
  const AgentTypeAutocomplete({
    super.key,
    required this.initialType,
    required this.onChanged,
  });

  /// Wire value shown initially, by its localized name when built in.
  final String? initialType;

  /// Emits the wire value: a built-in type's value, or the typed text.
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final options = agentTypeOptions(l10n);
    final initial = initialType;
    return AppAutocompleteField<({String value, String label})>(
      label: l10n.agentTypeLabel,
      hintText: l10n.agentTypePlaceholder,
      initialText: initial == null
          ? ''
          : agentTypeLabel(l10n, initial) ?? initial,
      options: options,
      displayString: (option) => option.label,
      onSelected: (option) => onChanged(option.value),
      onTextChanged: (text) => onChanged(
        options.where((o) => o.label == text).firstOrNull?.value ?? text,
      ),
    );
  }
}
