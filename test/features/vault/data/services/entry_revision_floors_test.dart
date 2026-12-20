import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/vault/data/services/entry_revision_floors.dart';
import 'package:mobile_palladin/features/vault/data/services/member_sync_cache.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late Directory directory;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('floors');
    addTearDown(() => directory.delete(recursive: true));
  });

  SqliteEntryRevisionFloors open({
    String origin = 'https://api.palladin.io',
    String? account = 'member',
  }) => SqliteEntryRevisionFloors(
    apiBaseUrl: origin,
    accountId: () async => account,
    databaseLoader: () => SqliteEntryRevisionFloors.openAt(
      '${directory.path}/floors.db',
      factory: databaseFactoryFfi,
    ),
  );

  test('a floor survives a restart and is never lowered', () async {
    final floors = open();
    expect(await floors.floorOf('vault', 'entry'), isNull);
    await floors.raise('vault', {'entry': '7', 'key': '12'});
    await floors.raise('vault', {'entry': '3', 'key': '13'});

    final restarted = open();
    expect(await restarted.floorOf('vault', 'entry'), BigInt.from(7));
    expect(await restarted.floorOf('vault', 'key'), BigInt.from(13));
    expect(await restarted.floorOf('other', 'entry'), isNull);
  });

  test('it belongs to one account at one Palladin origin', () async {
    await open().raise('vault', {'entry': '7'});
    expect(await open(account: 'other').floorOf('vault', 'entry'), isNull);
    expect(
      await open(
        origin: 'https://api.stage.palladin.io/',
      ).floorOf('vault', 'entry'),
      isNull,
    );
    expect(
      await open(
        origin: 'https://api.palladin.io/api',
      ).floorOf('vault', 'entry'),
      BigInt.from(7),
    );
  });

  test('without an account every check fails and nothing is written', () async {
    await open().raise('vault', {'entry': '7'});
    for (final account in [null, '']) {
      final unknown = open(account: account);
      await expectLater(
        unknown.raise('vault', {'entry': '9'}),
        throwsStateError,
      );
      await expectLater(unknown.floorOf('vault', 'entry'), throwsStateError);
    }
    expect(await open().floorOf('vault', 'entry'), BigInt.from(7));
  });

  test('deleting the account data at sign-out keeps it', () async {
    final floors = open();
    await floors.raise('vault', {'entry': '7'});
    final cache = SqliteMemberSyncCache(
      databaseLoader: () => SqliteMemberSyncCache.openAt(
        '${directory.path}/cache.db',
        factory: databaseFactoryFfi,
      ),
    );
    await cache.clearQuarantinedProfile(await cache.quarantineProfile());
    expect(await open().floorOf('vault', 'entry'), BigInt.from(7));
  });

  test('revoked MCP grants persist per account and survive sign-out', () async {
    await open().addRevoked('vault', 'server', 'grant');
    await open().addRevoked('vault', 'server', 'grant');
    expect(await open().revokedOn('vault', 'server'), {'grant'});
    expect(await open(account: 'other').revokedOn('vault', 'server'), isEmpty);
    await expectLater(
      open(account: null).revokedOn('vault', 'server'),
      throwsStateError,
    );
    await open().removeRevoked('vault', 'server', 'grant');
    expect(await open().revokedOn('vault', 'server'), isEmpty);
  });
}
