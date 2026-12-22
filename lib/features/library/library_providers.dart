import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sakuga_media/data/metadata/metadata_models.dart';
import 'package:sakuga_media/data/webdav/webdav_protocol.dart';

import '../../core/app_exception.dart';
import '../../core/logging.dart';
import '../../data/media_server/media_server_client.dart';
import '../../data/media_server/media_server_factory.dart';
import '../../data/media_server/media_models.dart';
import '../../data/media_server/server_profile.dart';
import '../../data/media_server/server_repository.dart';
import '../metadata/metadata_providers.dart';
import '../metadata/metadata_scrape_queue.dart';
import '../player/playback_progress_repository.dart';

typedef LibraryViewQuery = ({String userId, String viewId});

class LibraryQuery {
  const LibraryQuery({
    required this.userId,
    required this.viewId,
    this.genre,
    this.isPlayed,
    this.year,
    this.sort = MediaSort.name,
    this.descending = false,
  });

  final String userId;
  final String viewId;
  final String? genre;
  final bool? isPlayed;
  final int? year;
  final MediaSort sort;
  final bool descending;

  @override
  bool operator ==(Object other) =>
      other is LibraryQuery &&
      userId == other.userId &&
      viewId == other.viewId &&
      genre == other.genre &&
      isPlayed == other.isPlayed &&
      year == other.year &&
      sort == other.sort &&
      descending == other.descending;

  @override
  int get hashCode =>
      Object.hash(userId, viewId, genre, isPlayed, year, sort, descending);
}

class LibraryData {
  const LibraryData({
    required this.client,
    required this.userId,
    required this.views,
  });

  final MediaServerClient client;
  final String userId;
  final List<MediaLibrary> views;

  MediaLibrary? viewById(String id) {
    for (final view in views) {
      if (view.id == id) return view;
    }
    return null;
  }
}

final activeServerProvider = Provider<ServerProfile?>((ref) {
  final servers = ref.watch(serversProvider).value;
  if (servers == null || servers.isEmpty) return null;
  return servers.first;
});

final libraryViewsProvider = FutureProvider.autoDispose<LibraryData>((
  ref,
) async {
  final server = ref.watch(activeServerProvider);
  if (server == null) throw const AppException(FailureKind.invalidData);
  final client = ref.watch(mediaServerClientProvider(server));
  if (!client.isConfigured) throw const AppException(FailureKind.auth);
  final users = await client.users();
  if (users.isEmpty) throw const AppException(FailureKind.server);
  final views = await client.views(users.first.id);
  debugPrint('LIB_VIEWS ${views.length}');
  return LibraryData(client: client, userId: users.first.id, views: views);
});

final libraryGenresProvider = FutureProvider.autoDispose
    .family<List<String>, LibraryViewQuery>((ref, query) async {
      final library = await ref.watch(libraryViewsProvider.future);
      return library.client.genres(query.userId, query.viewId);
    });

final libraryYearsProvider = FutureProvider.autoDispose
    .family<List<int>, LibraryViewQuery>((ref, query) async {
      final library = await ref.watch(libraryViewsProvider.future);
      return library.client.years(query.userId, query.viewId);
    });

class LibraryItemsState {
  const LibraryItemsState({
    required this.items,
    required this.totalRecordCount,
    this.nextStartIndex,
    this.moreAvailable,
    this.loadingMore = false,
    this.loadMoreError,
  });

  final List<MediaItem> items;
  final int? totalRecordCount;
  final int? nextStartIndex;
  final bool? moreAvailable;
  final bool loadingMore;
  final Object? loadMoreError;

  bool get hasMore => moreAvailable ?? items.length < (totalRecordCount ?? 0);

  LibraryItemsState copyWith({
    List<MediaItem>? items,
    int? totalRecordCount,
    bool? loadingMore,
    Object? loadMoreError,
    bool clearLoadMoreError = false,
  }) => LibraryItemsState(
    items: items ?? this.items,
    totalRecordCount: totalRecordCount ?? this.totalRecordCount,
    nextStartIndex: nextStartIndex,
    moreAvailable: moreAvailable,
    loadingMore: loadingMore ?? this.loadingMore,
    loadMoreError: clearLoadMoreError
        ? null
        : (loadMoreError ?? this.loadMoreError),
  );
}

/// Paged contents of one library view.
///
/// TV libraries are asked for `Series` only; episodes live on the detail page
/// instead of being flattened into the poster grid.
class LibraryItemsController extends AsyncNotifier<LibraryItemsState>
    with LoggingMixin {
  LibraryItemsController(this.query);

  final LibraryQuery query;

  static const pageSize = 60;
  final _codec = WebDavPathCodec();

  @override
  Future<LibraryItemsState> build() async {
    final activeServer = ref.watch(activeServerProvider);
    final scrapingEnabled = activeServer?.isWebDavMetadataEnabled == true;
    final queue = scrapingEnabled
        ? ref.watch(metadataScrapeQueueProvider)
        : null;
    final data = await ref.watch(libraryViewsProvider.future);
    final page = await _fetch(data, startIndex: 0);
    debugPrint('LIB_ITEMS ${page.items.length}/${page.totalRecordCount}');
    if (queue != null && data.client.server.isWebDavMetadataEnabled) {
      _attachMetadataEnrichment(queue, data.client.server, page.items);
    }
    return LibraryItemsState(
      items: page.items,
      totalRecordCount: page.totalRecordCount,
      nextStartIndex: page.nextStartIndex,
      moreAvailable: page.hasMore,
    );
  }

  void _attachMetadataEnrichment(
    MetadataScrapeQueue queue,
    ServerProfile server,
    List<MediaItem> initialItems,
  ) {
    final serverId = server.id;
    final scopeToken = Object();
    final sub = queue.updates.listen((event) {
      if (!ref.mounted || event.serverId != serverId) return;
      final current = state.value;
      if (current == null) return;
      final resolved = event.resolved;
      if (resolved == null) {
        ref.invalidateSelf();
        return;
      }
      var changed = false;
      final updated = <MediaItem>[];
      for (final item in current.items) {
        final itemPath = _codec.decode(item.id);
        final matchesPath =
            itemPath != null &&
            WebDavPathCodec.normalizeRelativePath(itemPath) ==
                event.normalizedPath;
        if (matchesPath) {
          changed = true;
          updated.add(applyResolvedMetadataToItem(item, resolved));
        } else {
          updated.add(item);
        }
      }
      if (changed) {
        state = AsyncData(current.copyWith(items: updated));
      }
    });
    ref.onDispose(() {
      sub.cancel();
      queue.cancelScope(scopeToken);
    });
    _enqueueWebDavItems(queue, server, initialItems, scopeToken);
  }

  void _enqueueWebDavItems(
    MetadataScrapeQueue queue,
    ServerProfile server,
    List<MediaItem> items,
    Object scopeToken,
  ) {
    if (!server.isWebDavMetadataEnabled) return;
    final mode = metadataSourceModeFor(server.webDavMetadataMode);
    for (final item in items) {
      if (item.type != MediaType.series && item.type != MediaType.movie) {
        continue;
      }
      // Skip items that already have full local metadata + poster.
      if (item.poster != null && item.overview != null && item.overview!.isNotEmpty) {
        continue;
      }
      final path = _codec.decode(item.id);
      if (path == null || path == '/') continue;
      queue.enqueue(
        serverId: server.id,
        normalizedPath: path,
        isDirectory: _codec.isFolderId(item.id),
        mediaKind: item.type == MediaType.series
            ? MetadataMediaKind.series
            : MetadataMediaKind.movie,
        displayName: item.name,
        enabledOverride: true,
        sourceModeOverride: mode,
        scopeToken: scopeToken,
      );
    }
  }

  /// Appends the next page.
  ///
  /// Scroll-driven calls do not retry a page that already failed; the footer
  /// retries explicitly with [retry].
  Future<void> loadMore({bool retry = false}) async {
    final current = state.value;
    if (current == null || current.loadingMore || !current.hasMore) return;
    if (current.loadMoreError != null && !retry) return;
    final loading = current.copyWith(
      loadingMore: true,
      clearLoadMoreError: true,
    );
    state = AsyncData(loading);
    try {
      final data = await ref.read(libraryViewsProvider.future);
      final page = await _fetch(
        data,
        startIndex: current.nextStartIndex ?? current.items.length,
      );
      if (!ref.mounted || !identical(state.value, loading)) return;
      final existingIds = {for (final item in current.items) item.id};
      final merged = [
        ...current.items,
        for (final item in page.items)
          if (existingIds.add(item.id)) item,
      ];
      state = AsyncData(
        LibraryItemsState(
          items: merged,
          totalRecordCount: page.totalRecordCount,
          nextStartIndex: page.nextStartIndex,
          moreAvailable: page.hasMore,
        ),
      );
      if (data.client.server.isWebDavMetadataEnabled) {
        _enqueueWebDavItems(
          ref.read(metadataScrapeQueueProvider),
          data.client.server,
          page.items,
          this,
        );
      }
    } catch (error, stackTrace) {
      if (!ref.mounted || !identical(state.value, loading)) return;
      log.warning('Failed to load more items', error, stackTrace);
      state = AsyncData(
        current.copyWith(loadingMore: false, loadMoreError: error),
      );
    }
  }

  Future<MediaItemsPage> _fetch(
    LibraryData data, {
    required int startIndex,
  }) async {
    final view = data.viewById(query.viewId);
    final page = await data.client.items(
      query.userId,
      query.viewId,
      startIndex: startIndex,
      limit: pageSize,
      types: _itemTypes(view, data.client.server.type),
      genre: query.genre,
      isPlayed: query.isPlayed,
      year: query.year,
      sort: query.sort,
      descending: query.descending,
    );
    final items = await ref
        .read(playbackProgressRepositoryProvider)
        .overlayItems(
          page.items,
          serverId: data.client.server.id,
          userId: query.userId,
        );
    return MediaItemsPage(
      items: items,
      totalRecordCount: page.totalRecordCount,
      nextStartIndex: page.nextStartIndex,
      hasMore: page.hasMore,
    );
  }

  Set<MediaType> _itemTypes(MediaLibrary? view, MediaServerType serverType) {
    if (serverType.supportsDirectoryBrowsing) {
      return const {
        MediaType.folder,
        MediaType.movie,
        MediaType.series,
        MediaType.episode,
        MediaType.video,
        MediaType.musicVideo,
      };
    }
    return switch (view?.type) {
      MediaLibraryType.tvShows => {MediaType.series},
      MediaLibraryType.movies => {MediaType.movie, MediaType.video},
      MediaLibraryType.musicVideos => {MediaType.musicVideo},
      MediaLibraryType.homeVideos => {MediaType.video},
      _ => {
        MediaType.movie,
        MediaType.series,
        MediaType.episode,
        MediaType.video,
        MediaType.musicVideo,
      },
    };
  }
}

final libraryItemsProvider = AsyncNotifierProvider.autoDispose
    .family<LibraryItemsController, LibraryItemsState, LibraryQuery>(
      LibraryItemsController.new,
    );

final searchResultsProvider = FutureProvider.autoDispose
    .family<List<MediaItem>, ({String serverId, String term})>((
      ref,
      query,
    ) async {
      final library = await ref.watch(libraryViewsProvider.future);
      // An old search widget may still be subscribed while the active server
      // changes. Never send its query to the new server.
      if (library.client.server.id != query.serverId) return const [];
      return library.client.search(library.userId, query.term);
    });
