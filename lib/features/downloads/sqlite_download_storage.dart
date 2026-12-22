import 'dart:convert';
import 'dart:io';

import '../../core/database/legacy_storage_migrator.dart';
import '../../core/database/sakuga_database_io.dart';
import 'download_models.dart';
import 'download_storage.dart';
import 'download_storage_io.dart';

/// SQLite-indexed [DownloadStorage] that keeps downloaded media, artwork, and
/// subtitles on disk via [FileDownloadStorage] while persisting the record
/// index atomically in `download_records` inside [SakugaDatabase].
class SqliteDownloadStorage implements DownloadStorage {
  SqliteDownloadStorage({
    required this._databaseProvider,
    FileDownloadStorage? fileStorage,
    Future<Directory> Function()? rootDirectoryProvider,
  }) : _files = fileStorage ??
           FileDownloadStorage(rootDirectoryProvider: rootDirectoryProvider);

  final Future<SakugaDatabase?> Function() _databaseProvider;
  final FileDownloadStorage _files;
  Future<SakugaDatabase>? _readyFuture;

  Future<SakugaDatabase> _readyDb() => _readyFuture ??= _init();

  Future<SakugaDatabase> _init() async {
    final db = await _databaseProvider();
    if (db == null) {
      throw StateError('SakugaDatabase is unavailable on this platform');
    }
    final rootDir = await _resolveDownloadsRoot();
    await LegacyStorageMigrator.migrateDownloadIndexIfNeeded(db, rootDir);
    return db;
  }

  Future<Directory> _resolveDownloadsRoot() async {
    // Ask FileDownloadStorage for its downloads root by inspecting the parent
    // of a probe path, without creating extra item directories.
    if (_files.rootDirectoryProvider != null) {
      final base = await _files.rootDirectoryProvider!();
      return Directory('${base.path}${Platform.pathSeparator}downloads');
    }
    return _files.downloadsRootDirectory();
  }

  @override
  Future<List<DownloadRecord>> loadRecords() async {
    final db = await _readyDb();
    final rows = db.raw.select('''
      SELECT payload_json
      FROM download_records
      ORDER BY created_at DESC;
    ''');
    final records = <DownloadRecord>[];
    for (final row in rows) {
      final raw = row['payload_json'] as String?;
      if (raw == null || raw.isEmpty) continue;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          records.add(DownloadRecord.fromJson(decoded));
        }
      } catch (_) {
        // Ignore corrupted individual rows.
      }
    }
    return records;
  }

  @override
  Future<void> saveRecords(List<DownloadRecord> records) async {
    final db = await _readyDb();
    db.transaction((raw) {
      final keepIds = <String>{};
      final upsert = raw.prepare('''
        INSERT INTO download_records (
          id,
          server_id,
          user_id,
          item_id,
          series_id,
          status,
          created_at,
          updated_at,
          payload_json
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
          server_id    = excluded.server_id,
          user_id      = excluded.user_id,
          item_id      = excluded.item_id,
          series_id    = excluded.series_id,
          status       = excluded.status,
          created_at   = excluded.created_at,
          updated_at   = excluded.updated_at,
          payload_json = excluded.payload_json;
      ''');
      try {
        for (final record in records) {
          keepIds.add(record.id);
          upsert.execute([
            record.id,
            record.serverId,
            record.userId,
            record.itemId,
            record.seriesId,
            record.status.name,
            record.createdAt.millisecondsSinceEpoch,
            record.updatedAt.millisecondsSinceEpoch,
            jsonEncode(record.toJson()),
          ]);
        }
      } finally {
        upsert.dispose();
      }

      if (records.isEmpty) {
        raw.execute('DELETE FROM download_records;');
      } else {
        final existing = raw.select('SELECT id FROM download_records;');
        final del = raw.prepare('DELETE FROM download_records WHERE id = ?;');
        try {
          for (final row in existing) {
            final id = row['id'] as String;
            if (!keepIds.contains(id)) {
              del.execute([id]);
            }
          }
        } finally {
          del.dispose();
        }
      }
    });
  }

  @override
  Future<String> itemDirectoryPath(String serverId, String itemId) =>
      _files.itemDirectoryPath(serverId, itemId);

  @override
  Future<String?> resolveMediaPath(DownloadRecord record) =>
      _files.resolveMediaPath(record);

  @override
  Future<String?> resolvePosterPath(DownloadRecord record) =>
      _files.resolvePosterPath(record);

  @override
  Future<String?> resolveThumbnailPath(DownloadRecord record) =>
      _files.resolveThumbnailPath(record);

  @override
  Future<String?> resolveBackdropPath(DownloadRecord record) =>
      _files.resolveBackdropPath(record);

  @override
  Future<String?> resolveSubtitlePath(
    DownloadRecord record,
    OfflineSubtitleFile subtitle,
  ) => _files.resolveSubtitlePath(record, subtitle);

  @override
  Future<void> deleteItemFiles(String serverId, String itemId) =>
      _files.deleteItemFiles(serverId, itemId);

  @override
  Future<void> clearAllFiles() async {
    await _files.deleteAllDownloadedItemFiles();
    await saveRecords(const []);
  }

  @override
  Future<int> totalUsedBytes() => _files.totalUsedBytes();
}

DownloadStorage createSqliteDownloadStorage({
  required Future<SakugaDatabase?> Function() databaseProvider,
}) => SqliteDownloadStorage(databaseProvider: databaseProvider);
