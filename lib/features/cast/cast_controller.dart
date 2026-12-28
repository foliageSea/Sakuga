import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sakuga_media/data/dlna/dlna_models.dart';
import 'package:sakuga_media/data/media_browser/media_browser_client.dart';
import 'package:sakuga_media/data/media_browser/media_browser_playback_session.dart';

import '../../core/settings/settings.dart';
import '../../data/gateway/gateway_auth.dart';
import '../../data/gateway/gateway_cast.dart';
import '../../data/media_server/media_models.dart';
import '../../data/media_server/media_server_client.dart';
import '../../data/media_server/playback_models.dart';
import '../../data/media_server/server_profile.dart';
import '../detail/detail_providers.dart';
import '../downloads/download_manager.dart';
import '../downloads/download_models.dart';
import '../downloads/download_platform.dart';
import '../home/home_providers.dart';
import '../library/library_providers.dart';
import '../player/playback_progress_repository.dart';
import '../player/subtitles/player_subtitle_selection.dart';
import 'cast_platform.dart';
import 'desktop_ffmpeg_models.dart';
import 'desktop_ffmpeg_service_stub.dart'
    if (dart.library.io) 'desktop_ffmpeg_service_io.dart'
    as desktop_ffmpeg;
import 'lan_cast_proxy_stub.dart' show LanCastRouteMode;
import 'lan_cast_proxy_stub.dart'
    if (dart.library.io) 'lan_cast_proxy.dart'
    as lan_cast;

export 'lan_cast_proxy_stub.dart'
    show DlnaTransportGateway, LanCastMediaTarget, LanCastRouteMode;

/// Snapshot of an active DLNA casting session.
class CastSessionState {
  const CastSessionState({
    required this.device,
    required this.item,
    required this.serverId,
    required this.serverName,
    required this.serverType,
    required this.routeMode,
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

  bool get isPlaying =>
      transportState == DlnaTransportState.playing ||
      transportState == DlnaTransportState.transitioning;

  double get progress {
    final total = duration.inMilliseconds;
    if (total <= 0) return 0;
    return (position.inMilliseconds / total).clamp(0.0, 1.0);
  }

  int get currentEpisodeIndex =>
      episodes.indexWhere((ep) => ep.id == item.id);

  bool get hasPreviousEpisode => currentEpisodeIndex > 0;

  bool get hasNextEpisode =>
      currentEpisodeIndex >= 0 && currentEpisodeIndex + 1 < episodes.length;

  PlaybackAudioTrack? get activeAudioTrack {
    if (audioTracks.isEmpty) return null;
    if (selectedAudioIndex != null) {
      for (final track in audioTracks) {
        if (track.index == selectedAudioIndex) return track;
      }
    }
    return audioTracks.first;
  }

  SubtitleSource? get activeSubtitle {
    final idx = selectedSubtitleIndex;
    if (idx == null || idx < 0 || idx >= subtitles.length) return null;
    return subtitles[idx];
  }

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
final lanCastResolverProvider = Provider<
  Future<lan_cast.LanCastMediaTarget> Function({
    required String targetDeviceHost,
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

/// Builds a Jellyfin/Emby stream URL overridden with a specific
/// `AudioStreamIndex` when the user chooses a non-default audio track during
/// DLNA casting.
Uri applyJellyfinEmbyAudioTrack(
  Uri baseUri, {
  required int? selectedAudioIndex,
  required int? defaultAudioIndex,
}) {
  if (selectedAudioIndex == null || selectedAudioIndex == defaultAudioIndex) {
    return baseUri;
  }
  if (!baseUri.path.contains('/Videos/') || !baseUri.path.endsWith('/stream')) {
    return baseUri;
  }
  final query = Map<String, String>.from(baseUri.queryParameters);
  query['static'] = 'false';
  query['VideoCodec'] = 'copy';
  query['AudioCodec'] = 'aac';
  query['AudioStreamIndex'] = '$selectedAudioIndex';
  return baseUri.replace(queryParameters: query);
}

/// Converts a Jellyfin/Emby ASS/SSA external subtitle URL (`.../Stream.ass`)
/// to SRT (`.../Stream.srt`) for broader DLNA TV/renderer compatibility.
String normalizeDlnaSubtitleUrl(
  String subtitleUrl, {
  required MediaServerType serverType,
}) {
  if (serverType != MediaServerType.jellyfin &&
      serverType != MediaServerType.emby) {
    return subtitleUrl;
  }
  final uri = Uri.tryParse(subtitleUrl);
  if (uri == null) return subtitleUrl;
  final match = RegExp(
    r'(/Subtitles/[^/]+(?:/[^/]+)?/Stream)\.(ass|ssa)$',
    caseSensitive: false,
  ).firstMatch(uri.path);
  if (match == null) return subtitleUrl;
  final newPath =
      '${uri.path.substring(0, match.start)}${match.group(1)}.srt';
  return uri.replace(path: newPath).toString();
}

class _ActiveCastResources {
  _ActiveCastResources({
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
  lan_cast.LanCastMediaTarget? lanTarget;
  PlaybackSession? activeTranscodeSession;
  DesktopTranscodeSession? localTranscodeSession;
  Duration localTranscodeOffset = Duration.zero;
  Duration? pendingInitialSeek;
  int pendingInitialSeekAttempts = 0;
  DateTime? pendingInitialSeekStartedAt;

  bool get isLocalTranscoding => localTranscodeSession != null;
}

class CastController extends Notifier<CastState> {
  static const _pollInterval = Duration(milliseconds: 1500);
  static const _progressSyncInterval = Duration(seconds: 15);
  static const _maxConsecutiveStoppedPolls = 2;
  static const _maxConsecutivePollErrors = 4;
  static const _maxInitialSeekAttempts = 6;
  static const _initialSeekTimeout = Duration(seconds: 30);

  Timer? _pollTimer;
  StreamSubscription<CastNotificationAction>? _notificationSub;
  _ActiveCastResources? _resources;
  DateTime _lastProgressSyncAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _seekHoldUntil;
  Duration? _pendingSeekTarget;
  bool _pollingInFlight = false;
  bool _hasObservedPlaying = false;
  int _consecutiveStoppedPolls = 0;
  int _consecutivePollErrors = 0;
  int _generation = 0;
  int _pushRevision = 0;

  @override
  CastState build() {
    if (kIsWeb) {
      final authed = ref.watch(
        gatewayAuthProvider.select((auth) => auth.value == true),
      );
      ref.onDispose(() {
        _pollTimer?.cancel();
        _pollTimer = null;
      });
      if (authed) {
        unawaited(_syncWebSessionOnce());
      }
      return const CastState();
    }
    final bridge = ref.read(castPlatformBridgeProvider);
    _notificationSub = bridge.notificationActions.listen((action) {
      switch (action) {
        case CastNotificationAction.togglePlay:
          unawaited(togglePlayPause());
        case CastNotificationAction.stop:
          unawaited(stopCast());
      }
    });
    ref.onDispose(() {
      _pollTimer?.cancel();
      _pollTimer = null;
      unawaited(_notificationSub?.cancel());
      final res = _resources;
      _resources = null;
      if (res?.lanTarget?.close != null) {
        unawaited(res!.lanTarget!.close!().catchError((_) {}));
      }
      if (res?.localTranscodeSession != null) {
        unawaited(res!.localTranscodeSession!.close().catchError((_) {}));
      }
      if (res?.client != null && res?.activeTranscodeSession != null) {
        unawaited(
          res!.client!
              .stopTranscoding(res.activeTranscodeSession!)
              .catchError((_) {}),
        );
      }
      if (res?.client != null && res?.playbackSource != null) {
        unawaited(
          res!.client!
              .stopTranscoding(res.playbackSource!.session)
              .catchError((_) {}),
        );
      }
      unawaited(bridge.stopForegroundNotification().catchError((_) {}));
    });
    return const CastState();
  }

  /// Scans the LAN for DLNA MediaRenderer devices via SSDP.
  Future<void> scanDevices({
    Duration timeout = const Duration(seconds: 3),
  }) async {
    if (!isDlnaCastSupported) return;
    if (state.scanning) return;
    state = state.copyWith(scanning: true, scanError: null);

    if (kIsWeb) {
      try {
        final devices = await ref.read(gatewayCastClientProvider).discover();
        if (!ref.mounted) return;
        final merged = <String, DlnaDevice>{
          if (state.session != null)
            state.session!.device.udn: state.session!.device,
          for (final d in devices) d.udn: d,
        }.values.toList()
          ..sort(
            (a, b) => a.friendlyName.toLowerCase().compareTo(
              b.friendlyName.toLowerCase(),
            ),
          );
        state = state.copyWith(
          devices: merged,
          scanning: false,
          scanError: null,
        );
      } catch (error) {
        if (!ref.mounted) return;
        state = state.copyWith(scanning: false, scanError: error.toString());
      }
      return;
    }

    final bridge = ref.read(castPlatformBridgeProvider);
    await bridge.acquireMulticastLock();
    final found = <String, DlnaDevice>{
      if (state.session != null) state.session!.device.udn: state.session!.device,
    };

    try {
      final discover = ref.read(dlnaDiscoveryProvider);
      final devices = await discover(
        timeout: timeout,
        onDeviceFound: (device) {
          if (!ref.mounted) return;
          found[device.udn] = device;
          final list = found.values.toList()
            ..sort(
              (a, b) => a.friendlyName.toLowerCase().compareTo(
                b.friendlyName.toLowerCase(),
              ),
            );
          state = state.copyWith(devices: list);
        },
      );
      if (!ref.mounted) return;
      for (final d in devices) {
        found[d.udn] = d;
      }
      final merged = found.values.toList()
        ..sort(
          (a, b) => a.friendlyName.toLowerCase().compareTo(
            b.friendlyName.toLowerCase(),
          ),
        );
      state = state.copyWith(devices: merged, scanning: false, scanError: null);
    } catch (error) {
      if (!ref.mounted) return;
      state = state.copyWith(scanning: false, scanError: error.toString());
    } finally {
      await bridge.releaseMulticastLock();
    }
  }

  /// Starts casting [itemId] to [device], optionally resuming from [startPosition].
  Future<bool> startCast({
    required DlnaDevice device,
    required String itemId,
    Duration? startPosition,
    List<MediaItem>? episodesHint,
    int? preferredAudioIndex,
    int? preferredSubtitleIndex,
  }) async {
    if (!isDlnaCastSupported) return false;
    if (kIsWeb) {
      final server = ref.read(activeServerProvider);
      if (server == null) return false;
      try {
        final data = await ref
            .read(gatewayCastClientProvider)
            .startSession(
              serverId: server.id,
              itemId: itemId,
              deviceUdn: device.udn,
              startPosition: startPosition,
            );
        if (!ref.mounted) return false;
        _applyWebSession(data);
        return data != null;
      } catch (error) {
        if (!ref.mounted) return false;
        state = state.copyWith(scanError: error.toString());
        return false;
      }
    }
    final gen = ++_generation;

    // Tear down any previous cast session cleanly before starting a new one.
    if (state.session != null) {
      await _persistProgress(finalStop: true);
      await _cleanupResources(stopRemote: true);
    }

    if (!ref.mounted || gen != _generation) return false;

    try {
      final resolved = await _resolveItemAndSource(
        itemId: itemId,
        startPosition: startPosition,
        episodesHint: episodesHint,
      );
      if (!ref.mounted || gen != _generation) {
        await _closePlaybackSession(resolved.client, resolved.playbackSource);
        return false;
      }

      final audioTracks = resolved.audioTracks.isNotEmpty
          ? resolved.audioTracks
          : (resolved.playbackSource?.audioTracks ?? const []);
      final defaultAudioIndex = resolved.playbackSource?.activeAudioStreamIndex ??
          (audioTracks.isEmpty ? null : audioTracks.first.index);
      final selectedAudioIndex =
          preferredAudioIndex != null &&
              audioTracks.any((t) => t.index == preferredAudioIndex)
          ? preferredAudioIndex
          : defaultAudioIndex;

      final subtitles = resolved.subtitles;
      final selectedSubIdx =
          preferredSubtitleIndex != null &&
              preferredSubtitleIndex >= 0 &&
              preferredSubtitleIndex < subtitles.length
          ? preferredSubtitleIndex
          : _pickDefaultSubtitleIndex(subtitles);

      final initialPos = resolved.startPosition;
      final initialDuration =
          resolved.item.runtime ?? resolved.probedDuration ?? Duration.zero;
      final poster =
          resolved.posterOverride ??
          resolved.item.seriesPoster ??
          resolved.item.poster ??
          resolved.item.backdrop;

      state = state.copyWith(
        session: CastSessionState(
          device: device,
          item: resolved.item,
          serverId: resolved.serverId,
          serverName: resolved.serverName,
          serverType: resolved.serverType,
          seriesId: resolved.seriesId,
          episodes: resolved.episodes,
          audioTracks: audioTracks,
          defaultAudioIndex: defaultAudioIndex,
          selectedAudioIndex: selectedAudioIndex,
          subtitles: subtitles,
          selectedSubtitleIndex: selectedSubIdx,
          routeMode: LanCastRouteMode.direct,
          transportState: DlnaTransportState.transitioning,
          position: initialPos,
          duration: initialDuration,
          volume: 50,
          muted: false,
          volumeSupported: device.supportsVolume,
          posterUrl: poster?.url(width: 600),
          posterHeaders: poster?.headers ?? const {},
          posterFilePath: resolved.localPosterPath,
          isOffline: resolved.isOffline,
          busy: true,
        ),
      );

      _resources = _ActiveCastResources(
        userId: resolved.userId,
        serverId: resolved.serverId,
        itemId: itemId,
        seriesId: resolved.seriesId,
        client: resolved.client,
        playbackSource: resolved.playbackSource,
        offlineRecord: resolved.offlineRecord,
        localMediaPath: resolved.localMediaPath,
        localSubtitlePaths: resolved.localSubtitlePaths,
        subtitleOrdinals: resolved.subtitleOrdinals,
      );

      await _pushCurrentToDevice(
        device: device,
        seekTo: initialPos,
        generation: gen,
      );
      if (!ref.mounted || gen != _generation) return false;

      // Read initial device volume/mute best-effort.
      await _syncInitialVolume(device, gen);
      if (!ref.mounted || gen != _generation) return false;

      // Report playback start to upstream server (Jellyfin/Emby/FnMovie).
      if (resolved.client != null && resolved.playbackSource != null) {
        unawaited(
          resolved.client!
              .reportPlaybackStarted(
                resolved.playbackSource!.session,
                position: initialPos,
                isPaused: false,
              )
              .catchError((_) {}),
        );
      }

      _hasObservedPlaying = false;
      _consecutiveStoppedPolls = 0;
      _consecutivePollErrors = 0;
      _seekHoldUntil = null;
      _pendingSeekTarget = null;
      _lastProgressSyncAt = DateTime.now();
      _startPolling();
      await _updateNotification();
      return true;
    } catch (error) {
      if (!ref.mounted || gen != _generation) return false;
      await _cleanupResources(stopRemote: false);
      state = state.copyWith(session: null, scanError: error.toString());
      return false;
    }
  }

  /// Switches the active cast session to another DLNA device at current position.
  Future<void> switchDevice(DlnaDevice newDevice) async {
    final current = state.session;
    if (current == null || current.device.udn == newDevice.udn) return;
    if (kIsWeb) {
      await _webControl(action: 'switchDevice', deviceUdn: newDevice.udn);
      return;
    }
    await startCast(
      device: newDevice,
      itemId: current.item.id,
      startPosition: current.position,
      episodesHint: current.episodes,
      preferredAudioIndex: current.selectedAudioIndex,
      preferredSubtitleIndex: current.selectedSubtitleIndex,
    );
  }

  Future<void> togglePlayPause() async {
    final current = state.session;
    if (current == null) return;
    if (current.isPlaying) {
      await pause();
    } else {
      await play();
    }
  }

  Future<void> play() async {
    final current = state.session;
    if (current == null) return;
    if (kIsWeb) {
      await _webControl(action: 'play');
      return;
    }
    final gateway = ref.read(dlnaTransportGatewayProvider);
    state = state.copyWith(
      session: current.copyWith(
        transportState: DlnaTransportState.playing,
        error: null,
      ),
    );
    try {
      await gateway.play(current.device);
      await _updateNotification();
    } catch (error) {
      _setSessionError(error.toString());
    }
  }

  Future<void> pause() async {
    final current = state.session;
    if (current == null) return;
    if (kIsWeb) {
      await _webControl(action: 'pause');
      return;
    }
    final gateway = ref.read(dlnaTransportGatewayProvider);
    state = state.copyWith(
      session: current.copyWith(
        transportState: DlnaTransportState.paused,
        error: null,
      ),
    );
    try {
      await gateway.pause(current.device);
      await _persistProgress(finalStop: false);
      await _updateNotification();
    } catch (error) {
      _setSessionError(error.toString());
    }
  }

  Future<void> seek(Duration position) async {
    final current = state.session;
    if (current == null) return;
    final clamped = position < Duration.zero
        ? Duration.zero
        : (current.duration > Duration.zero && position > current.duration)
        ? current.duration
        : position;
    if (kIsWeb) {
      await _webControl(action: 'seek', positionMs: clamped.inMilliseconds);
      return;
    }
    _pendingSeekTarget = clamped;
    _seekHoldUntil = DateTime.now().add(const Duration(milliseconds: 1800));
    final res = _resources;
    if (res != null) {
      res.pendingInitialSeek = null;
      res.pendingInitialSeekAttempts = 0;
      res.pendingInitialSeekStartedAt = null;
    }
    if (res != null && res.isLocalTranscoding) {
      final gen = _generation;
      state = state.copyWith(
        session: current.copyWith(position: clamped, busy: true, error: null),
      );
      try {
        await _pushCurrentToDevice(
          device: current.device,
          seekTo: clamped,
          generation: gen,
          stopBeforePush: true,
        );
      } catch (error) {
        _setSessionError(error.toString());
      }
      return;
    }
    state = state.copyWith(
      session: current.copyWith(position: clamped, error: null),
    );
    try {
      await ref.read(dlnaTransportGatewayProvider).seek(current.device, clamped);
    } catch (error) {
      _setSessionError(error.toString());
    }
  }

  Future<void> seekBy(Duration delta) async {
    final current = state.session;
    if (current == null) return;
    await seek(current.position + delta);
  }

  Future<void> setVolume(int volume) async {
    final current = state.session;
    if (current == null || !current.volumeSupported) return;
    final clamped = volume.clamp(0, 100);
    if (kIsWeb) {
      await _webControl(action: 'volume', volume: clamped);
      return;
    }
    state = state.copyWith(
      session: current.copyWith(
        volume: clamped,
        muted: clamped > 0 ? false : current.muted,
        error: null,
      ),
    );
    try {
      final gateway = ref.read(dlnaTransportGatewayProvider);
      if (current.muted && clamped > 0) {
        await gateway.setMute(current.device, false);
      }
      await gateway.setVolume(current.device, clamped);
    } catch (error) {
      _setSessionError(error.toString());
    }
  }

  Future<void> toggleMute() async {
    final current = state.session;
    if (current == null || !current.volumeSupported) return;
    final nextMuted = !current.muted;
    if (kIsWeb) {
      await _webControl(action: 'mute', muted: nextMuted);
      return;
    }
    state = state.copyWith(
      session: current.copyWith(muted: nextMuted, error: null),
    );
    try {
      await ref
          .read(dlnaTransportGatewayProvider)
          .setMute(current.device, nextMuted);
    } catch (error) {
      _setSessionError(error.toString());
    }
  }

  Future<void> selectEpisode(MediaItem episode) async {
    final current = state.session;
    if (current == null) return;
    if (kIsWeb) {
      await _webControl(action: 'selectEpisode', episodeId: episode.id);
      return;
    }
    await startCast(
      device: current.device,
      itemId: episode.id,
      startPosition: Duration.zero,
      episodesHint: current.episodes,
    );
  }

  Future<void> nextEpisode() async {
    final current = state.session;
    if (current == null || !current.hasNextEpisode) return;
    await selectEpisode(current.episodes[current.currentEpisodeIndex + 1]);
  }

  Future<void> previousEpisode() async {
    final current = state.session;
    if (current == null || !current.hasPreviousEpisode) return;
    await selectEpisode(current.episodes[current.currentEpisodeIndex - 1]);
  }

  /// Switches audio track and re-pushes the stream from the current position.
  Future<void> selectAudioTrack(int streamIndex) async {
    final current = state.session;
    if (current == null || current.selectedAudioIndex == streamIndex) return;
    if (kIsWeb) {
      await _webControl(action: 'selectAudio', audioStreamIndex: streamIndex);
      return;
    }
    final gen = _generation;
    state = state.copyWith(
      session: current.copyWith(
        selectedAudioIndex: streamIndex,
        busy: true,
        error: null,
      ),
    );
    try {
      await _pushCurrentToDevice(
        device: current.device,
        seekTo: current.position,
        generation: gen,
        stopBeforePush: true,
      );
    } catch (error) {
      _setSessionError(error.toString());
    }
  }

  /// Switches subtitle (`null` disables subtitles) and re-pushes the stream
  /// from the current position.
  Future<void> selectSubtitle(int? subtitleIndex) async {
    final current = state.session;
    if (current == null || current.selectedSubtitleIndex == subtitleIndex) {
      return;
    }
    if (kIsWeb) {
      await _webControl(
        action: 'selectSubtitle',
        subtitleIndex: subtitleIndex,
        clearSubtitle: subtitleIndex == null,
      );
      return;
    }
    final gen = _generation;
    state = state.copyWith(
      session: current.copyWith(
        selectedSubtitleIndex: subtitleIndex,
        busy: true,
        error: null,
      ),
    );
    try {
      await _pushCurrentToDevice(
        device: current.device,
        seekTo: current.position,
        generation: gen,
        stopBeforePush: true,
      );
    } catch (error) {
      _setSessionError(error.toString());
    }
  }

  /// Stops casting cleanly, persists playback progress, and releases all
  /// local relay and Android foreground resources.
  Future<void> stopCast() async {
    if (kIsWeb) {
      _pollTimer?.cancel();
      _pollTimer = null;
      try {
        await ref.read(gatewayCastClientProvider).stopSession();
      } catch (_) {}
      if (!ref.mounted) return;
      state = state.copyWith(session: null);
      return;
    }
    _generation++;
    _seekHoldUntil = null;
    _pendingSeekTarget = null;
    _hasObservedPlaying = false;
    _consecutiveStoppedPolls = 0;
    _consecutivePollErrors = 0;
    _pollTimer?.cancel();
    _pollTimer = null;
    await _persistProgress(finalStop: true);
    await _cleanupResources(stopRemote: true);
    if (!ref.mounted) return;
    state = state.copyWith(session: null);
  }

  /// Tears down the active session after the DLNA receiver stops playback or
  /// disconnects on its own.
  Future<void> _endSessionFromRemote({required bool forcePlayed}) async {
    _generation++;
    _seekHoldUntil = null;
    _pendingSeekTarget = null;
    _hasObservedPlaying = false;
    _consecutiveStoppedPolls = 0;
    _consecutivePollErrors = 0;
    _pollTimer?.cancel();
    _pollTimer = null;
    await _persistProgress(finalStop: true, forcePlayed: forcePlayed);
    await _cleanupResources(stopRemote: false);
    if (!ref.mounted) return;
    state = state.copyWith(session: null);
  }

  /// Persists current cast position, stops casting, and returns the item ID
  /// and position so the UI can seamlessly resume in the local libmpv player.
  Future<({String itemId, Duration position})?> switchToLocalPlayback() async {
    final current = state.session;
    if (current == null) return null;
    final resume = (itemId: current.item.id, position: current.position);
    await stopCast();
    return resume;
  }

  Future<void> _syncWebSessionOnce() async {
    if (!kIsWeb || _pollingInFlight) return;
    _pollingInFlight = true;
    try {
      final data = await ref.read(gatewayCastClientProvider).fetchSession();
      if (!ref.mounted) return;
      _applyWebSession(data);
    } catch (_) {
      // Ignore transient web poll errors.
    } finally {
      _pollingInFlight = false;
    }
  }

  Future<void> _webControl({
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
    final current = state.session;
    if (current != null &&
        (action == 'selectAudio' ||
            action == 'selectSubtitle' ||
            action == 'selectEpisode' ||
            action == 'switchDevice')) {
      state = state.copyWith(session: current.copyWith(busy: true, error: null));
    }
    try {
      final data = await ref
          .read(gatewayCastClientProvider)
          .control(
            action: action,
            positionMs: positionMs,
            volume: volume,
            muted: muted,
            deviceUdn: deviceUdn,
            episodeId: episodeId,
            audioStreamIndex: audioStreamIndex,
            subtitleIndex: subtitleIndex,
            clearSubtitle: clearSubtitle,
          );
      if (!ref.mounted) return;
      _applyWebSession(data);
    } catch (error) {
      if (!ref.mounted) return;
      _setSessionError(error.toString());
    }
  }

  void _applyWebSession(GatewayCastSessionData? data) {
    if (data == null) {
      _pollTimer?.cancel();
      _pollTimer = null;
      if (state.session != null) {
        state = state.copyWith(session: null);
      }
      return;
    }
    final nextSession = CastSessionState(
      device: data.device,
      item: data.item,
      serverId: data.serverId,
      serverName: data.serverName,
      serverType: data.serverType,
      seriesId: data.seriesId,
      episodes: data.episodes,
      audioTracks: data.audioTracks,
      defaultAudioIndex: data.defaultAudioIndex,
      selectedAudioIndex: data.selectedAudioIndex,
      subtitles: data.subtitles,
      selectedSubtitleIndex: data.selectedSubtitleIndex,
      routeMode: data.routeMode,
      localRelayIp: data.localRelayIp,
      mediaHost: data.mediaHost,
      localTranscodeLabel: data.localTranscodeLabel,
      transportState: data.transportState,
      position: data.position,
      duration: data.duration,
      volume: data.volume,
      muted: data.muted,
      volumeSupported: data.volumeSupported,
      posterUrl: data.posterUrl,
      busy: data.busy,
      error: data.error,
    );
    state = state.copyWith(session: nextSession);
    _pollTimer ??= Timer.periodic(
      const Duration(seconds: 1),
      (_) => unawaited(_syncWebSessionOnce()),
    );
  }

  Future<void> _pushCurrentToDevice({
    required DlnaDevice device,
    required Duration seekTo,
    required int generation,
    bool stopBeforePush = false,
  }) async {
    final current = state.session;
    final res = _resources;
    if (current == null || res == null) return;
    final pushRev = ++_pushRevision;
    bool isStale() =>
        !ref.mounted || generation != _generation || pushRev != _pushRevision;

    res.pendingInitialSeek = null;
    res.pendingInitialSeekAttempts = 0;
    res.pendingInitialSeekStartedAt = null;

    final gateway = ref.read(dlnaTransportGatewayProvider);
    if (stopBeforePush) {
      try {
        await gateway.stop(device);
      } catch (_) {}
      if (isStale()) return;
    }

    // Close previous LAN proxy before creating a new one (e.g. subtitle/audio switch).
    final prevTarget = res.lanTarget;
    res.lanTarget = null;
    if (prevTarget?.close != null) {
      await prevTarget!.close!();
      if (isStale()) return;
    }

    // Stop any previous negotiated transcode session before starting a new one.
    final prevTranscode = res.activeTranscodeSession;
    res.activeTranscodeSession = null;
    if (prevTranscode != null && res.client != null) {
      try {
        await res.client!.stopTranscoding(prevTranscode);
      } catch (_) {}
      if (isStale()) return;
    }

    // Stop any previous local FFmpeg transcode session before starting a new one.
    final prevLocalTranscode = res.localTranscodeSession;
    res.localTranscodeSession = null;
    res.localTranscodeOffset = Duration.zero;
    if (prevLocalTranscode != null) {
      try {
        await prevLocalTranscode.close();
      } catch (_) {}
      if (isStale()) return;
    }

    final activeSubIdx = current.selectedSubtitleIndex;
    final activeSub = current.activeSubtitle;
    final hasEmbeddedSubtitles = current.subtitles.any(
      (s) => s.embedded != false,
    );
    final audioChanged =
        current.selectedAudioIndex != null &&
        current.selectedAudioIndex != current.defaultAudioIndex;

    String sourceUrl;
    Map<String, String> headers;
    var subtitleHandledByServer = false;
    DesktopTranscodeSession? localSession;
    if (res.localMediaPath != null) {
      sourceUrl = Uri.file(res.localMediaPath!).toString();
      headers = const {};
    } else {
      sourceUrl = res.playbackSource!.url;
      headers = res.playbackSource!.headers;
    }

    // Prefer local FFmpeg transcode/remux across all server types (including
    // Jellyfin/Emby) when enabled and supported locally, offloading transcoding
    // from the media server. Falls back to Jellyfin/Emby server-side
    // PlaybackInfo negotiation when local FFmpeg is unavailable or fails.
    final isMediaBrowser = res.client is MediaBrowserClient;
    final wantsLocalBurnSubtitle =
        activeSub != null &&
        (activeSub.embedded == true ||
            (activeSub.embedded == false && isAssLikeSubtitle(activeSub)) ||
            (isMediaBrowser && activeSub.url.isNotEmpty));
    final wantsLocalRemux =
        audioChanged || (activeSub == null && hasEmbeddedSubtitles);
    if ((wantsLocalBurnSubtitle || wantsLocalRemux) &&
        desktop_ffmpeg.isLocalFfmpegSupported) {
      final settings = ref.read(settingsProvider);
      if (settings.castLocalTranscodeEnabled) {
        final nativeLibDir = await ref
            .read(castPlatformBridgeProvider)
            .getNativeLibraryDir();
        if (isStale()) return;
        final caps = await desktop_ffmpeg.detectDesktopFfmpeg(
          customFfmpegPath: settings.ffmpegPath,
          androidNativeLibDir: nativeLibDir,
        );
        if (isStale()) return;
        final canHandleSub =
            !wantsLocalBurnSubtitle ||
            (isBitmapSubtitleCodec(activeSub.codec)
                ? (caps?.hasOverlayFilter ?? false)
                : (caps?.hasSubtitlesFilter ?? false));
        if (caps != null && caps.canTranscode && canHandleSub) {
          final inputForFfmpeg = res.localMediaPath ?? sourceUrl;
          final subForFfmpeg = wantsLocalBurnSubtitle ? activeSub : null;
          final subOrdinal = subForFfmpeg?.index != null
              ? res.subtitleOrdinals[subForFfmpeg!.index!]
              : null;
          final externalSubLocal =
              wantsLocalBurnSubtitle && activeSubIdx != null
              ? res.localSubtitlePaths[activeSubIdx]
              : null;
          try {
            localSession = await desktop_ffmpeg.startDesktopCastTranscode(
              capabilities: caps,
              inputUrlOrPath: inputForFfmpeg,
              headers: headers,
              audioStreamIndex: current.selectedAudioIndex,
              subtitle: subForFfmpeg,
              subtitleOrdinal: subOrdinal,
              externalSubtitleLocalPath: externalSubLocal,
              startPosition: seekTo,
            );
          } catch (_) {
            localSession = null;
          }
          if (isStale()) {
            if (localSession != null) {
              unawaited(localSession.close().catchError((_) {}));
            }
            return;
          }
          if (localSession != null) {
            res.localTranscodeSession = localSession;
            res.localTranscodeOffset = seekTo;
            subtitleHandledByServer = true;
          }
        }
      }
    }

    if (localSession == null && res.localMediaPath == null) {
      final client = res.client;
      final needsServerSubtitle =
          activeSub?.index != null ||
          (activeSub == null && hasEmbeddedSubtitles);

      PlaybackSource? negotiated;
      if (client is MediaBrowserClient &&
          (needsServerSubtitle || audioChanged)) {
        final rawSession = res.playbackSource?.session;
        final mediaSourceId =
            res.playbackSource?.mediaSourceId ??
            (rawSession is MediaBrowserPlaybackSession
                ? rawSession.mediaSourceId
                : null);
        try {
          negotiated = await client.castPlaybackSource(
            res.userId,
            res.itemId,
            mediaSourceId: mediaSourceId,
            audioStreamIndex: current.selectedAudioIndex,
            subtitleStreamIndex: activeSub?.index,
            startPosition: seekTo,
          );
        } catch (_) {
          negotiated = null;
        }
        if (isStale()) {
          if (negotiated != null) {
            unawaited(
              client.stopTranscoding(negotiated.session).catchError((_) {}),
            );
          }
          return;
        }
      }

      if (negotiated != null) {
        res.activeTranscodeSession = negotiated.session;
        sourceUrl = negotiated.url;
        headers = negotiated.headers;
        subtitleHandledByServer = needsServerSubtitle;
      } else {
        final rawUrl = res.playbackSource!.url;
        final parsed = Uri.parse(rawUrl);
        final audioAdjusted =
            (current.serverType == MediaServerType.jellyfin ||
                current.serverType == MediaServerType.emby)
            ? applyJellyfinEmbyAudioTrack(
                parsed,
                selectedAudioIndex: current.selectedAudioIndex,
                defaultAudioIndex: current.defaultAudioIndex,
              )
            : parsed;
        sourceUrl = audioAdjusted.toString();
        headers = res.playbackSource!.headers;
      }
    }

    final subtitleLocalPath =
        !subtitleHandledByServer && activeSubIdx != null
        ? res.localSubtitlePaths[activeSubIdx]
        : null;
    final subtitleUrl =
        !subtitleHandledByServer &&
            subtitleLocalPath == null &&
            activeSub != null &&
            activeSub.url.isNotEmpty
        ? normalizeDlnaSubtitleUrl(
            activeSub.url,
            serverType: current.serverType,
          )
        : null;

    final resolver = ref.read(lanCastResolverProvider);
    final lanTarget = await resolver(
      targetDeviceHost: device.host,
      sourceUrl: sourceUrl,
      headers: headers,
      filenameHint: current.item.name,
      localFilePath: localSession == null ? res.localMediaPath : null,
      localHlsDirectoryPath: localSession?.hlsDirectoryPath,
      localHlsPlaylistName: localSession?.playlistFileName ?? 'index.m3u8',
      subtitleUrl: subtitleUrl,
      subtitleLocalPath: subtitleLocalPath,
    );
    if (isStale()) {
      if (lanTarget.close != null) await lanTarget.close!();
      return;
    }
    res.lanTarget = lanTarget;

    final displayTitle = current.item.episodeCode == null
        ? current.item.name
        : '${current.item.seriesName ?? current.item.name} · ${current.item.episodeCode} ${current.item.name}';
    final metadata = DlnaMetadata(
      title: displayTitle,
      mimeType: lanTarget.mimeType,
      subtitleUrl: lanTarget.subtitleUri?.toString(),
      duration: current.duration > Duration.zero ? current.duration : null,
    );

    await gateway.setAvTransportUri(
      device,
      lanTarget.mediaUri,
      metadata: metadata,
    );
    if (isStale()) return;
    await gateway.play(device);
    if (isStale()) return;

    if (localSession == null && seekTo > const Duration(seconds: 2)) {
      res.pendingInitialSeek = seekTo;
      res.pendingInitialSeekAttempts = 0;
      res.pendingInitialSeekStartedAt = DateTime.now();
      // Some renderers need a brief moment after Play before accepting Seek.
      // Only fire the eager seek if the renderer already reports ready;
      // otherwise let _pollOnce issue and verify the seek once playback starts.
      await Future<void>.delayed(const Duration(milliseconds: 350));
      if (isStale()) return;
      try {
        final transport = await gateway.getTransportInfo(device);
        if (isStale()) return;
        final posInfo = await gateway.getPositionInfo(device);
        if (isStale()) return;
        final ready =
            posInfo.position > Duration.zero ||
            (posInfo.duration > Duration.zero &&
                (transport == DlnaTransportState.playing ||
                    transport == DlnaTransportState.paused));
        if (ready) {
          res.pendingInitialSeekAttempts++;
          await gateway.seek(device, seekTo);
        }
      } catch (_) {}
    }

    if (isStale()) return;
    _consecutiveStoppedPolls = 0;
    _consecutivePollErrors = 0;
    final transcodeLabel = localSession == null
        ? null
        : switch (localSession.mode) {
            DesktopTranscodeMode.remux => 'FFmpeg (${localSession.videoEncoder})',
            DesktopTranscodeMode.burnTextSubtitle =>
              'FFmpeg (${localSession.videoEncoder} · ASS/SRT)',
            DesktopTranscodeMode.burnBitmapSubtitle =>
              'FFmpeg (${localSession.videoEncoder} · PGS/Bitmap)',
          };
    state = state.copyWith(
      session: state.session?.copyWith(
        routeMode: lanTarget.routeMode,
        localRelayIp: lanTarget.localHostIp,
        mediaHost: lanTarget.mediaUri.host,
        localTranscodeLabel: transcodeLabel,
        transportState: DlnaTransportState.playing,
        busy: false,
        error: null,
      ),
    );
  }

  Future<void> _syncInitialVolume(DlnaDevice device, int generation) async {
    if (!device.supportsVolume) return;
    final gateway = ref.read(dlnaTransportGatewayProvider);
    try {
      final volume = await gateway.getVolume(device);
      final muted = await gateway.getMute(device);
      if (!ref.mounted || generation != _generation) return;
      state = state.copyWith(
        session: state.session?.copyWith(
          volume: volume,
          muted: muted,
          volumeSupported: true,
        ),
      );
    } catch (_) {
      if (!ref.mounted || generation != _generation) return;
      state = state.copyWith(
        session: state.session?.copyWith(volumeSupported: false),
      );
    }
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(_pollInterval, (_) => unawaited(_pollOnce()));
  }

  @visibleForTesting
  Future<void> pollOnceForTest() => _pollOnce();

  Future<void> _pollOnce() async {
    if (_pollingInFlight) return;
    final current = state.session;
    if (current == null || current.busy) return;
    _pollingInFlight = true;
    final gen = _generation;

    try {
      final gateway = ref.read(dlnaTransportGatewayProvider);
      final posInfo = await gateway.getPositionInfo(current.device);
      final transport = await gateway.getTransportInfo(current.device);
      if (!ref.mounted || gen != _generation) return;
      _consecutivePollErrors = 0;

      final latest = state.session;
      if (latest == null) return;

      if (transport == DlnaTransportState.playing) {
        _hasObservedPlaying = true;
      }

      final res = _resources;
      final localOffset =
          res != null && res.isLocalTranscoding
          ? res.localTranscodeOffset
          : Duration.zero;
      final isLocalTranscode = res != null && res.isLocalTranscoding;
      final nextDuration = isLocalTranscode
          ? (latest.duration > Duration.zero
                ? latest.duration
                : posInfo.duration)
          : (posInfo.duration > Duration.zero
                ? posInfo.duration
                : latest.duration);
      final hasRemotePosition =
          posInfo.position > Duration.zero ||
          transport == DlnaTransportState.playing;
      final remotePosition = localOffset + posInfo.position;
      var nextPosition = hasRemotePosition ? remotePosition : latest.position;
      final pendingInitial = res?.pendingInitialSeek;
      if (pendingInitial != null && res != null) {
        final now = DateTime.now();
        // Only treat the initial seek as reached based on the actual remote
        // position reported by the renderer — never the local fallback value
        // while the renderer is still TRANSITIONING at 00:00.
        final reachedInitial =
            posInfo.position > Duration.zero &&
            (remotePosition - pendingInitial).abs() <=
                const Duration(seconds: 8);
        final timedOut =
            res.pendingInitialSeekStartedAt != null &&
            now.difference(res.pendingInitialSeekStartedAt!) >
                _initialSeekTimeout;
        if (reachedInitial ||
            timedOut ||
            res.pendingInitialSeekAttempts >= _maxInitialSeekAttempts) {
          res.pendingInitialSeek = null;
          res.pendingInitialSeekAttempts = 0;
          res.pendingInitialSeekStartedAt = null;
        } else {
          final ready =
              posInfo.position > Duration.zero ||
              (posInfo.duration > Duration.zero &&
                  (transport == DlnaTransportState.playing ||
                      transport == DlnaTransportState.paused));
          if (ready) {
            res.pendingInitialSeekAttempts++;
            try {
              await gateway.seek(current.device, pendingInitial);
            } catch (_) {}
            if (!ref.mounted || gen != _generation) return;
          }
          nextPosition = pendingInitial;
        }
      }
      if (_seekHoldUntil != null) {
        final now = DateTime.now();
        final target = _pendingSeekTarget;
        final reachedTarget =
            target != null &&
            (nextPosition - target).abs() <= const Duration(seconds: 3);
        if (reachedTarget || !now.isBefore(_seekHoldUntil!)) {
          _seekHoldUntil = null;
          _pendingSeekTarget = null;
        } else {
          nextPosition = latest.position;
        }
      }

      state = state.copyWith(
        session: latest.copyWith(
          position: nextPosition,
          duration: nextDuration,
          transportState: transport == DlnaTransportState.unknown
              ? latest.transportState
              : transport,
          error: null,
        ),
      );

      final now = DateTime.now();
      if (now.difference(_lastProgressSyncAt) >= _progressSyncInterval) {
        _lastProgressSyncAt = now;
        await _persistProgress(finalStop: false);
      }

      // Auto-advance or disconnect when the receiver finishes or stops.
      final remoteStopped =
          transport == DlnaTransportState.stopped ||
          transport == DlnaTransportState.noMedia;
      if (!remoteStopped) {
        _consecutiveStoppedPolls = 0;
      } else if (_hasObservedPlaying &&
          _seekHoldUntil == null &&
          res?.pendingInitialSeek == null) {
        final reachedEnd =
            nextDuration > const Duration(seconds: 30) &&
            nextPosition.inMilliseconds >= nextDuration.inMilliseconds * 0.94;
        if (reachedEnd) {
          if (latest.hasNextEpisode) {
            _hasObservedPlaying = false;
            _consecutiveStoppedPolls = 0;
            await _persistProgress(finalStop: true, forcePlayed: true);
            if (!ref.mounted || gen != _generation) return;
            await nextEpisode();
          } else {
            await _endSessionFromRemote(forcePlayed: true);
          }
          return;
        }
        _consecutiveStoppedPolls++;
        if (_consecutiveStoppedPolls >= _maxConsecutiveStoppedPolls) {
          await _endSessionFromRemote(forcePlayed: false);
          return;
        }
      }
    } catch (_) {
      if (!ref.mounted || gen != _generation) return;
      // Tolerate transient LAN hiccups, but disconnect once the receiver stays
      // unreachable across consecutive polls.
      _consecutivePollErrors++;
      if (_consecutivePollErrors >= _maxConsecutivePollErrors) {
        await _endSessionFromRemote(forcePlayed: false);
      }
    } finally {
      _pollingInFlight = false;
    }
  }

  Future<void> _persistProgress({
    required bool finalStop,
    bool forcePlayed = false,
  }) async {
    final current = state.session;
    final res = _resources;
    if (current == null || res == null) return;

    final position = current.position;
    final duration = current.duration;
    final played =
        forcePlayed ||
        (duration > const Duration(seconds: 30) &&
            position.inMilliseconds >= duration.inMilliseconds * 0.9);
    final positionTicks = played ? 0 : position.inMicroseconds * 10;

    try {
      final repo = ref.read(playbackProgressRepositoryProvider);
      await repo.save(
        serverId: res.serverId,
        userId: res.userId,
        itemId: res.itemId,
        positionTicks: positionTicks,
        played: played,
        pendingSync: current.isOffline,
      );
    } catch (_) {}

    final client = res.client;
    final source = res.playbackSource;
    if (client != null && source != null) {
      try {
        if (finalStop) {
          await client.reportPlaybackStopped(
            source.session,
            position: position,
            failed: false,
            volume: current.volume.toDouble(),
          );
        } else {
          await client.reportPlaybackProgress(
            source.session,
            position: position,
            isPaused: !current.isPlaying,
            volume: current.volume.toDouble(),
          );
        }
      } catch (_) {}
      try {
        await client.updatePlaybackPosition(
          res.userId,
          res.itemId,
          position: position,
          played: played,
          session: source.session,
        );
      } catch (_) {}
    }

    if (finalStop && ref.mounted) {
      ref.invalidate(resumeItemsProvider);
      ref.invalidate(libraryItemsProvider);
      ref.invalidate(seriesEpisodesProvider);
      ref.invalidate(seriesSeasonsProvider);
      ref.invalidate(localPlaybackProgressTicksProvider);
      ref.invalidate(localPlaybackProgressEntriesProvider);
      ref.invalidate(
        libraryItemProvider((userId: res.userId, itemId: res.itemId)),
      );
      if (res.seriesId != null && res.seriesId!.isNotEmpty) {
        ref.invalidate(
          libraryItemProvider((userId: res.userId, itemId: res.seriesId!)),
        );
      }
    }
  }

  Future<void> _cleanupResources({required bool stopRemote}) async {
    final current = state.session;
    final res = _resources;
    _resources = null;

    if (stopRemote && current != null) {
      try {
        await ref.read(dlnaTransportGatewayProvider).stop(current.device);
      } catch (_) {}
    }

    if (res?.lanTarget?.close != null) {
      try {
        await res!.lanTarget!.close!();
      } catch (_) {}
    }
    if (res?.localTranscodeSession != null) {
      try {
        await res!.localTranscodeSession!.close();
      } catch (_) {}
    }
    if (res?.activeTranscodeSession != null && res?.client != null) {
      try {
        await res!.client!.stopTranscoding(res.activeTranscodeSession!);
      } catch (_) {}
    }
    await _closePlaybackSession(res?.client, res?.playbackSource);

    try {
      await ref.read(castPlatformBridgeProvider).stopForegroundNotification();
    } catch (_) {}
  }

  Future<void> _closePlaybackSession(
    MediaServerClient? client,
    PlaybackSource? source,
  ) async {
    if (client != null && source != null) {
      try {
        await client.stopTranscoding(source.session);
      } catch (_) {}
    }
  }

  Future<void> _updateNotification() async {
    final current = state.session;
    if (current == null) return;
    final title = current.item.episodeCode == null
        ? current.item.name
        : '${current.item.episodeCode} · ${current.item.name}';
    await ref.read(castPlatformBridgeProvider).updateForegroundNotification(
          title: title,
          subtitle: current.device.friendlyName,
          playing: current.isPlaying,
        );
  }

  void _setSessionError(String message) {
    if (!ref.mounted) return;
    state = state.copyWith(
      session: state.session?.copyWith(busy: false, error: message),
    );
  }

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

/// Picks the default subtitle index for DLNA casting.
///
/// Prefers Chinese tracks (simplified > generic > traditional), preferring SRT
/// within the same Chinese tier for broad DLNA renderer compatibility. Falls
/// back to the first SRT track when no Chinese track is present.
int? pickDefaultCastSubtitleIndex(List<SubtitleSource> subtitles) {
  if (subtitles.isEmpty) return null;
  int? bestChineseIndex;
  var bestChineseRank = -1;
  int? fallbackSrt;
  for (var i = 0; i < subtitles.length; i++) {
    final sub = subtitles[i];
    final codec = sub.codec?.trim().toLowerCase();
    final isSrt =
        codec == 'srt' ||
        codec == 'subrip' ||
        sub.url.toLowerCase().contains('.srt');
    final tier = chineseSubtitleTier(
      language: sub.language,
      title: sub.title,
    );
    if (tier != null) {
      final rank = tier * 2 + (isSrt ? 1 : 0);
      if (rank > bestChineseRank) {
        bestChineseRank = rank;
        bestChineseIndex = i;
      }
    } else if (isSrt && fallbackSrt == null) {
      fallbackSrt = i;
    }
  }
  return bestChineseIndex ?? fallbackSrt;
}

class _ResolvedCastSource {
  const _ResolvedCastSource({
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
