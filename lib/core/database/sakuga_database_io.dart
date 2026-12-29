import 'dart:ffi';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:logging/logging.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqlite3/open.dart' as sqlite_open;
import 'package:sqlite3/sqlite3.dart';

final _log = Logger('SakugaDatabase');

const int sakugaSchemaVersion = 3;

bool _linuxOverrideRegistered = false;

void _ensureSqliteLoaded() {
  if (_linuxOverrideRegistered) return;
  _linuxOverrideRegistered = true;
  if (Platform.isLinux) {
    // Ubuntu / Debian ship libsqlite3.so.0 without the -dev libsqlite3.so symlink.
    sqlite_open.open.overrideFor(sqlite_open.OperatingSystem.linux, () {
      try {
        return DynamicLibrary.open('libsqlite3.so');
      } on ArgumentError {
        return DynamicLibrary.open('libsqlite3.so.0');
      }
    });
  }
}

/// Unified local SQLite database for native clients (progress, download index,
/// and WebDAV/SMB metadata cache).
class SakugaDatabase {
  SakugaDatabase._(this._db, {required this.path, required this.isInMemory});

  final Database _db;

  /// Absolute path to the database file, or `':memory:'` when in-memory.
  final String path;
  final bool isInMemory;
  bool _closed = false;

  bool get isClosed => _closed;

  Database get raw {
    if (_closed) {
      throw StateError('SakugaDatabase is already closed');
    }
    return _db;
  }

  /// Opens a persistent database at [path], or the default application support
  /// location when [path] is omitted.
  static Future<SakugaDatabase> open({String? path}) async {
    _ensureSqliteLoaded();
    final resolvedPath = path ?? await _defaultPath();
    final file = File(resolvedPath);
    if (!await file.parent.exists()) {
      await file.parent.create(recursive: true);
    }
    final db = sqlite3.open(resolvedPath);
    final instance = SakugaDatabase._(
      db,
      path: resolvedPath,
      isInMemory: false,
    );
    instance._configureAndMigrate();
    return instance;
  }

  /// Opens an ephemeral in-memory database (for unit tests or headless fallback).
  static SakugaDatabase openInMemory() {
    _ensureSqliteLoaded();
    final db = sqlite3.openInMemory();
    final instance = SakugaDatabase._(
      db,
      path: ':memory:',
      isInMemory: true,
    );
    instance._configureAndMigrate();
    return instance;
  }

  static Future<String> _defaultPath() async {
    final dir = await getApplicationSupportDirectory();
    return '${dir.path}${Platform.pathSeparator}sakuga.db';
  }

  void _configureAndMigrate() {
    if (!isInMemory) {
      _db.execute('PRAGMA journal_mode = WAL;');
    }
    _db.execute('PRAGMA synchronous = NORMAL;');
    _db.execute('PRAGMA foreign_keys = ON;');
    _db.execute('PRAGMA busy_timeout = 5000;');

    final version = _readUserVersion();
    if (version < 1) {
      transaction((db) {
        _createSchemaV1(db);
        _migrateToV2(db);
        _migrateToV3(db);
        db.execute('PRAGMA user_version = $sakugaSchemaVersion;');
      });
    } else if (version < sakugaSchemaVersion) {
      transaction((db) {
        if (version < 2) _migrateToV2(db);
        if (version < 3) _migrateToV3(db);
        db.execute('PRAGMA user_version = $sakugaSchemaVersion;');
      });
    }
  }

  int _readUserVersion() {
    final result = _db.select('PRAGMA user_version;');
    if (result.isEmpty) return 0;
    final value = result.first.values.first;
    return value is int ? value : 0;
  }

  static void _createSchemaV1(Database db) {
    db.execute('''
      CREATE TABLE IF NOT EXISTS app_meta (
        key   TEXT PRIMARY KEY,
        value TEXT NOT NULL
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS playback_progress (
        server_id           TEXT NOT NULL,
        user_id             TEXT NOT NULL,
        item_id             TEXT NOT NULL,
        position_ticks      INTEGER NOT NULL,
        played              INTEGER NOT NULL DEFAULT 0,
        last_played_at      INTEGER NOT NULL DEFAULT 0,
        pending_sync        INTEGER NOT NULL DEFAULT 0,
        sync_position_ticks INTEGER,
        sync_played         INTEGER,
        sync_updated_at     INTEGER,
        PRIMARY KEY (server_id, user_id, item_id)
      );
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_progress_pending
      ON playback_progress (pending_sync)
      WHERE pending_sync = 1;
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_progress_recent
      ON playback_progress (server_id, user_id, last_played_at DESC);
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS download_records (
        id            TEXT PRIMARY KEY,
        server_id     TEXT NOT NULL,
        user_id       TEXT NOT NULL,
        item_id       TEXT NOT NULL,
        series_id     TEXT,
        status        TEXT NOT NULL,
        created_at    INTEGER NOT NULL,
        updated_at    INTEGER NOT NULL,
        payload_json  TEXT NOT NULL
      );
    ''');
    db.execute('''
      CREATE INDEX IF NOT EXISTS idx_downloads_series
      ON download_records (server_id, series_id);
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS metadata_bindings (
        server_id        TEXT NOT NULL,
        normalized_path  TEXT NOT NULL,
        provider         TEXT,
        external_id      TEXT,
        media_kind       TEXT NOT NULL,
        season_number    INTEGER,
        match_source     TEXT NOT NULL,
        backdrop_url     TEXT,
        updated_at       INTEGER NOT NULL,
        expires_at       INTEGER,
        PRIMARY KEY (server_id, normalized_path)
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS metadata_entities (
        provider         TEXT NOT NULL,
        external_id      TEXT NOT NULL,
        language         TEXT NOT NULL,
        title            TEXT NOT NULL,
        original_title   TEXT,
        overview         TEXT,
        year             INTEGER,
        rating           REAL,
        official_rating  TEXT,
        poster_url       TEXT,
        backdrop_url     TEXT,
        logo_url         TEXT,
        genres_json      TEXT NOT NULL DEFAULT '[]',
        studios_json     TEXT NOT NULL DEFAULT '[]',
        people_json      TEXT NOT NULL DEFAULT '[]',
        is_ongoing       INTEGER NOT NULL DEFAULT 0,
        fetched_at       INTEGER NOT NULL,
        expires_at       INTEGER NOT NULL,
        PRIMARY KEY (provider, external_id, language)
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS metadata_episodes (
        provider         TEXT NOT NULL,
        external_id      TEXT NOT NULL,
        season_number    INTEGER NOT NULL,
        episode_number   INTEGER NOT NULL,
        title            TEXT,
        overview         TEXT,
        still_url        TEXT,
        runtime_minutes  INTEGER,
        air_date         TEXT,
        fetched_at       INTEGER NOT NULL,
        PRIMARY KEY (provider, external_id, season_number, episode_number)
      );
    ''');
  }

  static void _migrateToV2(Database db) {
    final columns = db.select('PRAGMA table_info(playback_progress);');
    final hasGatewayDirty = columns.any(
      (row) => row['name'] == 'gateway_sync_dirty',
    );
    if (!hasGatewayDirty) {
      db.execute('''
        ALTER TABLE playback_progress
        ADD COLUMN gateway_sync_dirty INTEGER NOT NULL DEFAULT 0;
      ''');
    }

    db.execute('''
      CREATE TABLE IF NOT EXISTS sync_server_meta (
        sync_key      TEXT PRIMARY KEY,
        updated_at_ms INTEGER NOT NULL,
        deleted       INTEGER NOT NULL DEFAULT 0,
        dirty         INTEGER NOT NULL DEFAULT 0
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS sync_binding_tombstones (
        server_sync_key TEXT NOT NULL,
        normalized_path TEXT NOT NULL,
        deleted_at_ms   INTEGER NOT NULL,
        dirty           INTEGER NOT NULL DEFAULT 1,
        PRIMARY KEY (server_sync_key, normalized_path)
      );
    ''');

    db.execute('''
      CREATE TABLE IF NOT EXISTS sync_binding_dirty (
        server_sync_key TEXT NOT NULL,
        normalized_path TEXT NOT NULL,
        PRIMARY KEY (server_sync_key, normalized_path)
      );
    ''');
  }

  static void _migrateToV3(Database db) {
    db.execute('''
      CREATE TABLE IF NOT EXISTS series_skip_rules (
        server_id          TEXT NOT NULL,
        series_id          TEXT NOT NULL,
        intro_seconds      INTEGER,
        outro_seconds      INTEGER,
        updated_at_ms      INTEGER NOT NULL,
        deleted            INTEGER NOT NULL DEFAULT 0,
        gateway_sync_dirty INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (server_id, series_id)
      );
    ''');
  }

  /// Runs [action] inside a `BEGIN IMMEDIATE` transaction, rolling back on error.
  T transaction<T>(T Function(Database db) action) {
    final db = raw;
    db.execute('BEGIN IMMEDIATE;');
    try {
      final result = action(db);
      db.execute('COMMIT;');
      return result;
    } catch (_) {
      try {
        db.execute('ROLLBACK;');
      } catch (_) {}
      rethrow;
    }
  }

  String? readMeta(String key) {
    final rows = raw.select(
      'SELECT value FROM app_meta WHERE key = ?;',
      [key],
    );
    if (rows.isEmpty) return null;
    return rows.first['value'] as String?;
  }

  void writeMeta(String key, String value) {
    raw.execute(
      '''
      INSERT INTO app_meta (key, value) VALUES (?, ?)
      ON CONFLICT(key) DO UPDATE SET value = excluded.value;
      ''',
      [key, value],
    );
  }

  void close() {
    if (_closed) return;
    _closed = true;
    _db.dispose();
  }
}

Future<SakugaDatabase?> openDefaultSakugaDatabase() async {
  if (Platform.environment.containsKey('FLUTTER_TEST')) {
    // Keep unit and widget tests isolated, synchronous, and off real user data.
    return SakugaDatabase.openInMemory();
  }
  try {
    return await SakugaDatabase.open();
  } on MissingPluginException {
    // Headless environments without path_provider registered.
    _log.fine(
      'path_provider unavailable; opening in-memory SakugaDatabase',
    );
    return SakugaDatabase.openInMemory();
  }
}
