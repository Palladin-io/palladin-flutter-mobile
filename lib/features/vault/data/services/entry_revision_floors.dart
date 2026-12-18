import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

/// The highest Entry revision this device has opened, so a server that serves
/// an older revision later cannot get it sealed again.
abstract interface class EntryRevisionFloors {
  /// Throws [StateError] when the account is unknown, so no check can pass
  /// without a floor.
  Future<BigInt?> floorOf(String vaultId, String entryId);

  /// Raises the floor of each Entry to its revision; never lowers one.
  Future<void> raise(String vaultId, Map<String, String> revisions);
}

/// Floors per Palladin origin and account in their own database. A server can
/// force a sign-out, so they live outside the account data a sign-out deletes;
/// they hold only Entry ids and revision numbers.
final class SqliteEntryRevisionFloors implements EntryRevisionFloors {
  SqliteEntryRevisionFloors({
    required String apiBaseUrl,
    required this._accountId,
    Future<Database> Function()? databaseLoader,
  }) : _origin = Uri.parse(apiBaseUrl).origin,
       _databaseLoader = databaseLoader ?? _openDatabase;

  final String _origin;
  final Future<String?> Function() _accountId;
  final Future<Database> Function() _databaseLoader;
  Future<Database>? _database;

  static const _table = 'entry_revision_floors';

  static Future<Database> _openDatabase() async {
    final support = await getApplicationSupportDirectory();
    return openAt(p.join(support.path, 'entry_revision_floors.db'));
  }

  static Future<Database> openAt(String path, {DatabaseFactory? factory}) =>
      (factory ?? databaseFactory).openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, _) => db.execute('''
            CREATE TABLE $_table (
              origin TEXT NOT NULL,
              account_id TEXT NOT NULL,
              vault_id TEXT NOT NULL,
              entry_id TEXT NOT NULL,
              revision TEXT NOT NULL,
              PRIMARY KEY (origin, account_id, vault_id, entry_id)
            )
          '''),
        ),
      );

  Future<Database> get _db =>
      _database ??= _databaseLoader().catchError((Object error) {
        _database = null;
        throw error;
      });

  Future<String> _account() async {
    final account = await _accountId();
    if (account == null || account.isEmpty) {
      throw StateError('Revision floors need the signed-in account');
    }
    return account;
  }

  @override
  Future<BigInt?> floorOf(String vaultId, String entryId) async {
    final account = await _account();
    final rows = await (await _db).query(
      _table,
      columns: ['revision'],
      where: 'origin = ? AND account_id = ? AND vault_id = ? AND entry_id = ?',
      whereArgs: [_origin, account, vaultId, entryId],
      limit: 1,
    );
    return rows.isEmpty
        ? null
        : BigInt.parse(rows.single['revision']! as String);
  }

  @override
  Future<void> raise(String vaultId, Map<String, String> revisions) async {
    if (revisions.isEmpty) return;
    final account = await _account();
    await (await _db).transaction((transaction) async {
      for (final MapEntry(key: entryId, value: revision) in revisions.entries) {
        final key = [_origin, account, vaultId, entryId];
        final rows = await transaction.query(
          _table,
          columns: ['revision'],
          where:
              'origin = ? AND account_id = ? AND vault_id = ? AND entry_id = ?',
          whereArgs: key,
          limit: 1,
        );
        if (rows.isNotEmpty &&
            BigInt.parse(rows.single['revision']! as String) >=
                BigInt.parse(revision)) {
          continue;
        }
        await transaction.insert(_table, {
          'origin': _origin,
          'account_id': account,
          'vault_id': vaultId,
          'entry_id': entryId,
          'revision': revision,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
    });
  }
}
