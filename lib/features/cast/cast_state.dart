part of 'cast_controller.dart';

/// Snapshot of an active DLNA casting session.
class CastSessionState {
  const CastSessionState({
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
    this.posterHeaders = const {},
    this.posterFilePath,
    this.isOffline = false,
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

  /// Index into [subtitles] (`0..subtitles.length-1`), or `null` when off.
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
  final Map<String, String> posterHeaders;
  final String? posterFilePath;
  final bool isOffline;
  final bool busy;
  final String? error;

  bool get blocked => busy || phase?.blocked == true;
  bool get isPlaying =>
      !blocked &&
      (transportState == DlnaTransportState.playing ||
          transportState == DlnaTransportState.transitioning);

  double get progress {
    final total = duration.inMilliseconds;
    if (total <= 0) return 0;
    return (position.inMilliseconds / total).clamp(0.0, 1.0);
  }

  int get currentEpisodeIndex =>
      episodes.indexWhere((ep) => ep.id == item.id);

  MediaItem? get previousEpisode =>
      episodes.adjacentEpisode(item.id, previous: true);
  MediaItem? get nextEpisode => episodes.adjacentEpisode(item.id);
  bool get hasPreviousEpisode => previousEpisode != null;
  bool get hasNextEpisode => nextEpisode != null;

  PlaybackAudioTrack? get activeAudioTrack {
    if (audioTracks.isEmpty) return null;
    if (selectedAudioIndex != null) {
      for (final track in audioTracks) {
        if (track.index == selectedAudioIndex) return track;
      }
    }
    return audioTracks.first;
  }

  SubtitleSource? get activeSubtitle =>
      selectedCastSubtitle(subtitles, selectedSubtitleIndex);

  CastSessionState copyWith({
    DlnaDevice? device,
    MediaItem? item,
    String? serverId,
    String? serverName,
    MediaServerType? serverType,
    Object? seriesId = _sentinel,
    List<MediaItem>? episodes,
    List<PlaybackAudioTrack>? audioTracks,
    Object? defaultAudioIndex = _sentinel,
    Object? selectedAudioIndex = _sentinel,
    List<SubtitleSource>? subtitles,
    Object? selectedSubtitleIndex = _sentinel,
    LanCastRouteMode? routeMode,
    Object? localRelayIp = _sentinel,
    Object? mediaHost = _sentinel,
    Object? localTranscodeLabel = _sentinel,
    CastDiagnostics? diagnostics,
    CastSessionPhase? phase,
    Object? failure = _sentinel,
    Duration? confirmed,
    DlnaTransportState? transportState,
    Duration? position,
    Duration? duration,
    int? volume,
    bool? muted,
    bool? volumeSupported,
    Object? posterUrl = _sentinel,
    Map<String, String>? posterHeaders,
    Object? posterFilePath = _sentinel,
    bool? isOffline,
    bool? busy,
    Object? error = _sentinel,
  }) => CastSessionState(
    device: device ?? this.device,
    item: item ?? this.item,
    serverId: serverId ?? this.serverId,
    serverName: serverName ?? this.serverName,
    serverType: serverType ?? this.serverType,
    seriesId: identical(seriesId, _sentinel)
        ? this.seriesId
        : seriesId as String?,
    episodes: episodes ?? this.episodes,
    audioTracks: audioTracks ?? this.audioTracks,
    defaultAudioIndex: identical(defaultAudioIndex, _sentinel)
        ? this.defaultAudioIndex
        : defaultAudioIndex as int?,
    selectedAudioIndex: identical(selectedAudioIndex, _sentinel)
        ? this.selectedAudioIndex
        : selectedAudioIndex as int?,
    subtitles: subtitles ?? this.subtitles,
    selectedSubtitleIndex: identical(selectedSubtitleIndex, _sentinel)
        ? this.selectedSubtitleIndex
        : selectedSubtitleIndex as int?,
    routeMode: routeMode ?? this.routeMode,
    localRelayIp: identical(localRelayIp, _sentinel)
        ? this.localRelayIp
        : localRelayIp as String?,
    mediaHost: identical(mediaHost, _sentinel)
        ? this.mediaHost
        : mediaHost as String?,
    localTranscodeLabel: identical(localTranscodeLabel, _sentinel)
        ? this.localTranscodeLabel
        : localTranscodeLabel as String?,
    diagnostics: diagnostics ?? this.diagnostics,
    canTranscode: canTranscode,
    phase: phase ?? this.phase,
    failure: identical(failure, _sentinel)
        ? this.failure
        : failure as CastFailure?,
    confirmed: confirmed ?? this.confirmed,
    transportState: transportState ?? this.transportState,
    position: position ?? this.position,
    duration: duration ?? this.duration,
    volume: volume ?? this.volume,
    muted: muted ?? this.muted,
    volumeSupported: volumeSupported ?? this.volumeSupported,
    posterUrl: identical(posterUrl, _sentinel)
        ? this.posterUrl
        : posterUrl as String?,
    posterHeaders: posterHeaders ?? this.posterHeaders,
    posterFilePath: identical(posterFilePath, _sentinel)
        ? this.posterFilePath
        : posterFilePath as String?,
    isOffline: isOffline ?? this.isOffline,
    busy: busy ?? this.busy,
    error: identical(error, _sentinel) ? this.error : error as String?,
  );
}

class CastState {
  const CastState({
    this.devices = const [],
    this.scanning = false,
    this.scanError,
    this.session,
  });

  final List<DlnaDevice> devices;
  final bool scanning;
  final String? scanError;
  final CastSessionState? session;

  bool get isCasting => session != null;

  CastState copyWith({
    List<DlnaDevice>? devices,
    bool? scanning,
    Object? scanError = _sentinel,
    Object? session = _sentinel,
  }) => CastState(
    devices: devices ?? this.devices,
    scanning: scanning ?? this.scanning,
    scanError: identical(scanError, _sentinel)
        ? this.scanError
        : scanError as String?,
    session: identical(session, _sentinel)
        ? this.session
        : session as CastSessionState?,
  );
}

const Object _sentinel = Object();

/// Injectable discovery function for tests.
final dlnaDiscoveryProvider = Provider<
  Future<List<DlnaDevice>> Function({
    Duration timeout,
    void Function(DlnaDevice device)? onDeviceFound,
  })
>((ref) => lan_cast.discoverDlnaDevices);

/// Injectable UPnP SOAP transport gateway for tests.
final dlnaTransportGatewayProvider = Provider<lan_cast.DlnaTransportGateway>((
  ref,
) {
  final gateway = lan_cast.createDlnaTransportGateway();
  ref.onDispose(gateway.close);
  return gateway;
});

/// Injectable platform bridge (Android MulticastLock + foreground service).
final castPlatformBridgeProvider = Provider<CastPlatformBridge>((ref) {
  final bridge = createDefaultCastPlatformBridge();
  ref.onDispose(bridge.dispose);
  return bridge;
});

/// Injectable LAN target resolver for tests.
final lanCastResolverProvider =
    Provider<
      Future<lan_cast.LanCastMediaTarget> Function({
        required String targetDeviceHost,
        bool forceRelay,
        required String sourceUrl,
        required Map<String, String> headers,
        required String filenameHint,
        String? localFilePath,
        String? localHlsDirectoryPath,
        String localHlsPlaylistName,
        String? subtitleUrl,
        String? subtitleLocalPath,
      })
    >((ref) => lan_cast.resolveLanCastTarget);

final castControllerProvider = NotifierProvider<CastController, CastState>(
  CastController.new,
);

class _ActiveCastResources {
  _ActiveCastResources({
    required this.facts,
    required this.userId,
    required this.serverId,
    required this.itemId,
    this.seriesId,
    this.client,
    this.playbackSource,
    this.offlineRecord,
    this.localMediaPath,
    this.localSubtitlePaths = const {},
    this.subtitleOrdinals = const {},
  });

  final StreamFacts facts;
  final String userId;
  final String serverId;
  final String itemId;
  final String? seriesId;
  final MediaServerClient? client;
  final PlaybackSource? playbackSource;
  final DownloadRecord? offlineRecord;
  final String? localMediaPath;
  final Map<int, String> localSubtitlePaths;
  final Map<int, int> subtitleOrdinals;
  bool reported = false;
  bool upstream = false, serverSubtitle = false;
  CastDiagnostics diagnostics(int? audioIndex, int attempts) =>
      CastDiagnostics.snapshot(
        input: facts,
        audioIndex: audioIndex,
        transcode: localTranscodeSession,
        upstream: upstream,
        externalSubtitle: lanTarget?.subtitleUri != null,
        serverSubtitle: serverSubtitle,
        attempts: attempts,
      );
  lan_cast.LanCastMediaTarget? lanTarget;
  PlaybackSession? activeTranscodeSession;
  DesktopTranscodeSession? localTranscodeSession;
  bool get isLocalTranscoding => localTranscodeSession != null;
}

class _ResolvedCastSource {
  const _ResolvedCastSource({
    required this.facts,
    required this.userId,
    required this.serverId,
    required this.serverName,
    required this.serverType,
    required this.item,
    required this.episodes,
    this.audioTracks = const [],
    required this.subtitles,
    this.subtitleOrdinals = const {},
    this.probedDuration,
    required this.startPosition,
    required this.isOffline,
    this.seriesId,
    this.client,
    this.playbackSource,
    this.offlineRecord,
    this.localMediaPath,
    this.localPosterPath,
    this.posterOverride,
    this.localSubtitlePaths = const {},
  });

  final StreamFacts facts;
  final String userId;
  final String serverId;
  final String serverName;
  final MediaServerType serverType;
  final MediaItem item;
  final String? seriesId;
  final List<MediaItem> episodes;
  final List<PlaybackAudioTrack> audioTracks;
  final List<SubtitleSource> subtitles;
  final Map<int, int> subtitleOrdinals;
  final Duration? probedDuration;
  final Duration startPosition;
  final bool isOffline;
  final MediaServerClient? client;
  final PlaybackSource? playbackSource;
  final DownloadRecord? offlineRecord;
  final String? localMediaPath;
  final String? localPosterPath;
  final MediaImageResource? posterOverride;
  final Map<int, String> localSubtitlePaths;
}
