import 'dart:collection';
import 'dart:math' show Random;

import 'package:dio/dio.dart';

import '../../core/app_exception.dart';
import '../media_server/media_models.dart';
import '../media_server/media_server_client.dart';
import '../media_server/playback_models.dart';
import '../media_server/playback_resource.dart';
import '../media_server/server_profile.dart';
import 'webdav_api.dart';
import 'webdav_auth.dart';
import 'webdav_nfo.dart';
import 'webdav_playback_proxy.dart';
import 'webdav_protocol.dart';

class _WebDavPlaybackSession implements PlaybackSession {
  _WebDavPlaybackSession(this.resource);
  final PlaybackResource resource;
}

class WebDavClient implements MediaServerClient {
  WebDavClient({
    required this.server,
    Dio? dio,
    WebDavPlaybackStarter? startPlayback,
  }) : _startPlayback = startPlayback ?? WebDavPlaybackProxy.start,
       _api = server.baseUrl.trim().isEmpty
           ? null
           : WebDavApi(
               baseUrl: server.baseUrl,
               username: server.username,
               password: server.accessToken,
               dio: dio,
             );

  @override
  final ServerProfile server;
  final WebDavApi? _api;
  final WebDavPlaybackStarter _startPlayback;
  final _codec = WebDavPathCodec();

  static const _maxConcurrentProbe = 6;
  static const _maxSearchDepth = 3;
  static const _maxSearchDirs = 40;
  static const _maxHomeScanDepth = 2;
  static const _maxHomeScanDirs = 24;
  static const _maxHomeItems = 48;

  Future<List<({MediaItem item, DateTime? lastModified})>>?
      _homeDiscoveryFuture;

  @override
  bool get isConfigured => server.baseUrl.trim().isNotEmpty;

  WebDavApi _requireApi() {
    final api = _api;
    if (!isConfigured || api == null) {
      throw const AppException(FailureKind.auth);
    }
    return api;
  }

  String get _effectiveUserId =>
      server.userId.isEmpty ? 'webdav' : server.userId;

  @override
  Future<List<MediaUser>> users() async {
    final api = _requireApi();
    await api.probe();
    return [
      MediaUser(
        id: _effectiveUserId,
        name: server.username.isEmpty ? 'WebDAV' : server.username,
      ),
    ];
  }

  @override
  Future<List<MediaLibrary>> views(String userId) async {
    _requireApi();
    return [
      MediaLibrary(
        id: webDavRootId,
        name: server.name.trim().isEmpty ? 'WebDAV' : server.name.trim(),
        type: MediaLibraryType.unknown,
      ),
    ];
  }

  @override
  Future<List<String>> genres(String userId, String parentId) async => const [];

  @override
  Future<List<int>> years(String userId, String parentId) async => const [];

  @override
  Future<MediaItemsPage> items(
    String userId,
    String parentId, {
    int startIndex = 0,
    int limit = 60,
    Set<MediaType> types = const {
      MediaType.movie,
      MediaType.series,
      MediaType.episode,
      MediaType.video,
      MediaType.musicVideo,
      MediaType.folder,
    },
    MediaSort sort = MediaSort.name,
    String? genre,
    bool? isPlayed,
    int? year,
    bool descending = false,
  }) async {
    final api = _requireApi();
    if (limit <= 0) throw const AppException(FailureKind.invalidData);
    final dirPath = _codec.decode(parentId);
    if (dirPath == null || !_codec.isFolderId(parentId)) {
      throw const AppException(FailureKind.invalidData);
    }
    final entries = await api.listDirectory(dirPath);
    final candidates = entries
        .where((e) => e.isDirectory || e.isVideo)
        .toList();
    final safeStart = startIndex < 0 ? 0 : startIndex;
    final window = safeStart >= candidates.length
        ? const <WebDavEntry>[]
        : candidates.skip(safeStart).take(limit).toList();

    final mapped = await _mapWindowEntries(
      api,
      dirPath,
      parentId,
      entries,
      window,
    );
    final filtered = mapped.where((item) => types.contains(item.type)).toList();
    return MediaItemsPage(
      items: filtered,
      totalRecordCount: candidates.length,
      hasMore: safeStart + window.length < candidates.length,
      nextStartIndex: safeStart + window.length,
    );
  }

  @override
  Future<MediaItem> item(String userId, String itemId) async {
    final api = _requireApi();
    final path = _codec.decode(itemId);
    if (path == null) throw const AppException(FailureKind.invalidData);
    if (_codec.isFolderId(itemId)) {
      final entries = await api.listDirectory(path);
      final folderName = _folderDisplayName(path);
      if (_isSeriesDirectory(entries)) {
        return _buildSeriesItem(
          api,
          folderPath: path,
          folderName: folderName,
          entries: entries,
        );
      }
      final parentPath = WebDavPathCodec.parentPathOf(path);
      final seasonNum = parseSeasonNumberFromName(folderName);
      if (path != '/' && seasonNum != null) {
        final parentEntries = await _tryListDirectory(api, parentPath);
        final parentTvNfo = parentEntries != null
            ? await _fetchNamedNfo(api, parentEntries, 'tvshow.nfo')
            : null;
        final parentArtwork = parentEntries != null
            ? matchDirectoryArtwork(parentEntries)
            : (poster: null, backdrop: null, logo: null);
        final artwork = matchDirectoryArtwork(entries);
        final videos = entries.where((e) => e.isVideo).toList();
        return MediaItem(
          id: itemId,
          name: folderName,
          type: MediaType.season,
          seriesId: _codec.encode(parentPath, isDirectory: true),
          seriesName: parentTvNfo?.title ?? _folderDisplayName(parentPath),
          indexNumber: seasonNum,
          poster: _imageResource(artwork.poster ?? parentArtwork.poster),
          seriesPoster: _imageResource(parentArtwork.poster),
          backdrop: _imageResource(artwork.backdrop ?? parentArtwork.backdrop),
          logo: _imageResource(artwork.logo ?? parentArtwork.logo),
          overview: parentTvNfo?.plot,
          productionYear: parentTvNfo?.year,
          communityRating: parentTvNfo?.rating,
          officialRating: parentTvNfo?.officialRating,
          genres: parentTvNfo?.genres ?? const [],
          studios: parentTvNfo?.studios ?? const [],
          people: parentTvNfo?.people ?? const [],
          childCount: videos.length,
        );
      }
      final tvNfo = await _fetchNamedNfo(api, entries, 'tvshow.nfo');
      final artwork = matchDirectoryArtwork(entries);
      return MediaItem(
        id: itemId,
        name: tvNfo?.title ?? folderName,
        type: MediaType.folder,
        poster: _imageResource(artwork.poster),
        backdrop: _imageResource(artwork.backdrop),
        logo: _imageResource(artwork.logo),
        overview: tvNfo?.plot,
        productionYear: tvNfo?.year,
        communityRating: tvNfo?.rating,
        officialRating: tvNfo?.officialRating,
        genres: tvNfo?.genres ?? const [],
        studios: tvNfo?.studios ?? const [],
        people: tvNfo?.people ?? const [],
        childCount: entries.where((e) => e.isDirectory || e.isVideo).length,
      );
    }

    final parentPath = WebDavPathCodec.parentPathOf(path);
    final parentId = _codec.encode(parentPath, isDirectory: true);
    final entries = await api.listDirectory(parentPath);
    final target = entries
        .where((e) => !e.isDirectory && e.relativePath == path)
        .firstOrNull;
    if (target == null) {
      throw const AppException(FailureKind.invalidData, 'File not found');
    }
    final videos = entries.where((e) => e.isVideo).toList();
    final seriesContext = await _resolveSeriesContext(
      api,
      parentPath: parentPath,
      parentId: parentId,
      parentEntries: entries,
    );
    final movieNfo = videos.length == 1 && seriesContext == null
        ? await _fetchNamedNfo(api, entries, 'movie.nfo')
        : null;
    final videoNfo = await _fetchVideoNfo(api, entries, target);
    return _buildVideoItem(
      video: target,
      siblings: entries,
      videosInDir: videos,
      parentPath: parentPath,
      parentId: parentId,
      videoNfo: videoNfo,
      movieNfo: movieNfo,
      seriesContext: seriesContext,
    );
  }

  @override
  Future<List<MediaItem>> seasons(String userId, String seriesId) async {
    final api = _requireApi();
    final path = _codec.decode(seriesId);
    if (path == null || !_codec.isFolderId(seriesId)) return const [];
    final entries = await api.listDirectory(path);
    final tvNfo = await _fetchNamedNfo(api, entries, 'tvshow.nfo');
    final seriesArtwork = matchDirectoryArtwork(entries);
    final seriesName = tvNfo?.title ?? _folderDisplayName(path);

    final seasonDirs = _seasonSubdirectories(entries);
    if (seasonDirs.isNotEmpty) {
      final result = <MediaItem>[];
      for (var i = 0; i < seasonDirs.length; i += _maxConcurrentProbe) {
        final chunk = seasonDirs.skip(i).take(_maxConcurrentProbe);
        final built = await Future.wait(
          chunk.map((folder) async {
            final childEntries =
                await _tryListDirectory(api, folder.relativePath) ?? const [];
            final childVideos = childEntries.where((e) => e.isVideo).toList();
            final artwork = matchDirectoryArtwork(childEntries);
            final seasonNum = parseSeasonNumberFromName(folder.name) ?? 1;
            return MediaItem(
              id: _codec.encode(folder.relativePath, isDirectory: true),
              name: folder.name,
              type: MediaType.season,
              seriesId: seriesId,
              seriesName: seriesName,
              indexNumber: seasonNum,
              poster: _imageResource(artwork.poster ?? seriesArtwork.poster),
              seriesPoster: _imageResource(seriesArtwork.poster),
              backdrop: _imageResource(
                artwork.backdrop ?? seriesArtwork.backdrop,
              ),
              childCount: childVideos.length,
            );
          }),
        );
        result.addAll(built);
      }
      result.sort((a, b) {
        final na = a.indexNumber ?? 999;
        final nb = b.indexNumber ?? 999;
        if (na == 0 && nb != 0) return 1;
        if (nb == 0 && na != 0) return -1;
        if (na != nb) return na.compareTo(nb);
        return compareNatural(a.name, b.name);
      });
      return result;
    }

    final videos = entries.where((e) => e.isVideo).toList();
    if (videos.isEmpty) return const [];
    return [
      MediaItem(
        id: seriesId,
        name: seriesName,
        type: MediaType.season,
        seriesId: seriesId,
        seriesName: seriesName,
        indexNumber: 1,
        poster: _imageResource(seriesArtwork.poster),
        seriesPoster: _imageResource(seriesArtwork.poster),
        backdrop: _imageResource(seriesArtwork.backdrop),
        childCount: videos.length,
      ),
    ];
  }

  @override
  Future<List<MediaItem>> episodes(
    String userId,
    String seriesId, {
    String? seasonId,
  }) async {
    final api = _requireApi();
    final seriesPath = _codec.decode(seriesId);
    if (seriesPath == null || !_codec.isFolderId(seriesId)) return const [];

    if (seasonId != null && seasonId != seriesId) {
      return _episodesInFolder(
        api,
        seriesId: seriesId,
        seriesPath: seriesPath,
        seasonId: seasonId,
      );
    }

    final seasonList = await seasons(userId, seriesId);
    if (seasonList.isEmpty) return const [];
    if (seasonList.length == 1 && seasonList.single.id == seriesId) {
      return _episodesInFolder(
        api,
        seriesId: seriesId,
        seriesPath: seriesPath,
        seasonId: seriesId,
      );
    }

    final all = <MediaItem>[];
    for (final season in seasonList) {
      all.addAll(
        await _episodesInFolder(
          api,
          seriesId: seriesId,
          seriesPath: seriesPath,
          seasonId: season.id,
          explicitSeasonNumber: season.indexNumber,
        ),
      );
    }
    _sortEpisodes(all);
    return all;
  }

  Future<List<MediaItem>> _episodesInFolder(
    WebDavApi api, {
    required String seriesId,
    required String seriesPath,
    required String seasonId,
    int? explicitSeasonNumber,
  }) async {
    final folderPath = _codec.decode(seasonId);
    if (folderPath == null || !_codec.isFolderId(seasonId)) return const [];
    final entries = await api.listDirectory(folderPath);
    final videos = entries.where((e) => e.isVideo).toList();
    if (videos.isEmpty) return const [];

    final seriesEntries = folderPath == seriesPath
        ? entries
        : (await _tryListDirectory(api, seriesPath) ?? const <WebDavEntry>[]);
    final tvNfo = await _fetchNamedNfo(api, seriesEntries, 'tvshow.nfo');
    final seriesArtwork = matchDirectoryArtwork(seriesEntries);
    final seasonNum =
        explicitSeasonNumber ??
        (folderPath == seriesPath
            ? null
            : parseSeasonNumberFromName(_folderDisplayName(folderPath)));
    final context = _SeriesContext(
      seriesId: seriesId,
      seasonId: seasonId,
      seriesName: tvNfo?.title ?? _folderDisplayName(seriesPath),
      seasonNumber: seasonNum,
      tvNfo: tvNfo,
      seriesPoster: seriesArtwork.poster,
      seriesBackdrop: seriesArtwork.backdrop,
      seriesLogo: seriesArtwork.logo,
    );

    final nfos = await _fetchVideoNfosBounded(api, entries, videos);
    final items = [
      for (final video in videos)
        _buildVideoItem(
          video: video,
          siblings: entries,
          videosInDir: videos,
          parentPath: folderPath,
          parentId: seasonId,
          videoNfo: nfos[video.relativePath],
          movieNfo: null,
          seriesContext: context,
          forceEpisode: true,
        ),
    ];
    _sortEpisodes(items);
    return items;
  }

  void _sortEpisodes(List<MediaItem> items) {
    items.sort((a, b) {
      final sa = a.parentIndexNumber ?? 1;
      final sb = b.parentIndexNumber ?? 1;
      if (sa == 0 && sb != 0) return 1;
      if (sb == 0 && sa != 0) return -1;
      if (sa != sb) return sa.compareTo(sb);
      final ea = a.indexNumber;
      final eb = b.indexNumber;
      if (ea != null && eb != null && ea != eb) return ea.compareTo(eb);
      return compareNatural(a.name, b.name);
    });
  }

  @override
  Future<List<MediaItem>> resume(String userId, {int limit = 12}) async =>
      const [];

  @override
  Future<List<MediaItem>> latest(String userId, {int limit = 12}) async {
    final api = _requireApi();
    if (limit <= 0) return const [];
    final discovered = await _discoverHomeItems(api);
    if (discovered.isEmpty) return const [];
    final sorted = List.of(discovered)
      ..sort((a, b) {
        final am = a.lastModified;
        final bm = b.lastModified;
        if (am != null && bm != null) {
          final byTime = bm.compareTo(am);
          if (byTime != 0) return byTime;
        } else if (am != null) {
          return -1;
        } else if (bm != null) {
          return 1;
        }
        return compareNatural(a.item.name, b.item.name);
      });
    return sorted.take(limit).map((e) => e.item).toList();
  }

  @override
  Future<List<MediaItem>> randomItems(String userId, {int limit = 8}) async {
    final api = _requireApi();
    if (limit <= 0) return const [];
    final discovered = await _discoverHomeItems(api);
    if (discovered.isEmpty) return const [];
    final withBackdrop = <MediaItem>[];
    final withPosterOnly = <MediaItem>[];
    for (final entry in discovered) {
      final item = entry.item;
      if (item.backdrop != null) {
        withBackdrop.add(item);
      } else if (item.poster != null) {
        withPosterOnly.add(item);
      }
    }
    if (withBackdrop.isEmpty && withPosterOnly.isEmpty) return const [];
    final random = Random();
    withBackdrop.shuffle(random);
    withPosterOnly.shuffle(random);
    return withBackdrop.followedBy(withPosterOnly).take(limit).toList();
  }

  /// Performs a bounded shallow BFS from the WebDAV root to discover playable
  /// media items (series, movies, and standalone videos) for the home page.
  /// Concurrent calls (e.g. `latest` + `randomItems`) share the in-flight scan.
  Future<List<({MediaItem item, DateTime? lastModified})>> _discoverHomeItems(
    WebDavApi api,
  ) {
    final inflight = _homeDiscoveryFuture;
    if (inflight != null) return inflight;
    final future = _runHomeDiscovery(api).whenComplete(() {
      _homeDiscoveryFuture = null;
    });
    _homeDiscoveryFuture = future;
    return future;
  }

  Future<List<({MediaItem item, DateTime? lastModified})>> _runHomeDiscovery(
    WebDavApi api,
  ) async {
    final discovered = <({MediaItem item, DateTime? lastModified})>[];
    final seenIds = <String>{};
    final queue = Queue<({String path, int depth, List<WebDavEntry>? entries})>()
      ..add((path: '/', depth: 0, entries: null));
    var listedDirs = 0;

    while (queue.isNotEmpty && discovered.length < _maxHomeItems) {
      final current = queue.removeFirst();
      List<WebDavEntry> entries;
      if (current.entries != null) {
        entries = current.entries!;
      } else {
        if (listedDirs >= _maxHomeScanDirs) break;
        listedDirs++;
        if (current.path == '/') {
          entries = await api.listDirectory('/');
        } else {
          final fetched = await _tryListDirectory(api, current.path);
          if (fetched == null) continue;
          entries = fetched;
        }
      }

      final parentId = _codec.encode(current.path, isDirectory: true);
      final videos = entries.where((e) => e.isVideo).toList();
      if (videos.isNotEmpty) {
        final remaining = _maxHomeItems - discovered.length;
        final videoWindow = videos.take(remaining).toList();
        final seriesContext = await _resolveSeriesContext(
          api,
          parentPath: current.path,
          parentId: parentId,
          parentEntries: entries,
        );
        final movieNfo = videos.length == 1 && seriesContext == null
            ? await _fetchNamedNfo(api, entries, 'movie.nfo')
            : null;
        final videoNfos = await _fetchVideoNfosBounded(
          api,
          entries,
          videoWindow,
        );
        for (final video in videoWindow) {
          final item = _buildVideoItem(
            video: video,
            siblings: entries,
            videosInDir: videos,
            parentPath: current.path,
            parentId: parentId,
            videoNfo: videoNfos[video.relativePath],
            movieNfo: movieNfo,
            seriesContext: seriesContext,
          );
          if (seenIds.add(item.id)) {
            discovered.add((item: item, lastModified: video.lastModified));
          }
        }
      }

      if (discovered.length >= _maxHomeItems) break;

      final subDirs = entries.where((e) => e.isDirectory).toList();
      final budget = _maxHomeScanDirs - listedDirs;
      if (subDirs.isEmpty || budget <= 0) continue;

      final toInspect = subDirs.take(budget).toList();
      listedDirs += toInspect.length;

      for (var i = 0;
          i < toInspect.length && discovered.length < _maxHomeItems;
          i += _maxConcurrentProbe) {
        final chunk = toInspect.skip(i).take(_maxConcurrentProbe);
        final results = await Future.wait(
          chunk.map((folder) async {
            final childEntries = await _tryListDirectory(
              api,
              folder.relativePath,
            );
            if (childEntries == null || childEntries.isEmpty) {
              return (
                folder: folder,
                item: null as MediaItem?,
                lastModified: null as DateTime?,
                childEntries: null as List<WebDavEntry>?,
              );
            }
            if (_isSeriesDirectory(childEntries)) {
              final series = await _buildSeriesItem(
                api,
                folderPath: folder.relativePath,
                folderName: folder.name,
                entries: childEntries,
              );
              return (
                folder: folder,
                item: series,
                lastModified: _latestModified(
                  folder.lastModified,
                  childEntries,
                ),
                childEntries: null as List<WebDavEntry>?,
              );
            }
            final childDirs = childEntries.where((e) => e.isDirectory).toList();
            final childVideos = childEntries.where((e) => e.isVideo).toList();
            if (childDirs.isEmpty && childVideos.length == 1) {
              final video = childVideos.single;
              final movieNfo = await _fetchNamedNfo(
                api,
                childEntries,
                'movie.nfo',
              );
              final videoNfo = await _fetchVideoNfo(api, childEntries, video);
              final movie = _buildVideoItem(
                video: video,
                siblings: childEntries,
                videosInDir: childVideos,
                parentPath: folder.relativePath,
                parentId: _codec.encode(folder.relativePath, isDirectory: true),
                videoNfo: videoNfo,
                movieNfo: movieNfo,
                seriesContext: null,
              );
              return (
                folder: folder,
                item: movie,
                lastModified: video.lastModified ?? folder.lastModified,
                childEntries: null as List<WebDavEntry>?,
              );
            }
            return (
              folder: folder,
              item: null as MediaItem?,
              lastModified: null as DateTime?,
              childEntries: childEntries,
            );
          }),
        );

        for (final result in results) {
          if (result.item != null) {
            if (discovered.length < _maxHomeItems &&
                seenIds.add(result.item!.id)) {
              discovered.add((
                item: result.item!,
                lastModified: result.lastModified,
              ));
            }
          } else if (result.childEntries != null &&
              current.depth < _maxHomeScanDepth) {
            queue.add((
              path: result.folder.relativePath,
              depth: current.depth + 1,
              entries: result.childEntries,
            ));
          }
        }
      }
    }

    return discovered;
  }

  DateTime? _latestModified(DateTime? base, List<WebDavEntry> entries) {
    var latest = base;
    for (final entry in entries) {
      final ts = entry.lastModified;
      if (ts != null && (latest == null || ts.isAfter(latest))) {
        latest = ts;
      }
    }
    return latest;
  }

  @override
  Future<List<MediaItem>> search(
    String userId,
    String term, {
    int limit = 60,
  }) async {
    final api = _requireApi();
    final needle = term.trim().toLowerCase();
    if (needle.isEmpty || limit <= 0) return const [];

    final results = <MediaItem>[];
    final queue = Queue<({String path, int depth})>()
      ..add((path: '/', depth: 0));
    var scannedDirs = 0;

    while (queue.isNotEmpty &&
        scannedDirs < _maxSearchDirs &&
        results.length < limit) {
      final current = queue.removeFirst();
      scannedDirs++;
      List<WebDavEntry> entries;
      try {
        entries = await api.listDirectory(current.path);
      } catch (_) {
        continue;
      }
      final parentId = _codec.encode(current.path, isDirectory: true);
      final videos = entries.where((e) => e.isVideo).toList();
      for (final entry in entries) {
        if (results.length >= limit) break;
        if (entry.isDirectory) {
          if (entry.name.toLowerCase().contains(needle)) {
            final inspected = await _inspectSubfolder(api, entry);
            results.add(inspected);
          }
          if (current.depth < _maxSearchDepth) {
            queue.add((path: entry.relativePath, depth: current.depth + 1));
          }
        } else if (entry.isVideo &&
            entry.name.toLowerCase().contains(needle)) {
          results.add(
            _buildVideoItem(
              video: entry,
              siblings: entries,
              videosInDir: videos,
              parentPath: current.path,
              parentId: parentId,
              videoNfo: null,
              movieNfo: null,
              seriesContext: null,
            ),
          );
        }
      }
    }
    return results;
  }

  @override
  Future<PlaybackSource> playbackSource(
    String userId,
    String itemId, {
    Duration? startPosition,
    int? maxStreamingBitrate,
    int? maxVideoHeight,
  }) async {
    final api = _requireApi();
    final path = _codec.decode(itemId);
    if (path == null || _codec.isFolderId(itemId)) {
      throw const AppException(FailureKind.invalidData, 'Not a playable file');
    }
    final parentPath = WebDavPathCodec.parentPathOf(path);
    final entries = await api.listDirectory(parentPath);
    final target = entries
        .where((e) => !e.isDirectory && e.relativePath == path)
        .firstOrNull;
    if (target == null) {
      throw const AppException(FailureKind.invalidData, 'File not found');
    }

    final matchedSubs = matchSiblingSubtitles(target, entries);
    final subTargets = [
      for (final sub in matchedSubs)
        (
          uri: sub.entry.uri,
          title: sub.title,
          language: sub.language,
          extension: sub.entry.extension,
        ),
    ];

    final resource = await _startPlayback(
      base: api.base,
      upstream: target.uri,
      fileExtension: target.extension,
      subtitles: subTargets,
      username: server.username,
      password: server.accessToken,
    );

    return PlaybackSource(
      url: resource.url,
      headers: const {},
      session: _WebDavPlaybackSession(resource),
      startPosition: startPosition ?? Duration.zero,
      subtitles: resource.subtitles,
      playMethod: PlayMethod.directPlay,
    );
  }

  @override
  Future<void> stopTranscoding(PlaybackSession session) async {
    if (session is _WebDavPlaybackSession) {
      await session.resource.close();
    }
  }

  @override
  Future<void> reportPlaybackStarted(
    PlaybackSession session, {
    required Duration position,
    required bool isPaused,
    double volume = 100,
  }) async {}

  @override
  Future<void> reportPlaybackProgress(
    PlaybackSession session, {
    required Duration position,
    required bool isPaused,
    double volume = 100,
  }) async {}

  @override
  Future<void> reportPlaybackStopped(
    PlaybackSession session, {
    required Duration position,
    required bool failed,
    double volume = 100,
  }) async {
    await stopTranscoding(session);
  }

  @override
  Future<void> setPlayed(
    String userId,
    String itemId, {
    required bool played,
  }) async {}

  @override
  Future<void> updatePlaybackPosition(
    String userId,
    String itemId, {
    required Duration position,
    bool? played,
    PlaybackSession? session,
  }) async {}

  Future<List<MediaItem>> _mapWindowEntries(
    WebDavApi api,
    String dirPath,
    String parentId,
    List<WebDavEntry> allEntries,
    List<WebDavEntry> window,
  ) async {
    final folders = window.where((e) => e.isDirectory).toList();
    final videos = window.where((e) => e.isVideo).toList();
    final allVideos = allEntries.where((e) => e.isVideo).toList();

    final mappedFolders = <MediaItem>[];
    for (var i = 0; i < folders.length; i += _maxConcurrentProbe) {
      final chunk = folders.skip(i).take(_maxConcurrentProbe);
      mappedFolders.addAll(
        await Future.wait(chunk.map((f) => _inspectSubfolder(api, f))),
      );
    }

    if (videos.isEmpty) return mappedFolders;

    final seriesContext = await _resolveSeriesContext(
      api,
      parentPath: dirPath,
      parentId: parentId,
      parentEntries: allEntries,
    );
    final movieNfo = allVideos.length == 1 && seriesContext == null
        ? await _fetchNamedNfo(api, allEntries, 'movie.nfo')
        : null;
    final videoNfos = await _fetchVideoNfosBounded(api, allEntries, videos);

    return [
      ...mappedFolders,
      for (final video in videos)
        _buildVideoItem(
          video: video,
          siblings: allEntries,
          videosInDir: allVideos,
          parentPath: dirPath,
          parentId: parentId,
          videoNfo: videoNfos[video.relativePath],
          movieNfo: movieNfo,
          seriesContext: seriesContext,
        ),
    ];
  }

  /// Inspects a subfolder's immediate children to classify it as a Series
  /// (`tvshow.nfo`, `Season XX` subfolders, or flat multi-video folder), a
  /// Movie (single video file without subdirectories), or a plain Folder.
  Future<MediaItem> _inspectSubfolder(WebDavApi api, WebDavEntry folder) async {
    final childEntries = await _tryListDirectory(api, folder.relativePath);
    if (childEntries == null || childEntries.isEmpty) {
      return MediaItem(
        id: _codec.encode(folder.relativePath, isDirectory: true),
        name: folder.name,
        type: MediaType.folder,
      );
    }

    if (_isSeriesDirectory(childEntries)) {
      return _buildSeriesItem(
        api,
        folderPath: folder.relativePath,
        folderName: folder.name,
        entries: childEntries,
      );
    }

    final childDirs = childEntries.where((e) => e.isDirectory).toList();
    final childVideos = childEntries.where((e) => e.isVideo).toList();
    if (childDirs.isEmpty && childVideos.length == 1) {
      final video = childVideos.single;
      final movieNfo = await _fetchNamedNfo(api, childEntries, 'movie.nfo');
      final videoNfo = await _fetchVideoNfo(api, childEntries, video);
      return _buildVideoItem(
        video: video,
        siblings: childEntries,
        videosInDir: childVideos,
        parentPath: folder.relativePath,
        parentId: _codec.encode(folder.relativePath, isDirectory: true),
        videoNfo: videoNfo,
        movieNfo: movieNfo,
        seriesContext: null,
      );
    }

    return MediaItem(
      id: _codec.encode(folder.relativePath, isDirectory: true),
      name: folder.name,
      type: MediaType.folder,
    );
  }

  bool _isSeriesDirectory(List<WebDavEntry> entries) {
    final hasTvShowNfo = entries.any(
      (e) => e.isNfo && e.name.toLowerCase() == 'tvshow.nfo',
    );
    if (hasTvShowNfo) return true;
    final subDirs = entries.where((e) => e.isDirectory).toList();
    final videos = entries.where((e) => e.isVideo).toList();
    if (subDirs.isNotEmpty) {
      final seasonDirs = subDirs
          .where((d) => parseSeasonNumberFromName(d.name) != null)
          .toList();
      if (seasonDirs.isNotEmpty && seasonDirs.length == subDirs.length) {
        return true;
      }
      return false;
    }
    return videos.length > 1;
  }

  List<WebDavEntry> _seasonSubdirectories(List<WebDavEntry> entries) {
    final subDirs = entries.where((e) => e.isDirectory).toList();
    final matched = subDirs
        .where((d) => parseSeasonNumberFromName(d.name) != null)
        .toList();
    if (matched.isNotEmpty) return matched;
    final hasTvShowNfo = entries.any(
      (e) => e.isNfo && e.name.toLowerCase() == 'tvshow.nfo',
    );
    return hasTvShowNfo ? subDirs : const [];
  }

  Future<MediaItem> _buildSeriesItem(
    WebDavApi api, {
    required String folderPath,
    required String folderName,
    required List<WebDavEntry> entries,
  }) async {
    final tvNfo = await _fetchNamedNfo(api, entries, 'tvshow.nfo');
    final artwork = matchDirectoryArtwork(entries);
    final seasonDirs = _seasonSubdirectories(entries);
    final directVideos = entries.where((e) => e.isVideo).toList();
    return MediaItem(
      id: _codec.encode(folderPath, isDirectory: true),
      name: tvNfo?.title ?? folderName,
      type: MediaType.series,
      poster: _imageResource(artwork.poster),
      backdrop: _imageResource(artwork.backdrop),
      logo: _imageResource(artwork.logo),
      overview: tvNfo?.plot,
      productionYear: tvNfo?.year,
      communityRating: tvNfo?.rating,
      officialRating: tvNfo?.officialRating,
      genres: tvNfo?.genres ?? const [],
      studios: tvNfo?.studios ?? const [],
      people: tvNfo?.people ?? const [],
      childCount: seasonDirs.isNotEmpty ? seasonDirs.length : 1,
      recursiveItemCount:
          seasonDirs.isEmpty && directVideos.isNotEmpty ? directVideos.length : null,
    );
  }

  Future<_SeriesContext?> _resolveSeriesContext(
    WebDavApi api, {
    required String parentPath,
    required String parentId,
    required List<WebDavEntry> parentEntries,
  }) async {
    final parentTvNfo = await _fetchNamedNfo(api, parentEntries, 'tvshow.nfo');
    if (parentTvNfo != null) {
      final art = matchDirectoryArtwork(parentEntries);
      return _SeriesContext(
        seriesId: parentId,
        seasonId: parentId,
        seriesName: parentTvNfo.title ?? _folderDisplayName(parentPath),
        seasonNumber: null,
        tvNfo: parentTvNfo,
        seriesPoster: art.poster,
        seriesBackdrop: art.backdrop,
        seriesLogo: art.logo,
      );
    }

    if (parentPath != '/') {
      final seasonNum = parseSeasonNumberFromName(
        _folderDisplayName(parentPath),
      );
      final grandPath = WebDavPathCodec.parentPathOf(parentPath);
      final grandEntries = await _tryListDirectory(api, grandPath);
      final grandTvNfo = grandEntries != null
          ? await _fetchNamedNfo(api, grandEntries, 'tvshow.nfo')
          : null;
      if (grandTvNfo != null || (seasonNum != null && grandEntries != null)) {
        final grandArt = matchDirectoryArtwork(grandEntries ?? const []);
        return _SeriesContext(
          seriesId: _codec.encode(grandPath, isDirectory: true),
          seasonId: parentId,
          seriesName: grandTvNfo?.title ?? _folderDisplayName(grandPath),
          seasonNumber: seasonNum,
          tvNfo: grandTvNfo,
          seriesPoster: grandArt.poster,
          seriesBackdrop: grandArt.backdrop,
          seriesLogo: grandArt.logo,
        );
      }
    }

    return null;
  }

  MediaItem _buildVideoItem({
    required WebDavEntry video,
    required List<WebDavEntry> siblings,
    required List<WebDavEntry> videosInDir,
    required String parentPath,
    required String parentId,
    required WebDavNfoMetadata? videoNfo,
    required WebDavNfoMetadata? movieNfo,
    required _SeriesContext? seriesContext,
    bool forceEpisode = false,
  }) {
    final artwork = matchDirectoryArtwork(siblings, video: video);
    final isEpisodic =
        forceEpisode ||
        seriesContext != null ||
        videoNfo?.kind == WebDavNfoKind.episode ||
        videosInDir.length > 1;
    final primaryNfo = videoNfo ?? movieNfo;
    final tvNfo = seriesContext?.tvNfo;
    final parsedNumbers = parseEpisodeNumbersFromName(video.stem);
    final seasonNum =
        videoNfo?.season ??
        seriesContext?.seasonNumber ??
        (isEpisodic ? (parsedNumbers.season ?? 1) : null);
    final episodeNum = videoNfo?.episode ?? parsedNumbers.episode;

    return MediaItem(
      id: _codec.encode(video.relativePath, isDirectory: false),
      name: primaryNfo?.title ?? video.stem,
      type: isEpisodic ? MediaType.episode : MediaType.movie,
      poster: _imageResource(artwork.poster ?? seriesContext?.seriesPoster),
      seriesPoster: _imageResource(seriesContext?.seriesPoster),
      backdrop: _imageResource(
        artwork.backdrop ?? seriesContext?.seriesBackdrop,
      ),
      logo: _imageResource(artwork.logo ?? seriesContext?.seriesLogo),
      seriesId: isEpisodic ? (seriesContext?.seriesId ?? parentId) : null,
      seriesName: isEpisodic
          ? (videoNfo?.showTitle ??
                seriesContext?.seriesName ??
                _folderDisplayName(parentPath))
          : null,
      seasonId: isEpisodic ? (seriesContext?.seasonId ?? parentId) : null,
      parentIndexNumber: seasonNum,
      indexNumber: episodeNum,
      overview: primaryNfo?.plot ?? tvNfo?.plot,
      productionYear: primaryNfo?.year ?? tvNfo?.year,
      communityRating: primaryNfo?.rating ?? tvNfo?.rating,
      officialRating: primaryNfo?.officialRating ?? tvNfo?.officialRating,
      runtime: primaryNfo?.runtime ?? tvNfo?.runtime,
      genres: (primaryNfo?.genres.isNotEmpty ?? false)
          ? primaryNfo!.genres
          : (tvNfo?.genres ?? const []),
      studios: (primaryNfo?.studios.isNotEmpty ?? false)
          ? primaryNfo!.studios
          : (tvNfo?.studios ?? const []),
      people: (primaryNfo?.people.isNotEmpty ?? false)
          ? primaryNfo!.people
          : (tvNfo?.people ?? const []),
    );
  }

  String _folderDisplayName(String path) => path == '/'
      ? (server.name.trim().isEmpty ? 'WebDAV' : server.name.trim())
      : WebDavPathCodec.fileNameOf(path);

  Future<List<WebDavEntry>?> _tryListDirectory(
    WebDavApi api,
    String path,
  ) async {
    try {
      return await api.listDirectory(path);
    } catch (_) {
      return null;
    }
  }

  MediaImageResource? _imageResource(WebDavEntry? entry) {
    if (entry == null) return null;
    final api = _api;
    if (api == null) return null;
    final url = entry.uri.toString();
    return MediaImageResource(
      urlTemplate: url,
      cacheKey: 'webdav:${server.id}:${entry.relativePath}',
      headers: {
        webDavArtworkProfileHeader: server.id,
        webDavArtworkOriginHeader: api.base.origin,
        if (server.username.isNotEmpty)
          webDavArtworkUsernameHeader: server.username,
        if (server.accessToken.isNotEmpty)
          webDavArtworkPasswordHeader: server.accessToken,
      },
    );
  }

  Future<WebDavNfoMetadata?> _fetchNamedNfo(
    WebDavApi api,
    List<WebDavEntry> entries,
    String fileNameLower,
  ) async {
    final nfoEntry = entries
        .where((e) => e.isNfo && e.name.toLowerCase() == fileNameLower)
        .firstOrNull;
    if (nfoEntry == null) return null;
    return api.fetchNfo(nfoEntry);
  }

  Future<WebDavNfoMetadata?> _fetchVideoNfo(
    WebDavApi api,
    List<WebDavEntry> entries,
    WebDavEntry video,
  ) async {
    final targetName = '${video.stem.toLowerCase()}.nfo';
    return _fetchNamedNfo(api, entries, targetName);
  }

  Future<Map<String, WebDavNfoMetadata>> _fetchVideoNfosBounded(
    WebDavApi api,
    List<WebDavEntry> entries,
    List<WebDavEntry> videos,
  ) async {
    final nfosByName = <String, WebDavEntry>{
      for (final e in entries)
        if (e.isNfo) e.name.toLowerCase(): e,
    };
    if (nfosByName.isEmpty) return const {};
    final tasks = <({String videoPath, WebDavEntry nfoEntry})>[];
    for (final video in videos) {
      final nfo = nfosByName['${video.stem.toLowerCase()}.nfo'];
      if (nfo != null) {
        tasks.add((videoPath: video.relativePath, nfoEntry: nfo));
      }
    }
    if (tasks.isEmpty) return const {};

    final result = <String, WebDavNfoMetadata>{};
    for (var i = 0; i < tasks.length; i += _maxConcurrentProbe) {
      final chunk = tasks.skip(i).take(_maxConcurrentProbe);
      final parsed = await Future.wait(
        chunk.map((task) async {
          final meta = await api.fetchNfo(task.nfoEntry);
          return (videoPath: task.videoPath, meta: meta);
        }),
      );
      for (final item in parsed) {
        if (item.meta != null) result[item.videoPath] = item.meta!;
      }
    }
    return result;
  }
}

class _SeriesContext {
  const _SeriesContext({
    required this.seriesId,
    required this.seasonId,
    required this.seriesName,
    required this.seasonNumber,
    required this.tvNfo,
    required this.seriesPoster,
    required this.seriesBackdrop,
    required this.seriesLogo,
  });

  final String seriesId;
  final String seasonId;
  final String seriesName;
  final int? seasonNumber;
  final WebDavNfoMetadata? tvNfo;
  final WebDavEntry? seriesPoster;
  final WebDavEntry? seriesBackdrop;
  final WebDavEntry? seriesLogo;
}
