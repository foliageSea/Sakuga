import 'dart:convert';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/downloads/download_models.dart';
import 'sakuga_database_io.dart';

final _log = Logger('LegacyStorageMigrator');

/// One-shot idempotent migrations from legacy SharedPreferences progress keys
/// and `downloads/index.json` into [SakugaDatabase].
class LegacyStorageMigrator {
  LegacyStorageMigrator._();

  static const progressMigrationKey = 'migrated_prefs_progress_v1';
  static const downloadIndexMigrationKey = 'migrated_download_index_v1';

  static const _progressPrefix = 'sakuga.playback.v1.';
  static const _syncPrefix = 'sakuga.playback.sync.v1.';

  /// Migrates legacy playback progress and pending sync entries from
  /// [SharedPreferencesAsync] into `playback_progress`.
  static Future<int> migrateProgressIfNeeded(
    SakugaDatabase database,
    SharedPreferencesAsync preferences,
  ) async {
    if (database.readMeta(progressMigrationKey) == '1') return 0;

    final Map<String, Object?> values;
    try {
      values = await preferences.getAll();
    } catch (error, stackTrace) {
      _log.warning(
        'Skipping legacy progress migration: SharedPreferences unavailable',
        error,
        stackTrace,
      );
      return 0;
    }

    final merged = <({String serverId, String userId, String itemId}),
        _LegacyProgressRow>{};

    for (final entry in values.entries) {
      if (entry.key.startsWith(_syncPrefix)) {
        final parts = _splitThreeParts(entry.key.substring(_syncPrefix.length));
        if (parts == null) continue;
        final raw = entry.value;
        if (raw is! String) continue;
        final valParts = raw.split(':');
        if (valParts.length < 3) continue;
        final ticks = int.tryParse(valParts[0]);
        final micros = int.tryParse(valParts[1]);
        final played = valParts[2] == '1';
        if (ticks == null || micros == null) continue;
        final key = (
          serverId: parts.$1,
          userId: parts.$2,
          itemId: parts.$3,
        );
        final existing = merged[key];
        merged[key] = _LegacyProgressRow(
          positionTicks: existing?.positionTicks ?? ticks,
          lastPlayedAtMicros: existing?.lastPlayedAtMicros ?? micros,
          pendingSync: true,
          syncPositionTicks: ticks,
          syncPlayed: played,
          syncUpdatedAtMicros: micros,
        );
      } else if (entry.key.startsWith(_progressPrefix)) {
        final parts = _splitThreeParts(
          entry.key.substring(_progressPrefix.length),
        );
        if (parts == null) continue;
        final decoded = _decodeProgressValue(entry.value);
        if (decoded == null) continue;
        final key = (
          serverId: parts.$1,
          userId: parts.$2,
          itemId: parts.$3,
        );
        final existing = merged[key];
        merged[key] = _LegacyProgressRow(
          positionTicks: decoded.ticks,
          lastPlayedAtMicros: decoded.micros,
          pendingSync: existing?.pendingSync ?? false,
          syncPositionTicks: existing?.syncPositionTicks,
          syncPlayed: existing?.syncPlayed,
          syncUpdatedAtMicros: existing?.syncUpdatedAtMicros,
        );
      }
    }

    var migrated = 0;
    database.transaction((db) {
      final stmt = db.prepare('''
        INSERT OR IGNORE INTO playback_progress (
          server_id,
          user_id,
          item_id,
          position_ticks,
          played,
          last_played_at,
          pending_sync,
          sync_position_ticks,
          sync_played,
          sync_updated_at
        ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
      ''');
      try {
        for (final entry in merged.entries) {
          final k = entry.key;
          final v = entry.value;
          stmt.execute([
            k.serverId,
            k.userId,
            k.itemId,
            v.positionTicks,
            (v.syncPlayed ?? false) ? 1 : 0,
            v.lastPlayedAtMicros,
            v.pendingSync ? 1 : 0,
            v.syncPositionTicks,
            v.syncPlayed == null ? null : (v.syncPlayed! ? 1 : 0),
            v.syncUpdatedAtMicros,
          ]);
          migrated++;
        }
      } finally {
        stmt.dispose();
      }
      db.execute(
        '''
        INSERT INTO app_meta (key, value) VALUES (?, '1')
        ON CONFLICT(key) DO UPDATE SET value = '1';
        ''',
        [progressMigrationKey],
      );
    });

    if (migrated > 0) {
      _log.info(
        'Migrated $migrated legacy playback progress entries into SQLite',
      );
    }
    return migrated;
  }

  /// Migrates legacy `downloads/index.json` into `download_records` and renames
  /// the old file to `index.json.migrated.bak`.
  static Future<int> migrateDownloadIndexIfNeeded(
    SakugaDatabase database,
    Directory downloadsRoot,
  ) async {
    if (database.readMeta(downloadIndexMigrationKey) == '1') return 0;

    final indexFile = File(
      '${downloadsRoot.path}${Platform.pathSeparator}index.json',
    );
    if (!await indexFile.exists()) {
      database.writeMeta(downloadIndexMigrationKey, '1');
      return 0;
    }

    final records = <DownloadRecord>[];
    var corrupted = false;
    try {
      final decoded = jsonDecode(await indexFile.readAsString());
      if (decoded is Map<String, dynamic> && decoded['records'] is List) {
        for (final raw in decoded['records'] as List) {
          if (raw is Map) {
            try {
              records.add(
                DownloadRecord.fromJson(raw.cast<String, dynamic>()),
              );
            } catch (_) {
              // Skip malformed individual record while preserving valid ones.
            }
          }
        }
      } else {
        corrupted = true;
      }
    } catch (error, stackTrace) {
      corrupted = true;
      _log.warning(
        'Failed to parse legacy downloads/index.json; skipping corrupt index',
        error,
        stackTrace,
      );
    }

    database.transaction((db) {
      if (records.isNotEmpty) {
        final stmt = db.prepare('''
          INSERT OR IGNORE INTO download_records (
            id,
            server_id,
            user_id,
            item_id,
            series_id,
            status,
            created_at,
            updated_at,
            payload_json
          ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?);
        ''');
        try {
          for (final record in records) {
            stmt.execute([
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
          stmt.dispose();
        }
      }
      db.execute(
        '''
        INSERT INTO app_meta (key, value) VALUES (?, '1')
        ON CONFLICT(key) DO UPDATE SET value = '1';
        ''',
        [downloadIndexMigrationKey],
      );
    });

    try {
      final backupName =
          corrupted ? 'index.json.corrupt.bak' : 'index.json.migrated.bak';
      await indexFile.rename(
        '${downloadsRoot.path}${Platform.pathSeparator}$backupName',
      );
    } catch (_) {
      // Best-effort backup rename; migration marker already prevents reruns.
    }

    if (records.isNotEmpty) {
      _log.info(
        'Migrated ${records.length} legacy download records into SQLite',
      );
    }
    return records.length;
  }

  static (String, String, String)? _splitThreeParts(String rest) {
    final parts = rest.split('.');
    if (parts.length != 3) return null;
    try {
      return (
        Uri.decodeComponent(parts[0]),
        Uri.decodeComponent(parts[1]),
        Uri.decodeComponent(parts[2]),
      );
    } on ArgumentError {
      return null;
    }
  }

  static ({int ticks, int micros})? _decodeProgressValue(Object? value) {
    if (value is int) return (ticks: value, micros: 0);
    if (value is! String) return null;
    final parts = value.split(':');
    if (parts.length != 2) return null;
    final ticks = int.tryParse(parts.first);
    final micros = int.tryParse(parts.last);
    if (ticks == null || micros == null) return null;
    return (ticks: ticks, micros: micros);
  }
}

class _LegacyProgressRow {
  const _LegacyProgressRow({
    required this.positionTicks,
    required this.lastPlayedAtMicros,
    required this.pendingSync,
    this.syncPositionTicks,
    this.syncPlayed,
    this.syncUpdatedAtMicros,
  });

  final int positionTicks;
  final int lastPlayedAtMicros;
  final bool pendingSync;
  final int? syncPositionTicks;
  final bool? syncPlayed;
  final int? syncUpdatedAtMicros;
}
