part of 'directory_media_client.dart';

extension _DirectoryMediaBuilder on DirectoryMediaClient {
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

  MediaItem _buildVideoItemImpl({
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
    for (
      var i = 0;
      i < tasks.length;
      i += DirectoryMediaClient.maxConcurrentProbe
    ) {
      final chunk = tasks
          .skip(i)
          .take(DirectoryMediaClient.maxConcurrentProbe);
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
