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

/// MCP grants this device revoked whose own state key rotation is not
/// committed yet; no reseal on this device includes them.
abstract interface class RevokedMcpGrants {
  /// Throws [StateError] when the account is unknown.
  Future<Set<String>> revokedOn(String vaultId, String entryId);
  Future<void> addRevoked(String vaultId, String entryId, String grantId);
  Future<void> removeRevoked(String vaultId, String entryId, String grantId);

  /// Servers with a revoke whose rotation is not committed yet.
  Future<List<(String, String)>> pendingServers();
}

/// Floors per Palladin origin and account in their own database. A server can
/// force a sign-out, so they live outside the account data a sign-out deletes;
/// they hold only Entry ids and revision numbers.
final class SqliteEntryRevisionFloors
    implements EntryRevisionFloors, RevokedMcpGrants {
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
  static const _revokedTable = 'revoked_mcp_grants';

  static Future<void> _createRevoked(DatabaseExecutor db) => db.execute('''
    CREATE TABLE $_revokedTable (
      origin TEXT NOT NULL,
      account_id TEXT NOT NULL,
      vault_id TEXT NOT NULL,
      entry_id TEXT NOT NULL,
      grant_id TEXT NOT NULL,
      PRIMARY KEY (origin, account_id, vault_id, entry_id, grant_id)
    )
  ''');

  static Future<Database> _openDatabase() async {
    final support = await getApplicationSupportDirectory();
    return openAt(p.join(support.path, 'entry_revision_floors.db'));
  }

  static Future<Database> openAt(String path, {DatabaseFactory? factory}) =>
      (factory ?? databaseFactory).openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 2,
          onUpgrade: (db, oldVersion, _) async {
            if (oldVersion < 2) await _createRevoked(db);
          },
          onCreate: (db, _) async {
            await _createRevoked(db);
            await db.execute('''
            CREATE TABLE $_table (
              origin TEXT NOT NULL,
              account_id TEXT NOT NULL,
              vault_id TEXT NOT NULL,
              entry_id TEXT NOT NULL,
              revision TEXT NOT NULL,
              PRIMARY KEY (origin, account_id, vault_id, entry_id)
            )
          ''');
          },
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
  Future<Set<String>> revokedOn(String vaultId, String entryId) async {
    final account = await _account();
    final rows = await (await _db).query(
      _revokedTable,
      columns: ['grant_id'],
      where: 'origin = ? AND account_id = ? AND vault_id = ? AND entry_id = ?',
      whereArgs: [_origin, account, vaultId, entryId],
    );
    return {for (final row in rows) row['grant_id']! as String};
  }

  @override
  Future<List<(String, String)>> pendingServers() async {
    final account = await _account();
    final rows = await (await _db).query(
      _revokedTable,
      columns: ['vault_id', 'entry_id'],
      distinct: true,
      where: 'origin = ? AND account_id = ?',
      whereArgs: [_origin, account],
    );
    return [
      for (final row in rows)
        (row['vault_id']! as String, row['entry_id']! as String),
    ];
  }

  @override
  Future<void> addRevoked(
    String vaultId,
    String entryId,
    String grantId,
  ) async {
    final account = await _account();
    await (await _db).insert(_revokedTable, {
      'origin': _origin,
      'account_id': account,
      'vault_id': vaultId,
      'entry_id': entryId,
      'grant_id': grantId,
    }, conflictAlgorithm: ConflictAlgorithm.ignore);
  }

  @override
  Future<void> removeRevoked(
    String vaultId,
    String entryId,
    String grantId,
  ) async {
    final account = await _account();
    await (await _db).delete(
      _revokedTable,
      where:
          'origin = ? AND account_id = ? AND vault_id = ? AND entry_id = ? '
          'AND grant_id = ?',
      whereArgs: [_origin, account, vaultId, entryId, grantId],
    );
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
