import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/presentation/widgets/entry_list_icon.dart';

void main() {
  Future<void> pump(WidgetTester tester, String? icon, EntryType type) =>
      tester.pumpWidget(
        MaterialApp(
          home: EntryListIcon.reference(
            icon: icon,
            type: type,
            vaultId: 'vault',
            entryId: 'entry',
          ),
        ),
      );

  for (final (reference, type, expected) in [
    // MemberIndex reference, as every list, search and archive receives it.
    ('builtin:cloud', EntryType.credential, Icons.cloud),
    ('builtin:terminal', EntryType.key, Icons.terminal),
    // Decrypted MemberSecret reference, as Details receives it.
    ('cloud', EntryType.credential, Icons.cloud),
    (null, EntryType.credential, Icons.lock),
    (null, EntryType.key, Icons.vpn_key),
    ('builtin:retired-glyph', EntryType.script, Icons.terminal),
  ]) {
    testWidgets('$reference on a ${type.name} shows $expected', (tester) async {
      await pump(tester, reference, type);
      expect(find.byIcon(expected), findsOneWidget);
    });
  }
}
