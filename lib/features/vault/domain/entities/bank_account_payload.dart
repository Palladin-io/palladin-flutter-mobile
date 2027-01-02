import 'custom_field.dart';

/// Bank account number (ISO 13616). Stored upper case without spaces, shown in
/// groups of four.
abstract final class Iban {
  static String normalize(String raw) =>
      raw.replaceAll(RegExp(r'\s'), '').toUpperCase();

  static String format(String raw) => normalize(
    raw,
  ).replaceAllMapped(RegExp('.{4}(?=.)'), (group) => '${group[0]} ');

  /// Structure and MOD 97-10 checksum of a [normalize]d number.
  static bool isValid(String iban) {
    if (iban.length < 15 ||
        iban.length > 34 ||
        !RegExp(r'^[A-Z]{2}[0-9]{2}[A-Z0-9]+$').hasMatch(iban)) {
      return false;
    }
    var rest = 0;
    for (final unit in (iban.substring(4) + iban.substring(0, 4)).codeUnits) {
      final value = int.parse(String.fromCharCode(unit), radix: 36);
      rest = (rest * (value < 10 ? 10 : 100) + value) % 97;
    }
    return rest == 1;
  }
}

/// Bank identifier (ISO 9362, also called SWIFT code).
abstract final class Bic {
  static String normalize(String raw) => Iban.normalize(raw);

  static bool isValid(String bic) =>
      RegExp(r'^[A-Z0-9]{4}[A-Z]{2}[A-Z0-9]{2}([A-Z0-9]{3})?$').hasMatch(bic);
}

/// Plaintext payload for a bank account Entry. Lives only in memory.
class BankAccountPayload {
  const BankAccountPayload({
    required this.iban,
    this.accountHolder,
    this.bankName,
    this.bic,
    this.notes,
    this.fields = const [],
  });

  final String iban;
  final String? accountHolder;
  final String? bankName;
  final String? bic;
  final String? notes;
  final List<CustomField> fields;

  Map<String, dynamic> toJson() => {
    'v': 2,
    'type': 'BANK_ACCOUNT',
    'iban': iban,
    if (accountHolder != null) 'accountHolder': accountHolder,
    if (bankName != null) 'bankName': bankName,
    if (bic != null) 'bic': bic,
    if (notes != null) 'notes': notes,
    if (fields.isNotEmpty) 'fields': CustomField.listToJson(fields),
  };
}
