import 'dart:async';
import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:sakuga/core/settings/settings.dart';
import 'package:sakuga/data/media_server/media_models.dart';
import 'package:sakuga/data/media_server/media_server_client.dart';
import 'package:sakuga/data/media_server/media_server_factory.dart';
import 'package:sakuga/data/media_server/playback_models.dart';
import 'package:sakuga/data/media_server/server_profile.dart';
import 'package:sakuga/data/media_server/server_repository.dart';
import 'package:sakuga/features/downloads/download_engine.dart';
import 'package:sakuga/features/downloads/download_manager.dart';
import 'package:sakuga/features/downloads/download_models.dart';
import 'package:sakuga/features/downloads/download_platform.dart';
import 'package:sakuga/features/downloads/download_poster_cache.dart';
import 'package:sakuga/features/downloads/download_poster_cache_io.dart';
import 'package:sakuga/features/downloads/download_source_resolver.dart';
import 'package:sakuga/features/downloads/download_storage.dart';
import 'package:sakuga/features/downloads/download_storage_io.dart';
import 'package:sakuga/features/downloads/offline_progress_sync.dart';
import 'package:sakuga/features/player/playback_progress_repository.dart';

class _FakeSession implements PlaybackSession {
  const _FakeSession();
}

class _FakeClient extends Fake implements MediaServerClient {
  _FakeClient(this.server);

  @override
  final ServerProfile server;

  MediaItem? remoteItem;
  final List<({String itemId, Duration position, bool? played})>
      writtenPositions = [];
  final List<({String itemId, bool played})> markedPlayed = [];

  @override
  Future<PlaybackSource> playbackSource(
    String userId,
    String itemId, {
    Duration? startPosition,
    int? maxStreamingBitrate,
    int? maxVideoHeight,
  }) async =>
      PlaybackSource(
        url: '${server.baseUrl}/Videos/$itemId/stream?static=true',
        headers: const {'Authorization': 'Token abc'},
        session: const _FakeSession(),
        mediaSourceId: 'src-1',
        subtitles: const [
          SubtitleSource(
            url: 'https://example.com/sub.ass',
            title: 'Chinese',
            language: 'zh',
            index: 2,
            embedded: false,
          ),
        ],
      );

  @override
  Future<void> stopTranscoding(PlaybackSession session) async {}

  @override
  Future<MediaItem> item(String userId, String itemId) async =>
      remoteItem ??
      MediaItem(id: itemId, name: 'Episode 1', type: MediaType.episode);

  @override
  Future<void> updatePlaybackPosition(
    String userId,
    String itemId, {
    required Duration position,
    bool? played,
    PlaybackSession? session,
  }) async {
    writtenPositions.add((itemId: itemId, position: position, played: played));
  }

  @override
  Future<void> setPlayed(
    String userId,
    String itemId, {
    required bool played,
  }) async {
    markedPlayed.add((itemId: itemId, played: played));
  }
}

class _FakePlatformBridge implements DownloadPlatformBridge {
  DownloadNetworkType network = DownloadNetworkType.wifi;
  final _netController = StreamController<DownloadNetworkType>.broadcast();
  final _actionController =
      StreamController<DownloadNotificationAction>.broadcast();
  int notificationUpdates = 0;

  void emitNetwork(DownloadNetworkType next) {
    network = next;
    _netController.add(next);
  }

  @override
  Future<DownloadNetworkType> currentNetworkType() async => network;

  @override
  Stream<DownloadNetworkType> get networkChanges => _netController.stream;

  @override
  Stream<DownloadNotificationAction> get notificationActions =>
      _actionController.stream;

  @override
  Future<int?> availableStorageBytes() async => 10 * 1024 * 1024 * 1024;

  @override
  Future<void> updateForegroundNotification({
    required String title,
    required String subtitle,
    required int progress,
    required int max,
    required bool indeterminate,
    required bool paused,
    bool waitingWifi = false,
  }) async {
    notificationUpdates++;
  }

  @override
  Future<void> stopForegroundNotification() async {}

  @override
  Future<void> showCompletedNotification({
    required String title,
    required String body,
  }) async {}

  @override
  void dispose() {
    _netController.close();
    _actionController.close();
  }
}

class _FakeTransferRunner implements DownloadTransferRunner {
  _FakeTransferRunner({this.holdCompleter});

  final Completer<void>? holdCompleter;

  @override
  Future<DownloadTransferResult> download({
    required DownloadSource source,
    required String itemDirectory,
    required DownloadCancelToken cancelToken,
    required DownloadProgressCallback onProgress,
    String? trustedCertificateSha256,
  }) async {
    onProgress(500, 1000, 1000);
    if (holdCompleter != null) {
      final cancelComp = Completer<void>();
      cancelToken.addListener(() {
        if (!cancelComp.isCompleted) cancelComp.complete();
      });
      await Future.any([holdCompleter!.future, cancelComp.future]);
    }
    if (cancelToken.isCancelled) throw const DownloadCancelledException();
    onProgress(1000, 1000, 1000);
    return DownloadTransferResult(
      mediaFileName: 'media.${source.suggestedExtension}',
      totalBytes: 1000,
    );
  }
}

class _InMemoryDownloadStorage implements DownloadStorage {
  List<DownloadRecord> stored = [];

  @override
  Future<List<DownloadRecord>> loadRecords() async => List.of(stored);

  @override
  Future<void> saveRecords(List<DownloadRecord> records) async {
    stored = List.of(records);
  }

  @override
  Future<String> itemDirectoryPath(String serverId, String itemId) async =>
      '/tmp/fake/$serverId/$itemId';

  @override
  Future<String?> resolveMediaPath(DownloadRecord record) async => null;

  @override
  Future<String?> resolvePosterPath(DownloadRecord record) async => null;

  @override
  Future<String?> resolveThumbnailPath(DownloadRecord record) async => null;

  @override
  Future<String?> resolveBackdropPath(DownloadRecord record) async => null;

  @override
  Future<String?> resolveSubtitlePath(
    DownloadRecord record,
    OfflineSubtitleFile subtitle,
  ) async =>
      null;

  @override
  Future<void> deleteItemFiles(String serverId, String itemId) async {}

  @override
  Future<void> clearAllFiles() async {
    stored = [];
  }

  @override
  Future<int> totalUsedBytes() async =>
      stored.fold<int>(0, (sum, r) => sum + r.totalBytes);
}

class _InMemoryProgressRepo implements PlaybackProgressRepository {
  final Map<String, PendingProgressSyncEntry> pending = {};

  @override
  Future<int?> load({
    required String serverId,
    required String userId,
    required String itemId,
  }) async =>
      null;

  @override
  Future<SavedPlaybackProgress?> loadEntry({
    required String serverId,
    required String userId,
    required String itemId,
  }) async => null;

  @override
  Future<Map<String, int>> loadAll({
    required String serverId,
    required String userId,
  }) async =>
      const {};

  @override
  Future<Map<String, SavedPlaybackProgress>> loadAllEntries({
    required String serverId,
    required String userId,
  }) async =>
      const {};

  @override
  Future<void> setPlayedBatch({
    required String serverId,
    required String userId,
    required Iterable<String> itemIds,
    required bool played,
  }) async {}

  @override
  Future<void> save({
    required String serverId,
    required String userId,
    required String itemId,
    required int positionTicks,
    bool? played,
    bool pendingSync = false,
  }) async {
    if (pendingSync) {
      pending['$serverId::$userId::$itemId'] = PendingProgressSyncEntry(
        serverId: serverId,
        userId: userId,
        itemId: itemId,
        positionTicks: positionTicks,
        played: played ?? (positionTicks <= 0),
        updatedAt: DateTime.now().toUtc(),
      );
    }
  }

  @override
  Future<void> clearIfMatches({
    required String serverId,
    required String userId,
    required String itemId,
    required int positionTicks,
  }) async {}

  @override
  Future<List<PendingProgressSyncEntry>> loadPendingSync() async =>
      pending.values.toList();

  @override
  Future<void> markSyncedIfMatches({
    required String serverId,
    required String userId,
    required String itemId,
    required int positionTicks,
  }) async {
    final key = '$serverId::$userId::$itemId';
    if (pending[key]?.positionTicks == positionTicks) {
      pending.remove(key);
    }
  }
}

class _StaticServersRepository implements ServerRepository {
  _StaticServersRepository(this.servers);
  final List<ServerProfile> servers;

  @override
  Future<List<ServerProfile>> load() async => servers;

  @override
  Future<void> save(List<ServerProfile> servers) async {}
}

class _FakePosterCache implements DownloadPosterCache {
  final List<({String url, Map<String, String> headers, String dir})> calls = [];
  String? result = 'poster.jpg';

  @override
  Future<String?> cachePoster({
    required String url,
    required Map<String, String> headers,
    required String itemDirectory,
    String fileName = 'poster.jpg',
    DownloadCancelToken? cancelToken,
  }) async {
    calls.add((url: url, headers: headers, dir: itemDirectory));
    return result == null ? null : fileName;
  }
}

class _FakeFileService extends FileService {
  _FakeFileService(this.bytes);

  final List<int> bytes;
  int requests = 0;

  @override
  Future<FileServiceResponse> get(
    String url, {
    Map<String, String>? headers,
  }) async {
    requests++;
    return HttpGetResponse(
      http.StreamedResponse(
        Stream.value(bytes),
        200,
        contentLength: bytes.length,
      ),
    );
  }
}

void main() {
  const jellyfinServer = ServerProfile(
    id: 'srv-jf',
    name: 'Jellyfin',
    baseUrl: 'https://jf.example.com',
    type: MediaServerType.jellyfin,
    userId: 'u1',
  );
  const fnServer = ServerProfile(
    id: 'srv-fn',
    name: 'FnMovie',
    baseUrl: 'https://fn.example.com',
    type: MediaServerType.fnmovie,
    userId: 'u1',
  );
  const episode1 = MediaItem(
    id: 'ep-1',
    name: 'Pilot',
    type: MediaType.episode,
    seriesId: 'series-1',
    seriesName: 'Frieren',
    indexNumber: 1,
    parentIndexNumber: 1,
    runtime: Duration(minutes: 24),
  );

  test('supportsTranscodeDownload matches server capabilities', () {
    expect(supportsTranscodeDownload(jellyfinServer), isTrue);
    expect(supportsTranscodeDownload(fnServer), isFalse);
  });

  test('resolveDownloadSource builds progressive MP4 URL for Jellyfin', () async {
    final client = _FakeClient(jellyfinServer);
    final transcoded = await resolveDownloadSource(
      client: client,
      userId: 'u1',
      item: episode1,
      quality: DownloadQuality.p720,
    );
    expect(transcoded.isTranscoded, isTrue);
    expect(transcoded.suggestedExtension, 'mp4');
    expect(transcoded.url, contains('/Videos/ep-1/stream.mp4'));
    expect(transcoded.url, contains('maxHeight=720'));
    expect(transcoded.url, contains('videoBitRate=4000000'));

    final original = await resolveDownloadSource(
      client: client,
      userId: 'u1',
      item: episode1,
      quality: DownloadQuality.original,
    );
    expect(original.isTranscoded, isFalse);
    expect(original.supportsRange, isTrue);
  });

  test('resolveDownloadSource forces original for FnMovie', () async {
    final client = _FakeClient(fnServer);
    final source = await resolveDownloadSource(
      client: client,
      userId: 'u1',
      item: episode1,
      quality: DownloadQuality.p720,
    );
    expect(source.isTranscoded, isFalse);
    expect(source.url, contains('static=true'));
  });

  test('FileDownloadStorage persists and reloads records atomically', () async {
    final tempDir = await Directory.systemTemp.createTemp('sakuga_dl_test_');
    addTearDown(() => tempDir.delete(recursive: true));

    final storage = FileDownloadStorage(
      rootDirectoryProvider: () async => tempDir,
    );
    final now = DateTime.now().toUtc();
    final record = DownloadRecord(
      id: DownloadRecord.buildId('srv-jf', 'u1', 'ep-1'),
      serverId: 'srv-jf',
      userId: 'u1',
      itemId: 'ep-1',
      seriesId: 'series-1',
      snapshot: OfflineMediaSnapshot.fromMediaItem(episode1),
      quality: DownloadQuality.p720,
      status: DownloadStatus.completed,
      bytesDownloaded: 2048,
      totalBytes: 2048,
      mediaFileName: 'media.mp4',
      createdAt: now,
      updatedAt: now,
    );

    await storage.saveRecords([record]);
    final loaded = await storage.loadRecords();
    expect(loaded, hasLength(1));
    expect(loaded.first.itemId, 'ep-1');
    expect(loaded.first.quality, DownloadQuality.p720);
    expect(loaded.first.snapshot.seriesName, 'Frieren');

    await storage.clearAllFiles();
    expect(await storage.loadRecords(), isEmpty);
  });

  test('DownloadManager enqueues, completes, and pauses on cellular', () async {
    final storage = _InMemoryDownloadStorage();
    final bridge = _FakePlatformBridge();
    final hold = Completer<void>();
    final runner = _FakeTransferRunner(holdCompleter: hold);
    final client = _FakeClient(jellyfinServer);

    final container = ProviderContainer(
      overrides: [
        downloadStorageProvider.overrideWithValue(storage),
        downloadPlatformBridgeProvider.overrideWithValue(bridge),
        downloadTransferRunnerProvider.overrideWithValue(runner),
        serverRepositoryProvider.overrideWithValue(
          _StaticServersRepository([jellyfinServer]),
        ),
        mediaServerClientProvider.overrideWith((_, _) => client),
        initialSettingsProvider.overrideWithValue(
          const AppSettings(downloadWifiOnly: true, downloadMaxConcurrent: 2),
        ),
      ],
    );
    addTearDown(container.dispose);

    await container.read(serversProvider.future);
    final notifier = container.read(downloadManagerProvider.notifier);
    await Future<void>.delayed(Duration.zero);

    await notifier.enqueueItem(
      serverId: jellyfinServer.id,
      userId: 'u1',
      item: episode1,
      quality: DownloadQuality.p720,
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(
      container.read(downloadManagerProvider).findByItemId('ep-1')?.status,
      DownloadStatus.downloading,
    );

    // Switch to cellular -> auto-paused waiting for Wi-Fi.
    bridge.emitNetwork(DownloadNetworkType.cellular);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(
      container.read(downloadManagerProvider).findByItemId('ep-1')?.status,
      DownloadStatus.pausedWaitingWifi,
    );

    // Return to Wi-Fi and let transfer complete.
    hold.complete();
    bridge.emitNetwork(DownloadNetworkType.wifi);
    await Future<void>.delayed(const Duration(milliseconds: 40));
    final finished =
        container.read(downloadManagerProvider).findByItemId('ep-1');
    expect(finished?.status, DownloadStatus.completed);
    expect(finished?.totalBytes, 1000);
  });

  test('OfflineProgressSync writes back pending progress and respects newer remote timestamp', () async {
    final bridge = _FakePlatformBridge()..network = DownloadNetworkType.wifi;
    final progressRepo = _InMemoryProgressRepo();
    final client = _FakeClient(jellyfinServer);

    final container = ProviderContainer(
      overrides: [
        downloadPlatformBridgeProvider.overrideWithValue(bridge),
        playbackProgressRepositoryProvider.overrideWithValue(progressRepo),
        serverRepositoryProvider.overrideWithValue(
          _StaticServersRepository([jellyfinServer]),
        ),
        mediaServerClientProvider.overrideWith((_, _) => client),
      ],
    );
    addTearDown(container.dispose);
    await container.read(serversProvider.future);

    // 1. Offline progress newer than remote -> should write back.
    await progressRepo.save(
      serverId: jellyfinServer.id,
      userId: 'u1',
      itemId: 'ep-1',
      positionTicks: 600 * 10000000,
      played: false,
      pendingSync: true,
    );
    await container.read(offlineProgressSyncProvider.notifier).syncPending();
    expect(client.writtenPositions, hasLength(1));
    expect(client.writtenPositions.first.itemId, 'ep-1');
    expect(progressRepo.pending, isEmpty);

    // 2. Remote has a newer lastPlayedAt -> should skip writeback and clear dirty.
    client.writtenPositions.clear();
    client.remoteItem = MediaItem(
      id: 'ep-2',
      name: 'Ep 2',
      type: MediaType.episode,
      lastPlayedAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
    );
    await progressRepo.save(
      serverId: jellyfinServer.id,
      userId: 'u1',
      itemId: 'ep-2',
      positionTicks: 120 * 10000000,
      played: false,
      pendingSync: true,
    );
    await container.read(offlineProgressSyncProvider.notifier).syncPending();
    expect(client.writtenPositions, isEmpty);
    expect(progressRepo.pending, isEmpty);
  });

  test('preferredDownloadPoster prefers seriesPoster for episodes and poster for movies', () {
    const epThumb = MediaImageResource(
      urlTemplate: 'https://jf.example.com/Items/ep-1/Images/Primary?maxWidth={width}',
      cacheKey: 'ep-1',
    );
    const seriesPoster = MediaImageResource(
      urlTemplate: 'https://jf.example.com/Items/series-1/Images/Primary?maxWidth={width}',
      cacheKey: 'series-1',
    );
    const epWithBoth = MediaItem(
      id: 'ep-1',
      name: 'Pilot',
      type: MediaType.episode,
      poster: epThumb,
      seriesPoster: seriesPoster,
    );
    const movie = MediaItem(
      id: 'mov-1',
      name: 'Movie',
      type: MediaType.movie,
      poster: epThumb,
      seriesPoster: seriesPoster,
    );

    expect(preferredDownloadPoster(epWithBoth), same(seriesPoster));
    expect(preferredDownloadPoster(movie), same(epThumb));
  });

  test('resolveDownloadSource falls back to client.item when snapshot has no poster', () async {
    final client = _FakeClient(jellyfinServer);
    const seriesPoster = MediaImageResource(
      urlTemplate: 'https://jf.example.com/Items/series-1/Images/Primary?maxWidth={width}',
      cacheKey: 'series-1',
      headers: {'X-Emby-Token': 'secret'},
    );
    client.remoteItem = const MediaItem(
      id: 'ep-1',
      name: 'Pilot',
      type: MediaType.episode,
      seriesId: 'series-1',
      seriesPoster: seriesPoster,
    );

    final source = await resolveDownloadSource(
      client: client,
      userId: 'u1',
      item: episode1, // no poster / seriesPoster attached
      quality: DownloadQuality.original,
    );

    expect(
      source.posterUrl,
      'https://jf.example.com/Items/series-1/Images/Primary?maxWidth=600',
    );
    expect(source.posterHeaders, {'X-Emby-Token': 'secret'});
  });

  test('ArtworkDownloadPosterCache writes poster.jpg and skips re-downloading existing file', () async {
    final tempDir = await Directory.systemTemp.createTemp('sakuga_poster_test_');
    addTearDown(() => tempDir.delete(recursive: true));

    final fileService = _FakeFileService([0xFF, 0xD8, 0xFF, 0xD9]);
    final cache = ArtworkDownloadPosterCache(
      fileService: fileService,
      useCacheManager: false,
    );

    final first = await cache.cachePoster(
      url: 'https://jf.example.com/poster.jpg',
      headers: const {'Authorization': 'Token abc'},
      itemDirectory: tempDir.path,
    );
    expect(first, 'poster.jpg');
    expect(fileService.requests, 1);

    final outFile = File('${tempDir.path}${Platform.pathSeparator}poster.jpg');
    expect(await outFile.exists(), isTrue);
    expect(await outFile.readAsBytes(), [0xFF, 0xD8, 0xFF, 0xD9]);

    // Second call reuses existing local file without fetching again.
    final second = await cache.cachePoster(
      url: 'https://jf.example.com/poster.jpg',
      headers: const {'Authorization': 'Token abc'},
      itemDirectory: tempDir.path,
    );
    expect(second, 'poster.jpg');
    expect(fileService.requests, 1);
  });

  test('DownloadManager caches poster on enqueue and preserves it on completion', () async {
    final storage = _InMemoryDownloadStorage();
    final bridge = _FakePlatformBridge();
    final hold = Completer<void>();
    final runner = _FakeTransferRunner(holdCompleter: hold);
    final posterCache = _FakePosterCache();
    final client = _FakeClient(jellyfinServer);
    DownloadSource? capturedSource;

    final container = ProviderContainer(
      overrides: [
        downloadStorageProvider.overrideWithValue(storage),
        downloadPlatformBridgeProvider.overrideWithValue(bridge),
        downloadTransferRunnerProvider.overrideWithValue(runner),
        downloadPosterCacheProvider.overrideWithValue(posterCache),
        downloadSourceResolverProvider.overrideWithValue(({
          required client,
          required userId,
          required item,
          required quality,
          audioStreamIndex,
        }) async {
          final src = await resolveDownloadSource(
            client: client,
            userId: userId,
            item: item,
            quality: quality,
            audioStreamIndex: audioStreamIndex,
          );
          capturedSource = src;
          return src;
        }),
        serverRepositoryProvider.overrideWithValue(
          _StaticServersRepository([jellyfinServer]),
        ),
        mediaServerClientProvider.overrideWith((_, _) => client),
      ],
    );
    addTearDown(container.dispose);

    await container.read(serversProvider.future);
    final notifier = container.read(downloadManagerProvider.notifier);
    await Future<void>.delayed(Duration.zero);

    const seriesPoster = MediaImageResource(
      urlTemplate: 'https://jf.example.com/Items/series-1/Images/Primary?maxWidth={width}',
      cacheKey: 'series-1',
      headers: {'X-Emby-Token': 'abc'},
    );
    const epWithPoster = MediaItem(
      id: 'ep-1',
      name: 'Pilot',
      type: MediaType.episode,
      seriesId: 'series-1',
      seriesName: 'Frieren',
      indexNumber: 1,
      parentIndexNumber: 1,
      seriesPoster: seriesPoster,
    );

    await notifier.enqueueItem(
      serverId: jellyfinServer.id,
      userId: 'u1',
      item: epWithPoster,
      quality: DownloadQuality.original,
    );
    await Future<void>.delayed(const Duration(milliseconds: 20));

    // Poster cached immediately while still downloading.
    expect(posterCache.calls, hasLength(1));
    expect(
      posterCache.calls.first.url,
      'https://jf.example.com/Items/series-1/Images/Primary?maxWidth=600',
    );
    expect(
      container.read(downloadManagerProvider).findByItemId('ep-1')?.posterFileName,
      'poster.jpg',
    );
    expect(
      capturedSource?.posterUrl,
      'https://jf.example.com/Items/series-1/Images/Primary?maxWidth=600',
    );

    // Completing the transfer preserves posterFileName even if runner returns null.
    hold.complete();
    await Future<void>.delayed(const Duration(milliseconds: 30));
    final finished =
        container.read(downloadManagerProvider).findByItemId('ep-1');
    expect(finished?.status, DownloadStatus.completed);
    expect(finished?.posterFileName, 'poster.jpg');
  });
}
