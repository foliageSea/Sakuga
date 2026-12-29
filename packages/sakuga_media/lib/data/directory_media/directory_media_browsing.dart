part of 'directory_media_client.dart';

extension _DirectoryMediaBrowsing on DirectoryMediaClient {
  /// Batch-resolves cached metadata entities for direct [entries] inside
  /// [dirPath] using a single indexed SQLite prefix query and deduplicated
  /// entity reads.
  ///
  /// Handles both direct bindings (e.g. series folders `/Anime/Frieren` or
  /// loose video files `/Movies/Film.mkv`) and single-video movie subfolders
  /// where the binding is stored on the child video file
  /// (`/Movies/Dune/Dune.mkv`).
  Map<String, ResolvedMetadata> _resolveBatchMetadata(
    String dirPath,
    List<WebDavEntry> entries,
  ) {
    final store = metadataStore;
    if (store == null || entries.isEmpty || !server.isWebDavMetadataEnabled) {
      return const {};
    }
    try {
      final now = DateTime.now().toUtc();
      final normalizedDir = WebDavPathCodec.normalizeRelativePath(dirPath);
      final prefix = normalizedDir == '/' ? '/' : '$normalizedDir/';

      final directDirs = <String>{};
      final directFiles = <String>{};
      for (final entry in entries) {
        final path = WebDavPathCodec.normalizeRelativePath(entry.relativePath);
        if (entry.isDirectory) {
          directDirs.add(path);
        } else {
          directFiles.add(path);
        }
      }

      final allBindings = store.getBindingsWithPrefix(server.id, prefix);
      if (allBindings.isEmpty) return const {};

      final bindingByEntryPath = <String, MetadataBinding>{};
      final childVideoBindingsByDir = <String, List<MetadataBinding>>{};

      for (final binding in allBindings) {
        if (binding.isNegative ||
            !binding.hasTarget ||
            binding.isExpiredAt(now)) {
          continue;
        }
        final path = binding.normalizedPath;
        if (directDirs.contains(path) || directFiles.contains(path)) {
          bindingByEntryPath[path] = binding;
          continue;
        }
        final parent = WebDavPathCodec.parentPathOf(path);
        if (directDirs.contains(parent)) {
          final slash = path.lastIndexOf('/');
          final childName = slash >= 0 ? path.substring(slash + 1) : path;
          if (webDavVideoExtensions.contains(fileExtensionOf(childName))) {
            childVideoBindingsByDir
                .putIfAbsent(parent, () => <MetadataBinding>[])
                .add(binding);
          }
        }
      }

      for (final pair in childVideoBindingsByDir.entries) {
        if (!bindingByEntryPath.containsKey(pair.key) &&
            pair.value.length == 1) {
          bindingByEntryPath[pair.key] = pair.value.single;
        }
      }

      if (bindingByEntryPath.isEmpty) return const {};

      final entityCache = <(MetadataProviderKind, String), ScrapedEntity?>{};
      final resolved = <String, ResolvedMetadata>{};
      for (final pair in bindingByEntryPath.entries) {
        final binding = pair.value;
        final provider = binding.provider!;
        final externalId = binding.externalId!;
        final key = (provider, externalId);
        final entity = entityCache.putIfAbsent(
          key,
          () => store.getEntity(provider, externalId, metadataLanguage),
        );
        if (entity == null) continue;
        resolved[pair.key] = ResolvedMetadata(
          binding: binding,
          entity: entity,
        );
      }
      return resolved;
    } catch (_) {
      return const {};
    }
  }

  Future<List<String>> _genresImpl(String userId, String parentId) async {
    requireReady();
    if (!server.isWebDavMetadataEnabled || metadataStore == null) {
      return const [];
    }
    final dirPath = codec.decode(parentId);
    if (dirPath == null || !codec.isFolderId(parentId)) return const [];
    final entries = await listDirectory(dirPath);
    final candidates = entries
        .where((e) => e.isDirectory || e.isVideo)
        .toList();
    final metaByPath = _resolveBatchMetadata(dirPath, candidates);
    if (metaByPath.isEmpty) return const [];
    final genres = <String>{};
    for (final meta in metaByPath.values) {
      for (final g in meta.entity.genres) {
        final trimmed = g.trim();
        if (trimmed.isNotEmpty) genres.add(trimmed);
      }
    }
    final sorted = genres.toList()..sort(compareNatural);
    return sorted;
  }

  Future<List<int>> _yearsImpl(String userId, String parentId) async {
    requireReady();
    if (!server.isWebDavMetadataEnabled || metadataStore == null) {
      return const [];
    }
    final dirPath = codec.decode(parentId);
    if (dirPath == null || !codec.isFolderId(parentId)) return const [];
    final entries = await listDirectory(dirPath);
    final candidates = entries
        .where((e) => e.isDirectory || e.isVideo)
        .toList();
    final metaByPath = _resolveBatchMetadata(dirPath, candidates);
    if (metaByPath.isEmpty) return const [];
    final years = <int>{};
    for (final meta in metaByPath.values) {
      final year = meta.entity.year;
      if (year != null && year > 0) years.add(year);
    }
    final sorted = years.toList()..sort((a, b) => b.compareTo(a));
    return sorted;
  }

  Future<MediaItemsPage> _itemsImpl(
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
    var candidates = entries
        .where((e) => e.isDirectory || e.isVideo)
        .toList();

    final hasFilter =
        (genre != null && genre.isNotEmpty) ||
        isPlayed != null ||
        year != null;

    if (server.isWebDavMetadataEnabled) {
      final metaByPath = _resolveBatchMetadata(dirPath, candidates);
      Set<String>? playedIds;
      if (isPlayed != null && playedItemIdsLoader != null) {
        try {
          playedIds = await playedItemIdsLoader!(userId);
        } catch (_) {
          playedIds = const <String>{};
        }
      }

      if (hasFilter) {
        candidates = candidates.where((entry) {
          final normalizedPath = WebDavPathCodec.normalizeRelativePath(
            entry.relativePath,
          );
          final meta = metaByPath[normalizedPath];
          if (genre != null && genre.isNotEmpty) {
            if (meta == null || !meta.entity.genres.contains(genre)) {
              return false;
            }
          }
          if (year != null) {
            if (meta == null || meta.entity.year != year) {
              return false;
            }
          }
          if (isPlayed != null && playedIds != null) {
            final directId = codec.encode(
              entry.relativePath,
              isDirectory: entry.isDirectory,
            );
            final childVideoId =
                (entry.isDirectory &&
                    meta != null &&
                    meta.binding.normalizedPath != normalizedPath)
                ? codec.encode(meta.binding.normalizedPath, isDirectory: false)
                : null;
            final entryPlayed =
                playedIds.contains(directId) ||
                (childVideoId != null && playedIds.contains(childVideoId));
            if (entryPlayed != isPlayed) {
              return false;
            }
          }
          return true;
        }).toList();
      }

      _sortDirectoryEntries(
        candidates,
        metaByPath: metaByPath,
        sort: sort,
        descending: descending,
      );
    }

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

  void _sortDirectoryEntries(
    List<WebDavEntry> entries, {
    required Map<String, ResolvedMetadata> metaByPath,
    required MediaSort sort,
    required bool descending,
  }) {
    if (entries.length <= 1) return;
    if (sort == MediaSort.random) {
      entries.shuffle(Random());
      return;
    }

    String titleOf(WebDavEntry entry) {
      final path = WebDavPathCodec.normalizeRelativePath(entry.relativePath);
      final title = metaByPath[path]?.entity.title.trim();
      return (title != null && title.isNotEmpty) ? title : entry.name;
    }

    int compareNullable<T extends Comparable<Object>>(
      T? a,
      T? b,
      WebDavEntry ea,
      WebDavEntry eb,
    ) {
      // Missing metadata always sorts after entries with metadata (nulls last).
      if (a == null && b == null) {
        return compareNatural(titleOf(ea), titleOf(eb));
      }
      if (a == null) return 1;
      if (b == null) return -1;
      final cmp = a.compareTo(b);
      if (cmp != 0) return descending ? -cmp : cmp;
      return compareNatural(titleOf(ea), titleOf(eb));
    }

    entries.sort((a, b) {
      final pathA = WebDavPathCodec.normalizeRelativePath(a.relativePath);
      final pathB = WebDavPathCodec.normalizeRelativePath(b.relativePath);
      final metaA = metaByPath[pathA]?.entity;
      final metaB = metaByPath[pathB]?.entity;
      return switch (sort) {
        MediaSort.name =>
          descending
              ? compareNatural(titleOf(b), titleOf(a))
              : compareNatural(titleOf(a), titleOf(b)),
        MediaSort.dateAdded => compareNullable<DateTime>(
          a.lastModified,
          b.lastModified,
          a,
          b,
        ),
        MediaSort.year => compareNullable<num>(metaA?.year, metaB?.year, a, b),
        MediaSort.rating => compareNullable<num>(
          metaA?.rating,
          metaB?.rating,
          a,
          b,
        ),
        MediaSort.random => 0,
      };
    });
  }

  Future<MediaItem> _itemImpl(String userId, String itemId) async {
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
          genres: _DirectoryMediaBuilder._pickList(
            manualParent,
            parentTvNfo?.genres,
            parentMeta?.entity.genres,
          ),
          studios: _DirectoryMediaBuilder._pickList(
            manualParent,
            parentTvNfo?.studios,
            parentMeta?.entity.studios,
          ),
          people: _DirectoryMediaBuilder._pickList(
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

  Future<List<MediaItem>> _seasonsImpl(String userId, String seriesId) async {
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
      for (
        var i = 0;
        i < seasonDirs.length;
        i += DirectoryMediaClient.maxConcurrentProbe
      ) {
        final chunk = seasonDirs
            .skip(i)
            .take(DirectoryMediaClient.maxConcurrentProbe);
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

  Future<List<MediaItem>> _episodesImpl(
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
    for (
      var i = 0;
      i < folders.length;
      i += DirectoryMediaClient.maxConcurrentProbe
    ) {
      final chunk = folders
          .skip(i)
          .take(DirectoryMediaClient.maxConcurrentProbe);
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

  Future<MediaItem> _inspectSubfolderImpl(WebDavEntry folder) async {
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
}
