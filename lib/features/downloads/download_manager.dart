import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/database/sakuga_database.dart';
import '../../core/logging.dart';
import '../../core/settings/settings.dart';
import 'sqlite_download_storage_stub.dart'
    if (dart.library.io) 'sqlite_download_storage.dart'
    as sqlite_downloads;
import '../../data/media_server/media_models.dart';
import '../../data/media_server/media_server_client.dart';
import '../../data/media_server/media_server_factory.dart';
import '../../data/media_server/server_profile.dart';
import '../../data/media_server/server_repository.dart';
import '../library/library_providers.dart';
import 'download_engine.dart';
import 'download_models.dart';
import 'download_platform.dart';
import 'download_poster_cache.dart';
import 'download_source_resolver.dart';
import 'download_storage.dart';

typedef DownloadSourceResolverFn = Future<DownloadSource> Function({
  required MediaServerClient client,
  required String userId,
  required MediaItem item,
  required DownloadQuality quality,
  int? audioStreamIndex,
});

final downloadStorageProvider = Provider<DownloadStorage>(
  (ref) => sqlite_downloads.createSqliteDownloadStorage(
    databaseProvider: ref.watch(sakugaDatabaseProvider),
  ),
);

final downloadTransferRunnerProvider = Provider<DownloadTransferRunner>(
  (ref) => createDefaultDownloadTransferRunner(),
);

final downloadPosterCacheProvider = Provider<DownloadPosterCache>(
  (ref) => createDefaultDownloadPosterCache(),
);

final downloadPlatformBridgeProvider = Provider<DownloadPlatformBridge>((ref) {
  final bridge = createDefaultDownloadPlatformBridge();
  ref.onDispose(bridge.dispose);
  return bridge;
});

final downloadSourceResolverProvider = Provider<DownloadSourceResolverFn>(
  (ref) => resolveDownloadSource,
);

/// Current network type as reported by Android ConnectivityManager.
final downloadNetworkTypeProvider =
    NotifierProvider<DownloadNetworkNotifier, DownloadNetworkType>(
      DownloadNetworkNotifier.new,
    );

class DownloadNetworkNotifier extends Notifier<DownloadNetworkType> {
  StreamSubscription<DownloadNetworkType>? _sub;

  @override
  DownloadNetworkType build() {
    final bridge = ref.watch(downloadPlatformBridgeProvider);
    _sub?.cancel();
    _sub = bridge.networkChanges.listen((type) {
      state = type;
    });
    ref.onDispose(() {
      _sub?.cancel();
    });
    unawaited(refresh());
    return DownloadNetworkType.unknown;
  }

  Future<void> refresh() async {
    final bridge = ref.read(downloadPlatformBridgeProvider);
    final current = await bridge.currentNetworkType();
    if (ref.mounted) state = current;
  }
}

final availableStorageBytesProvider = FutureProvider<int?>(
  (ref) => ref.watch(downloadPlatformBridgeProvider).availableStorageBytes(),
);

class DownloadManagerState {
  const DownloadManagerState({
    this.initialized = false,
    this.records = const {},
    this.totalUsedBytes = 0,
  });

  final bool initialized;
  final Map<String, DownloadRecord> records;
  final int totalUsedBytes;

  List<DownloadRecord> get allRecords => records.values.toList()
    ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

  List<DownloadRecord> get completedRecords =>
      allRecords.where((r) => r.isCompleted).toList();

  List<DownloadRecord> get queuedRecords =>
      allRecords.where((r) => r.status.isInQueue).toList();

  int get activeCount =>
      records.values.where((r) => r.status.isActive).length;

  double get totalSpeedBytesPerSec => records.values
      .where((r) => r.status == DownloadStatus.downloading)
      .fold(0.0, (sum, r) => sum + r.speedBytesPerSec);

  DownloadRecord? findByItemId(
    String itemId, {
    String? serverId,
    String? userId,
  }) {
    if (serverId != null && userId != null) {
      return records[DownloadRecord.buildId(serverId, userId, itemId)];
    }
    for (final record in records.values) {
      if (record.itemId == itemId) return record;
    }
    return null;
  }

  DownloadRecord? findCompleted(
    String itemId, {
    String? serverId,
    String? userId,
  }) {
    final exact = findByItemId(itemId, serverId: serverId, userId: userId);
    if (exact != null && exact.isCompleted) return exact;
    for (final record in records.values) {
      if (record.itemId == itemId && record.isCompleted) return record;
    }
    return null;
  }

  DownloadManagerState copyWith({
    bool? initialized,
    Map<String, DownloadRecord>? records,
    int? totalUsedBytes,
  }) =>
      DownloadManagerState(
        initialized: initialized ?? this.initialized,
        records: records ?? this.records,
        totalUsedBytes: totalUsedBytes ?? this.totalUsedBytes,
      );
}

final downloadManagerProvider =
    NotifierProvider<DownloadManagerNotifier, DownloadManagerState>(
      DownloadManagerNotifier.new,
    );

class DownloadManagerNotifier extends Notifier<DownloadManagerState>
    with LoggingMixin {
  final Map<String, DownloadCancelToken> _activeTokens = {};
  final Map<String, MediaImageResource> _ephemeralPosters = {};
  final Set<String> _runningIds = {};
  StreamSubscription<DownloadNetworkType>? _networkSub;
  StreamSubscription<DownloadNotificationAction>? _actionSub;
  Future<void> _persistTail = Future.value();
  DateTime _lastNotificationUpdate = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  DownloadManagerState build() {
    final bridge = ref.watch(downloadPlatformBridgeProvider);
    _networkSub?.cancel();
    _actionSub?.cancel();
    _networkSub = bridge.networkChanges.listen(_onNetworkChanged);
    _actionSub = bridge.notificationActions.listen(_onNotificationAction);
    ref.onDispose(() {
      _networkSub?.cancel();
      _actionSub?.cancel();
      for (final token in _activeTokens.values) {
        token.cancel();
      }
      _activeTokens.clear();
    });
    unawaited(_initialize());
    return const DownloadManagerState();
  }

  Future<void> _initialize() async {
    final storage = ref.read(downloadStorageProvider);
    final List<DownloadRecord> loaded;
    final int usedBytes;
    try {
      loaded = await storage.loadRecords();
      usedBytes = await storage.totalUsedBytes();
    } catch (_) {
      if (ref.mounted) {
        state = state.copyWith(initialized: true);
      }
      return;
    }
    if (!ref.mounted) return;
    final map = <String, DownloadRecord>{};
    var changed = false;
    for (final record in loaded) {
      // Any task left in preparing/downloading from a previous killed session
      // resumes cleanly as paused so it never auto-burns cellular data.
      if (record.status == DownloadStatus.downloading ||
          record.status == DownloadStatus.preparing) {
        map[record.id] = record.copyWith(
          status: DownloadStatus.paused,
          speedBytesPerSec: 0,
        );
        changed = true;
      } else {
        map[record.id] = record;
      }
    }
    state = DownloadManagerState(
      initialized: true,
      records: map,
      totalUsedBytes: usedBytes,
    );
    if (changed) {
      unawaited(_persist());
    }
    _pumpQueue();
  }

  Future<void> enqueueItem({
    required String serverId,
    required String userId,
    required MediaItem item,
    DownloadQuality? quality,
    int? audioStreamIndex,
    bool allowCellularOnce = false,
    String? seriesId,
    String? seasonId,
  }) =>
      enqueueBatch(
        serverId: serverId,
        userId: userId,
        items: [item],
        quality: quality,
        audioStreamIndex: audioStreamIndex,
        allowCellularOnce: allowCellularOnce,
        seriesId: seriesId,
        seasonId: seasonId,
      );

  Future<int> enqueueBatch({
    required String serverId,
    required String userId,
    required List<MediaItem> items,
    DownloadQuality? quality,
    int? audioStreamIndex,
    bool allowCellularOnce = false,
    String? seriesId,
    String? seasonId,
  }) async {
    if (items.isEmpty) return 0;
    final settings = ref.read(settingsProvider);
    final server = _findServer(serverId);
    final requestedQuality =
        quality ?? DownloadQuality.fromId(settings.downloadQuality);
    final effectiveQuality =
        server != null && !supportsTranscodeDownload(server)
            ? DownloadQuality.original
            : requestedQuality;

    final network = await ref
        .read(downloadPlatformBridgeProvider)
        .currentNetworkType();
    final waitWifi = settings.downloadWifiOnly &&
        !allowCellularOnce &&
        network == DownloadNetworkType.cellular;

    final now = DateTime.now().toUtc();
    final updated = Map<String, DownloadRecord>.of(state.records);
    final postersToCache = <(String, MediaImageResource)>[];
    var added = 0;

    for (final item in items) {
      final id = DownloadRecord.buildId(serverId, userId, item.id);
      final existing = updated[id];
      if (existing != null &&
          (existing.isCompleted || existing.status.isActive)) {
        continue;
      }
      final poster = preferredDownloadPoster(item);
      final thumbnail = preferredDownloadThumbnail(item);
      final backdrop = preferredDownloadBackdrop(item);
      if (poster != null) {
        _ephemeralPosters[id] = poster;
        if (existing?.posterFileName == null) {
          postersToCache.add((id, poster));
        }
      }
      updated[id] = DownloadRecord(
        id: id,
        serverId: serverId,
        userId: userId,
        itemId: item.id,
        seriesId: seriesId ?? item.seriesId,
        seasonId: seasonId ?? item.seasonId,
        snapshot: OfflineMediaSnapshot.fromMediaItem(item),
        quality: effectiveQuality,
        audioStreamIndex: audioStreamIndex,
        status: waitWifi
            ? DownloadStatus.pausedWaitingWifi
            : DownloadStatus.queued,
        posterFileName: existing?.posterFileName,
        thumbnailFileName: existing?.thumbnailFileName,
        backdropFileName: existing?.backdropFileName,
        createdAt: existing?.createdAt ?? now,
        updatedAt: now,
        allowCellularOnce: allowCellularOnce,
      );
      if (thumbnail != null && existing?.thumbnailFileName == null) {
        unawaited(_cacheExtraArtworkIfNeeded(id, thumbnail, 'thumbnail.jpg', 600));
      }
      if (backdrop != null && existing?.backdropFileName == null) {
        unawaited(_cacheExtraArtworkIfNeeded(id, backdrop, 'backdrop.jpg', 1280));
      }
      added++;
    }

    if (added == 0) return 0;
    state = state.copyWith(records: updated);
    await _persist();
    for (final (id, poster) in postersToCache) {
      unawaited(_cachePosterIfNeeded(id, poster));
    }
    _pumpQueue();
    unawaited(_syncNotification(force: true));
    return added;
  }

  Future<void> pauseTask(String id) async {
    final record = state.records[id];
    if (record == null || record.isCompleted) return;
    _activeTokens.remove(id)?.cancel();
    _runningIds.remove(id);
    _updateRecord(
      id,
      (r) => r.copyWith(
        status: DownloadStatus.paused,
        speedBytesPerSec: 0,
        updatedAt: DateTime.now().toUtc(),
      ),
    );
    await _persist();
    _pumpQueue();
    unawaited(_syncNotification(force: true));
  }

  Future<void> resumeTask(String id, {bool allowCellularOnce = false}) async {
    final record = state.records[id];
    if (record == null || record.isCompleted) return;
    final settings = ref.read(settingsProvider);
    final network = await ref
        .read(downloadPlatformBridgeProvider)
        .currentNetworkType();
    final effectiveAllowCellular =
        allowCellularOnce || record.allowCellularOnce;
    final waitWifi = settings.downloadWifiOnly &&
        !effectiveAllowCellular &&
        network == DownloadNetworkType.cellular;
    _updateRecord(
      id,
      (r) => r.copyWith(
        status: waitWifi
            ? DownloadStatus.pausedWaitingWifi
            : DownloadStatus.queued,
        allowCellularOnce: effectiveAllowCellular,
        clearError: true,
        updatedAt: DateTime.now().toUtc(),
      ),
    );
    await _persist();
    _pumpQueue();
    unawaited(_syncNotification(force: true));
  }

  Future<void> retryTask(String id, {bool allowCellularOnce = false}) =>
      resumeTask(id, allowCellularOnce: allowCellularOnce);

  Future<void> pauseAll() async {
    for (final token in _activeTokens.values) {
      token.cancel();
    }
    _activeTokens.clear();
    _ephemeralPosters.clear();
    _runningIds.clear();
    final now = DateTime.now().toUtc();
    final updated = <String, DownloadRecord>{};
    for (final entry in state.records.entries) {
      final r = entry.value;
      updated[entry.key] = r.status.isActive
          ? r.copyWith(
              status: DownloadStatus.paused,
              speedBytesPerSec: 0,
              updatedAt: now,
            )
          : r;
    }
    state = state.copyWith(records: updated);
    await _persist();
    unawaited(_syncNotification(force: true));
  }

  Future<void> resumeAll({bool allowCellularOnce = false}) async {
    final settings = ref.read(settingsProvider);
    final network = await ref
        .read(downloadPlatformBridgeProvider)
        .currentNetworkType();
    final now = DateTime.now().toUtc();
    final updated = <String, DownloadRecord>{};
    for (final entry in state.records.entries) {
      final r = entry.value;
      if (r.status == DownloadStatus.paused ||
          r.status == DownloadStatus.pausedWaitingWifi ||
          r.status == DownloadStatus.failed) {
        final allowCell = allowCellularOnce || r.allowCellularOnce;
        final waitWifi = settings.downloadWifiOnly &&
            !allowCell &&
            network == DownloadNetworkType.cellular;
        updated[entry.key] = r.copyWith(
          status: waitWifi
              ? DownloadStatus.pausedWaitingWifi
              : DownloadStatus.queued,
          allowCellularOnce: allowCell,
          clearError: true,
          updatedAt: now,
        );
      } else {
        updated[entry.key] = r;
      }
    }
    state = state.copyWith(records: updated);
    await _persist();
    _pumpQueue();
    unawaited(_syncNotification(force: true));
  }

  Future<void> cancelTask(String id) => deleteRecords([id]);

  Future<void> deleteRecords(Iterable<String> ids) async {
    final idSet = ids.toSet();
    if (idSet.isEmpty) return;
    final storage = ref.read(downloadStorageProvider);
    final updated = Map<String, DownloadRecord>.of(state.records);
    for (final id in idSet) {
      _activeTokens.remove(id)?.cancel();
      _ephemeralPosters.remove(id);
      _runningIds.remove(id);
      final removed = updated.remove(id);
      if (removed != null) {
        await storage.deleteItemFiles(removed.serverId, removed.itemId);
      }
    }
    final usedBytes = await storage.totalUsedBytes();
    state = state.copyWith(records: updated, totalUsedBytes: usedBytes);
    await _persist();
    _pumpQueue();
    unawaited(_syncNotification(force: true));
  }

  Future<void> clearAll() async {
    for (final token in _activeTokens.values) {
      token.cancel();
    }
    _activeTokens.clear();
    _ephemeralPosters.clear();
    _runningIds.clear();
    await ref.read(downloadStorageProvider).clearAllFiles();
    state = state.copyWith(records: const {}, totalUsedBytes: 0);
    unawaited(_syncNotification(force: true));
  }

  /// Applies auto-clean policy after an episode finishes playback.
  Future<void> onItemWatched({
    required String serverId,
    required String userId,
    required String itemId,
  }) async {
    final mode = DownloadAutoCleanMode.fromName(
      ref.read(settingsProvider).downloadAutoClean,
    );
    if (mode == DownloadAutoCleanMode.off) return;
    final id = DownloadRecord.buildId(serverId, userId, itemId);
    final record = state.records[id];
    if (record == null || !record.isCompleted) return;
    if (mode == DownloadAutoCleanMode.afterWatched) {
      await deleteRecords([id]);
      return;
    }
    if (mode == DownloadAutoCleanMode.keepLatest3 && record.seriesId != null) {
      final sameSeries = state.completedRecords
          .where((r) =>
              r.serverId == serverId &&
              r.userId == userId &&
              r.seriesId == record.seriesId)
          .toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
      if (sameSeries.length > 3) {
        await deleteRecords(sameSeries.skip(3).map((r) => r.id));
      }
    }
  }

  void _onNetworkChanged(DownloadNetworkType network) {
    final settings = ref.read(settingsProvider);
    if (network == DownloadNetworkType.cellular && settings.downloadWifiOnly) {
      // Auto-pause tasks that were not explicitly allowed on cellular.
      var pausedAny = false;
      final now = DateTime.now().toUtc();
      final updated = Map<String, DownloadRecord>.of(state.records);
      for (final entry in state.records.entries) {
        final r = entry.value;
        if (r.status.isActive && !r.allowCellularOnce) {
          _activeTokens.remove(r.id)?.cancel();
          _runningIds.remove(r.id);
          updated[r.id] = r.copyWith(
            status: DownloadStatus.pausedWaitingWifi,
            speedBytesPerSec: 0,
            updatedAt: now,
          );
          pausedAny = true;
        }
      }
      if (pausedAny) {
        state = state.copyWith(records: updated);
        unawaited(_persist());
        unawaited(_syncNotification(force: true));
      }
    } else if (network == DownloadNetworkType.wifi) {
      // Auto-resume tasks waiting for Wi-Fi.
      var resumedAny = false;
      final now = DateTime.now().toUtc();
      final updated = Map<String, DownloadRecord>.of(state.records);
      for (final entry in state.records.entries) {
        final r = entry.value;
        if (r.status == DownloadStatus.pausedWaitingWifi) {
          updated[r.id] = r.copyWith(
            status: DownloadStatus.queued,
            updatedAt: now,
          );
          resumedAny = true;
        }
      }
      if (resumedAny) {
        state = state.copyWith(records: updated);
        unawaited(_persist());
        _pumpQueue();
        unawaited(_syncNotification(force: true));
      }
    }
  }

  void _onNotificationAction(DownloadNotificationAction action) {
    switch (action) {
      case DownloadNotificationAction.pauseAll:
        unawaited(pauseAll());
      case DownloadNotificationAction.resumeAll:
        unawaited(resumeAll());
      case DownloadNotificationAction.resumeCellular:
        unawaited(resumeAll(allowCellularOnce: true));
      case DownloadNotificationAction.cancelAll:
        final ids = state.queuedRecords.map((r) => r.id).toList();
        unawaited(deleteRecords(ids));
    }
  }

  void _pumpQueue() {
    if (!ref.mounted) return;
    final maxConcurrent = ref.read(settingsProvider).downloadMaxConcurrent;
    if (_runningIds.length >= maxConcurrent) return;

    final queued = state.records.values
        .where((r) => r.status == DownloadStatus.queued && !_runningIds.contains(r.id))
        .toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));

    for (final record in queued) {
      if (_runningIds.length >= maxConcurrent) break;
      _runningIds.add(record.id);
      unawaited(_runTask(record.id));
    }
  }

  Future<void> _runTask(String id) async {
    final token = DownloadCancelToken();
    _activeTokens[id] = token;
    DownloadSource? resolvedSource;
    MediaServerClient? client;

    try {
      final record = state.records[id];
      if (record == null) return;

      final server = _findServer(record.serverId);
      if (server == null) {
        throw StateError('Server not configured');
      }
      final activeClient = ref.read(mediaServerClientProvider(server));
      client = activeClient;
      final storage = ref.read(downloadStorageProvider);
      final runner = ref.read(downloadTransferRunnerProvider);
      final resolve = ref.read(downloadSourceResolverProvider);

      _updateRecord(
        id,
        (r) => r.copyWith(
          status: DownloadStatus.preparing,
          clearError: true,
          updatedAt: DateTime.now().toUtc(),
        ),
      );
      unawaited(_syncNotification(force: true));

      final ephemeralPoster = _ephemeralPosters[id];
      final item = record.snapshot.toMediaItem(
        poster:
            record.snapshot.type == MediaType.episode ? null : ephemeralPoster,
        seriesPoster:
            record.snapshot.type == MediaType.episode ? ephemeralPoster : null,
      );
      resolvedSource = await resolve(
        client: activeClient,
        userId: record.userId,
        item: item,
        quality: record.quality,
        audioStreamIndex: record.audioStreamIndex,
      );
      if (token.isCancelled || !ref.mounted) return;

      final itemDir = await storage.itemDirectoryPath(
        record.serverId,
        record.itemId,
      );
      _updateRecord(
        id,
        (r) => r.copyWith(
          status: DownloadStatus.downloading,
          updatedAt: DateTime.now().toUtc(),
        ),
      );

      final result = await runner.download(
        source: resolvedSource,
        itemDirectory: itemDir,
        cancelToken: token,
        trustedCertificateSha256: server.certificateFingerprint,
        onProgress: (downloaded, total, speed) {
          if (!ref.mounted || token.isCancelled) return;
          _updateRecord(
            id,
            (r) => r.copyWith(
              status: DownloadStatus.downloading,
              bytesDownloaded: downloaded,
              totalBytes: total > 0 ? total : r.totalBytes,
              speedBytesPerSec: speed,
            ),
          );
          unawaited(_syncNotification());
        },
      );

      if (token.isCancelled || !ref.mounted) return;
      final usedBytes = await storage.totalUsedBytes();
      _updateRecord(
        id,
        (r) => r.copyWith(
          status: DownloadStatus.completed,
          bytesDownloaded: result.totalBytes,
          totalBytes: result.totalBytes,
          speedBytesPerSec: 0,
          mediaFileName: result.mediaFileName,
          posterFileName: result.posterFileName ?? r.posterFileName,
          thumbnailFileName: result.thumbnailFileName ?? r.thumbnailFileName,
          backdropFileName: result.backdropFileName ?? r.backdropFileName,
          subtitles: result.subtitles,
          clearError: true,
          updatedAt: DateTime.now().toUtc(),
        ),
      );
      _ephemeralPosters.remove(id);
      state = state.copyWith(totalUsedBytes: usedBytes);
      await _persist();

      // If no more active tasks remain, show a completion notification.
      if (state.activeCount == 0) {
        final bridge = ref.read(downloadPlatformBridgeProvider);
        await bridge.stopForegroundNotification();
        await bridge.showCompletedNotification(
          title: 'Sakuga',
          body: '${record.snapshot.name} (${formatByteSize(result.totalBytes)})',
        );
      }
    } on DownloadCancelledException {
      // Status already updated by pause/cancel caller.
    } catch (error, stack) {
      log.warning('Download failed for $id', error, stack);
      if (ref.mounted && !token.isCancelled && state.records.containsKey(id)) {
        _updateRecord(
          id,
          (r) => r.copyWith(
            status: DownloadStatus.failed,
            speedBytesPerSec: 0,
            errorMessage: error.toString(),
            updatedAt: DateTime.now().toUtc(),
          ),
        );
        await _persist();
      }
    } finally {
      if (resolvedSource?.session case final session? when client != null) {
        unawaited(client.stopTranscoding(session).catchError((_) {}));
      }
      _activeTokens.remove(id);
      _runningIds.remove(id);
      if (ref.mounted) {
        _pumpQueue();
        unawaited(_syncNotification(force: true));
      }
    }
  }

  Future<void> _cachePosterIfNeeded(
    String id,
    MediaImageResource poster,
  ) async {
    if (!ref.mounted) return;
    final record = state.records[id];
    if (record == null || record.posterFileName != null) return;
    try {
      final storage = ref.read(downloadStorageProvider);
      final posterCache = ref.read(downloadPosterCacheProvider);
      final itemDir = await storage.itemDirectoryPath(
        record.serverId,
        record.itemId,
      );
      final fileName = await posterCache.cachePoster(
        url: poster.url(width: 600),
        headers: poster.headers,
        itemDirectory: itemDir,
      );
      if (fileName == null || !ref.mounted) return;
      final current = state.records[id];
      if (current == null || current.posterFileName == fileName) return;
      _updateRecord(
        id,
        (r) => r.copyWith(posterFileName: fileName),
      );
      await _persist();
    } catch (_) {
      // Non-fatal: poster caching will be retried when the transfer runs.
    }
  }

  Future<void> _cacheExtraArtworkIfNeeded(
    String id,
    MediaImageResource image,
    String targetFileName,
    int width,
  ) async {
    if (!ref.mounted) return;
    final record = state.records[id];
    if (record == null) return;
    final alreadyHas = targetFileName == 'thumbnail.jpg'
        ? record.thumbnailFileName != null
        : record.backdropFileName != null;
    if (alreadyHas) return;
    try {
      final storage = ref.read(downloadStorageProvider);
      final posterCache = ref.read(downloadPosterCacheProvider);
      final itemDir = await storage.itemDirectoryPath(
        record.serverId,
        record.itemId,
      );
      final fileName = await posterCache.cachePoster(
        url: image.url(width: width),
        headers: image.headers,
        itemDirectory: itemDir,
        fileName: targetFileName,
      );
      if (fileName == null || !ref.mounted) return;
      final current = state.records[id];
      if (current == null) return;
      _updateRecord(
        id,
        (r) => targetFileName == 'thumbnail.jpg'
            ? r.copyWith(thumbnailFileName: fileName)
            : r.copyWith(backdropFileName: fileName),
      );
      await _persist();
    } catch (_) {
      // Non-fatal: artwork caching will be retried when the transfer runs.
    }
  }

  ServerProfile? _findServer(String serverId) {
    final servers = ref.read(serversProvider).value ?? const [];
    for (final s in servers) {
      if (s.id == serverId) return s;
    }
    return null;
  }

  void _updateRecord(
    String id,
    DownloadRecord Function(DownloadRecord) transform,
  ) {
    final current = state.records[id];
    if (current == null) return;
    final next = Map<String, DownloadRecord>.of(state.records);
    next[id] = transform(current);
    state = state.copyWith(records: next);
  }

  Future<void> _persist() {
    final snapshot = state.records.values.toList();
    final storage = ref.read(downloadStorageProvider);
    _persistTail = _persistTail.then((_) => storage.saveRecords(snapshot)).catchError(
      (Object e, StackTrace s) {
        log.severe('Failed to save download index', e, s);
      },
    );
    return _persistTail;
  }

  Future<void> _syncNotification({bool force = false}) async {
    final now = DateTime.now();
    if (!force && now.difference(_lastNotificationUpdate).inMilliseconds < 500) {
      return;
    }
    _lastNotificationUpdate = now;
    final bridge = ref.read(downloadPlatformBridgeProvider);
    final queued = state.queuedRecords;
    final active = queued.where((r) => r.status.isActive).toList();
    final waitingWifi =
        queued.where((r) => r.status == DownloadStatus.pausedWaitingWifi).toList();

    if (active.isEmpty && waitingWifi.isEmpty) {
      await bridge.stopForegroundNotification();
      return;
    }

    if (active.isEmpty && waitingWifi.isNotEmpty) {
      await bridge.updateForegroundNotification(
        title: 'Sakuga · ${waitingWifi.length}',
        subtitle: waitingWifi.first.snapshot.name,
        progress: 0,
        max: 100,
        indeterminate: false,
        paused: true,
        waitingWifi: true,
      );
      return;
    }

    final current = active.firstWhere(
      (r) => r.status == DownloadStatus.downloading,
      orElse: () => active.first,
    );
    final progress = current.progress;
    final speed = state.totalSpeedBytesPerSec;
    final subtitle = progress != null
        ? '${current.snapshot.name} · ${(progress * 100).round()}% · ${formatTransferSpeed(speed)}'
        : '${current.snapshot.name} · ${formatByteSize(current.bytesDownloaded)}';

    await bridge.updateForegroundNotification(
      title: 'Sakuga (${active.length})',
      subtitle: subtitle,
      progress: progress != null ? (progress * 100).round() : 0,
      max: 100,
      indeterminate: progress == null,
      paused: false,
    );
  }
}

/// Groups completed episode downloads by series for the offline library view.
class OfflineSeriesGroup {
  const OfflineSeriesGroup({
    required this.seriesId,
    required this.seriesName,
    required this.serverId,
    required this.userId,
    required this.episodes,
  });

  final String seriesId;
  final String seriesName;
  final String serverId;
  final String userId;
  final List<DownloadRecord> episodes;

  int get totalBytes =>
      episodes.fold(0, (sum, e) => sum + e.totalBytes);

  DownloadRecord get representative => episodes.first;

  DownloadRecord get posterRecord => episodes.firstWhere(
        (e) => e.posterFileName != null && e.posterFileName!.isNotEmpty,
        orElse: () => episodes.first,
      );
}

final activeDownloadCountProvider = Provider<int>(
  (ref) => ref.watch(downloadManagerProvider.select((s) => s.activeCount)),
);

final downloadRecordByItemProvider =
    Provider.family<DownloadRecord?, String>((ref, itemId) {
      final server = ref.watch(activeServerProvider);
      return ref.watch(
        downloadManagerProvider.select(
          (s) => s.findByItemId(
            itemId,
            serverId: server?.id,
            userId: server?.userId,
          ),
        ),
      );
    });
