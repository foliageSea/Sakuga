import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/database/legacy_storage_migrator.dart';
import '../../core/database/sakuga_database_io.dart';
import 'playback_progress_repository.dart';

/// SQLite-backed [PlaybackProgressRepository] for native clients.
/// Lazily opens the database and runs one-shot migration from legacy
/// [SharedPreferencesAsync] entries before serving reads/writes.
class SqlitePlaybackProgressRepository implements PlaybackProgressRepository {
  SqlitePlaybackProgressRepository({
    required this._databaseProvider,
    this._legacyPreferences,
  });

  final Future<SakugaDatabase?> Function() _databaseProvider;
  final SharedPreferencesAsync? _legacyPreferences;
  final _localChangeController = StreamController<String>.broadcast();
  Future<SakugaDatabase>? _readyFuture;

  /// Emits `serverId` whenever local playback progress or played status is
  /// saved so optional gateway sync can schedule a debounced push.
  Stream<String> get localChanges => _localChangeController.stream;

  void _emitLocalChange(String serverId) {
    if (!_localChangeController.isClosed) {
      _localChangeController.add(serverId);
    }
  }

  Future<SakugaDatabase> _readyDb() {
    return _readyFuture ??= _init();
  }

  Future<SakugaDatabase> _init() async {
    final db = await _databaseProvider();
    if (db == null) {
      throw StateError('SakugaDatabase is unavailable on this platform');
    }
    final prefs = _legacyPreferences;
    if (prefs != null) {
      await LegacyStorageMigrator.migrateProgressIfNeeded(db, prefs);
    }
    return db;
  }

  @override
  Future<int?> load({
    required String serverId,
    required String userId,
    required String itemId,
  }) async =>
      (await loadEntry(serverId: serverId, userId: userId, itemId: itemId))
          ?.positionTicks;

  @override
  Future<SavedPlaybackProgress?> loadEntry({
    required String serverId,
    required String userId,
    required String itemId,
  }) async {
    final db = await _readyDb();
    final rows = db.raw.select(
      '''
      SELECT position_ticks, played, last_played_at
      FROM playback_progress
      WHERE server_id = ? AND user_id = ? AND item_id = ?;
      ''',
      [serverId, userId, itemId],
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    final micros = row['last_played_at'] as int;
    return (
      positionTicks: row['position_ticks'] as int,
      played: (row['played'] as int) == 1,
      lastPlayedAt: micros > 0
          ? DateTime.fromMicrosecondsSinceEpoch(micros, isUtc: true)
          : null,
    );
  }

  @override
  Future<Map<String, int>> loadAll({
    required String serverId,
    required String userId,
  }) async {
    final entries = await loadAllEntries(serverId: serverId, userId: userId);
    return entries.map((id, entry) => MapEntry(id, entry.positionTicks));
  }

  @override
  Future<Map<String, SavedPlaybackProgress>> loadAllEntries({
    required String serverId,
    required String userId,
  }) async {
    final db = await _readyDb();
    final rows = db.raw.select(
      '''
      SELECT item_id, position_ticks, played, last_played_at
      FROM playback_progress
      WHERE server_id = ? AND user_id = ?;
      ''',
      [serverId, userId],
    );
    final result = <String, SavedPlaybackProgress>{};
    for (final row in rows) {
      final itemId = row['item_id'] as String;
      final ticks = row['position_ticks'] as int;
      final played = (row['played'] as int) == 1;
      final micros = row['last_played_at'] as int;
      result[itemId] = (
        positionTicks: ticks,
        played: played,
        lastPlayedAt: micros > 0
            ? DateTime.fromMicrosecondsSinceEpoch(micros, isUtc: true)
            : null,
      );
    }
    return result;
  }

  @override
  Future<void> save({
    required String serverId,
    required String userId,
    required String itemId,
    required int positionTicks,
    bool? played,
    bool pendingSync = false,
  }) async {
    final db = await _readyDb();
    final micros = DateTime.now().microsecondsSinceEpoch;
    final isPlayed = played ?? (positionTicks <= 0);
    final playedInt = isPlayed ? 1 : 0;
    if (pendingSync) {
      db.raw.execute(
        '''
        INSERT INTO playback_progress (
          server_id,
          user_id,
          item_id,
          position_ticks,
          played,
          last_played_at,
          pending_sync,
          sync_position_ticks,
          sync_played,
          sync_updated_at,
          gateway_sync_dirty
        ) VALUES (?, ?, ?, ?, ?, ?, 1, ?, ?, ?, 1)
        ON CONFLICT(server_id, user_id, item_id) DO UPDATE SET
          position_ticks      = excluded.position_ticks,
          played              = excluded.played,
          last_played_at      = excluded.last_played_at,
          pending_sync        = 1,
          sync_position_ticks = excluded.sync_position_ticks,
          sync_played         = excluded.sync_played,
          sync_updated_at     = excluded.sync_updated_at,
          gateway_sync_dirty  = 1;
        ''',
        [
          serverId,
          userId,
          itemId,
          positionTicks,
          playedInt,
          micros,
          positionTicks,
          playedInt,
          micros,
        ],
      );
    } else {
      db.raw.execute(
        '''
        INSERT INTO playback_progress (
          server_id,
          user_id,
          item_id,
          position_ticks,
          played,
          last_played_at,
          pending_sync,
          gateway_sync_dirty
        ) VALUES (?, ?, ?, ?, ?, ?, 0, 1)
        ON CONFLICT(server_id, user_id, item_id) DO UPDATE SET
          position_ticks     = excluded.position_ticks,
          played             = excluded.played,
          last_played_at     = excluded.last_played_at,
          gateway_sync_dirty = 1;
        ''',
        [serverId, userId, itemId, positionTicks, playedInt, micros],
      );
    }
    _emitLocalChange(serverId);
  }

  @override
  Future<void> setPlayedBatch({
    required String serverId,
    required String userId,
    required Iterable<String> itemIds,
    required bool played,
  }) async {
    final uniqueIds = itemIds.toSet();
    if (uniqueIds.isEmpty) return;
    final db = await _readyDb();
    final micros = DateTime.now().microsecondsSinceEpoch;
    final playedInt = played ? 1 : 0;
    db.transaction((raw) {
      for (final itemId in uniqueIds) {
        raw.execute(
          '''
          INSERT INTO playback_progress (
            server_id,
            user_id,
            item_id,
            position_ticks,
            played,
            last_played_at,
            pending_sync,
            sync_position_ticks,
            sync_played,
            sync_updated_at,
            gateway_sync_dirty
          ) VALUES (?, ?, ?, 0, ?, ?, 0, NULL, NULL, NULL, 1)
          ON CONFLICT(server_id, user_id, item_id) DO UPDATE SET
            position_ticks      = 0,
            played              = excluded.played,
            last_played_at      = excluded.last_played_at,
            pending_sync        = 0,
            sync_position_ticks = NULL,
            sync_played         = NULL,
            sync_updated_at     = NULL,
            gateway_sync_dirty  = 1;
          ''',
          [serverId, userId, itemId, playedInt, micros],
        );
      }
    });
    _emitLocalChange(serverId);
  }

  @override
  Future<void> clearIfMatches({
    required String serverId,
    required String userId,
    required String itemId,
    required int positionTicks,
  }) async {
    final db = await _readyDb();
    db.transaction((raw) {
      raw.execute(
        '''
        UPDATE playback_progress
        SET pending_sync = 0,
            sync_position_ticks = NULL,
            sync_played = NULL,
            sync_updated_at = NULL
        WHERE server_id = ?
          AND user_id = ?
          AND item_id = ?
          AND pending_sync = 1
          AND COALESCE(sync_position_ticks, position_ticks) = ?;
        ''',
        [serverId, userId, itemId, positionTicks],
      );
      raw.execute(
        '''
        DELETE FROM playback_progress
        WHERE server_id = ?
          AND user_id = ?
          AND item_id = ?
          AND position_ticks = ?
          AND pending_sync = 0;
        ''',
        [serverId, userId, itemId, positionTicks],
      );
    });
  }

  @override
  Future<List<PendingProgressSyncEntry>> loadPendingSync() async {
    final db = await _readyDb();
    final rows = db.raw.select('''
      SELECT
        server_id,
        user_id,
        item_id,
        COALESCE(sync_position_ticks, position_ticks) AS ticks,
        COALESCE(sync_played, played) AS played,
        COALESCE(sync_updated_at, last_played_at) AS updated_at
      FROM playback_progress
      WHERE pending_sync = 1;
    ''');
    return [
      for (final row in rows)
        PendingProgressSyncEntry(
          serverId: row['server_id'] as String,
          userId: row['user_id'] as String,
          itemId: row['item_id'] as String,
          positionTicks: row['ticks'] as int,
          played: (row['played'] as int) == 1,
          updatedAt: DateTime.fromMicrosecondsSinceEpoch(
            row['updated_at'] as int,
            isUtc: true,
          ),
        ),
    ];
  }

  @override
  Future<void> markSyncedIfMatches({
    required String serverId,
    required String userId,
    required String itemId,
    required int positionTicks,
  }) async {
    final db = await _readyDb();
    db.raw.execute(
      '''
      UPDATE playback_progress
      SET pending_sync = 0,
          sync_position_ticks = NULL,
          sync_played = NULL,
          sync_updated_at = NULL
      WHERE server_id = ?
        AND user_id = ?
        AND item_id = ?
        AND pending_sync = 1
        AND COALESCE(sync_position_ticks, position_ticks) = ?;
      ''',
      [serverId, userId, itemId, positionTicks],
    );
  }
}

PlaybackProgressRepository createNativePlaybackProgressRepository({
  required Future<SakugaDatabase?> Function() databaseProvider,
  required SharedPreferencesAsync legacyPreferences,
}) => SqlitePlaybackProgressRepository(
  databaseProvider: databaseProvider,
  legacyPreferences: legacyPreferences,
);

Stream<String>? localProgressChangesOf(PlaybackProgressRepository repo) =>
    repo is SqlitePlaybackProgressRepository ? repo.localChanges : null;
