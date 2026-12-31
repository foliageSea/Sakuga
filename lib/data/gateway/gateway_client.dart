import 'package:sakuga_media/gateway_codec.dart';

import '../media_server/media_models.dart';
import '../media_server/media_server_client.dart';
import '../media_server/playback_models.dart';
import '../media_server/server_profile.dart';
import 'gateway_api.dart';

/// The gateway accepted the POST, but its playback response cannot be used.
/// The prior lease may already have lost ownership of progress.
class GatewayPlaybackResponseFailure extends GatewayFailure {
  const GatewayPlaybackResponseFailure(super.code);
}

class GatewayPlaybackSession implements PlaybackSession {
  GatewayPlaybackSession({
    required this.id,
    required this.format,
    required this.serverId,
  });

  final String id;
  final String format;
  final String serverId;
  int _seq = 0;
  Map<String, Object?>? _startPayload;
  bool _startAcknowledged = false;
}

class GatewayMediaServerClient
    implements MediaServerClient, MediaSegmentsClient {
  const GatewayMediaServerClient(this.api, this.server);

  final GatewayApi api;
  @override
  final ServerProfile server;

  @override
  bool get isConfigured => server.userId.isNotEmpty || server.isGatewayHostedLocal;

  String get _gatewayServerId =>
      server.gatewayServerId.isNotEmpty ? server.gatewayServerId : server.id;

  List<String> _path(List<String> rest) => ['servers', _gatewayServerId, ...rest];

  MediaImageResource? _decorateImage(MediaImageResource? image) {
    if (image == null || !api.usesBearerAuth) return image;
    final resolved = api.resolveMediaUrl(image.urlTemplate);
    final resolvedLarge = image.largeUrl == null
        ? null
        : api.resolveMediaUrl(image.largeUrl!);
    return MediaImageResource(
      urlTemplate: resolved,
      largeUrl: resolvedLarge,
      cacheKey: image.cacheKey,
      headers: {...image.headers, ...api.authHeaders},
    );
  }

  MediaItem _decorateItem(MediaItem item) {
    if (!api.usesBearerAuth) return item;
    return MediaItem(
      id: item.id,
      name: item.name,
      type: item.type,
      poster: _decorateImage(item.poster),
      seriesPoster: _decorateImage(item.seriesPoster),
      backdrop: _decorateImage(item.backdrop),
      logo: _decorateImage(item.logo),
      seriesId: item.seriesId,
      seriesName: item.seriesName,
      seasonId: item.seasonId,
      indexNumber: item.indexNumber,
      parentIndexNumber: item.parentIndexNumber,
      played: item.played,
      playbackPosition: item.playbackPosition,
      lastPlayedAt: item.lastPlayedAt,
      reportedPlayedPercentage: item.reportedPlayedPercentage,
      primaryImageAspectRatio: item.primaryImageAspectRatio,
      overview: item.overview,
      genres: item.genres,
      studios: item.studios,
      people: [
        for (final p in item.people)
          MediaPerson(
            id: p.id,
            name: p.name,
            role: p.role,
            type: p.type,
            image: _decorateImage(p.image),
          ),
      ],
      officialRating: item.officialRating,
      communityRating: item.communityRating,
      productionYear: item.productionYear,
      runtime: item.runtime,
      childCount: item.childCount,
      recursiveItemCount: item.recursiveItemCount,
      chapters: [
        for (final c in item.chapters)
          MediaChapter(
            startPosition: c.startPosition,
            name: c.name,
            image: _decorateImage(c.image),
            markerType: c.markerType,
          ),
      ],
      trickplay: item.trickplay,
      externalLinks: item.externalLinks,
    );
  }

  Future<T> _get<T>(
    List<String> path,
    T Function(Object?) decode, {
    Map<String, dynamic>? query,
  }) async =>
      _decode(await api.request('GET', _path(path), query: query), decode);

  @override
  Future<List<MediaUser>> users() =>
      _get(['users'], (value) => _maps(value, GatewayCodec.decodeUser));

  @override
  Future<List<MediaLibrary>> views(String userId) =>
      _get(['libraries'], (value) => _maps(value, GatewayCodec.decodeLibrary));

  @override
  Future<List<String>> genres(String userId, String parentId) => _get([
    'libraries',
    parentId,
    'genres',
  ], (value) => (value as List).cast<String>().toList());

  @override
  Future<List<int>> years(String userId, String parentId) => _get([
    'libraries',
    parentId,
    'years',
  ], (value) => (value as List).cast<int>().toList());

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
  }) => _get(
    ['libraries', parentId, 'items'],
    (value) {
      final page = GatewayCodec.decodePage(value as Map<String, dynamic>);
      if (!api.usesBearerAuth) return page;
      return MediaItemsPage(
        items: page.items.map(_decorateItem).toList(),
        totalRecordCount: page.totalRecordCount,
        hasMore: page.hasMore,
        nextStartIndex: page.nextStartIndex,
      );
    },
    query: {
      'startIndex': '$startIndex',
      'limit': '$limit',
      'types': types.map((value) => value.name).toList(),
      'sort': sort.name,
      'descending': '$descending',
      'genre': ?genre,
      if (isPlayed != null) 'isPlayed': '$isPlayed',
      if (year != null) 'year': '$year',
    },
  );

  @override
  Future<MediaItem> item(String userId, String itemId) => _get(
    ['items', itemId],
    (value) => _decorateItem(
      GatewayCodec.decodeItem(value as Map<String, dynamic>),
    ),
  );

  Future<List<MediaItem>> _items(
    List<String> path, {
    Map<String, dynamic>? query,
  }) => _get(
    path,
    (value) => _maps(
      value,
      (map) => _decorateItem(GatewayCodec.decodeItem(map)),
    ),
    query: query,
  );

  @override
  Future<List<MediaItem>> seasons(String userId, String seriesId) =>
      _items(['series', seriesId, 'seasons']);

  @override
  Future<List<MediaItem>> episodes(
    String userId,
    String seriesId, {
    String? seasonId,
  }) =>
      _items(['series', seriesId, 'episodes'], query: {'seasonId': ?seasonId});

  @override
  Future<List<MediaItem>> resume(String userId, {int limit = 12}) =>
      _items(['resume'], query: {'limit': '$limit'});

  @override
  Future<List<MediaItem>> latest(String userId, {int limit = 12}) =>
      _items(['latest'], query: {'limit': '$limit'});

  @override
  Future<List<MediaItem>> randomItems(String userId, {int limit = 8}) =>
      _items(['random'], query: {'limit': '$limit'});

  @override
  Future<List<MediaItem>> search(
    String userId,
    String term, {
    int limit = 60,
  }) => _items(['search'], query: {'term': term, 'limit': '$limit'});

  @override
  Future<List<MediaSegment>> mediaSegments(
    String userId,
    String itemId,
  ) async {
    try {
      return await _get(['items', itemId, 'segments'], (value) {
        if (value is! List) return const <MediaSegment>[];
        return [
          for (final entry in value)
            if (entry is Map<String, dynamic>)
              ?GatewayCodec.decodeSegment(entry),
        ];
      });
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<PlaybackSource> playbackSource(
    String userId,
    String itemId, {
    Duration? startPosition,
    int? maxStreamingBitrate,
    int? maxVideoHeight,
  }) => openPlayback(
    userId,
    itemId,
    startPosition: startPosition,
    maxStreamingBitrate: maxStreamingBitrate,
    maxVideoHeight: maxVideoHeight,
  );

  Future<PlaybackSource> openPlayback(
    String userId,
    String itemId, {
    Duration? startPosition,
    int? maxStreamingBitrate,
    int? maxVideoHeight,
    bool forceTranscode = false,
    String? mediaSourceId,
    int? audioStreamIndex,
  }) async {
    final value = await api.request(
      'POST',
      _path(['items', itemId, 'playback']),
      body: {
        'startPositionMs': ?startPosition?.inMilliseconds,
        'maxStreamingBitrate': ?maxStreamingBitrate,
        'maxVideoHeight': ?maxVideoHeight,
        if (forceTranscode) 'forceTranscode': true,
        'mediaSourceId': ?mediaSourceId,
        'audioStreamIndex': ?audioStreamIndex,
      },
    );
    try {
      return _decode<PlaybackSource>(value, (value) {
        final json = value as Map<String, dynamic>;
        final format = json['format'] as String;
        if (format != 'file' && format != 'hls') throw const FormatException();
        final sourceId = json['mediaSourceId'] as String?;
        final audioTracks = json['audioTracks'] == null
            ? const <PlaybackAudioTrack>[]
            : _maps(
                json['audioTracks'],
                (track) => PlaybackAudioTrack(
                  index: _streamIndex(track['index'])!,
                  title: track['title'] as String?,
                  language: track['language'] as String?,
                ),
              );
        final activeAudio = _streamIndex(json['activeAudioStreamIndex']);
        if (mediaSourceId != null && sourceId != mediaSourceId ||
            audioStreamIndex != null &&
                (format != 'hls' ||
                    activeAudio != audioStreamIndex ||
                    !audioTracks.any(
                      (track) => track.index == audioStreamIndex,
                    ))) {
          throw const GatewayFailure('unsupported');
        }
        return PlaybackSource(
          url: api.resolveMediaUrl(
            GatewayCodec.mediaPath(json['url'] as String),
          ),
          headers: api.authHeaders,
          session: GatewayPlaybackSession(
            id: json['sessionId'] as String,
            format: format,
            serverId: server.id,
          ),
          playMethod: PlayMethod.values.byName(json['playMethod'] as String),
          startPosition: Duration(milliseconds: json['startPositionMs'] as int),
          initialPosition: Duration(
            milliseconds: json['initialPositionMs'] as int,
          ),
          positionOffset: Duration(
            milliseconds: json['positionOffsetMs'] as int,
          ),
          mediaSourceId: sourceId,
          audioTracks: audioTracks,
          activeAudioStreamIndex: activeAudio,
          subtitles: _maps(
            json['subtitles'],
            (subtitle) => SubtitleSource(
              url: api.resolveMediaUrl(
                GatewayCodec.mediaPath(subtitle['url'] as String),
              ),
              title: subtitle['title'] as String?,
              language: subtitle['language'] as String?,
              index: _streamIndex(subtitle['index']),
              embedded: subtitle['embedded'] as bool?,
              codec: subtitle['codec'] as String?,
            ),
          ),
        );
      });
    } on GatewayFailure catch (error) {
      // The server may have opened a session even if the response cannot be
      // used by this player. Don't leave it running until lease expiry.
      if (value case {'sessionId': final String id} when id.isNotEmpty) {
        try {
          await api.request('DELETE', ['playback', id]);
        } on GatewayFailure {
          // Expiry also releases undiscoverable or unreachable sessions.
        }
      }
      throw GatewayPlaybackResponseFailure(error.code);
    }
  }

  static int? _streamIndex(Object? value) {
    if (value == null) return null;
    if (value is! int || value < 0 || value > 0x7fffffff) {
      throw const FormatException('Invalid stream index');
    }
    return value;
  }

  GatewayPlaybackSession _session(PlaybackSession session) {
    if (session is! GatewayPlaybackSession || session.serverId != server.id) {
      throw const GatewayFailure('invalidData');
    }
    return session;
  }

  Future<void> playbackEvent(
    PlaybackSession session, {
    required String event,
    required Duration position,
    required bool paused,
    required bool completed,
    required bool failed,
    required double volume,
  }) async {
    final active = _session(session);
    final isStart = event == 'started';
    if (isStart && active._startAcknowledged) return;
    Map<String, Object?> payload() => {
      'seq': ++active._seq,
      'event': event,
      'positionMs': position.inMilliseconds,
      'paused': paused,
      'completed': completed,
      'failed': failed,
      'volume': volume.clamp(0, 100),
    };
    // A lost response need not mean a lost event. Keep the first start snapshot
    // and sequence until the gateway acknowledges it; its duplicate is a no-op.
    final body = isStart ? (active._startPayload ??= payload()) : payload();
    Future<Object?> send() =>
        api.request('POST', ['playback', active.id, 'events'], body: body);
    try {
      await send();
    } on GatewayFailure catch (error) {
      if (!isStart || !const {'network', 'timeout'}.contains(error.code)) {
        rethrow;
      }
      await send();
    }
    if (isStart) {
      active._startAcknowledged = true;
      active._startPayload = null;
    }
  }

  @override
  Future<void> stopTranscoding(PlaybackSession session) async {
    await api.request('DELETE', ['playback', _session(session).id]);
  }

  @override
  Future<void> reportPlaybackStarted(
    PlaybackSession session, {
    required Duration position,
    required bool isPaused,
    double volume = 100,
  }) => playbackEvent(
    session,
    event: 'started',
    position: position,
    paused: isPaused,
    completed: false,
    failed: false,
    volume: volume,
  );

  @override
  Future<void> reportPlaybackProgress(
    PlaybackSession session, {
    required Duration position,
    required bool isPaused,
    double volume = 100,
  }) => playbackEvent(
    session,
    event: isPaused ? 'paused' : 'progress',
    position: position,
    paused: isPaused,
    completed: false,
    failed: false,
    volume: volume,
  );

  @override
  Future<void> reportPlaybackStopped(
    PlaybackSession session, {
    required Duration position,
    required bool failed,
    double volume = 100,
  }) => playbackEvent(
    session,
    event: 'stopped',
    position: position,
    paused: true,
    completed: false,
    failed: failed,
    volume: volume,
  );

  @override
  Future<void> updatePlaybackPosition(
    String userId,
    String itemId, {
    required Duration position,
    bool? played,
    PlaybackSession? session,
  }) async {
    // The Web player writes progress through playback events so the gateway can
    // fence stale reports. There is no side channel to update a different item.
  }

  @override
  Future<void> setPlayed(
    String userId,
    String itemId, {
    required bool played,
  }) async {
    await api.request(
      'PUT',
      _path(['items', itemId, 'played']),
      body: {'played': played},
    );
  }

  static T _decode<T>(Object? value, T Function(Object?) decode) {
    try {
      return decode(value);
    } on FormatException {
      throw const GatewayFailure('invalidData');
    } on TypeError {
      throw const GatewayFailure('invalidData');
    } on ArgumentError {
      throw const GatewayFailure('invalidData');
    }
  }

  static List<T> _maps<T>(
    Object? value,
    T Function(Map<String, dynamic>) decode,
  ) => (value as List).cast<Map<String, dynamic>>().map(decode).toList();
}
