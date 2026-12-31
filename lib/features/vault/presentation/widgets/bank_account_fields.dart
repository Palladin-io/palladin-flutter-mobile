import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../l10n/generated/app_localizations.dart';
import '../../../onboarding/presentation/widgets/onboarding_text_field.dart';
import '../../domain/entities/bank_account_payload.dart';

/// One filled-in field of a bank account, as shown and as copied.
typedef BankAccountValue = ({
  String label,
  IconData icon,
  String shown,
  String copied,
});

/// The filled-in fields of a decrypted bank account. The IBAN is shown in
/// groups of four and copied without spaces.
List<BankAccountValue> bankAccountValues(
  AppLocalizations l10n,
  Map<String, dynamic> payload,
) {
  final iban = payload['iban'];
  return [
    if (iban is String && iban.isNotEmpty)
      (
        label: l10n.entryIbanLabel,
        icon: Icons.account_balance,
        shown: Iban.format(iban),
        copied: Iban.normalize(iban),
      ),
    for (final (key, label, icon) in [
      ('accountHolder', l10n.entryAccountHolderLabel, Icons.person),
      ('bankName', l10n.entryBankNameLabel, Icons.account_balance),
      ('bic', l10n.entryBicLabel, Icons.tag),
    ])
      if (payload[key] case final String value when value.isNotEmpty)
        (label: label, icon: icon, shown: value, copied: value),
  ];
}

/// Text controllers of the bank account fields on the Add and Edit forms.
class BankAccountControllers {
  final iban = TextEditingController();
  final accountHolder = TextEditingController();
  final bankName = TextEditingController();
  final bic = TextEditingController();

  List<TextEditingController> get _all => [iban, accountHolder, bankName, bic];

  void load(Map<String, dynamic> payload) {
    iban.text = Iban.format((payload['iban'] as String?) ?? '');
    accountHolder.text = (payload['accountHolder'] as String?) ?? '';
    bankName.text = (payload['bankName'] as String?) ?? '';
    bic.text = (payload['bic'] as String?) ?? '';
  }

  void clear() {
    for (final controller in _all) {
      controller.clear();
    }
  }

  void dispose() {
    clear();
    for (final controller in _all) {
      controller.dispose();
    }
  }
}

/// Bank account inputs shared by the Add and Edit forms.
class BankAccountFormFields extends StatelessWidget {
  const BankAccountFormFields({
    super.key,
    required this.controllers,
    required this.onChanged,
  });

  final BankAccountControllers controllers;
  final VoidCallback onChanged;

  // The shared core accepts at most 256 characters in these fields.
  static final _nameLimit = [LengthLimitingTextInputFormatter(256)];

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final iban = Iban.normalize(controllers.iban.text);
    final bic = Bic.normalize(controllers.bic.text);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _field(
          label: l10n.entryIbanLabel,
          controller: controllers.iban,
          capitalization: TextCapitalization.characters,
          formatters: const [IbanInputFormatter()],
          error: iban.isEmpty || Iban.isValid(iban)
              ? null
              : l10n.entryIbanInvalid,
        ),
        const SizedBox(height: AppSpacing.fieldGap),
        _field(
          label: l10n.entryAccountHolderLabel,
          controller: controllers.accountHolder,
          capitalization: TextCapitalization.words,
          formatters: _nameLimit,
        ),
        const SizedBox(height: AppSpacing.fieldGap),
        _field(
          label: l10n.entryBankNameLabel,
          controller: controllers.bankName,
          capitalization: TextCapitalization.words,
          formatters: _nameLimit,
        ),
        const SizedBox(height: AppSpacing.fieldGap),
        _field(
          label: l10n.entryBicLabel,
          controller: controllers.bic,
          capitalization: TextCapitalization.characters,
          error: bic.isEmpty || Bic.isValid(bic) ? null : l10n.entryBicInvalid,
        ),
      ],
    );
  }

  Widget _field({
    required String label,
    required TextEditingController controller,
    required TextCapitalization capitalization,
    List<TextInputFormatter>? formatters,
    String? error,
  }) => OnboardingTextField(
    label: label,
    controller: controller,
    textCapitalization: capitalization,
    textInputAction: TextInputAction.next,
    inputFormatters: formatters,
    onChanged: (_) => onChanged(),
    borderColor: error != null ? AppColors.brandRed : null,
    focusBorderColor: error != null ? AppColors.brandRed : null,
    feedbackChild: Text(
      error ?? '',
      style: const TextStyle(color: AppColors.brandRed, fontSize: 11),
    ),
    feedbackVisible: error != null,
    feedbackReserveSpace: false,
  );
}

/// Shows a typed or pasted IBAN upper case in groups of four, keeping the
/// cursor after the same character.
class IbanInputFormatter extends TextInputFormatter {
  const IbanInputFormatter();

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    final text = Iban.format(newValue.text);
    final cursor = newValue.selection.extentOffset;
    if (cursor < 0) return TextEditingValue(text: text);
    final before = Iban.normalize(newValue.text.substring(0, cursor)).length;
    // One space precedes every full group left of the cursor.
    final offset = before == 0 ? 0 : before + (before - 1) ~/ 4;
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: offset.clamp(0, text.length)),
    );
  }
}
