import 'dart:async';

import '../../core/database/sakuga_database_io.dart';
import '../../data/media_server/media_models.dart';
import 'skip_rule_repository.dart';

SkipRuleRepository? createSqliteSkipRuleRepository(
  Future<SakugaDatabase?> Function() databaseProvider,
) => SqliteSkipRuleRepository(databaseProvider);

void disposeSqliteSkipRuleRepository(SkipRuleRepository repo) {
  if (repo is SqliteSkipRuleRepository) {
    repo.dispose();
  }
}

Stream<String>? localSkipRuleChangesOf(SkipRuleRepository repo) =>
    repo is SqliteSkipRuleRepository ? repo.changes : null;

class SqliteSkipRuleRepository implements SkipRuleRepository {
  SqliteSkipRuleRepository(this._databaseProvider);

  final Future<SakugaDatabase?> Function() _databaseProvider;
  final _fallback = MemorySkipRuleRepository();
  final _changes = StreamController<String>.broadcast();

  Stream<String> get changes => _changes.stream;

  void dispose() {
    if (!_changes.isClosed) {
      unawaited(_changes.close());
    }
  }

  @override
  Future<SeriesSkipRule?> load({
    required String serverId,
    required String seriesId,
  }) async {
    final db = await _databaseProvider();
    if (db == null) {
      return _fallback.load(serverId: serverId, seriesId: seriesId);
    }
    final rows = db.raw.select(
      '''
      SELECT intro_seconds, outro_seconds, updated_at_ms, deleted
      FROM series_skip_rules
      WHERE server_id = ? AND series_id = ?;
      ''',
      [serverId, seriesId],
    );
    if (rows.isEmpty) return null;
    final row = rows.first;
    if ((row['deleted'] as int) == 1) return null;
    final intro = row['intro_seconds'] as int?;
    final outro = row['outro_seconds'] as int?;
    final rule = SeriesSkipRule(
      serverId: serverId,
      seriesId: seriesId,
      introSeconds: intro != null && intro > 0 ? intro : null,
      outroSeconds: outro != null && outro > 0 ? outro : null,
      updatedAtMs: row['updated_at_ms'] as int,
    );
    return rule.isEmpty ? null : rule;
  }

  @override
  Future<SeriesSkipRule?> save({
    required String serverId,
    required String seriesId,
    int? introSeconds,
    int? outroSeconds,
  }) async {
    final normalizedIntro =
        introSeconds != null && introSeconds > 0 ? introSeconds : null;
    final normalizedOutro =
        outroSeconds != null && outroSeconds > 0 ? outroSeconds : null;
    if (normalizedIntro == null && normalizedOutro == null) {
      await delete(serverId: serverId, seriesId: seriesId);
      return null;
    }
    final db = await _databaseProvider();
    if (db == null) {
      return _fallback.save(
        serverId: serverId,
        seriesId: seriesId,
        introSeconds: normalizedIntro,
        outroSeconds: normalizedOutro,
      );
    }
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    db.raw.execute(
      '''
      INSERT INTO series_skip_rules (
        server_id,
        series_id,
        intro_seconds,
        outro_seconds,
        updated_at_ms,
        deleted,
        gateway_sync_dirty
      ) VALUES (?, ?, ?, ?, ?, 0, 1)
      ON CONFLICT(server_id, series_id) DO UPDATE SET
        intro_seconds      = excluded.intro_seconds,
        outro_seconds      = excluded.outro_seconds,
        updated_at_ms      = excluded.updated_at_ms,
        deleted            = 0,
        gateway_sync_dirty = 1;
      ''',
      [serverId, seriesId, normalizedIntro, normalizedOutro, nowMs],
    );
    if (!_changes.isClosed) _changes.add(serverId);
    return SeriesSkipRule(
      serverId: serverId,
      seriesId: seriesId,
      introSeconds: normalizedIntro,
      outroSeconds: normalizedOutro,
      updatedAtMs: nowMs,
    );
  }

  @override
  Future<void> delete({
    required String serverId,
    required String seriesId,
  }) async {
    final db = await _databaseProvider();
    if (db == null) {
      await _fallback.delete(serverId: serverId, seriesId: seriesId);
      return;
    }
    final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
    db.raw.execute(
      '''
      INSERT INTO series_skip_rules (
        server_id,
        series_id,
        intro_seconds,
        outro_seconds,
        updated_at_ms,
        deleted,
        gateway_sync_dirty
      ) VALUES (?, ?, NULL, NULL, ?, 1, 1)
      ON CONFLICT(server_id, series_id) DO UPDATE SET
        intro_seconds      = NULL,
        outro_seconds      = NULL,
        updated_at_ms      = excluded.updated_at_ms,
        deleted            = 1,
        gateway_sync_dirty = 1;
      ''',
      [serverId, seriesId, nowMs],
    );
    if (!_changes.isClosed) _changes.add(serverId);
  }
}
