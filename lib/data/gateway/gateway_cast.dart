import 'package:sakuga_media/data/cast/cast_diagnostics.dart';
import 'package:sakuga_media/data/cast/cast_session.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sakuga_media/data/dlna/dlna_models.dart';
import 'package:sakuga_media/data/dlna/lan_cast_types.dart';
import 'package:sakuga_media/data/media_server/media_models.dart';
import 'package:sakuga_media/data/media_server/playback_models.dart';
import 'package:sakuga_media/data/media_server/server_profile.dart';
import 'package:sakuga_media/gateway_codec.dart';

import 'gateway_api.dart';

/// Decoded snapshot of a gateway-managed DLNA casting session for Web clients.
class GatewayCastSessionData {
  const GatewayCastSessionData({
    required this.device,
    required this.item,
    required this.serverId,
    required this.serverName,
    required this.serverType,
    required this.routeMode,
    this.diagnostics = const CastDiagnostics(),
    this.canTranscode = true,
    this.phase,
    this.failure,
    this.confirmed,
    required this.transportState,
    required this.position,
    required this.duration,
    required this.volume,
    required this.muted,
    required this.volumeSupported,
    this.seriesId,
    this.episodes = const [],
    this.audioTracks = const [],
    this.defaultAudioIndex,
    this.selectedAudioIndex,
    this.subtitles = const [],
    this.selectedSubtitleIndex,
    this.localRelayIp,
    this.mediaHost,
    this.localTranscodeLabel,
    this.posterUrl,
    this.busy = false,
    this.error,
  });

  final DlnaDevice device;
  final MediaItem item;
  final String serverId;
  final String serverName;
  final MediaServerType serverType;
  final String? seriesId;
  final List<MediaItem> episodes;
  final List<PlaybackAudioTrack> audioTracks;
  final int? defaultAudioIndex;
  final int? selectedAudioIndex;
  final List<SubtitleSource> subtitles;
  final int? selectedSubtitleIndex;
  final LanCastRouteMode routeMode;
  final String? localRelayIp;
  final String? mediaHost;
  final String? localTranscodeLabel;
  final CastDiagnostics diagnostics;
  final bool canTranscode;
  final CastSessionPhase? phase;
  final CastFailure? failure;
  final Duration? confirmed;
  final DlnaTransportState transportState;
  final Duration position;
  final Duration duration;
  final int volume;
  final bool muted;
  final bool volumeSupported;
  final String? posterUrl;
  final bool busy;
  final String? error;

  static DlnaDevice decodeDevice(Map<String, dynamic> json) {
    final host = (json['host'] as String?) ?? '';
    final port = (json['port'] as num?)?.toInt() ?? 80;
    final uri = Uri(scheme: 'http', host: host.isEmpty ? 'lan.invalid' : host, port: port);
    final supportsVolume = json['supportsVolume'] == true;
    return DlnaDevice(
      udn: json['udn'] as String,
      friendlyName: (json['friendlyName'] as String?) ?? host,
      location: uri,
      avTransportControlUrl: uri,
      renderingControlUrl: supportsVolume ? uri : null,
      manufacturer: json['manufacturer'] as String?,
      modelName: json['modelName'] as String?,
    );
  }

  static GatewayCastSessionData? tryFromJson(Object? raw) {
    if (raw is! Map) return null;
    final json = raw.cast<String, dynamic>();
    final rawDevice = json['device'];
    final rawItem = json['item'];
    if (rawDevice is! Map || rawItem is! Map) return null;

    final device = decodeDevice(rawDevice.cast<String, dynamic>());
    final item = GatewayCodec.decodeItem(rawItem.cast<String, dynamic>());
    final serverTypeName = json['serverType'] as String? ?? 'webdav';
    final serverType =
        MediaServerType.values
            .where((t) => t.name == serverTypeName)
            .firstOrNull ??
        MediaServerType.webdav;
    final routeName = json['routeMode'] as String? ?? 'direct';
    final routeMode =
        LanCastRouteMode.values.where((r) => r.name == routeName).firstOrNull ??
        LanCastRouteMode.direct;
    final transportName = json['transportState'] as String? ?? 'unknown';
    final transportState =
        DlnaTransportState.values
            .where((t) => t.name == transportName)
            .firstOrNull ??
        DlnaTransportState.unknown;

    final rawEpisodes = json['episodes'];
    final episodes = <MediaItem>[
      if (rawEpisodes is List)
        for (final ep in rawEpisodes)
          if (ep is Map)
            GatewayCodec.decodeItem(ep.cast<String, dynamic>()),
    ];

    final rawAudio = json['audioTracks'];
    final audioTracks = <PlaybackAudioTrack>[
      if (rawAudio is List)
        for (final entry in rawAudio)
          if (entry is Map)
            PlaybackAudioTrack(
              index: (entry['index'] as num).toInt(),
              title: entry['title'] as String?,
              language: entry['language'] as String?,
            ),
    ];

    final rawSubs = json['subtitles'];
    final subtitles = <SubtitleSource>[
      if (rawSubs is List)
        for (final entry in rawSubs)
          if (entry is Map)
            SubtitleSource(
              url: '',
              title: entry['title'] as String?,
              language: entry['language'] as String?,
              codec: entry['codec'] as String?,
              index: (entry['index'] as num?)?.toInt(),
              embedded: entry['embedded'] as bool?,
            ),
    ];

    return GatewayCastSessionData(
      diagnostics: CastDiagnostics.fromJson(json['diagnostics']),
      canTranscode: json['canTranscode'] != false,
      phase: CastSessionPhase.values
          .where((v) => v.name == json['phase'])
          .firstOrNull,
      failure: CastFailure.values
          .where((v) => v.name == json['failure'])
          .firstOrNull,
      confirmed: Duration(
        milliseconds:
            (json['confirmedMs'] as num?)?.toInt() ??
            (json['positionMs'] as num?)?.toInt() ??
            0,
      ),
      device: device,
      item: item,
      serverId: (json['serverId'] as String?) ?? '',
      serverName: (json['serverName'] as String?) ?? '',
      serverType: serverType,
      seriesId: json['seriesId'] as String?,
      episodes: episodes,
      audioTracks: audioTracks,
      defaultAudioIndex: (json['defaultAudioIndex'] as num?)?.toInt(),
      selectedAudioIndex: (json['selectedAudioIndex'] as num?)?.toInt(),
      subtitles: subtitles,
      selectedSubtitleIndex: (json['selectedSubtitleIndex'] as num?)?.toInt(),
      routeMode: routeMode,
      localRelayIp: json['localRelayIp'] as String?,
      mediaHost: json['mediaHost'] as String?,
      localTranscodeLabel: json['localTranscodeLabel'] as String?,
      transportState: transportState,
      position: Duration(
        milliseconds: (json['positionMs'] as num?)?.toInt() ?? 0,
      ),
      duration: Duration(
        milliseconds: (json['durationMs'] as num?)?.toInt() ?? 0,
      ),
      volume: (json['volume'] as num?)?.toInt() ?? 50,
      muted: json['muted'] == true,
      volumeSupported: json['volumeSupported'] == true,
      posterUrl: json['posterUrl'] as String?,
      busy: json['busy'] == true,
      error: json['error'] as String?,
    );
  }
}

/// HTTP client for Web-to-gateway DLNA casting (`/api/v1/cast/*`).
class GatewayCastClient {
  const GatewayCastClient(this._api);

  final GatewayApi _api;

  Future<List<DlnaDevice>> discover() async {
    final raw = await _api.request('POST', const ['cast', 'discover']);
    if (raw is! Map) return const [];
    final list = raw['devices'];
    if (list is! List) return const [];
    return [
      for (final entry in list)
        if (entry is Map)
          GatewayCastSessionData.decodeDevice(entry.cast<String, dynamic>()),
    ];
  }

  Future<GatewayCastSessionData?> fetchSession() async {
    final raw = await _api.request('GET', const ['cast', 'session']);
    if (raw is! Map) return null;
    return GatewayCastSessionData.tryFromJson(raw['session']);
  }

  Future<GatewayCastSessionData?> startSession({
    required String serverId,
    required String itemId,
    required String deviceUdn,
    Duration? startPosition,
    String? seriesId,
    bool autoNext = true,
    bool allowTranscode = true,
  }) async {
    final raw = await _api.request(
      'POST',
      const ['cast', 'session'],
      body: {
        'serverId': serverId,
        'autoNext': autoNext,
        'allowTranscode': allowTranscode,
        'itemId': itemId,
        'deviceUdn': deviceUdn,
        if (startPosition != null && startPosition > Duration.zero)
          'startPositionMs': startPosition.inMilliseconds,
        'seriesId': ?seriesId,
      },
    );
    if (raw is! Map) return null;
    return GatewayCastSessionData.tryFromJson(raw['session']);
  }

  Future<GatewayCastSessionData?> control({
    required String action,
    int? positionMs,
    int? volume,
    bool? muted,
    String? deviceUdn,
    String? episodeId,
    int? audioStreamIndex,
    int? subtitleIndex,
    bool clearSubtitle = false,
  }) async {
    final raw = await _api.request(
      'POST',
      const ['cast', 'session', 'control'],
      body: {
        'action': action,
        'positionMs': ?positionMs,
        'volume': ?volume,
        'muted': ?muted,
        'deviceUdn': ?deviceUdn,
        'episodeId': ?episodeId,
        'audioStreamIndex': ?audioStreamIndex,
        'subtitleIndex': ?subtitleIndex,
        if (clearSubtitle) 'clearSubtitle': true,
      },
    );
    if (raw is! Map) return null;
    return GatewayCastSessionData.tryFromJson(raw['session']);
  }

  Future<void> stopSession() async {
    await _api.request('DELETE', const ['cast', 'session']);
  }
}

final gatewayCastClientProvider = Provider<GatewayCastClient>(
  (ref) => GatewayCastClient(ref.watch(gatewayApiProvider)),
);
