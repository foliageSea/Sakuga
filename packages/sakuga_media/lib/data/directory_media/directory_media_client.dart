import 'dart:collection';
import 'dart:math' show Random;

import '../../core/app_exception.dart';
import '../media_server/media_models.dart';
import '../media_server/media_server_client.dart';
import '../media_server/playback_models.dart';
import '../media_server/server_profile.dart';
import '../metadata/metadata_models.dart';
import '../metadata/metadata_store.dart';
import '../search/pinyin_matcher.dart';
import '../search/pinyin_title_index.dart';
import '../webdav/webdav_nfo.dart';
import '../webdav/webdav_protocol.dart';

/// Shared directory-browsing media client base for file-tree media sources
/// (WebDAV, OpenList / AList, and future SMB).
///
/// Subclasses supply transport-specific directory listing, NFO fetching,
/// artwork URL construction, authentication/probing (`users`), playback
/// negotiation (`playbackSource`/`stopTranscoding`), and optional server-side
/// search (`nativeSearch`).
abstract class DirectoryMediaClient implements MediaServerClient {
  DirectoryMediaClient({
    required this.server,
    this.metadataStore,
    this.metadataLanguage = 'zh-CN',
    MediaImageResource Function(String url)? externalImageBuilder,
  }) : _externalImageBuilder = externalImageBuilder ?? _defaultExternalImage;

  @override
  final ServerProfile server;
  final MetadataStore? metadataStore;
  final String metadataLanguage;
  final MediaImageResource Function(String url) _externalImageBuilder;

  final codec = WebDavPathCodec();

  String? decodeItemPath(String itemId) => codec.decode(itemId);
  bool isFolderItemId(String itemId) => codec.isFolderId(itemId);

  static MediaImageResource _defaultExternalImage(String url) =>
      MediaImageResource(urlTemplate: url, cacheKey: 'meta:$url');

  static const maxConcurrentProbe = 6;
  static const maxSearchDepth = 3;
  static const maxSearchDirs = 40;
  static const maxHomeScanDepth = 2;
  static const maxHomeScanDirs = 24;
  static const maxHomeItems = 48;

  Future<List<({MediaItem item, DateTime? lastModified})>>?
  _homeDiscoveryFuture;

  String get defaultLabel;

  void requireReady();

  Future<List<WebDavEntry>> listDirectory(String relativePath);

  Future<WebDavNfoMetadata?> fetchNfo(WebDavEntry entry);

  MediaImageResource? imageResourceFor(WebDavEntry? entry);

  /// Optional lowest-priority poster fallback (e.g. cloud-drive thumbnail).
  MediaImageResource? fallbackThumbFor(WebDavEntry entry) => null;

  /// Optional server-side search hook. Return `null` to fall back to bounded
  /// BFS directory crawling.
  Future<List<MediaItem>?> nativeSearch(
    String userId,
    String term, {
    required int limit,
  }) async => null;

  @override
  bool get isConfigured => server.baseUrl.trim().isNotEmpty;

  List<DirectoryLibrary> get configuredLibraries =>
      DirectoryLibrary.normalizeList(server.directoryLibraries);

  List<String> get _discoveryRoots {
    final libs = configuredLibraries;
    return libs.isEmpty ? const ['/'] : [for (final lib in libs) lib.path];
  }

  bool isPathWithinConfiguredLibraries(String relativePath) {
    final libs = configuredLibraries;
    if (libs.isEmpty) return true;
    final normalized = WebDavPathCodec.normalizeRelativePath(relativePath);
    for (final lib in libs) {
      if (lib.path == '/') return true;
      if (normalized == lib.path || normalized.startsWith('${lib.path}/')) {
        return true;
      }
    }
    return false;
  }

  @override
  Future<List<MediaLibrary>> views(String userId) async {
    requireReady();
    final fallbackName = server.name.trim().isEmpty
        ? defaultLabel
        : server.name.trim();
    final libs = configuredLibraries;
    if (libs.isEmpty) {
      return [
        MediaLibrary(
          id: webDavRootId,
          name: fallbackName,
          type: MediaLibraryType.unknown,
        ),
      ];
    }
    return [
      for (final lib in libs)
        MediaLibrary(
          id: codec.encode(lib.path, isDirectory: true),
          name: lib.displayName(rootFallback: fallbackName),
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
    requireReady();
    if (limit <= 0) throw const AppException(FailureKind.invalidData);
    final dirPath = codec.decode(parentId);
    if (dirPath == null || !codec.isFolderId(parentId)) {
      throw const AppException(FailureKind.invalidData);
    }
    final entries = await listDirectory(dirPath);
    final candidates = entries
        .where((e) => e.isDirectory || e.isVideo)
        .toList();
    final safeStart = startIndex < 0 ? 0 : startIndex;
    final window = safeStart >= candidates.length
        ? const <WebDavEntry>[]
        : candidates.skip(safeStart).take(limit).toList();

    final mapped = await _mapWindowEntries(dirPath, parentId, entries, window);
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
    requireReady();
    final path = codec.decode(itemId);
    if (path == null) throw const AppException(FailureKind.invalidData);
    if (codec.isFolderId(itemId)) {
      final entries = await listDirectory(path);
      final folderName = _folderDisplayName(path);
      if (isSeriesDirectory(entries)) {
        return _buildSeriesItem(
          folderPath: path,
          folderName: folderName,
          entries: entries,
        );
      }
      final parentPath = WebDavPathCodec.parentPathOf(path);
      final seasonNum = parseSeasonNumberFromName(folderName);
      if (path != '/' && seasonNum != null) {
        final parentEntries = await tryListDirectory(parentPath);
        final parentTvNfo = parentEntries != null
            ? await _fetchNamedNfo(parentEntries, 'tvshow.nfo')
            : null;
        final parentMeta = _lookupMetadata(parentPath);
        final parentArtwork = parentEntries != null
            ? matchDirectoryArtwork(parentEntries)
            : (poster: null, backdrop: null, logo: null);
        final artwork = matchDirectoryArtwork(entries);
        final videos = entries.where((e) => e.isVideo).toList();
        final manualParent = parentMeta?.isManual ?? false;
        final metaPoster = _externalImage(parentMeta?.entity.posterUrl);
        final metaBackdrop = _externalImage(parentMeta?.effectiveBackdropUrl);
        final metaLogo = _externalImage(parentMeta?.entity.logoUrl);
        final localPoster = imageResourceFor(
          artwork.poster ?? parentArtwork.poster,
        );
        final localSeriesPoster = imageResourceFor(parentArtwork.poster);
        final localBackdrop = imageResourceFor(
          artwork.backdrop ?? parentArtwork.backdrop,
        );
        final localLogo = imageResourceFor(artwork.logo ?? parentArtwork.logo);
        return MediaItem(
          id: itemId,
          name: folderName,
          type: MediaType.season,
          seriesId: codec.encode(parentPath, isDirectory: true),
          seriesName: manualParent
              ? (parentMeta?.entity.title ??
                    parentTvNfo?.title ??
                    _folderDisplayName(parentPath))
              : (parentTvNfo?.title ??
                    parentMeta?.entity.title ??
                    _folderDisplayName(parentPath)),
          indexNumber: seasonNum,
          poster: manualParent
              ? (metaPoster ?? localPoster)
              : (localPoster ?? metaPoster),
          seriesPoster: manualParent
              ? (metaPoster ?? localSeriesPoster)
              : (localSeriesPoster ?? metaPoster),
          backdrop: manualParent
              ? (metaBackdrop ?? localBackdrop)
              : (localBackdrop ?? metaBackdrop),
          logo: manualParent
              ? (metaLogo ?? localLogo)
              : (localLogo ?? metaLogo),
          overview: manualParent
              ? (parentMeta?.entity.overview ?? parentTvNfo?.plot)
              : (parentTvNfo?.plot ?? parentMeta?.entity.overview),
          productionYear: manualParent
              ? (parentMeta?.entity.year ?? parentTvNfo?.year)
              : (parentTvNfo?.year ?? parentMeta?.entity.year),
          communityRating: manualParent
              ? (parentMeta?.entity.rating ?? parentTvNfo?.rating)
              : (parentTvNfo?.rating ?? parentMeta?.entity.rating),
          officialRating: manualParent
              ? (parentMeta?.entity.officialRating ??
                    parentTvNfo?.officialRating)
              : (parentTvNfo?.officialRating ??
                    parentMeta?.entity.officialRating),
          genres: _pickList(
            manualParent,
            parentTvNfo?.genres,
            parentMeta?.entity.genres,
          ),
          studios: _pickList(
            manualParent,
            parentTvNfo?.studios,
            parentMeta?.entity.studios,
          ),
          people: _pickList(
            manualParent,
            parentTvNfo?.people,
            parentMeta?.entity.people,
          ),
          childCount: videos.length,
          externalLinks: parentMeta?.externalLinks ?? const [],
        );
      }
      final tvNfo = await _fetchNamedNfo(entries, 'tvshow.nfo');
      final artwork = matchDirectoryArtwork(entries);
      return MediaItem(
        id: itemId,
        name: tvNfo?.title ?? folderName,
        type: MediaType.folder,
        poster: imageResourceFor(artwork.poster),
        backdrop: imageResourceFor(artwork.backdrop),
        logo: imageResourceFor(artwork.logo),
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
    final parentId = codec.encode(parentPath, isDirectory: true);
    final entries = await listDirectory(parentPath);
    final target = entries
        .where((e) => !e.isDirectory && e.relativePath == path)
        .firstOrNull;
    if (target == null) {
      throw const AppException(FailureKind.invalidData, 'File not found');
    }
    final videos = entries.where((e) => e.isVideo).toList();
    final seriesContext = await _resolveSeriesContext(
      parentPath: parentPath,
      parentId: parentId,
      parentEntries: entries,
    );
    final movieNfo = videos.length == 1 && seriesContext == null
        ? await _fetchNamedNfo(entries, 'movie.nfo')
        : null;
    final videoNfo = await _fetchVideoNfo(entries, target);
    return buildVideoItem(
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
    requireReady();
    final path = codec.decode(seriesId);
    if (path == null || !codec.isFolderId(seriesId)) return const [];
    final entries = await listDirectory(path);
    final tvNfo = await _fetchNamedNfo(entries, 'tvshow.nfo');
    final seriesMeta = _lookupMetadata(path);
    final seriesArtwork = matchDirectoryArtwork(entries);
    final manualSeries = seriesMeta?.isManual ?? false;
    final seriesName = manualSeries
        ? (seriesMeta?.entity.title ?? tvNfo?.title ?? _folderDisplayName(path))
        : (tvNfo?.title ??
              seriesMeta?.entity.title ??
              _folderDisplayName(path));
    final seriesPosterRes = manualSeries
        ? (_externalImage(seriesMeta?.entity.posterUrl) ??
              imageResourceFor(seriesArtwork.poster))
        : (imageResourceFor(seriesArtwork.poster) ??
              _externalImage(seriesMeta?.entity.posterUrl));
    final seriesBackdropRes = manualSeries
        ? (_externalImage(seriesMeta?.effectiveBackdropUrl) ??
              imageResourceFor(seriesArtwork.backdrop))
        : (imageResourceFor(seriesArtwork.backdrop) ??
              _externalImage(seriesMeta?.effectiveBackdropUrl));

    final seasonDirs = _seasonSubdirectories(entries);
    if (seasonDirs.isNotEmpty) {
      final result = <MediaItem>[];
      for (var i = 0; i < seasonDirs.length; i += maxConcurrentProbe) {
        final chunk = seasonDirs.skip(i).take(maxConcurrentProbe);
        final built = await Future.wait(
          chunk.map((folder) async {
            final childEntries =
                await tryListDirectory(folder.relativePath) ?? const [];
            final childVideos = childEntries.where((e) => e.isVideo).toList();
            final artwork = matchDirectoryArtwork(childEntries);
            final seasonNum = parseSeasonNumberFromName(folder.name) ?? 1;
            return MediaItem(
              id: codec.encode(folder.relativePath, isDirectory: true),
              name: folder.name,
              type: MediaType.season,
              seriesId: seriesId,
              seriesName: seriesName,
              indexNumber: seasonNum,
              poster: imageResourceFor(artwork.poster) ?? seriesPosterRes,
              seriesPoster: seriesPosterRes,
              backdrop: imageResourceFor(artwork.backdrop) ?? seriesBackdropRes,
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
        poster: seriesPosterRes,
        seriesPoster: seriesPosterRes,
        backdrop: seriesBackdropRes,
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
    requireReady();
    final seriesPath = codec.decode(seriesId);
    if (seriesPath == null || !codec.isFolderId(seriesId)) return const [];

    if (seasonId != null && seasonId != seriesId) {
      return _episodesInFolder(
        seriesId: seriesId,
        seriesPath: seriesPath,
        seasonId: seasonId,
      );
    }

    final seasonList = await seasons(userId, seriesId);
    if (seasonList.isEmpty) return const [];
    if (seasonList.length == 1 && seasonList.single.id == seriesId) {
      return _episodesInFolder(
        seriesId: seriesId,
        seriesPath: seriesPath,
        seasonId: seriesId,
      );
    }

    final all = <MediaItem>[];
    for (final season in seasonList) {
      all.addAll(
        await _episodesInFolder(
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

  Future<List<MediaItem>> _episodesInFolder({
    required String seriesId,
    required String seriesPath,
    required String seasonId,
    int? explicitSeasonNumber,
  }) async {
    final folderPath = codec.decode(seasonId);
    if (folderPath == null || !codec.isFolderId(seasonId)) return const [];
    final entries = await listDirectory(folderPath);
    final videos = entries.where((e) => e.isVideo).toList();
    if (videos.isEmpty) return const [];

    final seriesEntries = folderPath == seriesPath
        ? entries
        : (await tryListDirectory(seriesPath) ?? const <WebDavEntry>[]);
    final tvNfo = await _fetchNamedNfo(seriesEntries, 'tvshow.nfo');
    final seriesMeta = _lookupMetadata(seriesPath, includeEpisodes: true);
    final seriesArtwork = matchDirectoryArtwork(seriesEntries);
    final seasonNum =
        explicitSeasonNumber ??
        (folderPath == seriesPath
            ? null
            : parseSeasonNumberFromName(_folderDisplayName(folderPath)));
    final manualSeries = seriesMeta?.isManual ?? false;
    final context = DirectorySeriesContext(
      seriesId: seriesId,
      seasonId: seasonId,
      seriesName: manualSeries
          ? (seriesMeta?.entity.title ??
                tvNfo?.title ??
                _folderDisplayName(seriesPath))
          : (tvNfo?.title ??
                seriesMeta?.entity.title ??
                _folderDisplayName(seriesPath)),
      seasonNumber: seasonNum,
      tvNfo: tvNfo,
      seriesPoster: seriesArtwork.poster,
      seriesBackdrop: seriesArtwork.backdrop,
      seriesLogo: seriesArtwork.logo,
      scraped: seriesMeta,
    );

    final nfos = await _fetchVideoNfosBounded(entries, videos);
    final items = [
      for (final video in videos)
        buildVideoItem(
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
    requireReady();
    if (limit <= 0) return const [];
    final discovered = await _discoverHomeItems();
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
    requireReady();
    if (limit <= 0) return const [];
    final discovered = await _discoverHomeItems();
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

  /// Performs a bounded shallow BFS from the root to discover playable
  /// media items (series, movies, and standalone videos) for the home page.
  /// Concurrent calls (e.g. `latest` + `randomItems`) share the in-flight scan.
  Future<List<({MediaItem item, DateTime? lastModified})>>
  _discoverHomeItems() {
    final inflight = _homeDiscoveryFuture;
    if (inflight != null) return inflight;
    final future = _runHomeDiscovery().whenComplete(() {
      _homeDiscoveryFuture = null;
    });
    _homeDiscoveryFuture = future;
    return future;
  }

  Future<List<({MediaItem item, DateTime? lastModified})>>
  _runHomeDiscovery() async {
    final discovered = <({MediaItem item, DateTime? lastModified})>[];
    final seenIds = <String>{};
    final roots = _discoveryRoots;
    final queue = Queue<({String path, int depth, List<WebDavEntry>? entries})>();
    for (final root in roots) {
      queue.add((path: root, depth: 0, entries: null));
    }
    var listedDirs = 0;
    var succeededRoots = 0;
    Object? firstRootError;

    while (queue.isNotEmpty && discovered.length < maxHomeItems) {
      final current = queue.removeFirst();
      List<WebDavEntry> entries;
      if (current.entries != null) {
        entries = current.entries!;
      } else {
        if (listedDirs >= maxHomeScanDirs) break;
        listedDirs++;
        if (current.depth == 0) {
          if (roots.length == 1) {
            entries = await listDirectory(current.path);
            succeededRoots++;
          } else {
            try {
              entries = await listDirectory(current.path);
              succeededRoots++;
            } catch (error) {
              firstRootError ??= error;
              continue;
            }
          }
        } else {
          final fetched = await tryListDirectory(current.path);
          if (fetched == null) continue;
          entries = fetched;
        }
      }

      final parentId = codec.encode(current.path, isDirectory: true);
      final videos = entries.where((e) => e.isVideo).toList();
      if (videos.isNotEmpty) {
        final remaining = maxHomeItems - discovered.length;
        final videoWindow = videos.take(remaining).toList();
        final seriesContext = await _resolveSeriesContext(
          parentPath: current.path,
          parentId: parentId,
          parentEntries: entries,
        );
        final movieNfo = videos.length == 1 && seriesContext == null
            ? await _fetchNamedNfo(entries, 'movie.nfo')
            : null;
        final videoNfos = await _fetchVideoNfosBounded(entries, videoWindow);
        for (final video in videoWindow) {
          final item = buildVideoItem(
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

      if (discovered.length >= maxHomeItems) break;

      final subDirs = entries.where((e) => e.isDirectory).toList();
      final budget = maxHomeScanDirs - listedDirs;
      if (subDirs.isEmpty || budget <= 0) continue;

      final toInspect = subDirs.take(budget).toList();
      listedDirs += toInspect.length;

      for (
        var i = 0;
        i < toInspect.length && discovered.length < maxHomeItems;
        i += maxConcurrentProbe
      ) {
        final chunk = toInspect.skip(i).take(maxConcurrentProbe);
        final results = await Future.wait(
          chunk.map((folder) async {
            final childEntries = await tryListDirectory(folder.relativePath);
            if (childEntries == null || childEntries.isEmpty) {
              return (
                folder: folder,
                item: null as MediaItem?,
                lastModified: null as DateTime?,
                childEntries: null as List<WebDavEntry>?,
              );
            }
            if (isSeriesDirectory(childEntries)) {
              final series = await _buildSeriesItem(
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
              final movieNfo = await _fetchNamedNfo(childEntries, 'movie.nfo');
              final videoNfo = await _fetchVideoNfo(childEntries, video);
              final movie = buildVideoItem(
                video: video,
                siblings: childEntries,
                videosInDir: childVideos,
                parentPath: folder.relativePath,
                parentId: codec.encode(folder.relativePath, isDirectory: true),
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
            if (discovered.length < maxHomeItems &&
                seenIds.add(result.item!.id)) {
              discovered.add((
                item: result.item!,
                lastModified: result.lastModified,
              ));
            }
          } else if (result.childEntries != null &&
              current.depth < maxHomeScanDepth) {
            queue.add((
              path: result.folder.relativePath,
              depth: current.depth + 1,
              entries: result.childEntries,
            ));
          }
        }
      }
    }

    if (discovered.isEmpty && succeededRoots == 0 && firstRootError != null) {
      throw firstRootError;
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
    requireReady();
    final trimmed = term.trim();
    if (trimmed.isEmpty || limit <= 0) return const [];

    final native = await nativeSearch(userId, trimmed, limit: limit);
    if (native != null) {
      if (!PinyinMatcher.isPinyinQuery(trimmed) || native.length >= limit) {
        return native;
      }
      final fallback = await _bfsSearch(trimmed, limit: limit);
      return mergeSearchResults(
        primary: native,
        secondary: fallback,
        limit: limit,
      );
    }

    return _bfsSearch(trimmed, limit: limit);
  }

  bool _matchesSearchEntry(WebDavEntry entry, String term) {
    if (PinyinMatcher.matchesText(entry.name, term)) return true;
    final scrapedTitle = _lookupMetadata(entry.relativePath)?.entity.title;
    if (scrapedTitle != null &&
        scrapedTitle.isNotEmpty &&
        PinyinMatcher.matchesText(scrapedTitle, term)) {
      return true;
    }
    return false;
  }

  Future<List<MediaItem>> _bfsSearch(String term, {required int limit}) async {
    final results = <MediaItem>[];
    final queue = Queue<({String path, int depth})>();
    for (final root in _discoveryRoots) {
      queue.add((path: root, depth: 0));
    }
    var scannedDirs = 0;

    while (queue.isNotEmpty &&
        scannedDirs < maxSearchDirs &&
        results.length < limit) {
      final current = queue.removeFirst();
      scannedDirs++;
      List<WebDavEntry> entries;
      try {
        entries = await listDirectory(current.path);
      } catch (_) {
        continue;
      }
      final parentId = codec.encode(current.path, isDirectory: true);
      final videos = entries.where((e) => e.isVideo).toList();
      for (final entry in entries) {
        if (results.length >= limit) break;
        if (entry.isDirectory) {
          if (_matchesSearchEntry(entry, term)) {
            final inspected = await inspectSubfolder(entry);
            results.add(inspected);
          }
          if (current.depth < maxSearchDepth) {
            queue.add((path: entry.relativePath, depth: current.depth + 1));
          }
        } else if (entry.isVideo && _matchesSearchEntry(entry, term)) {
          results.add(
            buildVideoItem(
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
    String dirPath,
    String parentId,
    List<WebDavEntry> allEntries,
    List<WebDavEntry> window,
  ) async {
    final folders = window.where((e) => e.isDirectory).toList();
    final videos = window.where((e) => e.isVideo).toList();
    final allVideos = allEntries.where((e) => e.isVideo).toList();

    final mappedFolders = <MediaItem>[];
    for (var i = 0; i < folders.length; i += maxConcurrentProbe) {
      final chunk = folders.skip(i).take(maxConcurrentProbe);
      mappedFolders.addAll(await Future.wait(chunk.map(inspectSubfolder)));
    }

    if (videos.isEmpty) return mappedFolders;

    final seriesContext = await _resolveSeriesContext(
      parentPath: dirPath,
      parentId: parentId,
      parentEntries: allEntries,
    );
    final movieNfo = allVideos.length == 1 && seriesContext == null
        ? await _fetchNamedNfo(allEntries, 'movie.nfo')
        : null;
    final videoNfos = await _fetchVideoNfosBounded(allEntries, videos);

    return [
      ...mappedFolders,
      for (final video in videos)
        buildVideoItem(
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
  Future<MediaItem> inspectSubfolder(WebDavEntry folder) async {
    final childEntries = await tryListDirectory(folder.relativePath);
    if (childEntries == null || childEntries.isEmpty) {
      return MediaItem(
        id: codec.encode(folder.relativePath, isDirectory: true),
        name: folder.name,
        type: MediaType.folder,
      );
    }

    if (isSeriesDirectory(childEntries)) {
      return _buildSeriesItem(
        folderPath: folder.relativePath,
        folderName: folder.name,
        entries: childEntries,
      );
    }

    final childDirs = childEntries.where((e) => e.isDirectory).toList();
    final childVideos = childEntries.where((e) => e.isVideo).toList();
    if (childDirs.isEmpty && childVideos.length == 1) {
      final video = childVideos.single;
      final movieNfo = await _fetchNamedNfo(childEntries, 'movie.nfo');
      final videoNfo = await _fetchVideoNfo(childEntries, video);
      return buildVideoItem(
        video: video,
        siblings: childEntries,
        videosInDir: childVideos,
        parentPath: folder.relativePath,
        parentId: codec.encode(folder.relativePath, isDirectory: true),
        videoNfo: videoNfo,
        movieNfo: movieNfo,
        seriesContext: null,
      );
    }

    return MediaItem(
      id: codec.encode(folder.relativePath, isDirectory: true),
      name: folder.name,
      type: MediaType.folder,
    );
  }

  bool isSeriesDirectory(List<WebDavEntry> entries) {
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

  Future<MediaItem> _buildSeriesItem({
    required String folderPath,
    required String folderName,
    required List<WebDavEntry> entries,
  }) async {
    final tvNfo = await _fetchNamedNfo(entries, 'tvshow.nfo');
    final artwork = matchDirectoryArtwork(entries);
    final seasonDirs = _seasonSubdirectories(entries);
    final directVideos = entries.where((e) => e.isVideo).toList();
    final meta = _lookupMetadata(folderPath);
    final manual = meta?.isManual ?? false;
    final entity = meta?.entity;
    final localPoster = imageResourceFor(artwork.poster);
    final localBackdrop = imageResourceFor(artwork.backdrop);
    final localLogo = imageResourceFor(artwork.logo);
    final metaPoster = _externalImage(entity?.posterUrl);
    final metaBackdrop = _externalImage(meta?.effectiveBackdropUrl);
    final metaLogo = _externalImage(entity?.logoUrl);
    return MediaItem(
      id: codec.encode(folderPath, isDirectory: true),
      name: manual
          ? (entity?.title ?? tvNfo?.title ?? folderName)
          : (tvNfo?.title ?? entity?.title ?? folderName),
      type: MediaType.series,
      poster: manual
          ? (metaPoster ?? localPoster)
          : (localPoster ?? metaPoster),
      backdrop: manual
          ? (metaBackdrop ?? localBackdrop)
          : (localBackdrop ?? metaBackdrop),
      logo: manual ? (metaLogo ?? localLogo) : (localLogo ?? metaLogo),
      overview: manual
          ? (entity?.overview ?? tvNfo?.plot)
          : (tvNfo?.plot ?? entity?.overview),
      productionYear: manual
          ? (entity?.year ?? tvNfo?.year)
          : (tvNfo?.year ?? entity?.year),
      communityRating: manual
          ? (entity?.rating ?? tvNfo?.rating)
          : (tvNfo?.rating ?? entity?.rating),
      officialRating: manual
          ? (entity?.officialRating ?? tvNfo?.officialRating)
          : (tvNfo?.officialRating ?? entity?.officialRating),
      genres: _pickList(manual, tvNfo?.genres, entity?.genres),
      studios: _pickList(manual, tvNfo?.studios, entity?.studios),
      people: _pickList(manual, tvNfo?.people, entity?.people),
      childCount: seasonDirs.isNotEmpty ? seasonDirs.length : 1,
      recursiveItemCount: seasonDirs.isEmpty && directVideos.isNotEmpty
          ? directVideos.length
          : null,
      externalLinks: meta?.externalLinks ?? const [],
    );
  }

  Future<DirectorySeriesContext?> _resolveSeriesContext({
    required String parentPath,
    required String parentId,
    required List<WebDavEntry> parentEntries,
  }) async {
    final parentTvNfo = await _fetchNamedNfo(parentEntries, 'tvshow.nfo');
    final parentMeta = _lookupMetadata(parentPath, includeEpisodes: true);
    if (parentTvNfo != null) {
      final art = matchDirectoryArtwork(parentEntries);
      final manual = parentMeta?.isManual ?? false;
      return DirectorySeriesContext(
        seriesId: parentId,
        seasonId: parentId,
        seriesName: manual
            ? (parentMeta?.entity.title ??
                  parentTvNfo.title ??
                  _folderDisplayName(parentPath))
            : (parentTvNfo.title ??
                  parentMeta?.entity.title ??
                  _folderDisplayName(parentPath)),
        seasonNumber: null,
        tvNfo: parentTvNfo,
        seriesPoster: art.poster,
        seriesBackdrop: art.backdrop,
        seriesLogo: art.logo,
        scraped: parentMeta,
      );
    }

    if (parentPath != '/') {
      final seasonNum = parseSeasonNumberFromName(
        _folderDisplayName(parentPath),
      );
      final grandPath = WebDavPathCodec.parentPathOf(parentPath);
      final grandEntries = await tryListDirectory(grandPath);
      final grandTvNfo = grandEntries != null
          ? await _fetchNamedNfo(grandEntries, 'tvshow.nfo')
          : null;
      if (grandTvNfo != null || (seasonNum != null && grandEntries != null)) {
        final grandArt = matchDirectoryArtwork(grandEntries ?? const []);
        final grandMeta = _lookupMetadata(grandPath, includeEpisodes: true);
        final manual = grandMeta?.isManual ?? false;
        return DirectorySeriesContext(
          seriesId: codec.encode(grandPath, isDirectory: true),
          seasonId: parentId,
          seriesName: manual
              ? (grandMeta?.entity.title ??
                    grandTvNfo?.title ??
                    _folderDisplayName(grandPath))
              : (grandTvNfo?.title ??
                    grandMeta?.entity.title ??
                    _folderDisplayName(grandPath)),
          seasonNumber: seasonNum,
          tvNfo: grandTvNfo,
          seriesPoster: grandArt.poster,
          seriesBackdrop: grandArt.backdrop,
          seriesLogo: grandArt.logo,
          scraped: grandMeta,
        );
      }
      if (parentMeta != null &&
          parentMeta.binding.mediaKind == MetadataMediaKind.series) {
        final art = matchDirectoryArtwork(parentEntries);
        return DirectorySeriesContext(
          seriesId: parentId,
          seasonId: parentId,
          seriesName: parentMeta.entity.title,
          seasonNumber: parentMeta.binding.seasonNumber,
          tvNfo: null,
          seriesPoster: art.poster,
          seriesBackdrop: art.backdrop,
          seriesLogo: art.logo,
          scraped: parentMeta,
        );
      }
    }

    return null;
  }

  MediaItem buildVideoItem({
    required WebDavEntry video,
    required List<WebDavEntry> siblings,
    required List<WebDavEntry> videosInDir,
    required String parentPath,
    required String parentId,
    required WebDavNfoMetadata? videoNfo,
    required WebDavNfoMetadata? movieNfo,
    required DirectorySeriesContext? seriesContext,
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

    final resolvedMeta = isEpisodic
        ? (seriesContext?.scraped ??
              _lookupMetadata(parentPath, includeEpisodes: true))
        : (_lookupMetadata(video.relativePath) ??
              (videosInDir.length == 1 && parentPath != '/'
                  ? _lookupMetadata(parentPath)
                  : null));
    final manual = resolvedMeta?.isManual ?? false;
    final entity = resolvedMeta?.entity;
    final scrapedEp = isEpisodic
        ? resolvedMeta?.episodeFor(seasonNum, episodeNum)
        : null;

    final localPoster = imageResourceFor(
      artwork.poster ?? seriesContext?.seriesPoster,
    );
    final localSeriesPoster = imageResourceFor(seriesContext?.seriesPoster);
    final localBackdrop = imageResourceFor(
      artwork.backdrop ?? seriesContext?.seriesBackdrop,
    );
    final localLogo = imageResourceFor(
      artwork.logo ?? seriesContext?.seriesLogo,
    );

    final metaSeriesPoster = _externalImage(entity?.posterUrl);
    final metaEpStill = _externalImage(scrapedEp?.stillUrl);
    final metaPoster = isEpisodic
        ? (metaEpStill ?? metaSeriesPoster)
        : metaSeriesPoster;
    final metaBackdrop = _externalImage(resolvedMeta?.effectiveBackdropUrl);
    final metaLogo = _externalImage(entity?.logoUrl);
    final fallbackThumb = fallbackThumbFor(video);

    final scrapedName = isEpisodic ? scrapedEp?.title : entity?.title;
    final scrapedOverview = isEpisodic
        ? (scrapedEp?.overview ?? entity?.overview)
        : entity?.overview;
    final scrapedRuntime = isEpisodic && scrapedEp?.runtimeMinutes != null
        ? Duration(minutes: scrapedEp!.runtimeMinutes!)
        : null;

    final nfoGenres = (primaryNfo?.genres.isNotEmpty ?? false)
        ? primaryNfo!.genres
        : tvNfo?.genres;
    final nfoStudios = (primaryNfo?.studios.isNotEmpty ?? false)
        ? primaryNfo!.studios
        : tvNfo?.studios;
    final nfoPeople = (primaryNfo?.people.isNotEmpty ?? false)
        ? primaryNfo!.people
        : tvNfo?.people;

    return MediaItem(
      id: codec.encode(video.relativePath, isDirectory: false),
      name: manual
          ? (scrapedName ?? primaryNfo?.title ?? video.stem)
          : (primaryNfo?.title ?? scrapedName ?? video.stem),
      type: isEpisodic ? MediaType.episode : MediaType.movie,
      poster: manual
          ? (metaPoster ?? localPoster ?? fallbackThumb)
          : (localPoster ?? metaPoster ?? fallbackThumb),
      seriesPoster: manual
          ? (metaSeriesPoster ?? localSeriesPoster)
          : (localSeriesPoster ?? metaSeriesPoster),
      backdrop: manual
          ? (metaBackdrop ?? localBackdrop)
          : (localBackdrop ?? metaBackdrop),
      logo: manual ? (metaLogo ?? localLogo) : (localLogo ?? metaLogo),
      seriesId: isEpisodic ? (seriesContext?.seriesId ?? parentId) : null,
      seriesName: isEpisodic
          ? (manual
                ? (entity?.title ??
                      videoNfo?.showTitle ??
                      seriesContext?.seriesName ??
                      _folderDisplayName(parentPath))
                : (videoNfo?.showTitle ??
                      seriesContext?.seriesName ??
                      entity?.title ??
                      _folderDisplayName(parentPath)))
          : null,
      seasonId: isEpisodic ? (seriesContext?.seasonId ?? parentId) : null,
      parentIndexNumber: seasonNum,
      indexNumber: episodeNum,
      overview: manual
          ? (scrapedOverview ?? primaryNfo?.plot ?? tvNfo?.plot)
          : (primaryNfo?.plot ?? tvNfo?.plot ?? scrapedOverview),
      productionYear: manual
          ? (entity?.year ?? primaryNfo?.year ?? tvNfo?.year)
          : (primaryNfo?.year ?? tvNfo?.year ?? entity?.year),
      communityRating: manual
          ? (entity?.rating ?? primaryNfo?.rating ?? tvNfo?.rating)
          : (primaryNfo?.rating ?? tvNfo?.rating ?? entity?.rating),
      officialRating: manual
          ? (entity?.officialRating ??
                primaryNfo?.officialRating ??
                tvNfo?.officialRating)
          : (primaryNfo?.officialRating ??
                tvNfo?.officialRating ??
                entity?.officialRating),
      runtime: primaryNfo?.runtime ?? tvNfo?.runtime ?? scrapedRuntime,
      genres: _pickList(manual, nfoGenres, entity?.genres),
      studios: _pickList(manual, nfoStudios, entity?.studios),
      people: _pickList(manual, nfoPeople, entity?.people),
      externalLinks: resolvedMeta?.externalLinks ?? const [],
    );
  }

  ResolvedMetadata? _lookupMetadata(
    String normalizedPath, {
    bool includeEpisodes = false,
  }) {
    final store = metadataStore;
    if (store == null) return null;
    try {
      return store.resolveCached(
        server.id,
        normalizedPath,
        language: metadataLanguage,
        includeEpisodes: includeEpisodes,
      );
    } catch (_) {
      return null;
    }
  }

  MediaImageResource? _externalImage(String? url) {
    if (url == null || url.trim().isEmpty) return null;
    return _externalImageBuilder(url.trim());
  }

  static List<T> _pickList<T>(
    bool manual,
    List<T>? local,
    List<T>? scraped,
  ) {
    final hasLocal = local != null && local.isNotEmpty;
    final hasScraped = scraped != null && scraped.isNotEmpty;
    if (manual) {
      if (hasScraped) return scraped;
      if (hasLocal) return local;
      return const [];
    }
    if (hasLocal) return local;
    if (hasScraped) return scraped;
    return const [];
  }

  String _folderDisplayName(String path) => path == '/'
      ? (server.name.trim().isEmpty ? defaultLabel : server.name.trim())
      : WebDavPathCodec.fileNameOf(path);

  Future<List<WebDavEntry>?> tryListDirectory(String path) async {
    try {
      return await listDirectory(path);
    } catch (_) {
      return null;
    }
  }

  Future<WebDavNfoMetadata?> _fetchNamedNfo(
    List<WebDavEntry> entries,
    String fileNameLower,
  ) async {
    final nfoEntry = entries
        .where((e) => e.isNfo && e.name.toLowerCase() == fileNameLower)
        .firstOrNull;
    if (nfoEntry == null) return null;
    return fetchNfo(nfoEntry);
  }

  Future<WebDavNfoMetadata?> _fetchVideoNfo(
    List<WebDavEntry> entries,
    WebDavEntry video,
  ) async {
    final targetName = '${video.stem.toLowerCase()}.nfo';
    return _fetchNamedNfo(entries, targetName);
  }

  Future<Map<String, WebDavNfoMetadata>> _fetchVideoNfosBounded(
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
    for (var i = 0; i < tasks.length; i += maxConcurrentProbe) {
      final chunk = tasks.skip(i).take(maxConcurrentProbe);
      final parsed = await Future.wait(
        chunk.map((task) async {
          final meta = await fetchNfo(task.nfoEntry);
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

class DirectorySeriesContext {
  const DirectorySeriesContext({
    required this.seriesId,
    required this.seasonId,
    required this.seriesName,
    required this.seasonNumber,
    required this.tvNfo,
    required this.seriesPoster,
    required this.seriesBackdrop,
    required this.seriesLogo,
    this.scraped,
  });

  final String seriesId;
  final String seasonId;
  final String seriesName;
  final int? seasonNumber;
  final WebDavNfoMetadata? tvNfo;
  final WebDavEntry? seriesPoster;
  final WebDavEntry? seriesBackdrop;
  final WebDavEntry? seriesLogo;
  final ResolvedMetadata? scraped;
}
