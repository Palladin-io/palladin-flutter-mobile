import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/core/utils/supplied_text.dart';

void main() {
  test('bidi controls are removed and the text is isolated', () {
    // "linear.app" written backwards behind a right-to-left override.
    const spoof = 'run\u202Eppa.raenil\u202C\u2066x\u2069\u200F';
    expect(isolatedSuppliedText(spoof), '\u2068runppa.raenilx\u2069');
    expect(isolatedSuppliedText('PostHog'), '\u2068PostHog\u2069');
  });
}
