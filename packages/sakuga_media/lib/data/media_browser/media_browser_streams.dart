part of 'media_browser_client.dart';

extension _MediaBrowserStreams on MediaBrowserClient {
  static const _browserVideoCodecs = {'h264', 'avc', 'avc1'};
  static const _browserAudioCodecs = {'aac'};
  static final _safeSourceId = RegExp(r'[A-Za-z0-9_-]{1,128}');
  static final _browserTextSubtitlePath = RegExp(
    r'[.](srt|vtt)$',
    caseSensitive: false,
  );

  bool get _allowDirectStream => !browserPlayback && !forceTranscode;

  String? _externalSubtitlePathImpl(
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
