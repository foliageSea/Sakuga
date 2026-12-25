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

abstract class MediaBrowserClient implements MediaServerClient {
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

  Map<String, String> playbackHeaders(
    String url,
    Map<String, String> headers,
  ) => headers;
  String subtitleUrl(String path) => absoluteUrl(path);
  String? externalSubtitlePath(
    Map<String, dynamic> stream,
    Map<String, dynamic> source,
    String itemId,
  ) {
    final provided = _string(stream['DeliveryUrl']);
    if (!browserPlayback) return provided;
    final providedUri = provided == null ? null : Uri.tryParse(provided);
    if (providedUri != null &&
        _browserTextSubtitlePath.hasMatch(providedUri.path)) {
      return provided;
    }
    // A directly playable source may omit DeliveryUrl for extractable tracks.
    // Ask the server for its subtitle stream, not the NAS filesystem path.
    if (stream['IsExternal'] != true &&
        stream['SupportsExternalStream'] != true &&
        stream['DeliveryMethod'] != 'External') {
      return null;
    }
    final format = _browserSubtitleFormat(stream['Codec']);
    final sourceId = _browserSourceId(source['Id']);
    final index = _streamIndex(stream['Index']);
    if (format == null || sourceId == null || index == null) {
      return null;
    }
    return '/Videos/${Uri.encodeComponent(itemId)}/${Uri.encodeComponent(sourceId)}/Subtitles/$index/0/Stream.$format?CopyTimestamps=true';
  }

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
  }) async {
    startPosition ??= Duration.zero;
    final startTimeTicks = mediaBrowserTicks(startPosition);
    final bitrate = maxStreamingBitrate ?? defaultMaxStreamingBitrate;
    var requestedSource = browserPlayback ? browserMediaSourceId : null;
    if ((requestedSource != null &&
            _browserSourceId(requestedSource) == null) ||
        (_requestedAudio != null &&
            (requestedSource == null ||
                _streamIndex(_requestedAudio) == null))) {
      throw UnsupportedError('Invalid browser track selection');
    }

    // Some servers use default subtitle preference on an unbound probe even
    // when asked for -1. Retry once on the chosen source, never another version.
    while (true) {
      final data = await _requestPlayback(
        userId,
        itemId,
        startTimeTicks: startTimeTicks,
        bitrate: bitrate,
        maxVideoHeight: maxVideoHeight,
        requestedSource: requestedSource,
      );
      final playSessionId = _string(data['PlaySessionId']) ?? '';
      String? retrySource;
      try {
        final source = _selectPlaybackSource(data, requestedSource);
        final hls = _canDirectPlay(source) ? null : _transcodingUrl(source);
        if (browserPlayback &&
            hls != null &&
            !_browserSubtitlesAreSeparate(source, hls)) {
          retrySource = requestedSource == null
              ? _browserSourceId(source['Id'])
              : null;
          if (retrySource == null) {
            throw UnsupportedError(
              'Browser playback would include server subtitles',
            );
          }
        } else {
          return _buildPlaybackSource(data, source, itemId, startTimeTicks);
        }
      } catch (_) {
        if (browserPlayback) await _discardNegotiation(playSessionId);
        rethrow;
      }
      await _discardNegotiation(playSessionId);
      requestedSource = retrySource;
    }
  }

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
  }) async {
    final startTimeTicks = mediaBrowserTicks(startPosition);
    final burnIn = subtitleStreamIndex != null;
    final response = await _dio.post<Map<String, dynamic>>(
      '/Items/$itemId/PlaybackInfo',
      queryParameters: {'userId': userId},
      data: {
        'UserId': userId,
        if (emby) 'IsPlayback': true,
        'StartTimeTicks': startTimeTicks,
        'MaxStreamingBitrate': maxStreamingBitrate,
        'EnableDirectPlay': false,
        'EnableDirectStream': !burnIn,
        if (mediaSourceId != null && mediaSourceId.isNotEmpty)
          'MediaSourceId': mediaSourceId,
        if (audioStreamIndex != null) 'AudioStreamIndex': audioStreamIndex,
        'SubtitleStreamIndex': subtitleStreamIndex ?? -1,
        'EnableTranscoding': true,
        'AllowVideoStreamCopy': !burnIn,
        'AllowAudioStreamCopy': false,
        'DeviceProfile': {
          'Name': 'Sakuga-DLNA',
          'MaxStreamingBitrate': maxStreamingBitrate,
          'MaxStaticBitrate': maxStreamingBitrate,
          'DirectPlayProfiles': const <Map<String, dynamic>>[],
          'TranscodingProfiles': const [
            {
              'Container': 'ts',
              'Type': 'Video',
              'VideoCodec': 'h264',
              'AudioCodec': 'aac',
              'Protocol': 'hls',
              'Context': 'Streaming',
              'MinSegments': 1,
              'BreakOnNonKeyFrames': true,
            },
          ],
          'SubtitleProfiles': burnIn
              ? const [
                  {'Format': 'ass', 'Method': 'Encode'},
                  {'Format': 'ssa', 'Method': 'Encode'},
                  {'Format': 'srt', 'Method': 'Encode'},
                  {'Format': 'subrip', 'Method': 'Encode'},
                  {'Format': 'vtt', 'Method': 'Encode'},
                  {'Format': 'webvtt', 'Method': 'Encode'},
                  {'Format': 'mov_text', 'Method': 'Encode'},
                  {'Format': 'tx3g', 'Method': 'Encode'},
                  {'Format': 'smi', 'Method': 'Encode'},
                  {'Format': 'sami', 'Method': 'Encode'},
                  {'Format': 'pgssub', 'Method': 'Encode'},
                  {'Format': 'hdmv_pgs_subtitle', 'Method': 'Encode'},
                  {'Format': 'dvdsub', 'Method': 'Encode'},
                  {'Format': 'dvd_subtitle', 'Method': 'Encode'},
                  {'Format': 'dvbsub', 'Method': 'Encode'},
                  {'Format': 'dvb_subtitle', 'Method': 'Encode'},
                ]
              : const <Map<String, dynamic>>[],
        },
      },
    );
    final data = response.data ?? const <String, dynamic>{};
    final source = _selectPlaybackSource(data, mediaSourceId);
    final transcodingUrl = _transcodingUrl(source);
    if (transcodingUrl == null || transcodingUrl.isEmpty) {
      return null;
    }
    final resolvedSourceId = _string(source['Id']) ?? '';
    final playSessionId = _string(data['PlaySessionId']) ?? '';
    final requiredHeaders = source['RequiredHttpHeaders'];
    final headers = <String, String>{
      ...authHeaders,
      if (requiredHeaders is Map)
        for (final entry in requiredHeaders.entries)
          entry.key.toString(): entry.value.toString(),
    };
    final fullUrl = absoluteUrl(transcodingUrl);
    final session = createSession(
      itemId: itemId,
      mediaSourceId: resolvedSourceId,
      playSessionId: playSessionId,
      playMethod: PlayMethod.transcode,
    );
    return PlaybackSource(
      url: fullUrl,
      headers: playbackHeaders(fullUrl, headers),
      startPosition: startPosition,
      initialPosition: startPosition,
      subtitles: _subtitleSources(source, itemId),
      castSubtitles: _castSubtitleSources(source, itemId),
      session: session,
      playMethod: PlayMethod.transcode,
      mediaSourceId: resolvedSourceId.isEmpty ? null : resolvedSourceId,
      audioTracks: _browserAudioTracks(source),
      activeAudioStreamIndex: audioStreamIndex,
    );
  }

  Future<Map<String, dynamic>> _requestPlayback(
    String userId,
    String itemId, {
    required int startTimeTicks,
    required int bitrate,
    required int? maxVideoHeight,
    required String? requestedSource,
  }) async {
    final response = await _dio.post<Map<String, dynamic>>(
      '/Items/$itemId/PlaybackInfo',
      queryParameters: {'userId': userId},
      data: {
        'UserId': userId,
        if (emby) 'IsPlayback': true,
        'StartTimeTicks': startTimeTicks,
        // Servers fall back to transcoding when the source exceeds this limit.
        'MaxStreamingBitrate': bitrate,
        'EnableDirectPlay': _allowDirectPlay,
        'EnableDirectStream': _allowDirectStream,
        if (requestedSource != null) 'MediaSourceId': requestedSource,
        if (_requestedAudio case final index?) 'AudioStreamIndex': index,
        if (browserPlayback) 'SubtitleStreamIndex': -1,
        'EnableTranscoding': true,
        'AllowVideoStreamCopy': !browserPlayback,
        'AllowAudioStreamCopy': !browserPlayback,
        'DeviceProfile': {
          ...(browserPlayback ? _browserDeviceProfile : _mpvDeviceProfile),
          'MaxStreamingBitrate': bitrate,
          'MaxStaticBitrate': bitrate,
          // Servers reject direct play above this height and scale the
          // transcode down to it (TranscodingUrl carries MaxHeight).
          if (maxVideoHeight != null)
            'CodecProfiles': [
              {
                'Type': 'Video',
                'Conditions': [
                  {
                    'Condition': 'LessThanEqual',
                    'Property': 'Height',
                    'Value': '$maxVideoHeight',
                    'IsRequired': false,
                  },
                ],
              },
            ],
        },
      },
    );
    return response.data ?? const <String, dynamic>{};
  }

  Map<String, dynamic> _selectPlaybackSource(
    Map<String, dynamic> data,
    String? requestedSource,
  ) {
    final errorCode = _string(data['ErrorCode']);
    if (errorCode != null && errorCode.isNotEmpty) {
      if (browserPlayback && errorCode == 'NoCompatibleStream') {
        throw UnsupportedError('No browser-compatible playback source');
      }
      throw AppException(FailureKind.server, errorCode);
    }

    final sources = (data['MediaSources'] as List? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList();
    final eligibleSources = emby
        ? sources
              .where(
                (source) =>
                    source['RequiresOpening'] != true &&
                    source['RequiresClosing'] != true &&
                    source['LiveStreamId'] == null &&
                    source['IsInfiniteStream'] != true &&
                    source['Type'] != 'Live',
              )
              .toList()
        : sources;
    final candidates = requestedSource == null
        ? eligibleSources
        : eligibleSources
              .where((source) => source['Id'] == requestedSource)
              .toList();
    final source = _preferredSource(candidates);
    if (source == null) {
      if (browserPlayback) {
        throw UnsupportedError('No browser-compatible playback source');
      }
      if (emby && sources.isNotEmpty && eligibleSources.isEmpty) {
        throw const AppException(
          FailureKind.invalidData,
          'Live streams and sources requiring opening are not supported',
        );
      }
      throw const AppException(FailureKind.invalidData, 'No playable source');
    }

    return source;
  }

  PlaybackSource _buildPlaybackSource(
    Map<String, dynamic> data,
    Map<String, dynamic> source,
    String itemId,
    int startTimeTicks,
  ) {
    final mediaSourceId = _string(source['Id']) ?? '';
    final playSessionId = _string(data['PlaySessionId']) ?? '';
    final selectableSource = browserPlayback
        ? _browserSourceId(mediaSourceId)
        : null;
    final audioTracks = browserPlayback
        ? (selectableSource == null
            ? const <PlaybackAudioTrack>[]
            : _browserAudioTracks(source))
        : _browserAudioTracks(source);
    final transcodingUrl = _transcodingUrl(source);
    final requiredHeaders = source['RequiredHttpHeaders'];
    final headers = <String, String>{
      ...authHeaders,
      if (requiredHeaders is Map)
        for (final entry in requiredHeaders.entries)
          entry.key.toString(): entry.value.toString(),
    };
    final subtitles = _subtitleSources(source, itemId);
    final castSubtitles = _castSubtitleSources(source, itemId);
    final playMethod = _canDirectPlay(source)
        ? PlayMethod.directPlay
        : transcodingUrl != null
        ? PlayMethod.transcode
        : PlayMethod.directStream;
    final activeAudio = _browserActiveAudio(
      source,
      audioTracks,
      playMethod,
      transcodingUrl,
    );
    final session = createSession(
      itemId: itemId,
      mediaSourceId: mediaSourceId,
      playSessionId: playSessionId,
      playMethod: playMethod,
    );

    if (playMethod == PlayMethod.directPlay) {
      return PlaybackSource(
        url: _url(
          '/Videos/$itemId/stream',
          queryParameters: {
            'static': 'true',
            if (mediaSourceId.isNotEmpty) 'mediaSourceId': mediaSourceId,
            if (playSessionId.isNotEmpty) 'playSessionId': playSessionId,
          },
        ),
        headers: headers,
        startPosition: _durationFromTicks(startTimeTicks),
        subtitles: subtitles,
        castSubtitles: castSubtitles,
        session: session,
        playMethod: playMethod,
        mediaSourceId: selectableSource,
        audioTracks: audioTracks,
        activeAudioStreamIndex: activeAudio,
      );
    }

    if (transcodingUrl != null) {
      final isHls =
          browserPlayback ||
          source['TranscodingSubProtocol']?.toString().toLowerCase() == 'hls';
      final transcodeOffset =
          isHls || _queryFlag(transcodingUrl, 'CopyTimestamps')
          ? Duration.zero
          : _durationFromTicks(startTimeTicks);
      return PlaybackSource(
        url: absoluteUrl(transcodingUrl),
        headers: playbackHeaders(absoluteUrl(transcodingUrl), headers),
        startPosition: isHls
            ? _durationFromTicks(startTimeTicks)
            : Duration.zero,
        initialPosition: _durationFromTicks(startTimeTicks),
        positionOffset: transcodeOffset,
        subtitles: subtitles,
        castSubtitles: castSubtitles,
        session: session,
        playMethod: playMethod,
        mediaSourceId: selectableSource,
        audioTracks: audioTracks,
        activeAudioStreamIndex: activeAudio,
      );
    }

    if (_allowDirectStream && source['SupportsDirectStream'] == true) {
      return PlaybackSource(
        url: _url(
          '/Videos/$itemId/stream',
          queryParameters: {
            'static': 'false',
            if (mediaSourceId.isNotEmpty) 'mediaSourceId': mediaSourceId,
            if (playSessionId.isNotEmpty) 'playSessionId': playSessionId,
          },
        ),
        headers: headers,
        startPosition: _durationFromTicks(startTimeTicks),
        subtitles: subtitles,
        castSubtitles: castSubtitles,
        session: session,
        playMethod: playMethod,
      );
    }

    throw const AppException(FailureKind.invalidData, 'No playable source');
  }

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

  Future<void> _discardNegotiation(String playSessionId) async {
    if (playSessionId.isEmpty) return;
    try {
      await _stopTranscoding(playSessionId);
    } catch (_) {
      // Keep the original unsupported/failure result. The server may already
      // have retired this session or may not have started an encoding yet.
    }
  }

  Future<void> _stopTranscoding(String playSessionId) async {
    final cancelToken = CancelToken();
    try {
      await _dio
          .delete<void>(
            '/Videos/ActiveEncodings',
            queryParameters: {
              'deviceId': playbackDeviceId,
              'playSessionId': playSessionId,
            },
            cancelToken: cancelToken,
            options: Options(
              connectTimeout: _playbackReportTimeout,
              sendTimeout: _playbackReportTimeout,
              receiveTimeout: _playbackReportTimeout,
            ),
          )
          .timeout(_playbackReportTimeout);
    } on TimeoutException {
      cancelToken.cancel('Transcoding cleanup timed out');
      rethrow;
    }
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
  }) async {
    final payload = {
      'PlaybackPositionTicks': mediaBrowserTicks(position),
      'LastPlayedDate': DateTime.now().toUtc().toIso8601String(),
      'Played': ?played,
    };
    try {
      if (emby) {
        await _postPlaybackUpdate(
          '/Users/$userId/Items/$itemId/UserData',
          data: payload,
        );
        return;
      }
      await _postPlaybackUpdate(
        '/UserItems/$itemId/UserData',
        queryParameters: {'userId': userId},
        data: payload,
      );
    } on DioException catch (error) {
      if (emby || error.response?.statusCode != 404) rethrow;
      await _postPlaybackUpdate(
        '/Users/$userId/Items/$itemId/UserData',
        data: payload,
      );
    }
  }

  Future<void> _postPlaybackUpdate(
    String path, {
    Map<String, dynamic>? queryParameters,
    Object? data,
  }) async {
    final cancelToken = CancelToken();
    try {
      await _dio
          .post<void>(
            path,
            queryParameters: queryParameters,
            data: data,
            cancelToken: cancelToken,
            options: Options(
              connectTimeout: _playbackReportTimeout,
              sendTimeout: _playbackReportTimeout,
              receiveTimeout: _playbackReportTimeout,
            ),
          )
          .timeout(_playbackReportTimeout);
    } on TimeoutException {
      cancelToken.cancel('Playback update timed out');
      rethrow;
    }
  }

  Future<void> _reportPlayback(
    String path,
    PlaybackSession session, {
    required int positionTicks,
    required bool isPaused,
    required double volume,
    bool? failed,
  }) async {
    if (session is! MediaBrowserPlaybackSession || !acceptsSession(session)) {
      throw ArgumentError.value(
        session,
        'session',
        'Expected a MediaBrowser session',
      );
    }
    await _postPlaybackUpdate(
      path,
      data: {
        'ItemId': session.itemId,
        if (session.mediaSourceId.isNotEmpty)
          'MediaSourceId': session.mediaSourceId,
        if (session.playSessionId.isNotEmpty)
          'PlaySessionId': session.playSessionId,
        'PositionTicks': positionTicks,
        'IsPaused': isPaused,
        'IsMuted': volume <= 0,
        'VolumeLevel': volume.round().clamp(0, 100),
        'CanSeek': true,
        'PlayMethod': switch (session.playMethod) {
          PlayMethod.directPlay => 'DirectPlay',
          PlayMethod.directStream => 'DirectStream',
          PlayMethod.transcode => 'Transcode',
        },
        'RepeatMode': 'RepeatNone',
        'Failed': ?failed,
      },
    );
  }

  @override
  Future<List<MediaUser>> users() async {
    if (!isConfigured) {
      throw const AppException(FailureKind.auth);
    }
    if (server.usesAccount) {
      final response = await _dio.get<Map<String, dynamic>>(
        '/Users/${Uri.encodeComponent(server.userId)}',
      );
      final user = _mapper.user(response.data ?? const {});
      return user.id.isEmpty ? const [] : [user];
    }
    final response = await _dio.get<List<dynamic>>('/Users');
    return (response.data ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(_mapper.user)
        .where((user) => user.id.isNotEmpty)
        .toList();
  }

  @override
  Future<List<MediaLibrary>> views(String userId) async {
    if (emby) {
      final response = await _dio.get<Map<String, dynamic>>(
        '/Users/$userId/Views',
      );
      return _parseViews(response.data);
    }
    try {
      final response = await _dio.get<Map<String, dynamic>>(
        '/UserViews',
        queryParameters: {'userId': userId},
      );
      return _parseViews(response.data);
    } on DioException catch (error) {
      if (error.response?.statusCode != 404) rethrow;
      final response = await _dio.get<Map<String, dynamic>>(
        '/Users/$userId/Views',
      );
      return _parseViews(response.data);
    }
  }

  @override
  Future<List<String>> genres(String userId, String parentId) async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/Genres',
      queryParameters: {
        'UserId': userId,
        'ParentId': parentId,
        'Recursive': true,
        'IncludeItemTypes': 'Movie,Series,Episode,Video,MusicVideo',
      },
    );
    return (response.data?['Items'] as List? ?? const [])
        .whereType<Map<String, dynamic>>()
        .map((item) => item['Name'])
        .whereType<String>()
        .toList();
  }

  @override
  Future<List<int>> years(String userId, String parentId) async {
    if (emby) {
      final response = await _dio.get<Map<String, dynamic>>(
        '/Years',
        queryParameters: {
          'userId': userId,
          'parentId': parentId,
          'recursive': true,
          'includeItemTypes': 'Movie,Series,Video,MusicVideo',
          'enableImages': false,
          'enableUserData': false,
          'sortBy': 'SortName',
          'sortOrder': 'Descending',
        },
      );
      return (response.data?['Items'] as List? ?? const [])
          .whereType<Map<String, dynamic>>()
          .map((item) => int.tryParse(item['Name']?.toString() ?? ''))
          .whereType<int>()
          .where((year) => year > 0)
          .toSet()
          .toList()
        ..sort((a, b) => b.compareTo(a));
    }
    final response = await _dio.get<Map<String, dynamic>>(
      '/Items/Filters',
      queryParameters: {
        'userId': userId,
        'parentId': parentId,
        'includeItemTypes': 'Movie,Series,Video,MusicVideo',
      },
    );
    return (response.data?['Years'] as List? ?? const [])
        .whereType<int>()
        .where((year) => year > 0)
        .toSet()
        .toList()
      ..sort((a, b) => b.compareTo(a));
  }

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
  }) async {
    final response = await _dio.get<Map<String, dynamic>>(
      emby ? '/Users/$userId/Items' : '/Items',
      queryParameters: {
        'userId': userId,
        'parentId': parentId,
        'recursive': true,
        'includeItemTypes': types.map(MediaBrowserMapper.itemType).join(','),
        if (genre != null && genre.isNotEmpty) 'Genres': genre,
        'isPlayed': ?isPlayed,
        'years': ?year,
        'sortBy': switch (sort) {
          MediaSort.name => 'SortName',
          MediaSort.random => 'Random',
          MediaSort.dateAdded => 'DateCreated',
          MediaSort.year => 'ProductionYear',
          MediaSort.rating => 'CommunityRating',
        },
        'sortOrder': descending ? 'Descending' : 'Ascending',
        'fields': _itemFields,
        'enableImageTypes': _itemImageTypes,
        'imageTypeLimit': 1,
        'startIndex': startIndex,
        'limit': limit,
      },
    );
    return _parseItemsPage(response.data);
  }

  /// Seasons of a series, ordered by season number.
  @override
  Future<List<MediaItem>> seasons(String userId, String seriesId) async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/Shows/$seriesId/Seasons',
      queryParameters: {
        'userId': userId,
        'fields': _itemFields,
        'enableImageTypes': _itemImageTypes,
        'imageTypeLimit': 1,
      },
    );
    final seasons = _parseItems(response.data);
    seasons.sort((a, b) => (a.indexNumber ?? 0).compareTo(b.indexNumber ?? 0));
    return seasons;
  }

  /// Episodes of a series, optionally limited to one season.
  @override
  Future<List<MediaItem>> episodes(
    String userId,
    String seriesId, {
    String? seasonId,
  }) async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/Shows/$seriesId/Episodes',
      queryParameters: {
        'userId': userId,
        'seasonId': ?seasonId,
        'fields': _itemFields,
        'enableImageTypes': _itemImageTypes,
        'imageTypeLimit': 1,
      },
    );
    final episodes = _parseItems(response.data);
    episodes.sort((a, b) {
      final season = (a.parentIndexNumber ?? 0).compareTo(
        b.parentIndexNumber ?? 0,
      );
      return season != 0
          ? season
          : (a.indexNumber ?? 0).compareTo(b.indexNumber ?? 0);
    });
    return episodes;
  }

  /// One item with the metadata the detail page renders.
  @override
  Future<MediaItem> item(String userId, String itemId) async {
    final response = await _dio.get<Map<String, dynamic>>(
      emby ? '/Users/$userId/Items/$itemId' : '/Items/$itemId',
      queryParameters: {
        'userId': userId,
        'fields':
            'Overview,Genres,People,Studios,ProviderIds,CommunityRating,'
            'OfficialRating,RunTimeTicks,PremiereDate,BackdropImageTags,'
            'Taglines,PrimaryImageAspectRatio,ImageTags,UserData,Chapters'
            '${emby ? '' : ',Trickplay'}',
        'enableImageTypes': _itemImageTypes,
      },
    );
    return _mapper.item(response.data ?? const {});
  }

  /// Uses Jellyfin's default resume list and preserves its ordering.
  @override
  Future<List<MediaItem>> resume(String userId, {int limit = 12}) async {
    final response = await _dio.get<Map<String, dynamic>>(
      '/Users/$userId/Items/Resume',
      queryParameters: {
        'limit': limit,
        'fields': _itemFields,
        'enableImageTypes': _itemImageTypes,
        'imageTypeLimit': 1,
        'mediaTypes': 'Video',
      },
    );
    return _parseItems(response.data);
  }

  /// Recently added media. The server answers with a plain array here.
  @override
  Future<List<MediaItem>> latest(String userId, {int limit = 12}) async {
    final response = await _dio.get<List<dynamic>>(
      '/Users/$userId/Items/Latest',
      queryParameters: {
        'limit': limit,
        'fields': _itemFields,
        'enableImageTypes': _itemImageTypes,
        'imageTypeLimit': 1,
      },
    );
    return (response.data ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(_mapper.item)
        .where((item) => item.id.isNotEmpty)
        .toList();
  }

  /// Random movies and series with hero metadata for the home carousel.
  @override
  Future<List<MediaItem>> randomItems(String userId, {int limit = 8}) async {
    final response = await _dio.get<Map<String, dynamic>>(
      emby ? '/Users/$userId/Items' : '/Items',
      queryParameters: {
        'userId': userId,
        'recursive': true,
        'includeItemTypes': 'Movie,Series',
        'sortBy': 'Random',
        'fields':
            'Overview,Genres,OfficialRating,PremiereDate,'
            'BackdropImageTags,PrimaryImageAspectRatio,ImageTags,UserData,'
            'RunTimeTicks',
        'enableImageTypes': _itemImageTypes,
        'imageTypeLimit': 1,
        'limit': limit,
      },
    );
    return _parseItems(response.data);
  }

  final _pinyinIndex = PinyinTitleIndex();

  /// Server-side search across movies, series and videos, augmented with
  /// local Pinyin index matching for Latin-letter queries.
  @override
  Future<List<MediaItem>> search(
    String userId,
    String term, {
    int limit = 60,
  }) async {
    final trimmed = term.trim();
    if (trimmed.isEmpty || limit <= 0) return const [];
    if (!PinyinMatcher.isPinyinQuery(trimmed)) {
      return _serverSearch(userId, trimmed, limit: limit);
    }
    final results = await Future.wait([
      _serverSearch(userId, trimmed, limit: limit),
      _pinyinIndex
          .search(
            userId,
            trimmed,
            limit: limit,
            loader: () => _loadPinyinIndexItems(userId),
          )
          .catchError((_) => const <MediaItem>[]),
    ]);
    return mergeSearchResults(
      primary: results[0],
      secondary: results[1],
      limit: limit,
    );
  }

  Future<List<MediaItem>> _serverSearch(
    String userId,
    String term, {
    required int limit,
  }) async {
    final response = await _dio.get<Map<String, dynamic>>(
      emby ? '/Users/$userId/Items' : '/Items',
      queryParameters: {
        'userId': userId,
        'recursive': true,
        'searchTerm': term,
        'includeItemTypes': 'Movie,Series,Video',
        'sortBy': 'SortName',
        'sortOrder': 'Ascending',
        'fields': _itemFields,
        'enableImageTypes': _itemImageTypes,
        'imageTypeLimit': 1,
        'limit': limit,
      },
    );
    return _parseItems(response.data);
  }

  Future<List<MediaItem>> _loadPinyinIndexItems(String userId) async {
    const pageSize = 1000;
    final all = <MediaItem>[];
    var startIndex = 0;
    while (all.length < _pinyinIndex.maxItems) {
      final response = await _dio.get<Map<String, dynamic>>(
        emby ? '/Users/$userId/Items' : '/Items',
        queryParameters: {
          'userId': userId,
          'recursive': true,
          'includeItemTypes': 'Movie,Series,Video',
          'sortBy': 'SortName',
          'sortOrder': 'Ascending',
          'fields': _itemFields,
          'enableImageTypes': _itemImageTypes,
          'imageTypeLimit': 1,
          'startIndex': startIndex,
          'limit': pageSize,
        },
      );
      final page = _parseItemsPage(response.data);
      if (page.items.isEmpty) break;
      all.addAll(page.items);
      startIndex += page.items.length;
      if (startIndex >= (page.totalRecordCount ?? 0) ||
          page.items.length < pageSize) {
        break;
      }
    }
    return all;
  }

  List<MediaLibrary> _parseViews(Map<String, dynamic>? data) {
    final items = data?['Items'];
    if (items is! List) return const [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(_mapper.library)
        .where((view) => view.id.isNotEmpty)
        .toList();
  }

  List<MediaItem> _parseItems(Map<String, dynamic>? data) {
    final items = data?['Items'];
    if (items is! List) return const [];
    return items
        .whereType<Map<String, dynamic>>()
        .map(_mapper.item)
        .where((item) => item.id.isNotEmpty)
        .toList();
  }

  MediaItemsPage _parseItemsPage(Map<String, dynamic>? data) {
    final items = _parseItems(data);
    final total = (data?['TotalRecordCount'] as num?)?.toInt() ?? 0;
    return MediaItemsPage(
      items: items,
      totalRecordCount: total < items.length ? items.length : total,
    );
  }

  String _url(String path, {Map<String, String>? queryParameters}) =>
      Uri.parse(absoluteUrl(path))
          .replace(queryParameters: queryParameters)
          .toString();

  Map<String, dynamic>? _preferredSource(List<Map<String, dynamic>> sources) {
    for (final source in sources) {
      if (_canDirectPlay(source)) return source;
    }
    for (final source in sources) {
      if (_transcodingUrl(source) != null) return source;
    }
    if (_allowDirectStream) {
      for (final source in sources) {
        if (source['SupportsDirectStream'] == true) return source;
      }
    }
    return null;
  }

  static const _browserVideoCodecs = {'h264', 'avc', 'avc1'};
  static const _browserAudioCodecs = {'aac'};

  bool get _allowDirectStream => !browserPlayback && !forceTranscode;

  bool _canDirectPlay(Map<String, dynamic> source) {
    if (!_allowDirectPlay || source['SupportsDirectPlay'] != true) return false;
    if (!browserPlayback) return true;
    final containers = _formats(source['Container']).toSet();
    final path = source['Path'];
    // Some probes list the MP4 demuxer's other extensions as aliases. Do not
    // assume an ambiguous container is MP4 without an MP4 filename.
    if (!containers.contains('mp4') ||
        (containers.length > 1 &&
            (path is! String || !path.toLowerCase().endsWith('.mp4')))) {
      return false;
    }
    final streams = source['MediaStreams'];
    if (streams is! List) return false;
    var hasVideo = false;
    for (final stream in streams) {
      if (stream is! Map) return false;
      final codec = stream['Codec']?.toString().toLowerCase();
      if (stream['Type'] == 'Video') {
        if (!_browserVideoCodecs.contains(codec)) return false;
        hasVideo = true;
      } else if (stream['Type'] == 'Audio' &&
          !_browserAudioCodecs.contains(codec)) {
        return false;
      }
    }
    return hasVideo;
  }

  String? _transcodingUrl(Map<String, dynamic> source) {
    final url = source['TranscodingUrl'];
    if (url is! String || url.isEmpty) return null;
    if (!browserPlayback) return url;
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    final protocol = source['TranscodingSubProtocol']?.toString().toLowerCase();
    if (protocol != 'hls' &&
        (protocol != null && protocol.isNotEmpty ||
            !uri.path.toLowerCase().endsWith('.m3u8'))) {
      return null;
    }
    // The requested profile restricts HLS to H.264/AAC. Some servers omit
    // explicit codecs in the URL, but reject a reply that contradicts it.
    for (final entry in uri.queryParametersAll.entries) {
      final allowed = switch (entry.key.toLowerCase()) {
        'videocodec' => _browserVideoCodecs,
        'audiocodec' => _browserAudioCodecs,
        _ => null,
      };
      if (allowed != null &&
          !entry.value.expand(_formats).every(allowed.contains)) {
        return null;
      }
    }
    return url;
  }

  static Iterable<String> _formats(Object? value) => value is String
      ? value.toLowerCase().split(',').map((format) => format.trim())
      : const [];

  static Duration _durationFromTicks(int ticks) =>
      Duration(microseconds: ticks ~/ 10);

  static bool _queryFlag(String url, String name) {
    final parameters = Uri.parse(url).queryParameters;
    for (final entry in parameters.entries) {
      if (entry.key.toLowerCase() == name.toLowerCase()) {
        return entry.value.toLowerCase() == 'true';
      }
    }
    return false;
  }

  static String? _string(Object? value) =>
      value is String && value.isNotEmpty ? value : null;

  static int? _streamIndex(Object? value) =>
      value is int && value >= 0 && value <= 0x7fffffff ? value : null;

  static final _safeSourceId = RegExp(r'[A-Za-z0-9_-]{1,128}');

  static String? _browserSourceId(Object? value) =>
      value is String && _safeSourceId.matchAsPrefix(value)?.end == value.length
      ? value
      : null;

  static List<String> _queryValues(String url, String name) =>
      Uri.parse(url).queryParametersAll.entries
          .where((entry) => entry.key.toLowerCase() == name.toLowerCase())
          .expand((entry) => entry.value)
          .toList(growable: false);

  static List<PlaybackAudioTrack> _browserAudioTracks(
    Map<String, dynamic> source,
  ) {
    final seen = <int>{};
    return List.unmodifiable([
      for (final stream in _streams(source))
        if (stream['Type'] == 'Audio')
          if (_streamIndex(stream['Index']) case final index?)
            if (seen.add(index))
              PlaybackAudioTrack(
                index: index,
                title:
                    _string(stream['DisplayTitle']) ?? _string(stream['Title']),
                language: _string(stream['Language']),
              ),
    ]);
  }

  int? _browserActiveAudio(
    Map<String, dynamic> source,
    List<PlaybackAudioTrack> tracks,
    PlayMethod method,
    String? hls,
  ) {
    if (!browserPlayback) {
      if (tracks.isEmpty) return null;
      final defaultIndex = _streamIndex(source['DefaultAudioStreamIndex']);
      if (defaultIndex != null &&
          tracks.any((track) => track.index == defaultIndex)) {
        return defaultIndex;
      }
      return tracks.first.index;
    }
    final requested = _requestedAudio;
    final int? confirmed;
    if (method == PlayMethod.transcode && hls != null) {
      final ids = _queryValues(hls, 'MediaSourceId');
      if ((requested != null || ids.isNotEmpty) &&
          (ids.length != 1 || ids.single != source['Id'])) {
        throw UnsupportedError(
          'Browser HLS URL does not match the media source',
        );
      }
      final indexes = _queryValues(hls, 'AudioStreamIndex');
      if (indexes.isNotEmpty) {
        confirmed =
            indexes.length == 1 && RegExp(r'^[0-9]+$').hasMatch(indexes.single)
            ? _streamIndex(int.tryParse(indexes.single))
            : null;
      } else {
        // PlaybackInfo defaults are not authoritative for an HLS URL. Both
        // servers can play the first audio stream when the URL omits its index,
        // even when PlaybackInfo acknowledges the selected alternative.
        confirmed = null;
      }
    } else {
      // Direct MP4 is the original file. Which track its browser picks is not
      // necessarily the server's preference on a multi-track source.
      confirmed = tracks.length == 1 ? tracks.single.index : null;
    }
    final known = tracks.any((track) => track.index == confirmed);
    if (requested != null && (!known || confirmed != requested)) {
      throw UnsupportedError('Browser audio track was not confirmed');
    }
    return known ? confirmed : null;
  }

  static Iterable<Map<String, dynamic>> _streams(Map<String, dynamic> source) =>
      (source['MediaStreams'] as List? ?? const [])
          .whereType<Map<String, dynamic>>();

  bool _browserSubtitlesAreSeparate(Map<String, dynamic> source, String hls) {
    final indexes = _queryValues(hls, 'SubtitleStreamIndex');
    if (indexes.isNotEmpty && (indexes.length != 1 || indexes.single != '-1')) {
      return false;
    }
    final methods = _queryValues(hls, 'SubtitleMethod');
    if (methods.length > 1) return false;
    if (methods.isNotEmpty) {
      final method = methods.single.toLowerCase();
      // Jellyfin can spell out Encode for a source-bound -1 selection even
      // though its HLS URL has no selected subtitle index. Accept that inert
      // method only with the explicit off result, never for a missing default.
      final jellyfinOff =
          !emby &&
          method == 'encode' &&
          source['DefaultSubtitleStreamIndex'] == -1;
      if (!jellyfinOff && !const {'external', 'drop'}.contains(method)) {
        return false;
      }
    }
    final selected = _streamIndex(source['DefaultSubtitleStreamIndex']);
    // A positive server default alone is not a burn-in, but only trust it
    // when playback metadata says it is delivered separately.
    return selected == null ||
        _streams(source).any(
          (stream) =>
              stream['Type'] == 'Subtitle' &&
              stream['Index'] == selected &&
              stream['DeliveryMethod'] == 'External',
        );
  }

  static final _browserTextSubtitlePath = RegExp(
    r'[.](srt|vtt)$',
    caseSensitive: false,
  );

  String? _browserSubtitleFormat(Object? codec) =>
      switch (codec?.toString().toLowerCase()) {
        'vtt' || 'webvtt' => 'vtt',
        'srt' || 'subrip' => 'srt',
        // Jellyfin can extract and convert these tracks to WebVTT. Never
        // hand the raw ASS/SSA stream to the browser's HTML text track.
        'ass' || 'ssa' when !emby => 'vtt',
        _ => null,
      };

  List<SubtitleSource> _subtitleSources(
    Map<String, dynamic> source,
    String itemId,
  ) {
    final subtitles = <SubtitleSource>[];
    final seenIndexes = <int>{};
    final seenUrls = <String>{};
    for (final stream in _streams(source)) {
      if (stream['Type'] != 'Subtitle' ||
          (browserPlayback &&
              _browserSubtitleFormat(stream['Codec']) == null) ||
          stream['SupportsExternalStream'] == false ||
          (stream['DeliveryMethod'] != null &&
              stream['DeliveryMethod'] != 'External')) {
        continue;
      }
      final deliveryUrl = externalSubtitlePath(stream, source, itemId);
      if (deliveryUrl == null || deliveryUrl.isEmpty) continue;
      final index = _streamIndex(stream['Index']);
      // An absent legacy index still permits a provided URL, but negative or
      // malformed indexes must not become selectable browser tracks.
      if (browserPlayback && stream['Index'] != null && index == null) continue;
      final url = subtitleUrl(deliveryUrl);
      if (browserPlayback) {
        if (seenUrls.contains(url) ||
            (index != null && !seenIndexes.add(index))) {
          continue;
        }
        seenUrls.add(url);
      }
      final embedded = switch (stream['IsExternal']) {
        true => false,
        false => true,
        _ => null,
      };
      subtitles.add(
        SubtitleSource(
          url: url,
          title: _string(stream['DisplayTitle']) ?? _string(stream['Title']),
          language: _string(stream['Language']),
          index: index,
          embedded: embedded,
          codec: _string(stream['Codec']),
        ),
      );
    }
    return subtitles;
  }

  /// Collects all subtitle tracks from [source] for DLNA casting, including
  /// embedded text and bitmap tracks (such as PGS, DVDSub, DVBSub, mov_text)
  /// that the server can burn in via [castPlaybackSource] even when they are
  /// not delivered as external subtitle URLs.
  List<SubtitleSource> _castSubtitleSources(
    Map<String, dynamic> source,
    String itemId,
  ) {
    final subtitles = <SubtitleSource>[];
    final seenIndexes = <int>{};
    final seenUrls = <String>{};
    final sourceId = _string(source['Id']);
    for (final stream in _streams(source)) {
      if (stream['Type'] != 'Subtitle') continue;
      final index = _streamIndex(stream['Index']);
      final codec = _string(stream['Codec']);
      final supportsExternal = stream['SupportsExternalStream'] != false;
      final deliveryMethod = _string(stream['DeliveryMethod']);
      String url = '';
      if (supportsExternal &&
          (deliveryMethod == null || deliveryMethod == 'External')) {
        final deliveryUrl =
            externalSubtitlePath(stream, source, itemId) ??
            _synthesizedTextSubtitlePath(
              codec: codec,
              sourceId: sourceId,
              itemId: itemId,
              index: index,
            );
        if (deliveryUrl != null && deliveryUrl.isNotEmpty) {
          url = subtitleUrl(deliveryUrl);
        }
      }
      if (url.isEmpty && index == null) continue;
      if (index != null && !seenIndexes.add(index)) continue;
      if (url.isNotEmpty && !seenUrls.add(url)) continue;
      final embedded = switch (stream['IsExternal']) {
        true => false,
        false => true,
        _ => null,
      };
      subtitles.add(
        SubtitleSource(
          url: url,
          title: _string(stream['DisplayTitle']) ?? _string(stream['Title']),
          language: _string(stream['Language']),
          index: index,
          embedded: embedded,
          codec: codec,
        ),
      );
    }
    return subtitles;
  }

  static String? _synthesizedTextSubtitlePath({
    required String? codec,
    required String? sourceId,
    required String itemId,
    required int? index,
  }) {
    if (sourceId == null || sourceId.isEmpty || index == null) return null;
    final format = switch (codec?.toLowerCase()) {
      'srt' || 'subrip' => 'srt',
      'vtt' || 'webvtt' => 'vtt',
      'ass' => 'ass',
      'ssa' => 'ssa',
      _ => null,
    };
    if (format == null) return null;
    return '/Videos/${Uri.encodeComponent(itemId)}/${Uri.encodeComponent(sourceId)}/Subtitles/$index/0/Stream.$format?CopyTimestamps=true';
  }

  Map<String, dynamic> get _browserDeviceProfile => <String, dynamic>{
    'Name': 'Sakuga-Web',
    'DirectPlayProfiles': [
      {
        'Container': 'mp4',
        'Type': 'Video',
        'VideoCodec': 'h264',
        'AudioCodec': 'aac',
      },
    ],
    'TranscodingProfiles': [
      {
        'Container': 'ts',
        'Type': 'Video',
        'VideoCodec': 'h264',
        'AudioCodec': 'aac',
        'Protocol': 'hls',
        'Context': 'Streaming',
        'MinSegments': 1,
        'BreakOnNonKeyFrames': true,
      },
    ],
    'SubtitleProfiles': [
      {'Format': 'vtt', 'Method': 'External'},
      {'Format': 'srt', 'Method': 'External'},
      if (!emby) ...[
        {'Format': 'ass', 'Method': 'External'},
        {'Format': 'ssa', 'Method': 'External'},
      ],
    ],
  };

  static const _mpvDeviceProfile = <String, dynamic>{
    'Name': 'Sakuga-mpv',
    'MaxStreamingBitrate': 120000000,
    'MaxStaticBitrate': 120000000,
    'DirectPlayProfiles': [
      {
        'Container': 'mkv,webm,mp4,m4v,mov,ts,m2ts,avi,flv,3gp',
        'Type': 'Video',
        'VideoCodec': 'h264,hevc,av1,vp9,vp8,mpeg2video,mpeg4,vc1,msmpeg4',
        'AudioCodec': 'aac,ac3,eac3,dts,flac,opus,vorbis,mp3,alac,pcm',
      },
    ],
    'TranscodingProfiles': [
      {
        'Container': 'ts',
        'Type': 'Video',
        'VideoCodec': 'h264',
        'AudioCodec': 'aac,ac3,eac3',
        'Protocol': 'hls',
        'Context': 'Streaming',
        'MinSegments': 1,
        'BreakOnNonKeyFrames': true,
      },
    ],
    'SubtitleProfiles': [
      {'Format': 'srt', 'Method': 'External'},
      {'Format': 'ass', 'Method': 'External'},
      {'Format': 'ssa', 'Method': 'External'},
      {'Format': 'vtt', 'Method': 'External'},
      // Keep bitmap subtitles in the video container for mpv to decode,
      // rather than requesting raw codec URLs such as Stream.dvdsub.
      {'Format': 'pgssub', 'Method': 'Embed'},
      {'Format': 'dvdsub', 'Method': 'Embed'},
    ],
  };
}
