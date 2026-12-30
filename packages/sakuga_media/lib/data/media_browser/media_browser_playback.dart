part of 'media_browser_client.dart';

extension _MediaBrowserPlayback on MediaBrowserClient {
  Future<PlaybackSource> _playbackSourceImpl(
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
            _MediaBrowserStreams._browserSourceId(requestedSource) == null) ||
        (_requestedAudio != null &&
            (requestedSource == null ||
                _MediaBrowserStreams._streamIndex(_requestedAudio) == null))) {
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
      final playSessionId =
          _MediaBrowserStreams._string(data['PlaySessionId']) ?? '';
      String? retrySource;
      try {
        final source = _selectPlaybackSource(data, requestedSource);
        final hls = _canDirectPlay(source) ? null : _transcodingUrl(source);
        if (browserPlayback &&
            hls != null &&
            !_browserSubtitlesAreSeparate(source, hls)) {
          retrySource = requestedSource == null
              ? _MediaBrowserStreams._browserSourceId(source['Id'])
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

  Future<PlaybackSource?> _castPlaybackSourceImpl(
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
    final resolvedSourceId = _MediaBrowserStreams._string(source['Id']) ?? '';
    final playSessionId =
        _MediaBrowserStreams._string(data['PlaySessionId']) ?? '';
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
      facts: StreamFacts.fromStreams(
        source['MediaStreams'],
        source['Bitrate'] ?? source['BitRate'],
      ),
      url: fullUrl,
      headers: playbackHeaders(fullUrl, headers),
      startPosition: startPosition,
      initialPosition: startPosition,
      subtitles: _subtitleSources(source, itemId),
      castSubtitles: _castSubtitleSources(source, itemId),
      session: session,
      playMethod: PlayMethod.transcode,
      mediaSourceId: resolvedSourceId.isEmpty ? null : resolvedSourceId,
      audioTracks: _MediaBrowserStreams._browserAudioTracks(source),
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
          ...(browserPlayback
              ? _browserDeviceProfile
              : _MediaBrowserStreams._mpvDeviceProfile),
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
    final errorCode = _MediaBrowserStreams._string(data['ErrorCode']);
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
    final mediaSourceId = _MediaBrowserStreams._string(source['Id']) ?? '';
    final playSessionId =
        _MediaBrowserStreams._string(data['PlaySessionId']) ?? '';
    final selectableSource = browserPlayback
        ? _MediaBrowserStreams._browserSourceId(mediaSourceId)
        : null;
    final audioTracks = browserPlayback
        ? (selectableSource == null
            ? const <PlaybackAudioTrack>[]
            : _MediaBrowserStreams._browserAudioTracks(source))
        : _MediaBrowserStreams._browserAudioTracks(source);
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
        facts: StreamFacts.fromStreams(
          source['MediaStreams'],
          source['Bitrate'] ?? source['BitRate'],
        ),
        url: _url(
          '/Videos/$itemId/stream',
          queryParameters: {
            'static': 'true',
            if (mediaSourceId.isNotEmpty) 'mediaSourceId': mediaSourceId,
            if (playSessionId.isNotEmpty) 'playSessionId': playSessionId,
          },
        ),
        headers: headers,
        startPosition: _MediaBrowserStreams._durationFromTicks(startTimeTicks),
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
          isHls ||
              _MediaBrowserStreams._queryFlag(transcodingUrl, 'CopyTimestamps')
          ? Duration.zero
          : _MediaBrowserStreams._durationFromTicks(startTimeTicks);
      return PlaybackSource(
        facts: StreamFacts.fromStreams(
          source['MediaStreams'],
          source['Bitrate'] ?? source['BitRate'],
        ),
        url: absoluteUrl(transcodingUrl),
        headers: playbackHeaders(absoluteUrl(transcodingUrl), headers),
        startPosition: isHls
            ? _MediaBrowserStreams._durationFromTicks(startTimeTicks)
            : Duration.zero,
        initialPosition: _MediaBrowserStreams._durationFromTicks(
          startTimeTicks,
        ),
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
        facts: StreamFacts.fromStreams(
          source['MediaStreams'],
          source['Bitrate'] ?? source['BitRate'],
        ),
        url: _url(
          '/Videos/$itemId/stream',
          queryParameters: {
            'static': 'false',
            if (mediaSourceId.isNotEmpty) 'mediaSourceId': mediaSourceId,
            if (playSessionId.isNotEmpty) 'playSessionId': playSessionId,
          },
        ),
        headers: headers,
        startPosition: _MediaBrowserStreams._durationFromTicks(startTimeTicks),
        subtitles: subtitles,
        castSubtitles: castSubtitles,
        session: session,
        playMethod: playMethod,
      );
    }

    throw const AppException(FailureKind.invalidData, 'No playable source');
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
              connectTimeout: MediaBrowserClient._playbackReportTimeout,
              sendTimeout: MediaBrowserClient._playbackReportTimeout,
              receiveTimeout: MediaBrowserClient._playbackReportTimeout,
            ),
          )
          .timeout(MediaBrowserClient._playbackReportTimeout);
    } on TimeoutException {
      cancelToken.cancel('Transcoding cleanup timed out');
      rethrow;
    }
  }

  Future<void> _updatePlaybackPositionImpl(
    String userId,
    String itemId, {
    required Duration position,
    bool? played,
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
              connectTimeout: MediaBrowserClient._playbackReportTimeout,
              sendTimeout: MediaBrowserClient._playbackReportTimeout,
              receiveTimeout: MediaBrowserClient._playbackReportTimeout,
            ),
          )
          .timeout(MediaBrowserClient._playbackReportTimeout);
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
}
