part of 'cast_controller.dart';

mixin _CastControllerSource on _CastControllerBase {
  Future<_ResolvedCastSource> _resolveItemAndSource({
    required String itemId,
    required Duration? startPosition,
    required List<MediaItem>? episodesHint,
  }) async {
    // Check offline cached download first (mirrors PlayerPage offline-first flow).
    if (isOfflineDownloadsSupported) {
      final activeServer = ref.read(activeServerProvider);
      final cached = ref.read(downloadManagerProvider).findCompleted(
            itemId,
            serverId: activeServer?.id,
            userId: activeServer?.userId,
          );
      if (cached != null) {
        final storage = ref.read(downloadStorageProvider);
        final localMediaPath = await storage.resolveMediaPath(cached);
        if (localMediaPath != null) {
          final subs = <SubtitleSource>[];
          final localSubPaths = <int, String>{};
          for (var i = 0; i < cached.subtitles.length; i++) {
            final sub = cached.subtitles[i];
            final subPath = await storage.resolveSubtitlePath(cached, sub);
            if (subPath != null) {
              localSubPaths[subs.length] = subPath;
              subs.add(
                SubtitleSource(
                  url: Uri.file(subPath).toString(),
                  title: sub.title,
                  language: sub.language,
                  index: sub.index,
                  embedded: false,
                ),
              );
            }
          }
          final item = cached.snapshot.toMediaItem();
          var localPosterPath =
              await storage.resolvePosterPath(cached) ??
              await storage.resolveBackdropPath(cached) ??
              await storage.resolveThumbnailPath(cached);
          if (localPosterPath == null) {
            final targetSeriesId = cached.seriesId ?? item.seriesId;
            if (targetSeriesId != null && targetSeriesId.isNotEmpty) {
              for (final other
                  in ref.read(downloadManagerProvider).records.values) {
                if (!other.isCompleted ||
                    other.id == cached.id ||
                    other.serverId != cached.serverId ||
                    other.userId != cached.userId) {
                  continue;
                }
                final otherSeriesId = other.seriesId ?? other.snapshot.seriesId;
                if (otherSeriesId != targetSeriesId) continue;
                localPosterPath =
                    await storage.resolvePosterPath(other) ??
                    await storage.resolveBackdropPath(other);
                if (localPosterPath != null) break;
              }
            }
          }
          MediaImageResource? remotePoster;
          if (localPosterPath == null) {
            final library = ref.read(libraryViewsProvider).value;
            if (library != null && library.client.server.id == cached.serverId) {
              try {
                final remoteItem = await library.client.item(
                  library.userId,
                  itemId,
                );
                remotePoster =
                    remoteItem.seriesPoster ??
                    remoteItem.poster ??
                    remoteItem.backdrop;
                if (remotePoster == null) {
                  final targetSeriesId =
                      remoteItem.seriesId ?? cached.seriesId ?? item.seriesId;
                  if (targetSeriesId != null && targetSeriesId.isNotEmpty) {
                    final series = await library.client.item(
                      library.userId,
                      targetSeriesId,
                    );
                    remotePoster = series.poster ?? series.backdrop;
                  }
                }
              } catch (_) {}
            }
          }
          final localTicks = await ref
              .read(playbackProgressRepositoryProvider)
              .load(
                serverId: cached.serverId,
                userId: cached.userId,
                itemId: itemId,
              );
          final pos = startPosition ??
              (localTicks != null
                  ? Duration(microseconds: localTicks ~/ 10)
                  : Duration.zero);
          final probed = await _probeDesktopTracksIfEnabled(
            inputUrlOrPath: localMediaPath,
          );
          final mergedSubs = _mergeSubtitles(
            subs,
            probed?.subtitles ?? const [],
          );
          return _ResolvedCastSource(
            userId: cached.userId,
            serverId: cached.serverId,
            serverName: activeServer?.name ?? 'Offline',
            serverType: activeServer?.type ?? MediaServerType.jellyfin,
            item: item,
            seriesId: cached.seriesId ?? item.seriesId,
            episodes: episodesHint ?? const [],
            audioTracks: probed?.audioTracks ?? const [],
            subtitles: mergedSubs,
            subtitleOrdinals: probed?.subtitleOrdinals ?? const {},
            probedDuration: probed?.duration,
            startPosition: pos,
            isOffline: true,
            offlineRecord: cached,
            localMediaPath: localMediaPath,
            localPosterPath: localPosterPath,
            posterOverride: remotePoster,
            localSubtitlePaths: localSubPaths,
          );
        }
      }
    }

    final library = await ref.read(libraryViewsProvider.future);
    final client = library.client;
    final userId = library.userId;
    final item = await client.item(userId, itemId);
    final localTicks = await ref
        .read(playbackProgressRepositoryProvider)
        .load(
          serverId: client.server.id,
          userId: userId,
          itemId: itemId,
        );
    final pos = startPosition ??
        (localTicks != null
            ? Duration(microseconds: localTicks ~/ 10)
            : (item.playbackPosition ?? Duration.zero));

    final source = await client.playbackSource(
      userId,
      itemId,
      startPosition: pos,
    );

    var episodes = episodesHint ?? const <MediaItem>[];
    final seriesId = item.seriesId;
    if (episodes.isEmpty && seriesId != null && seriesId.isNotEmpty) {
      try {
        episodes = await client.episodes(
          userId,
          seriesId,
          seasonId: item.seasonId,
        );
      } catch (_) {}
    }

    MediaImageResource? posterOverride;
    if (item.seriesPoster == null &&
        item.poster == null &&
        item.backdrop == null &&
        seriesId != null &&
        seriesId.isNotEmpty) {
      try {
        final series = await client.item(userId, seriesId);
        posterOverride = series.poster ?? series.backdrop;
      } catch (_) {}
    }

    final baseSubs = source.castSubtitles.isNotEmpty
        ? source.castSubtitles
        : source.subtitles;
    final probed = client is MediaBrowserClient
        ? null
        : await _probeDesktopTracksIfEnabled(
            inputUrlOrPath: source.url,
            headers: source.headers,
          );
    final mergedSubs = probed == null
        ? baseSubs
        : _mergeSubtitles(baseSubs, probed.subtitles);
    final mergedAudio = source.audioTracks.isNotEmpty
        ? source.audioTracks
        : (probed?.audioTracks ?? const <PlaybackAudioTrack>[]);

    return _ResolvedCastSource(
      userId: userId,
      serverId: client.server.id,
      serverName: client.server.name,
      serverType: client.server.type,
      item: item,
      seriesId: seriesId,
      episodes: episodes,
      audioTracks: mergedAudio,
      subtitles: mergedSubs,
      subtitleOrdinals: probed?.subtitleOrdinals ?? const {},
      probedDuration: probed?.duration,
      startPosition: pos,
      isOffline: false,
      client: client,
      playbackSource: source,
      posterOverride: posterOverride,
    );
  }

  Future<DesktopMediaProbeResult?> _probeDesktopTracksIfEnabled({
    required String inputUrlOrPath,
    Map<String, String> headers = const {},
  }) async {
    if (!desktop_ffmpeg.isLocalFfmpegSupported) return null;
    final settings = ref.read(settingsProvider);
    if (!settings.castLocalTranscodeEnabled) return null;
    final nativeLibDir = await ref
        .read(castPlatformBridgeProvider)
        .getNativeLibraryDir();
    final caps = await desktop_ffmpeg.detectDesktopFfmpeg(
      customFfmpegPath: settings.ffmpegPath,
      androidNativeLibDir: nativeLibDir,
    );
    if (caps == null || !caps.canProbe) return null;
    return desktop_ffmpeg.probeDesktopMedia(
      ffprobePath: caps.ffprobePath!,
      inputUrlOrPath: inputUrlOrPath,
      headers: headers,
    );
  }

  static List<SubtitleSource> _mergeSubtitles(
    List<SubtitleSource> primary,
    List<SubtitleSource> embedded,
  ) {
    if (embedded.isEmpty) return primary;
    final out = List<SubtitleSource>.of(primary);
    final seenIndexes = <int>{
      for (final s in primary)
        if (s.index != null) s.index!,
    };
    for (final sub in embedded) {
      if (sub.index != null && !seenIndexes.add(sub.index!)) continue;
      out.add(sub);
    }
    return out;
  }

  /// Prefers Chinese subtitles (simplified > generic > traditional), breaking
  /// ties in favor of SRT for broad DLNA TV compatibility.
  int? _pickDefaultSubtitleIndex(List<SubtitleSource> subtitles) =>
      pickDefaultCastSubtitleIndex(subtitles);
}
