import 'dart:async';

import 'package:sakuga_media/data/media_server/media_models.dart';
import 'package:sakuga_media/data/media_server/server_profile.dart';
import 'package:sakuga_media/data/metadata/metadata_enricher.dart';
import 'package:sakuga_media/data/metadata/metadata_models.dart';
import 'package:sakuga_media/data/webdav/webdav_protocol.dart';

MetadataSourceMode? metadataSourceModeFor(WebDavMetadataMode mode) =>
    switch (mode) {
      WebDavMetadataMode.off => null,
      WebDavMetadataMode.auto => MetadataSourceMode.auto,
      WebDavMetadataMode.bangumi => MetadataSourceMode.bangumi,
      WebDavMetadataMode.tmdb => MetadataSourceMode.tmdb,
    };

typedef MetadataUpdateEvent = ({
  String serverId,
  String normalizedPath,
  ResolvedMetadata? resolved,
});

/// Bounded asynchronous scrape queue for Stage-2 progressive enrichment of
/// WebDAV (and future SMB) directory items.
///
/// Deduplicates work by `(serverId, normalizedPath)`, limits concurrency to 2,
/// and supports cancellation tokens when the user navigates away.
class MetadataScrapeQueue {
  MetadataScrapeQueue({
    required this.enricher,
    this.maxConcurrent = 2,
  });

  final MetadataEnricher? enricher;
  final int maxConcurrent;

  final _updates = StreamController<MetadataUpdateEvent>.broadcast();
  final _statsChanged = StreamController<void>.broadcast();
  final _pending = <_ScrapeTask>[];
  final _queuedKeys = <String>{};
  final _completedKeys = <String>{};
  int _active = 0;
  bool _disposed = false;

  Stream<MetadataUpdateEvent> get updates => _updates.stream;
  Stream<void> get statsChanged => _statsChanged.stream;

  /// Enqueues an enrichment task if metadata scraping is enabled.
  /// Returns immediately without blocking UI rendering.
  void enqueue({
    required String serverId,
    required String normalizedPath,
    required bool isDirectory,
    required MetadataMediaKind mediaKind,
    String? displayName,
    List<String> childNames = const [],
    bool? enabledOverride,
    MetadataSourceMode? sourceModeOverride,
    bool fetchEpisodes = false,
    bool forceRefresh = false,
    Object? scopeToken,
  }) {
    if (_disposed) return;
    final activeEnricher = enricher;
    if (activeEnricher == null) return;
    final effectiveEnabled = enabledOverride ?? activeEnricher.config.enabled;
    if (!effectiveEnabled && !forceRefresh) return;

    final norm = WebDavPathCodec.normalizeRelativePath(normalizedPath);
    final key = '$serverId\u0000$norm\u0000$fetchEpisodes';
    if (!forceRefresh && _completedKeys.contains(key)) return;
    if (!forceRefresh) {
      final cached = activeEnricher.store.resolveCached(
        serverId,
        norm,
        language: activeEnricher.config.language,
        includeEpisodes: fetchEpisodes,
      );
      if (cached != null &&
          (!fetchEpisodes ||
              cached.binding.mediaKind != MetadataMediaKind.series ||
              cached.episodes.isNotEmpty)) {
        _completedKeys.add(key);
        return;
      }
    }
    if (!_queuedKeys.add(key)) return;

    _pending.add(
      _ScrapeTask(
        key: key,
        serverId: serverId,
        normalizedPath: norm,
        isDirectory: isDirectory,
        mediaKind: mediaKind,
        displayName: displayName,
        childNames: childNames,
        enabledOverride: enabledOverride,
        sourceModeOverride: sourceModeOverride,
        fetchEpisodes: fetchEpisodes,
        forceRefresh: forceRefresh,
        scopeToken: scopeToken,
      ),
    );
    _pump();
  }

  /// Cancels all queued (not yet started) tasks belonging to [scopeToken].
  void cancelScope(Object scopeToken) {
    _pending.removeWhere((task) {
      if (task.scopeToken == scopeToken) {
        _queuedKeys.remove(task.key);
        return true;
      }
      return false;
    });
  }

  /// Broadcasts a manual match or clear event so active views update at once.
  void notifyChanged({
    required String serverId,
    required String normalizedPath,
    required ResolvedMetadata? resolved,
  }) {
    if (_disposed || _updates.isClosed) return;
    final norm = WebDavPathCodec.normalizeRelativePath(normalizedPath);
    final prefix = '$serverId\u0000$norm\u0000';
    _completedKeys.removeWhere((k) => k.startsWith(prefix));
    _updates.add((
      serverId: serverId,
      normalizedPath: norm,
      resolved: resolved,
    ));
    if (!_statsChanged.isClosed) _statsChanged.add(null);
  }

  /// Resets in-memory deduplication state (e.g. after clearing cache).
  void resetCompleted() {
    _completedKeys.clear();
    if (!_disposed && !_statsChanged.isClosed) _statsChanged.add(null);
  }

  /// Resets in-memory deduplication state for a single server.
  void resetCompletedForServer(String serverId) {
    final prefix = '$serverId\u0000';
    _completedKeys.removeWhere((k) => k.startsWith(prefix));
    if (!_disposed && !_statsChanged.isClosed) _statsChanged.add(null);
  }

  void _pump() {
    if (_disposed) return;
    final activeEnricher = enricher;
    if (activeEnricher == null) return;

    while (_active < maxConcurrent && _pending.isNotEmpty) {
      final task = _pending.removeAt(0);
      _active++;
      final beforeCached = activeEnricher.store.resolveCached(
        task.serverId,
        task.normalizedPath,
        language: activeEnricher.config.language,
        includeEpisodes: task.fetchEpisodes,
      );
      final beforeEpisodeCount = beforeCached?.episodes.length ?? 0;
      unawaited(
        activeEnricher
            .enrichPath(
              serverId: task.serverId,
              normalizedPath: task.normalizedPath,
              isDirectory: task.isDirectory,
              mediaKind: task.mediaKind,
              displayName: task.displayName,
              childNames: task.childNames,
              enabledOverride: task.enabledOverride,
              sourceModeOverride: task.sourceModeOverride,
              fetchEpisodes: task.fetchEpisodes,
              forceRefresh: task.forceRefresh,
            )
            .then((resolved) {
              _completedKeys.add(task.key);
              if (!_disposed && resolved != null && !_updates.isClosed) {
                final changed =
                    task.forceRefresh ||
                    beforeCached == null ||
                    beforeCached.entity.externalId !=
                        resolved.entity.externalId ||
                    resolved.episodes.length != beforeEpisodeCount;
                if (changed) {
                  _updates.add((
                    serverId: task.serverId,
                    normalizedPath: task.normalizedPath,
                    resolved: resolved,
                  ));
                }
              }
            })
            .catchError((Object _) {})
            .whenComplete(() {
              _active--;
              _queuedKeys.remove(task.key);
              if (!_disposed && !_statsChanged.isClosed) {
                _statsChanged.add(null);
              }
              _pump();
            }),
      );
    }
  }

  void dispose() {
    _disposed = true;
    _pending.clear();
    _queuedKeys.clear();
    _updates.close();
    _statsChanged.close();
  }
}

class _ScrapeTask {
  const _ScrapeTask({
    required this.key,
    required this.serverId,
    required this.normalizedPath,
    required this.isDirectory,
    required this.mediaKind,
    required this.fetchEpisodes,
    required this.forceRefresh,
    this.displayName,
    this.childNames = const [],
    this.enabledOverride,
    this.sourceModeOverride,
    this.scopeToken,
  });

  final String key;
  final String serverId;
  final String normalizedPath;
  final bool isDirectory;
  final MetadataMediaKind mediaKind;
  final String? displayName;
  final List<String> childNames;
  final bool? enabledOverride;
  final MetadataSourceMode? sourceModeOverride;
  final bool fetchEpisodes;
  final bool forceRefresh;
  final Object? scopeToken;
}

/// Applies freshly scraped metadata onto an already-loaded [MediaItem] in
/// memory so library grids can update smoothly without re-listing WebDAV.
MediaItem applyResolvedMetadataToItem(
  MediaItem item,
  ResolvedMetadata resolved, {
  MediaImageResource Function(String url)? imageBuilder,
}) {
  final buildImg =
      imageBuilder ??
      (url) => MediaImageResource(urlTemplate: url, cacheKey: 'meta:$url');
  final entity = resolved.entity;
  final manual = resolved.isManual;
  final metaPoster = entity.posterUrl != null && entity.posterUrl!.isNotEmpty
      ? buildImg(entity.posterUrl!)
      : null;
  final metaBackdrop =
      resolved.effectiveBackdropUrl != null &&
          resolved.effectiveBackdropUrl!.isNotEmpty
      ? buildImg(resolved.effectiveBackdropUrl!)
      : null;
  final metaLogo = entity.logoUrl != null && entity.logoUrl!.isNotEmpty
      ? buildImg(entity.logoUrl!)
      : null;

  return MediaItem(
    id: item.id,
    name: manual
        ? entity.title
        : (item.overview == null ? entity.title : item.name),
    type: item.type,
    poster: manual ? (metaPoster ?? item.poster) : (item.poster ?? metaPoster),
    seriesPoster: manual
        ? (metaPoster ?? item.seriesPoster)
        : (item.seriesPoster ?? metaPoster),
    backdrop: manual
        ? (metaBackdrop ?? item.backdrop)
        : (item.backdrop ?? metaBackdrop),
    logo: manual ? (metaLogo ?? item.logo) : (item.logo ?? metaLogo),
    seriesId: item.seriesId,
    seriesName: item.seriesName,
    seasonId: item.seasonId,
    indexNumber: item.indexNumber,
    parentIndexNumber: item.parentIndexNumber,
    played: item.played,
    playbackPosition: item.playbackPosition,
    lastPlayedAt: item.lastPlayedAt,
    primaryImageAspectRatio: item.primaryImageAspectRatio,
    overview: manual
        ? (entity.overview ?? item.overview)
        : (item.overview ?? entity.overview),
    genres: manual
        ? (entity.genres.isNotEmpty ? entity.genres : item.genres)
        : (item.genres.isNotEmpty ? item.genres : entity.genres),
    studios: manual
        ? (entity.studios.isNotEmpty ? entity.studios : item.studios)
        : (item.studios.isNotEmpty ? item.studios : entity.studios),
    people: manual
        ? (entity.people.isNotEmpty ? entity.people : item.people)
        : (item.people.isNotEmpty ? item.people : entity.people),
    officialRating: manual
        ? (entity.officialRating ?? item.officialRating)
        : (item.officialRating ?? entity.officialRating),
    communityRating: manual
        ? (entity.rating ?? item.communityRating)
        : (item.communityRating ?? entity.rating),
    productionYear: manual
        ? (entity.year ?? item.productionYear)
        : (item.productionYear ?? entity.year),
    runtime: item.runtime,
    childCount: item.childCount,
    recursiveItemCount: item.recursiveItemCount,
  );
}
