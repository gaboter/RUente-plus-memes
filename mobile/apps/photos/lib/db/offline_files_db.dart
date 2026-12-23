import "package:logging/logging.dart";
import "package:path/path.dart" show join;
import "package:path_provider/path_provider.dart";
import "package:photos/db/common/base.dart";
import "package:photos/db/offline_files_schema.dart";
import "package:sqlite_async/sqlite_async.dart";

class OfflineFilesDB with SqlDbBase {
  static final Logger _logger = Logger("OfflineFilesDB");

  static const _databaseName = "ente.offline_files.db";
  static const _maxSqlBindParamsPerQuery = 500;

  OfflineFilesDB._privateConstructor();

  static final OfflineFilesDB instance = OfflineFilesDB._privateConstructor();

  static const List<String> _migrationScripts = [
    createOfflineFileKeyMapTable,
    createImageTextTable,
  ];

  Future<SqliteDatabase>? _sqliteAsyncDBFuture;

  Future<SqliteDatabase> get asyncDB async {
    _sqliteAsyncDBFuture ??= _initSqliteAsyncDatabase();
    return _sqliteAsyncDBFuture!;
  }

  Future<SqliteDatabase> _initSqliteAsyncDatabase() async {
    final documentsDirectory = await getApplicationDocumentsDirectory();
    final String databaseDirectory = join(
      documentsDirectory.path,
      _databaseName,
    );
    _logger.info("Opening offline files DB at $databaseDirectory");
    final asyncDBConnection = SqliteDatabase(
      path: databaseDirectory,
      maxReaders: 2,
    );
    await migrate(asyncDBConnection, _migrationScripts);
    return asyncDBConnection;
  }

  Future<int> getOrCreateLocalIntId(String localId) async {
    final db = await asyncDB;
    final existing = await db.getAll(
      'SELECT $offlineFileKeyIntIdColumn FROM $offlineFileKeyMapTable WHERE $offlineFileKeyLocalIdColumn = ?',
      [localId],
    );
    if (existing.isNotEmpty) {
      return existing.first[offlineFileKeyIntIdColumn] as int;
    }
    await db.execute(
      'INSERT INTO $offlineFileKeyMapTable ($offlineFileKeyLocalIdColumn) VALUES (?)',
      [localId],
    );
    final inserted = await db.getAll(
      'SELECT $offlineFileKeyIntIdColumn FROM $offlineFileKeyMapTable WHERE $offlineFileKeyLocalIdColumn = ?',
      [localId],
    );
    return inserted.first[offlineFileKeyIntIdColumn] as int;
  }

  Future<String?> getLocalIdForIntId(int localIntId) async {
    final db = await asyncDB;
    final result = await db.getAll(
      'SELECT $offlineFileKeyLocalIdColumn FROM $offlineFileKeyMapTable WHERE $offlineFileKeyIntIdColumn = ?',
      [localIntId],
    );
    if (result.isEmpty) return null;
    return result.first[offlineFileKeyLocalIdColumn] as String?;
  }

  Future<Map<int, String>> getLocalIdsForIntIds(
    Iterable<int> localIntIds,
  ) async {
    final ids = localIntIds.toSet().toList();
    if (ids.isEmpty) return {};
    final db = await asyncDB;
    final mapping = <int, String>{};
    for (final chunk in _chunkSqlBindParams(ids)) {
      final inParam = List.filled(chunk.length, '?').join(',');
      final result = await db.getAll(
        'SELECT $offlineFileKeyIntIdColumn, $offlineFileKeyLocalIdColumn FROM $offlineFileKeyMapTable WHERE $offlineFileKeyIntIdColumn IN ($inParam)',
        chunk,
      );
      for (final row in result) {
        mapping[row[offlineFileKeyIntIdColumn] as int] =
            row[offlineFileKeyLocalIdColumn] as String;
      }
    }
    return mapping;
  }

  Future<Map<String, int>> getLocalIntIdsForLocalIds(
    Iterable<String> localIds,
  ) async {
    final ids = localIds.toSet().toList();
    if (ids.isEmpty) return {};
    final db = await asyncDB;
    final mapping = <String, int>{};
    for (final chunk in _chunkSqlBindParams(ids)) {
      final inParam = List.filled(chunk.length, '?').join(',');
      final result = await db.getAll(
        'SELECT $offlineFileKeyLocalIdColumn, $offlineFileKeyIntIdColumn FROM $offlineFileKeyMapTable WHERE $offlineFileKeyLocalIdColumn IN ($inParam)',
        chunk,
      );
      for (final row in result) {
        mapping[row[offlineFileKeyLocalIdColumn] as String] =
            row[offlineFileKeyIntIdColumn] as int;
      }
    }
    return mapping;
  }

  Future<Map<String, int>> ensureLocalIntIds(Iterable<String> localIds) async {
    final ids = localIds.toSet().toList();
    if (ids.isEmpty) return {};
    final existing = await getLocalIntIdsForLocalIds(ids);
    final missing = ids.where((id) => !existing.containsKey(id)).toList();
    if (missing.isNotEmpty) {
      final db = await asyncDB;
      final inputs = missing.map((id) => [id]).toList();
      await db.executeBatch(
        'INSERT OR IGNORE INTO $offlineFileKeyMapTable ($offlineFileKeyLocalIdColumn) VALUES (?)',
        inputs,
      );
      final inserted = await getLocalIntIdsForLocalIds(missing);
      existing.addAll(inserted);
    }
    return existing;
  }

  /// A file got a new local id (copied and deleted instead of moved): keep
  /// its int id, so embeddings and faces stay attached.
  Future<void> replaceLocalIds(Map<String, String> newIds) async {
    if (newIds.isEmpty) return;
    final db = await asyncDB;
    await db.executeBatch(
      'UPDATE OR REPLACE $offlineFileKeyMapTable SET $offlineFileKeyLocalIdColumn = ? WHERE $offlineFileKeyLocalIdColumn = ?',
      [
        for (final entry in newIds.entries) [entry.value, entry.key],
      ],
    );
  }

  Future<void> putImageText(int localIntId, String text) async {
    final db = await asyncDB;
    await db.execute(
      'INSERT OR REPLACE INTO $imageTextTable ($imageTextIntIdColumn, $imageTextTextColumn) VALUES (?, ?)',
      [localIntId, text],
    );
  }

  Future<Set<int>> getImageTextIds() async {
    final db = await asyncDB;
    final rows = await db.getAll(
      'SELECT $imageTextIntIdColumn FROM $imageTextTable',
    );
    return {for (final row in rows) row[imageTextIntIdColumn] as int};
  }

  /// Pictures with some text on them.
  Future<Map<int, String>> getImageTexts() async {
    final db = await asyncDB;
    final rows = await db.getAll(
      "SELECT * FROM $imageTextTable WHERE $imageTextTextColumn != ''",
    );
    return {
      for (final row in rows)
        row[imageTextIntIdColumn] as int: row[imageTextTextColumn] as String,
    };
  }

  Iterable<List<T>> _chunkSqlBindParams<T>(List<T> values) sync* {
    for (var i = 0; i < values.length; i += _maxSqlBindParamsPerQuery) {
      final end = i + _maxSqlBindParamsPerQuery;
      yield values.sublist(i, end > values.length ? values.length : end);
    }
  }
}
