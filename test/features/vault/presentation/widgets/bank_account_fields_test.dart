import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/vault/presentation/widgets/bank_account_fields.dart';

void main() {
  // The bar marks the cursor.
  TextEditingValue value(String marked) => TextEditingValue(
    text: marked.replaceFirst('|', ''),
    selection: TextSelection.collapsed(offset: marked.indexOf('|')),
  );

  for (final (typed, shown) in [
    ('pl61|', 'PL61|'),
    ('PL611|', 'PL61 1|'),
    ('PL61 10|90 1014', 'PL61 10|90 1014'),
    ('PL61 1x|090 1014', 'PL61 1X|09 0101 4'),
    ('|PL61', '|PL61'),
  ]) {
    test('typing "$typed" shows "$shown"', () {
      expect(
        const IbanInputFormatter().formatEditUpdate(
          TextEditingValue.empty,
          value(typed),
        ),
        value(shown),
      );
    });
  }
}
