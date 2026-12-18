import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_palladin/features/vault/data/services/member_sync_cache.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late String path;

  setUpAll(sqfliteFfiInit);

  setUp(() async {
    final directory = await Directory.systemTemp.createTemp('floors');
    addTearDown(() => directory.delete(recursive: true));
    path = '${directory.path}/db';
  });

  Future<SqliteMemberSyncCache> open() async => SqliteMemberSyncCache(
    databaseLoader: () =>
        SqliteMemberSyncCache.openAt(path, factory: databaseFactoryFfi),
  );

  test('a floor survives a restart and is never lowered', () async {
    final cache = await open();
    expect(await cache.floorOf('vault', 'entry'), isNull);
    await cache.raise('vault', {'entry': '7', 'key': '12'});
    await cache.raise('vault', {'entry': '3', 'key': '13'});

    final restarted = await open();
    expect(await restarted.floorOf('vault', 'entry'), BigInt.from(7));
    expect(await restarted.floorOf('vault', 'key'), BigInt.from(13));
    expect(await restarted.floorOf('other', 'entry'), isNull);
  });

  test('a new snapshot or a cleared Vault keeps it', () async {
    final cache = await open();
    await cache.raise('vault', {'entry': '7'});
    await cache.beginSnapshot('vault', invalidateActive: true);
    await cache.clearVault('vault');
    expect(await cache.floorOf('vault', 'entry'), BigInt.from(7));
  });

  test("only the account's local data takes it along", () async {
    final cache = await open();
    await cache.raise('vault', {'entry': '7'});
    await cache.clearQuarantinedProfile(await cache.quarantineProfile());
    expect(await cache.floorOf('vault', 'entry'), isNull);
  });

  test('a read-only cache never writes one', () async {
    final cache = SqliteMemberSyncCache(
      databaseLoader: () =>
          SqliteMemberSyncCache.openAt(path, factory: databaseFactoryFfi),
      readOnly: true,
    );
    await cache.raise('vault', {'entry': '7'});
    expect(await cache.floorOf('vault', 'entry'), isNull);
  });
}
