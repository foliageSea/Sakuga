part of 'directory_media_client.dart';

extension _DirectoryMediaDiscovery on DirectoryMediaClient {
  Future<List<MediaItem>> _latestImpl(String userId, {int limit = 12}) async {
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

  Future<List<MediaItem>> _randomItemsImpl(
    String userId, {
    int limit = 8,
  }) async {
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

    while (queue.isNotEmpty &&
        discovered.length < DirectoryMediaClient.maxHomeItems) {
      final current = queue.removeFirst();
      List<WebDavEntry> entries;
      if (current.entries != null) {
        entries = current.entries!;
      } else {
        if (listedDirs >= DirectoryMediaClient.maxHomeScanDirs) break;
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
        final remaining = DirectoryMediaClient.maxHomeItems - discovered.length;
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

      if (discovered.length >= DirectoryMediaClient.maxHomeItems) break;

      final subDirs = entries.where((e) => e.isDirectory).toList();
      final budget = DirectoryMediaClient.maxHomeScanDirs - listedDirs;
      if (subDirs.isEmpty || budget <= 0) continue;

      final toInspect = subDirs.take(budget).toList();
      listedDirs += toInspect.length;

      for (
        var i = 0;
        i < toInspect.length &&
            discovered.length < DirectoryMediaClient.maxHomeItems;
        i += DirectoryMediaClient.maxConcurrentProbe
      ) {
        final chunk = toInspect
            .skip(i)
            .take(DirectoryMediaClient.maxConcurrentProbe);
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
            if (discovered.length < DirectoryMediaClient.maxHomeItems &&
                seenIds.add(result.item!.id)) {
              discovered.add((
                item: result.item!,
                lastModified: result.lastModified,
              ));
            }
          } else if (result.childEntries != null &&
              current.depth < DirectoryMediaClient.maxHomeScanDepth) {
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

  Future<List<MediaItem>> _searchImpl(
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
        scannedDirs < DirectoryMediaClient.maxSearchDirs &&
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
          if (current.depth < DirectoryMediaClient.maxSearchDepth) {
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
}
