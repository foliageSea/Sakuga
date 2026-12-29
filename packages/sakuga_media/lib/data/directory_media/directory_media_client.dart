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

part 'directory_media_browsing.dart';
part 'directory_media_builder.dart';
part 'directory_media_discovery.dart';

/// Optional callback returning the set of item IDs marked as played for a
/// directory-based server (loaded from local SQLite on native or ProgressStore
/// on the gateway).
typedef DirectoryPlayedItemIdsLoader = Future<Set<String>> Function(
  String userId,
);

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
    this.playedItemIdsLoader,
  }) : _externalImageBuilder = externalImageBuilder ?? _defaultExternalImage;

  @override
  final ServerProfile server;
  final MetadataStore? metadataStore;
  final String metadataLanguage;
  final MediaImageResource Function(String url) _externalImageBuilder;
  final DirectoryPlayedItemIdsLoader? playedItemIdsLoader;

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
  Future<List<String>> genres(String userId, String parentId) =>
      _genresImpl(userId, parentId);

  @override
  Future<List<int>> years(String userId, String parentId) =>
      _yearsImpl(userId, parentId);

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
  }) => _itemsImpl(
    userId,
    parentId,
    startIndex: startIndex,
    limit: limit,
    types: types,
    sort: sort,
    genre: genre,
    isPlayed: isPlayed,
    year: year,
    descending: descending,
  );

  @override
  Future<MediaItem> item(String userId, String itemId) =>
      _itemImpl(userId, itemId);

  @override
  Future<List<MediaItem>> seasons(String userId, String seriesId) =>
      _seasonsImpl(userId, seriesId);

  @override
  Future<List<MediaItem>> episodes(
    String userId,
    String seriesId, {
    String? seasonId,
  }) => _episodesImpl(userId, seriesId, seasonId: seasonId);

  @override
  Future<List<MediaItem>> resume(String userId, {int limit = 12}) async =>
      const [];

  @override
  Future<List<MediaItem>> latest(String userId, {int limit = 12}) =>
      _latestImpl(userId, limit: limit);

  @override
  Future<List<MediaItem>> randomItems(String userId, {int limit = 8}) =>
      _randomItemsImpl(userId, limit: limit);

  @override
  Future<List<MediaItem>> search(
    String userId,
    String term, {
    int limit = 60,
  }) => _searchImpl(userId, term, limit: limit);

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

  /// Inspects a subfolder's immediate children to classify it as a Series
  /// (`tvshow.nfo`, `Season XX` subfolders, or flat multi-video folder), a
  /// Movie (single video file without subdirectories), or a plain Folder.
  Future<MediaItem> inspectSubfolder(WebDavEntry folder) =>
      _inspectSubfolderImpl(folder);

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
  }) => _buildVideoItemImpl(
    video: video,
    siblings: siblings,
    videosInDir: videosInDir,
    parentPath: parentPath,
    parentId: parentId,
    videoNfo: videoNfo,
    movieNfo: movieNfo,
    seriesContext: seriesContext,
    forceEpisode: forceEpisode,
  );

  Future<List<WebDavEntry>?> tryListDirectory(String path) async {
    try {
      return await listDirectory(path);
    } catch (_) {
      return null;
    }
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
