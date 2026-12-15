import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/vault/domain/entities/entry_entity.dart';
import 'package:mobile_palladin/features/vault/domain/entities/member_index_entry.dart';
import 'package:mobile_palladin/features/vault/domain/entities/vault_entity.dart';
import 'package:mobile_palladin/features/vault/presentation/cubit/global_entries_cubit.dart';

void main() {
  final vault = VaultEntity(
    id: 'vault',
    name: 'Vault',
    grantMode: GrantMode.granular,
    createdAt: DateTime.utc(2026),
    updatedAt: DateTime.utc(2026),
    entryCount: 2,
    activeGrantCount: 0,
    memberCount: 1,
  );
  GlobalEntryRow row(String label, int type) => GlobalEntryRow(
    vault: vault,
    entry: MemberIndexEntry(
      entryId: label,
      entryType: type,
      memberLabel: label,
      searchFields: [label],
      revision: '1',
      state: MemberEntryState.active,
    ),
  );

  test('an unknown wire type stays listed and marked unsupported', () {
    expect(() => EntryTypeExtension.fromWire(99), throwsFormatException);
    final entry = row('Company VPN', 99).toEntryEntity();
    expect(entry.unsupportedType, isTrue);
    expect(entry.label, 'Company VPN');
    expect(row('GitHub', 4).toEntryEntity().type, EntryType.passkey);
    expect(row('GitHub', 4).toEntryEntity().unsupportedType, isFalse);
  });

  test('the type filter keeps passkeys only', () {
    final state = GlobalEntriesState(
      rows: [row('VPN', 99), row('Key', 0), row('GitHub', 4)],
    );
    expect(
      state
          .filter(types: {EntryType.passkey.toWire()})
          .map((row) => row.entry.memberLabel),
      ['GitHub'],
    );
    expect(state.filter(), hasLength(3));
  });
}
