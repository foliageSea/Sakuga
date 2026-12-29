import 'package:sakuga_media/data/media_server/server_profile.dart';
import 'package:sakuga_media/data/metadata/metadata_models.dart';
import 'package:sakuga_media/data/metadata/metadata_store.dart';
import 'package:sakuga_media/data/sync/sync_models.dart';

import '../../core/database/sakuga_database_io.dart';
import 'sync_local_store.dart';

SyncLocalStore? createSyncLocalStore(
  Future<SakugaDatabase?> Function() databaseProvider,
) => SqliteSyncLocalStore(databaseProvider);

class SqliteSyncLocalStore implements SyncLocalStore {
  SqliteSyncLocalStore(this._databaseProvider);

  final Future<SakugaDatabase?> Function() _databaseProvider;

  Future<SakugaDatabase?> _db() => _databaseProvider();

  int _nowMs() => DateTime.now().toUtc().millisecondsSinceEpoch;

  @override
  Future<void> recordServerUpsert(String syncKey, {int? updatedAtMs}) async {
    final db = await _db();
    if (db == null) return;
    final ts = updatedAtMs ?? _nowMs();
    db.raw.execute(
      '''
      INSERT INTO sync_server_meta (sync_key, updated_at_ms, deleted, dirty)
      VALUES (?, ?, 0, 1)
      ON CONFLICT(sync_key) DO UPDATE SET
        updated_at_ms = excluded.updated_at_ms,
        deleted       = 0,
        dirty         = 1;
      ''',
      [syncKey, ts],
    );
  }

  @override
  Future<void> recordServerDelete(String syncKey, {int? updatedAtMs}) async {
    final db = await _db();
    if (db == null) return;
    final ts = updatedAtMs ?? _nowMs();
    db.raw.execute(
      '''
      INSERT INTO sync_server_meta (sync_key, updated_at_ms, deleted, dirty)
      VALUES (?, ?, 1, 1)
      ON CONFLICT(sync_key) DO UPDATE SET
        updated_at_ms = excluded.updated_at_ms,
        deleted       = 1,
        dirty         = 1;
      ''',
      [syncKey, ts],
    );
  }

  @override
  Future<Map<String, LocalServerSyncMeta>> loadServerMeta() async {
    final db = await _db();
    if (db == null) return const {};
    final rows = db.raw.select('SELECT * FROM sync_server_meta;');
    return {
      for (final row in rows)
        row['sync_key'] as String: LocalServerSyncMeta(
          syncKey: row['sync_key'] as String,
          updatedAtMs: row['updated_at_ms'] as int,
          deleted: (row['deleted'] as int) == 1,
          dirty: (row['dirty'] as int) == 1,
        ),
    };
  }

  @override
  Future<void> markServersSynced({
    required Iterable<String> pushedSyncKeys,
    Map<String, ({int updatedAtMs, bool deleted})> remoteUpdates = const {},
  }) async {
    final db = await _db();
    if (db == null) return;
    db.transaction((raw) {
      for (final key in pushedSyncKeys) {
        raw.execute(
          'UPDATE sync_server_meta SET dirty = 0 WHERE sync_key = ?;',
          [key],
        );
      }
      for (final entry in remoteUpdates.entries) {
        raw.execute(
          '''
          INSERT INTO sync_server_meta (sync_key, updated_at_ms, deleted, dirty)
          VALUES (?, ?, ?, 0)
          ON CONFLICT(sync_key) DO UPDATE SET
            updated_at_ms = excluded.updated_at_ms,
            deleted       = excluded.deleted,
            dirty         = 0;
          ''',
          [
            entry.key,
            entry.value.updatedAtMs,
            entry.value.deleted ? 1 : 0,
          ],
        );
      }
    });
  }

  @override
  Future<List<CollectedProgressSyncItem>> collectLocalProgress(
    List<ServerProfile> servers, {
    required bool includeAll,
  }) async {
    final db = await _db();
    if (db == null) return const [];
    final localServers = {
      for (final s in servers)
        if (!s.type.syncsPlaybackProgress) s.id: s,
    };
    if (localServers.isEmpty) return const [];

    final rows = includeAll
        ? db.raw.select('''
            SELECT server_id, user_id, item_id, position_ticks, played, last_played_at
            FROM playback_progress;
          ''')
        : db.raw.select('''
            SELECT server_id, user_id, item_id, position_ticks, played, last_played_at
            FROM playback_progress
            WHERE gateway_sync_dirty = 1;
          ''');

    final result = <CollectedProgressSyncItem>[];
    for (final row in rows) {
      final serverId = row['server_id'] as String;
      final server = localServers[serverId];
      if (server == null) continue;
      final userId = row['user_id'] as String;
      final itemId = row['item_id'] as String;
      final ticks = row['position_ticks'] as int;
      final played = (row['played'] as int) == 1;
      final micros = row['last_played_at'] as int;
      final updatedAtMs = micros > 0 ? micros ~/ 1000 : _nowMs();
      final posMs = ticks > 0 ? ticks ~/ 10000 : 0;
      result.add(
        CollectedProgressSyncItem(
          serverId: serverId,
          userId: userId,
          record: SyncProgressRecord(
            serverSyncKey: computeServerSyncKey(server),
            itemId: itemId,
            positionMs: posMs,
            completed: played,
            updatedAtMs: updatedAtMs,
          ),
        ),
      );
    }
    return result;
  }

  @override
  Future<int> applyRemoteProgress(
    List<SyncProgressRecord> records,
    List<ServerProfile> servers,
  ) async {
    if (records.isEmpty) return 0;
    final db = await _db();
    if (db == null) return 0;
    final bySyncKey = {
      for (final s in servers)
        if (!s.type.syncsPlaybackProgress) computeServerSyncKey(s): s,
    };
    if (bySyncKey.isEmpty) return 0;

    var applied = 0;
    db.transaction((raw) {
      for (final record in records) {
        final server = bySyncKey[record.serverSyncKey];
        if (server == null) continue;
        final userId = effectiveLocalProgressUserId(server);
        if (userId.isEmpty) continue;

        final existing = raw.select(
          '''
          SELECT last_played_at
          FROM playback_progress
          WHERE server_id = ? AND user_id = ? AND item_id = ?;
          ''',
          [server.id, userId, record.itemId],
        );
        if (existing.isNotEmpty) {
          final localMicros = existing.first['last_played_at'] as int;
          final localMs = localMicros > 0 ? localMicros ~/ 1000 : 0;
          if (localMs >= record.updatedAtMs) continue;
        }

        final ticks = record.completed ? 0 : record.positionMs * 10000;
        final playedInt = record.completed ? 1 : 0;
        final micros = record.updatedAtMs * 1000;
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
            gateway_sync_dirty
          ) VALUES (?, ?, ?, ?, ?, ?, 0, 0)
          ON CONFLICT(server_id, user_id, item_id) DO UPDATE SET
            position_ticks     = excluded.position_ticks,
            played             = excluded.played,
            last_played_at     = excluded.last_played_at,
            gateway_sync_dirty = 0;
          ''',
          [server.id, userId, record.itemId, ticks, playedInt, micros],
        );
        applied++;
      }
    });
    return applied;
  }

  @override
  Future<void> markProgressClean(
    Iterable<CollectedProgressSyncItem> pushed,
  ) async {
    final items = pushed.toList();
    if (items.isEmpty) return;
    final db = await _db();
    if (db == null) return;
    db.transaction((raw) {
      for (final item in items) {
        // Only clear dirty if no newer local write occurred while syncing.
        final ceilingMicros = (item.record.updatedAtMs + 1) * 1000;
        raw.execute(
          '''
          UPDATE playback_progress
          SET gateway_sync_dirty = 0
          WHERE server_id = ?
            AND user_id = ?
            AND item_id = ?
            AND last_played_at <= ?;
          ''',
          [item.serverId, item.userId, item.record.itemId, ceilingMicros],
        );
      }
    });
  }

  @override
  Future<void> recordManualBindingSaved(
    String serverSyncKey,
    String normalizedPath,
  ) async {
    final db = await _db();
    if (db == null) return;
    db.transaction((raw) {
      raw.execute(
        '''
        DELETE FROM sync_binding_tombstones
        WHERE server_sync_key = ? AND normalized_path = ?;
        ''',
        [serverSyncKey, normalizedPath],
      );
      raw.execute(
        '''
        INSERT OR IGNORE INTO sync_binding_dirty (server_sync_key, normalized_path)
        VALUES (?, ?);
        ''',
        [serverSyncKey, normalizedPath],
      );
    });
  }

  @override
  Future<void> recordManualBindingCleared(
    String serverSyncKey,
    String normalizedPath, {
    int? deletedAtMs,
  }) async {
    final db = await _db();
    if (db == null) return;
    final ts = deletedAtMs ?? _nowMs();
    db.transaction((raw) {
      raw.execute(
        '''
        DELETE FROM sync_binding_dirty
        WHERE server_sync_key = ? AND normalized_path = ?;
        ''',
        [serverSyncKey, normalizedPath],
      );
      raw.execute(
        '''
        INSERT INTO sync_binding_tombstones (
          server_sync_key,
          normalized_path,
          deleted_at_ms,
          dirty
        ) VALUES (?, ?, ?, 1)
        ON CONFLICT(server_sync_key, normalized_path) DO UPDATE SET
          deleted_at_ms = excluded.deleted_at_ms,
          dirty         = 1;
        ''',
        [serverSyncKey, normalizedPath, ts],
      );
    });
  }

  @override
  Future<List<SyncMetadataBindingRecord>> collectManualBindings(
    List<ServerProfile> servers,
    MetadataStore? metadataStore, {
    required bool includeAll,
  }) async {
    final db = await _db();
    if (db == null || metadataStore == null) return const [];
    final dirServers = {
      for (final s in servers)
        if (s.type.supportsDirectoryMetadata) s.id: s,
    };
    final result = <SyncMetadataBindingRecord>[];
    final dirtySet = <(String, String)>{};
    if (!includeAll) {
      final rows = db.raw.select(
        'SELECT server_sync_key, normalized_path FROM sync_binding_dirty;',
      );
      for (final row in rows) {
        dirtySet.add((
          row['server_sync_key'] as String,
          row['normalized_path'] as String,
        ));
      }
    }

    for (final server in dirServers.values) {
      final syncKey = computeServerSyncKey(server);
      final manuals = metadataStore.listManualBindings(serverId: server.id);
      for (final b in manuals) {
        if (!includeAll && !dirtySet.contains((syncKey, b.normalizedPath))) {
          continue;
        }
        if (b.provider == null || b.externalId == null) continue;
        result.add(
          SyncMetadataBindingRecord(
            serverSyncKey: syncKey,
            normalizedPath: b.normalizedPath,
            updatedAtMs: b.updatedAt.toUtc().millisecondsSinceEpoch,
            deleted: false,
            provider: b.provider,
            externalId: b.externalId,
            mediaKind: b.mediaKind,
            seasonNumber: b.seasonNumber,
            backdropUrl: b.backdropUrl,
          ),
        );
      }
    }

    final tombstones = includeAll
        ? db.raw.select(
            'SELECT server_sync_key, normalized_path, deleted_at_ms FROM sync_binding_tombstones;',
          )
        : db.raw.select(
            '''
            SELECT server_sync_key, normalized_path, deleted_at_ms
            FROM sync_binding_tombstones
            WHERE dirty = 1;
            ''',
          );
    for (final row in tombstones) {
      result.add(
        SyncMetadataBindingRecord(
          serverSyncKey: row['server_sync_key'] as String,
          normalizedPath: row['normalized_path'] as String,
          updatedAtMs: row['deleted_at_ms'] as int,
          deleted: true,
        ),
      );
    }
    return result;
  }

  @override
  Future<int> applyRemoteManualBindings(
    List<SyncMetadataBindingRecord> records,
    List<ServerProfile> servers,
    MetadataStore? metadataStore,
  ) async {
    if (records.isEmpty || metadataStore == null) return 0;
    final db = await _db();
    if (db == null) return 0;
    final bySyncKey = {
      for (final s in servers)
        if (s.type.supportsDirectoryMetadata) computeServerSyncKey(s): s,
    };
    if (bySyncKey.isEmpty) return 0;

    var applied = 0;
    for (final record in records) {
      final server = bySyncKey[record.serverSyncKey];
      if (server == null) continue;
      final existing = metadataStore.getBinding(
        server.id,
        record.normalizedPath,
      );
      if (existing != null &&
          existing.matchSource == MetadataMatchSource.manual &&
          existing.updatedAt.toUtc().millisecondsSinceEpoch >=
              record.updatedAtMs) {
        continue;
      }

      if (record.deleted) {
        metadataStore.deleteBinding(server.id, record.normalizedPath);
        db.raw.execute(
          '''
          DELETE FROM sync_binding_dirty
          WHERE server_sync_key = ? AND normalized_path = ?;
          ''',
          [record.serverSyncKey, record.normalizedPath],
        );
        db.raw.execute(
          '''
          INSERT INTO sync_binding_tombstones (
            server_sync_key,
            normalized_path,
            deleted_at_ms,
            dirty
          ) VALUES (?, ?, ?, 0)
          ON CONFLICT(server_sync_key, normalized_path) DO UPDATE SET
            deleted_at_ms = excluded.deleted_at_ms,
            dirty         = 0;
          ''',
          [record.serverSyncKey, record.normalizedPath, record.updatedAtMs],
        );
        applied++;
      } else if (record.provider != null &&
          record.externalId != null &&
          record.mediaKind != null) {
        metadataStore.saveBinding(
          MetadataBinding(
            serverId: server.id,
            normalizedPath: record.normalizedPath,
            provider: record.provider,
            externalId: record.externalId,
            mediaKind: record.mediaKind!,
            seasonNumber: record.seasonNumber,
            matchSource: MetadataMatchSource.manual,
            backdropUrl: record.backdropUrl,
            updatedAt: DateTime.fromMillisecondsSinceEpoch(
              record.updatedAtMs,
              isUtc: true,
            ),
            expiresAt: null,
          ),
        );
        db.raw.execute(
          '''
          DELETE FROM sync_binding_tombstones
          WHERE server_sync_key = ? AND normalized_path = ?;
          ''',
          [record.serverSyncKey, record.normalizedPath],
        );
        db.raw.execute(
          '''
          DELETE FROM sync_binding_dirty
          WHERE server_sync_key = ? AND normalized_path = ?;
          ''',
          [record.serverSyncKey, record.normalizedPath],
        );
        applied++;
      }
    }
    return applied;
  }

  @override
  Future<void> markManualBindingsClean(
    Iterable<SyncMetadataBindingRecord> pushed,
  ) async {
    final items = pushed.toList();
    if (items.isEmpty) return;
    final db = await _db();
    if (db == null) return;
    db.transaction((raw) {
      for (final item in items) {
        if (item.deleted) {
          raw.execute(
            '''
            UPDATE sync_binding_tombstones
            SET dirty = 0
            WHERE server_sync_key = ?
              AND normalized_path = ?
              AND deleted_at_ms <= ?;
            ''',
            [item.serverSyncKey, item.normalizedPath, item.updatedAtMs],
          );
        } else {
          raw.execute(
            '''
            DELETE FROM sync_binding_dirty
            WHERE server_sync_key = ? AND normalized_path = ?;
            ''',
            [item.serverSyncKey, item.normalizedPath],
          );
        }
      }
    });
  }

  @override
  Future<List<SyncSkipRuleRecord>> collectSkipRules(
    List<ServerProfile> servers, {
    required bool includeAll,
  }) async {
    final db = await _db();
    if (db == null) return const [];
    final serverById = {for (final s in servers) s.id: s};
    if (serverById.isEmpty) return const [];

    final rows = includeAll
        ? db.raw.select('''
            SELECT server_id, series_id, intro_seconds, outro_seconds, updated_at_ms, deleted
            FROM series_skip_rules;
          ''')
        : db.raw.select('''
            SELECT server_id, series_id, intro_seconds, outro_seconds, updated_at_ms, deleted
            FROM series_skip_rules
            WHERE gateway_sync_dirty = 1;
          ''');

    final result = <SyncSkipRuleRecord>[];
    for (final row in rows) {
      final serverId = row['server_id'] as String;
      final server = serverById[serverId];
      if (server == null) continue;
      final deleted = (row['deleted'] as int) == 1;
      result.add(
        SyncSkipRuleRecord(
          serverSyncKey: computeServerSyncKey(server),
          seriesId: row['series_id'] as String,
          updatedAtMs: row['updated_at_ms'] as int,
          deleted: deleted,
          introSeconds: deleted ? null : row['intro_seconds'] as int?,
          outroSeconds: deleted ? null : row['outro_seconds'] as int?,
        ),
      );
    }
    return result;
  }

  @override
  Future<int> applyRemoteSkipRules(
    List<SyncSkipRuleRecord> records,
    List<ServerProfile> servers,
  ) async {
    if (records.isEmpty) return 0;
    final db = await _db();
    if (db == null) return 0;
    final bySyncKey = {
      for (final s in servers)
        if (!s.isDeviceLocalMount) computeServerSyncKey(s): s,
    };
    if (bySyncKey.isEmpty) return 0;

    var applied = 0;
    db.transaction((raw) {
      for (final record in records) {
        final server = bySyncKey[record.serverSyncKey];
        if (server == null) continue;
        final existing = raw.select(
          '''
          SELECT updated_at_ms
          FROM series_skip_rules
          WHERE server_id = ? AND series_id = ?;
          ''',
          [server.id, record.seriesId],
        );
        if (existing.isNotEmpty) {
          final localMs = existing.first['updated_at_ms'] as int;
          if (localMs >= record.updatedAtMs) continue;
        }
        raw.execute(
          '''
          INSERT INTO series_skip_rules (
            server_id,
            series_id,
            intro_seconds,
            outro_seconds,
            updated_at_ms,
            deleted,
            gateway_sync_dirty
          ) VALUES (?, ?, ?, ?, ?, ?, 0)
          ON CONFLICT(server_id, series_id) DO UPDATE SET
            intro_seconds      = excluded.intro_seconds,
            outro_seconds      = excluded.outro_seconds,
            updated_at_ms      = excluded.updated_at_ms,
            deleted            = excluded.deleted,
            gateway_sync_dirty = 0;
          ''',
          [
            server.id,
            record.seriesId,
            record.deleted ? null : record.introSeconds,
            record.deleted ? null : record.outroSeconds,
            record.updatedAtMs,
            record.deleted ? 1 : 0,
          ],
        );
        applied++;
      }
    });
    return applied;
  }

  @override
  Future<void> markSkipRulesClean(
    Iterable<SyncSkipRuleRecord> pushed,
    List<ServerProfile> servers,
  ) async {
    final items = pushed.toList();
    if (items.isEmpty) return;
    final db = await _db();
    if (db == null) return;
    final bySyncKey = {
      for (final s in servers)
        if (!s.isDeviceLocalMount) computeServerSyncKey(s): s,
    };
    db.transaction((raw) {
      for (final item in items) {
        final server = bySyncKey[item.serverSyncKey];
        if (server == null) continue;
        raw.execute(
          '''
          UPDATE series_skip_rules
          SET gateway_sync_dirty = 0
          WHERE server_id = ?
            AND series_id = ?
            AND updated_at_ms <= ?;
          ''',
          [server.id, item.seriesId, item.updatedAtMs],
        );
      }
    });
  }

  @override
  Future<void> clearAllTracking() async {
    final db = await _db();
    if (db == null) return;
    db.transaction((raw) {
      raw.execute('DELETE FROM sync_server_meta;');
      raw.execute('DELETE FROM sync_binding_tombstones;');
      raw.execute('DELETE FROM sync_binding_dirty;');
      raw.execute('UPDATE playback_progress SET gateway_sync_dirty = 0;');
      raw.execute('UPDATE series_skip_rules SET gateway_sync_dirty = 0;');
    });
  }
}
