import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sakuga/core/database/legacy_storage_migrator.dart';
import 'package:sakuga/core/database/sakuga_database_io.dart';
import 'package:sakuga/data/media_server/media_models.dart';
import 'package:sakuga/features/downloads/download_models.dart';
import 'package:sakuga/features/downloads/sqlite_download_storage.dart';
import 'package:sakuga/features/player/sqlite_playback_progress_repository.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  late SharedPreferencesAsyncPlatform? originalPrefs;

  setUp(() {
    originalPrefs = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  tearDown(() {
    SharedPreferencesAsyncPlatform.instance = originalPrefs;
  });

  group('SakugaDatabase', () {
    test('initializes schema v1 tables, WAL mode, and survives reopen', () async {
      final tempDir = await Directory.systemTemp.createTemp('sakuga_db_test_');
      addTearDown(() => tempDir.delete(recursive: true));
      final dbPath = '${tempDir.path}${Platform.pathSeparator}sakuga.db';

      final db = await SakugaDatabase.open(path: dbPath);
      expect(db.isClosed, isFalse);
      final version = db.raw.select('PRAGMA user_version;').first.values.first;
      expect(version, sakugaSchemaVersion);
      final mode = db.raw.select('PRAGMA journal_mode;').first.values.first;
      expect(mode.toString().toLowerCase(), 'wal');

      db.writeMeta('test_key', 'hello');
      expect(db.readMeta('test_key'), 'hello');

      expect(
        () => db.transaction((raw) {
          raw.execute(
            "INSERT INTO app_meta (key, value) VALUES ('rolled_back', '1');",
          );
          throw StateError('boom');
        }),
        throwsStateError,
      );
      expect(db.readMeta('rolled_back'), isNull);
      db.close();

      final reopened = await SakugaDatabase.open(path: dbPath);
      addTearDown(reopened.close);
      expect(reopened.readMeta('test_key'), 'hello');
    });
  });

  group('SqlitePlaybackProgressRepository & legacy migration', () {
    test('persists progress, pending sync, and clear/sync semantics', () async {
      final db = SakugaDatabase.openInMemory();
      addTearDown(db.close);
      final repo = SqlitePlaybackProgressRepository(
        databaseProvider: () async => db,
      );

      await repo.save(
        serverId: 'srv-1',
        userId: 'u-1',
        itemId: 'ep-1',
        positionTicks: 100000000,
        pendingSync: true,
      );
      expect(
        await repo.load(serverId: 'srv-1', userId: 'u-1', itemId: 'ep-1'),
        100000000,
      );

      final pending = await repo.loadPendingSync();
      expect(pending, hasLength(1));
      expect(pending.first.positionTicks, 100000000);
      expect(pending.first.played, isFalse);

      // Non-matching markSynced keeps pending sync intact.
      await repo.markSyncedIfMatches(
        serverId: 'srv-1',
        userId: 'u-1',
        itemId: 'ep-1',
        positionTicks: 999,
      );
      expect(await repo.loadPendingSync(), hasLength(1));

      // Matching markSynced clears pending flag while keeping local progress.
      await repo.markSyncedIfMatches(
        serverId: 'srv-1',
        userId: 'u-1',
        itemId: 'ep-1',
        positionTicks: 100000000,
      );
      expect(await repo.loadPendingSync(), isEmpty);
      expect(
        await repo.load(serverId: 'srv-1', userId: 'u-1', itemId: 'ep-1'),
        100000000,
      );

      // Matching clearIfMatches removes the entry.
      await repo.clearIfMatches(
        serverId: 'srv-1',
        userId: 'u-1',
        itemId: 'ep-1',
        positionTicks: 100000000,
      );
      expect(
        await repo.load(serverId: 'srv-1', userId: 'u-1', itemId: 'ep-1'),
        isNull,
      );
    });

    test('migrates legacy SharedPreferences progress and pending sync once', () async {
      final prefs = SharedPreferencesAsync();
      await prefs.setInt('sakuga.playback.v1.nas.user.legacy_int', 70000000);
      await prefs.setString(
        'sakuga.playback.v1.nas.user.ep_2',
        '150000000:1700000000000000',
      );
      await prefs.setString(
        'sakuga.playback.sync.v1.nas.user.ep_2',
        '150000000:1700000000000000:1',
      );

      final db = SakugaDatabase.openInMemory();
      addTearDown(db.close);
      final repo = SqlitePlaybackProgressRepository(
        databaseProvider: () async => db,
        legacyPreferences: prefs,
      );

      final entries = await repo.loadAllEntries(serverId: 'nas', userId: 'user');
      expect(entries['legacy_int']?.positionTicks, 70000000);
      expect(entries['legacy_int']?.lastPlayedAt, isNull);
      expect(entries['ep_2']?.positionTicks, 150000000);
      expect(entries['ep_2']?.lastPlayedAt, isNotNull);

      final pending = await repo.loadPendingSync();
      expect(pending, hasLength(1));
      expect(pending.first.itemId, 'ep_2');
      expect(pending.first.played, isTrue);

      // Second migration call is a no-op.
      final secondRun = await LegacyStorageMigrator.migrateProgressIfNeeded(
        db,
        prefs,
      );
      expect(secondRun, 0);
    });

    test('setPlayedBatch writes played/unplayed and clears pending sync', () async {
      final db = SakugaDatabase.openInMemory();
      addTearDown(db.close);
      final repo = SqlitePlaybackProgressRepository(
        databaseProvider: () async => db,
      );

      await repo.save(
        serverId: 'webdav',
        userId: 'user',
        itemId: 'ep-1',
        positionTicks: 90000000,
        pendingSync: true,
      );
      await repo.setPlayedBatch(
        serverId: 'webdav',
        userId: 'user',
        itemIds: const ['ep-1', 'ep-2'],
        played: true,
      );

      final ep1 = await repo.loadEntry(
        serverId: 'webdav',
        userId: 'user',
        itemId: 'ep-1',
      );
      final ep2 = await repo.loadEntry(
        serverId: 'webdav',
        userId: 'user',
        itemId: 'ep-2',
      );
      expect(ep1?.played, isTrue);
      expect(ep1?.positionTicks, 0);
      expect(ep2?.played, isTrue);
      expect(await repo.loadPendingSync(), isEmpty);

      await repo.setPlayedBatch(
        serverId: 'webdav',
        userId: 'user',
        itemIds: const ['ep-1'],
        played: false,
      );
      final unplayed = await repo.loadEntry(
        serverId: 'webdav',
        userId: 'user',
        itemId: 'ep-1',
      );
      expect(unplayed?.played, isFalse);
      expect(unplayed?.positionTicks, 0);
    });
  });

  group('SqliteDownloadStorage & legacy index.json migration', () {
    DownloadRecord sampleRecord(
      String itemId, {
      DownloadStatus status = DownloadStatus.completed,
    }) {
      final now = DateTime.utc(2026, 12, 1, 10, 0);
      return DownloadRecord(
        id: DownloadRecord.buildId('srv-1', 'u-1', itemId),
        serverId: 'srv-1',
        userId: 'u-1',
        itemId: itemId,
        seriesId: 'series-1',
        snapshot: OfflineMediaSnapshot(
          id: itemId,
          name: 'Episode $itemId',
          type: MediaType.episode,
          seriesId: 'series-1',
          seriesName: 'Frieren',
        ),
        status: status,
        quality: DownloadQuality.original,
        createdAt: now,
        updatedAt: now,
      );
    }

    test('migrates legacy downloads/index.json and renames backup', () async {
      final tempDir = await Directory.systemTemp.createTemp('sakuga_dl_mig_');
      addTearDown(() => tempDir.delete(recursive: true));

      final downloadsDir = Directory(
        '${tempDir.path}${Platform.pathSeparator}downloads',
      );
      await downloadsDir.create(recursive: true);
      final legacyIndex = File(
        '${downloadsDir.path}${Platform.pathSeparator}index.json',
      );
      await legacyIndex.writeAsString(
        jsonEncode({
          'version': 1,
          'records': [sampleRecord('ep-1').toJson(), sampleRecord('ep-2').toJson()],
        }),
      );

      final db = SakugaDatabase.openInMemory();
      addTearDown(db.close);
      final storage = SqliteDownloadStorage(
        databaseProvider: () async => db,
        rootDirectoryProvider: () async => tempDir,
      );

      final loaded = await storage.loadRecords();
      expect(loaded.map((r) => r.itemId).toSet(), {'ep-1', 'ep-2'});
      expect(await legacyIndex.exists(), isFalse);
      expect(
        await File(
          '${downloadsDir.path}${Platform.pathSeparator}index.json.migrated.bak',
        ).exists(),
        isTrue,
      );

      // Atomic upsert + delete via saveRecords
      await storage.saveRecords([
        sampleRecord('ep-2', status: DownloadStatus.paused),
        sampleRecord('ep-3'),
      ]);
      final reloaded = await storage.loadRecords();
      expect(reloaded.map((r) => r.itemId).toSet(), {'ep-2', 'ep-3'});
      expect(
        reloaded.firstWhere((r) => r.itemId == 'ep-2').status,
        DownloadStatus.paused,
      );
    });

    test('handles corrupt legacy index.json gracefully without crashing', () async {
      final tempDir = await Directory.systemTemp.createTemp('sakuga_dl_bad_');
      addTearDown(() => tempDir.delete(recursive: true));

      final downloadsDir = Directory(
        '${tempDir.path}${Platform.pathSeparator}downloads',
      );
      await downloadsDir.create(recursive: true);
      final legacyIndex = File(
        '${downloadsDir.path}${Platform.pathSeparator}index.json',
      );
      await legacyIndex.writeAsString('{ not valid json');

      final db = SakugaDatabase.openInMemory();
      addTearDown(db.close);
      final storage = SqliteDownloadStorage(
        databaseProvider: () async => db,
        rootDirectoryProvider: () async => tempDir,
      );

      expect(await storage.loadRecords(), isEmpty);
      expect(
        await File(
          '${downloadsDir.path}${Platform.pathSeparator}index.json.corrupt.bak',
        ).exists(),
        isTrue,
      );
    });
  });
}
