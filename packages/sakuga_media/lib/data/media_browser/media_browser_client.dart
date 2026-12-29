import 'dart:async';

import 'package:dio/dio.dart';

import '../../core/app_exception.dart';
import '../media_server/media_models.dart';
import '../media_server/media_server_client.dart';
import '../media_server/playback_models.dart';
import '../media_server/server_profile.dart';
import '../search/pinyin_matcher.dart';
import '../search/pinyin_title_index.dart';
import 'media_browser_mapper.dart';
import 'media_browser_playback_session.dart';

part 'media_browser_library.dart';
part 'media_browser_playback.dart';
part 'media_browser_streams.dart';

abstract class MediaBrowserClient
    implements MediaServerClient, MediaSegmentsClient {
  static const _playbackReportTimeout = Duration(seconds: 3);

  MediaBrowserClient({
    required this.server,
    Dio? dio,
    required Map<String, String> headers,
    this.emby = false,
    this.browserPlayback = false,
    this.forceTranscode = false,
    this.browserMediaSourceId,
    this.browserAudioStreamIndex,
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               baseUrl: server.baseUrl,
               connectTimeout: const Duration(seconds: 10),
               receiveTimeout: const Duration(seconds: 20),
               sendTimeout: const Duration(seconds: 10),
               headers: headers,
             ),
           );

  @override
  final ServerProfile server;

  @override
  bool get isConfigured;
  final bool emby;
  final bool browserPlayback;

  /// Retry negotiation without original-file playback.
  final bool forceTranscode;
  final String? browserMediaSourceId;
  final int? browserAudioStreamIndex;
  final Dio _dio;
  final _pinyinIndex = PinyinTitleIndex();

  int? get _requestedAudio => browserPlayback ? browserAudioStreamIndex : null;
  bool get _allowDirectPlay => !forceTranscode && _requestedAudio == null;

  late final _mapper = MediaBrowserMapper(
    baseUrl: apiBaseUrl,
    headers: authHeaders,
  );

  /// Fields shared by every browse request: scraped image metadata plus the
  /// per-user playback state.
  static const _itemFields =
      'RunTimeTicks,PrimaryImageAspectRatio,ImageTags,UserData,ChildCount,RecursiveItemCount,Overview';
  static const _itemImageTypes = 'Primary,Backdrop,Logo';

  Map<String, String> get authHeaders;

  MediaBrowserPlaybackSession createSession({
    required String itemId,
    required String mediaSourceId,
    required String playSessionId,
    required PlayMethod playMethod,
  });

  String get apiBaseUrl => server.baseUrl;

  /// Device identity sent in authorization; transcoding jobs are keyed by it.
  String get playbackDeviceId;

  String absoluteUrl(String path) {
    final uri = Uri.parse(path);
    if (uri.hasScheme) return path;
    return '${apiBaseUrl.replaceFirst(RegExp(r'/+$'), '')}${path.startsWith('/') ? path : '/$path'}';
  }

  String _url(String path, {Map<String, String>? queryParameters}) =>
      Uri.parse(absoluteUrl(path))
          .replace(queryParameters: queryParameters)
          .toString();

  Map<String, String> playbackHeaders(
    String url,
    Map<String, String> headers,
  ) => headers;
  String subtitleUrl(String path) => absoluteUrl(path);

  String? externalSubtitlePath(
    Map<String, dynamic> stream,
    Map<String, dynamic> source,
    String itemId,
  ) => _externalSubtitlePathImpl(stream, source, itemId);

  bool acceptsSession(MediaBrowserPlaybackSession session) => true;

  /// Negotiates a playable stream for [itemId].
  ///
  /// Native playback uses mpv's broad format support. Browser playback only
  /// accepts compatible MP4 originals or an HLS URL negotiated by the server.
  @override
  Future<PlaybackSource> playbackSource(
    String userId,
    String itemId, {
    Duration? startPosition,
    int? maxStreamingBitrate,
    int? maxVideoHeight,
  }) => _playbackSourceImpl(
    userId,
    itemId,
    startPosition: startPosition,
    maxStreamingBitrate: maxStreamingBitrate,
    maxVideoHeight: maxVideoHeight,
  );

  /// Negotiates a server-side HLS stream for DLNA casting when the renderer
  /// cannot switch or disable embedded container subtitle tracks (e.g. Macast
  /// / mpv or smart TVs).
  ///
  /// When [subtitleStreamIndex] is non-null, requests `SubtitleMethod: Encode`
  /// so the server burns the exact chosen track (including ASS styling) into
  /// the video. When [subtitleStreamIndex] is null, requests `-1` with empty
  /// `SubtitleProfiles` and `AllowVideoStreamCopy: true` so the server remuxes
  /// without embedded subtitles.
  ///
  /// Returns `null` when the server does not provide a `TranscodingUrl` (for
  /// example when transcoding is disabled), allowing the caller to fall back
  /// cleanly to Direct Play.
  Future<PlaybackSource?> castPlaybackSource(
    String userId,
    String itemId, {
    String? mediaSourceId,
    int? audioStreamIndex,
    int? subtitleStreamIndex,
    Duration startPosition = Duration.zero,
    int maxStreamingBitrate = defaultMaxStreamingBitrate,
  }) => _castPlaybackSourceImpl(
    userId,
    itemId,
    mediaSourceId: mediaSourceId,
    audioStreamIndex: audioStreamIndex,
    subtitleStreamIndex: subtitleStreamIndex,
    startPosition: startPosition,
    maxStreamingBitrate: maxStreamingBitrate,
  );

  @override
  Future<void> stopTranscoding(PlaybackSession session) async {
    if (session is! MediaBrowserPlaybackSession ||
        !acceptsSession(session) ||
        session.playMethod != PlayMethod.transcode ||
        session.playSessionId.isEmpty) {
      return;
    }
    await _stopTranscoding(session.playSessionId);
  }

  @override
  Future<void> reportPlaybackStarted(
    PlaybackSession session, {
    required Duration position,
    required bool isPaused,
    double volume = 100,
  }) => _reportPlayback(
    '/Sessions/Playing',
    session,
    positionTicks: mediaBrowserTicks(position),
    isPaused: isPaused,
    volume: volume,
  );

  @override
  Future<void> reportPlaybackProgress(
    PlaybackSession session, {
    required Duration position,
    required bool isPaused,
    double volume = 100,
  }) => _reportPlayback(
    '/Sessions/Playing/Progress',
    session,
    positionTicks: mediaBrowserTicks(position),
    isPaused: isPaused,
    volume: volume,
  );

  @override
  Future<void> reportPlaybackStopped(
    PlaybackSession session, {
    required Duration position,
    required bool failed,
    double volume = 100,
  }) => _reportPlayback(
    '/Sessions/Playing/Stopped',
    session,
    positionTicks: mediaBrowserTicks(position),
    isPaused: true,
    volume: volume,
    failed: failed,
  );

  @override
  Future<void> setPlayed(
    String userId,
    String itemId, {
    required bool played,
  }) async {
    final path = '/Users/$userId/PlayedItems/$itemId';
    if (played) {
      await _dio.post<void>(path);
    } else {
      await _dio.delete<void>(path);
    }
  }

  /// Persists resume progress for an explicit user. Session playback reports
  /// cannot infer a user when the client authenticates with an API key.
  @override
  Future<void> updatePlaybackPosition(
    String userId,
    String itemId, {
    required Duration position,
    bool? played,
    PlaybackSession? session,
  }) => _updatePlaybackPositionImpl(
    userId,
    itemId,
    position: position,
    played: played,
  );

  @override
  Future<List<MediaUser>> users() => _usersImpl();

  @override
  Future<List<MediaLibrary>> views(String userId) => _viewsImpl(userId);

  @override
  Future<List<String>> genres(String userId, String parentId) =>
      _genresImpl(userId, parentId);

  @override
  Future<List<int>> years(String userId, String parentId) =>
      _yearsImpl(userId, parentId);

  /// One page of a library view.
  ///
  /// [types] decides what the page contains: TV libraries should ask
  /// for `Series` only, so that episodes are not flattened into the poster grid.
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

  /// Seasons of a series, ordered by season number.
  @override
  Future<List<MediaItem>> seasons(String userId, String seriesId) =>
      _seasonsImpl(userId, seriesId);

  /// Episodes of a series, optionally limited to one season.
  @override
  Future<List<MediaItem>> episodes(
    String userId,
    String seriesId, {
    String? seasonId,
  }) => _episodesImpl(userId, seriesId, seasonId: seasonId);

  /// One item with the metadata the detail page renders.
  @override
  Future<MediaItem> item(String userId, String itemId) =>
      _itemImpl(userId, itemId);

  /// Uses Jellyfin's default resume list and preserves its ordering.
  @override
  Future<List<MediaItem>> resume(String userId, {int limit = 12}) =>
      _resumeImpl(userId, limit: limit);

  /// Recently added media. The server answers with a plain array here.
  @override
  Future<List<MediaItem>> latest(String userId, {int limit = 12}) =>
      _latestImpl(userId, limit: limit);

  /// Random movies and series with hero metadata for the home carousel.
  @override
  Future<List<MediaItem>> randomItems(String userId, {int limit = 8}) =>
      _randomItemsImpl(userId, limit: limit);

  /// Server-side search across movies, series and videos, augmented with
  /// local Pinyin index matching for Latin-letter queries.
  @override
  Future<List<MediaItem>> search(
    String userId,
    String term, {
    int limit = 60,
  }) => _searchImpl(userId, term, limit: limit);

  @override
  Future<List<MediaSegment>> mediaSegments(String userId, String itemId) =>
      _mediaSegmentsImpl(userId, itemId);
}
