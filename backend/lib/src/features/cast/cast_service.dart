import 'dart:async';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:sakuga_media/data/dlna/desktop_ffmpeg_service.dart';
import 'package:sakuga_media/data/dlna/dlna_models.dart';
import 'package:sakuga_media/data/dlna/lan_cast_proxy.dart';
import 'package:sakuga_media/data/media_browser/media_browser_client.dart';
import 'package:sakuga_media/data/media_server/media_models.dart';
import 'package:sakuga_media/data/media_server/media_server_client.dart';
import 'package:sakuga_media/data/media_server/playback_models.dart';
import 'package:sakuga_media/data/media_server/server_profile.dart';
import 'package:sakuga_media/gateway_codec.dart';

import '../../core/http/api_error.dart';
import '../media/resources.dart';
import '../playback/progress_store.dart';
import '../servers/server_directory.dart';

final _log = Logger('sakuga.backend.Cast');

bool _isPrivateLanHost(String host) {
  final ip = InternetAddress.tryParse(host.trim());
  if (ip == null || ip.type != InternetAddressType.IPv4) return false;
  final b = ip.rawAddress;
  if (b.length != 4) return false;
  if (b[0] == 10) return true;
  if (b[0] == 172 && b[1] >= 16 && b[1] <= 31) return true;
  if (b[0] == 192 && b[1] == 168) return true;
  return false;
}

bool isPermittedLanDlnaDevice(DlnaDevice device) =>
    _isPrivateLanHost(device.location.host) &&
    _isPrivateLanHost(device.avTransportControlUrl.host) &&
    (device.renderingControlUrl == null ||
        _isPrivateLanHost(device.renderingControlUrl!.host));

/// Server-side DLNA casting orchestrator for the self-hosted Web gateway.
///
/// Discovers LAN renderers via SSDP, relays media through [LanCastProxy],
/// probes/transcodes embedded tracks and ASS/SSA subtitles via local FFmpeg,
/// and persists playback progress back to upstream or [ProgressStore].
class GatewayCastService {
  GatewayCastService({
    required ServerDirectory directory,
    required ProgressStore progress,
    required ResourceService resources,
    Future<List<DlnaDevice>> Function({Duration timeout})? discoverOverride,
    DlnaTransportGateway? transportOverride,
    Future<DesktopFfmpegCapabilities?> Function()? ffmpegDetectOverride,
  }) : _directory = directory,
       _progress = progress,
       _resources = resources,
       _discoverOverride = discoverOverride,
       _transport = transportOverride ?? createDlnaTransportGateway(),
       _ffmpegDetectOverride = ffmpegDetectOverride;

  final ServerDirectory _directory;
  final ProgressStore _progress;
  final ResourceService _resources;
  final Future<List<DlnaDevice>> Function({Duration timeout})? _discoverOverride;
  final DlnaTransportGateway _transport;
  final Future<DesktopFfmpegCapabilities?> Function()? _ffmpegDetectOverride;

  final _devicesByUdn = <String, DlnaDevice>{};
  DesktopFfmpegCapabilities? _ffmpegCaps;
  bool _ffmpegChecked = false;

  _ActiveGatewayCast? _active;
  Timer? _pollTimer;
  bool _polling = false;
  bool _closed = false;
  int _generation = 0;

  Future<DesktopFfmpegCapabilities?> _ensureFfmpeg() async {
    if (_ffmpegChecked) return _ffmpegCaps;
    _ffmpegChecked = true;
    try {
      _ffmpegCaps = _ffmpegDetectOverride != null
          ? await _ffmpegDetectOverride()
          : await detectDesktopFfmpeg();
    } catch (_) {
      _ffmpegCaps = null;
    }
    return _ffmpegCaps;
  }

  /// Scans the LAN for DLNA MediaRenderer devices and caches permitted LAN
  /// devices by UDN so subsequent control requests cannot spoof arbitrary URLs.
  Future<List<Map<String, Object?>>> discover({
    Duration timeout = const Duration(seconds: 3),
  }) async {
    if (_closed) throw const ApiError(503, 'server');
    final raw = _discoverOverride != null
        ? await _discoverOverride(timeout: timeout)
        : await discoverDlnaDevices(timeout: timeout);
    final filtered = raw.where(isPermittedLanDlnaDevice).toList();
    for (final device in filtered) {
      _devicesByUdn[device.udn] = device;
    }
    return [for (final d in filtered) encodePublicDevice(d)];
  }

  static Map<String, Object?> encodePublicDevice(DlnaDevice device) => {
    'udn': device.udn,
    'friendlyName': device.friendlyName,
    'host': device.host,
    'port': device.location.hasPort ? device.location.port : 80,
    'supportsVolume': device.supportsVolume,
    if (device.manufacturer != null && device.manufacturer!.isNotEmpty)
      'manufacturer': device.manufacturer,
    if (device.modelName != null && device.modelName!.isNotEmpty)
      'modelName': device.modelName,
  };

  Future<Map<String, Object?>> sessionSnapshot({required String owner}) async {
    final caps = await _ensureFfmpeg();
    return {
      'ffmpegAvailable': caps?.canTranscode == true,
      'session': _active == null ? null : _encodeSession(_active!, owner),
    };
  }

  Future<Map<String, Object?>> startSession({
    required String owner,
    required BoundServer server,
    required String itemId,
    required String deviceUdn,
    Duration startPosition = Duration.zero,
    String? seriesId,
  }) async {
    if (_closed) throw const ApiError(503, 'server');
    final device = _devicesByUdn[deviceUdn];
    if (device == null || !isPermittedLanDlnaDevice(device)) {
      throw const ApiError(404, 'notFound');
    }

    final gen = ++_generation;
    await _teardownActive(stopRemote: true);
    if (_closed || gen != _generation) throw const ApiError(503, 'server');

    final client = _directory.browser(server).client;
    final userId = server.userId;
    final item = await client.item(userId, itemId);
    final effectiveSeriesId = seriesId ?? item.seriesId;

    var episodes = <MediaItem>[];
    if (effectiveSeriesId != null && effectiveSeriesId.isNotEmpty) {
      try {
        episodes = await client.episodes(
          userId,
          effectiveSeriesId,
          seasonId: item.seasonId,
        );
      } catch (_) {}
    }

    final session = _ActiveGatewayCast(
      server: server,
      client: client,
      userId: userId,
      device: device,
      item: item,
      seriesId: effectiveSeriesId,
      episodes: episodes,
      position: startPosition > Duration.zero ? startPosition : Duration.zero,
      duration: item.runtime ?? Duration.zero,
    );
    _active = session;

    try {
      await _pushActiveToDevice(
        session,
        gen,
        startPosition: startPosition,
        reprobeTracks: true,
      );
      _startPolling();
      unawaited(_syncInitialVolume(session, gen));
      return {
        'ffmpegAvailable': _ffmpegCaps?.canTranscode == true,
        'session': _encodeSession(session, owner),
      };
    } catch (error) {
      await _teardownActive(stopRemote: false);
      _log.warning('cast_start_failed');
      if (error is ApiError) rethrow;
      throw const ApiError(502, 'network');
    }
  }

  Future<Map<String, Object?>> control({
    required String owner,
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
    if (_closed) throw const ApiError(503, 'server');
    final session = _active;
    if (session == null) throw const ApiError(404, 'notFound');

    final gen = _generation;
    switch (action) {
      case 'play':
        await _transport.play(session.device);
        session.transportState = DlnaTransportState.playing;
        session.error = null;
      case 'pause':
        await _transport.pause(session.device);
        session.transportState = DlnaTransportState.paused;
        session.error = null;
      case 'toggle':
        if (session.transportState == DlnaTransportState.playing ||
            session.transportState == DlnaTransportState.transitioning) {
          await _transport.pause(session.device);
          session.transportState = DlnaTransportState.paused;
        } else {
          await _transport.play(session.device);
          session.transportState = DlnaTransportState.playing;
        }
        session.error = null;
      case 'seek':
        if (positionMs == null || positionMs < 0) throw ApiError.invalid;
        final target = Duration(milliseconds: positionMs);
        if (session.transcodeSession != null) {
          await _pushActiveToDevice(
            session,
            gen,
            startPosition: target,
            reprobeTracks: false,
          );
        } else {
          await _transport.seek(session.device, target);
          session.position = target;
        }
        session.error = null;
      case 'volume':
        if (volume == null) throw ApiError.invalid;
        final clamped = volume.clamp(0, 100);
        if (session.volumeSupported) {
          await _transport.setVolume(session.device, clamped);
          session.volume = clamped;
        }
      case 'mute':
        if (muted == null) throw ApiError.invalid;
        if (session.volumeSupported) {
          await _transport.setMute(session.device, muted);
          session.muted = muted;
        }
      case 'switchDevice':
        if (deviceUdn == null) throw ApiError.invalid;
        final nextDevice = _devicesByUdn[deviceUdn];
        if (nextDevice == null || !isPermittedLanDlnaDevice(nextDevice)) {
          throw const ApiError(404, 'notFound');
        }
        if (nextDevice.udn != session.device.udn) {
          try {
            await _transport.stop(session.device);
          } catch (_) {}
          session.device = nextDevice;
          session.volumeSupported = nextDevice.supportsVolume;
          await _pushActiveToDevice(
            session,
            gen,
            startPosition: session.position,
            reprobeTracks: false,
          );
          unawaited(_syncInitialVolume(session, gen));
        }
      case 'selectEpisode':
        if (episodeId == null || episodeId.isEmpty) throw ApiError.invalid;
        final ep = await session.client.item(session.userId, episodeId);
        await _persistProgress(session, force: true);
        session.item = ep;
        session.position = Duration.zero;
        session.duration = ep.runtime ?? Duration.zero;
        session.selectedAudioIndex = null;
        session.selectedSubtitleIndex = null;
        session.audioTracks = const [];
        session.subtitles = const [];
        session.subtitleOrdinals = const {};
        await _pushActiveToDevice(
          session,
          gen,
          startPosition: Duration.zero,
          reprobeTracks: true,
        );
      case 'next':
      case 'previous':
        final idx = session.episodes.indexWhere((e) => e.id == session.item.id);
        final targetIdx = action == 'next' ? idx + 1 : idx - 1;
        if (idx < 0 || targetIdx < 0 || targetIdx >= session.episodes.length) {
          throw ApiError.invalid;
        }
        final ep = await session.client.item(
          session.userId,
          session.episodes[targetIdx].id,
        );
        await _persistProgress(session, force: true);
        session.item = ep;
        session.position = Duration.zero;
        session.duration = ep.runtime ?? Duration.zero;
        session.selectedAudioIndex = null;
        session.selectedSubtitleIndex = null;
        session.audioTracks = const [];
        session.subtitles = const [];
        session.subtitleOrdinals = const {};
        await _pushActiveToDevice(
          session,
          gen,
          startPosition: Duration.zero,
          reprobeTracks: true,
        );
      case 'selectAudio':
        if (audioStreamIndex == null) throw ApiError.invalid;
        session.selectedAudioIndex = audioStreamIndex;
        await _pushActiveToDevice(
          session,
          gen,
          startPosition: session.position,
          reprobeTracks: false,
        );
      case 'selectSubtitle':
        if (clearSubtitle || subtitleIndex == null) {
          session.selectedSubtitleIndex = null;
        } else if (subtitleIndex < 0 ||
            subtitleIndex >= session.subtitles.length) {
          throw ApiError.invalid;
        } else {
          session.selectedSubtitleIndex = subtitleIndex;
        }
        await _pushActiveToDevice(
          session,
          gen,
          startPosition: session.position,
          reprobeTracks: false,
        );
      default:
        throw ApiError.invalid;
    }

    return {
      'ffmpegAvailable': _ffmpegCaps?.canTranscode == true,
      'session': _active == null ? null : _encodeSession(_active!, owner),
    };
  }

  Future<void> stopSession() async {
    _generation += 1;
    await _teardownActive(stopRemote: true);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _generation += 1;
    await _teardownActive(stopRemote: true);
    _transport.close();
  }

  Future<void> _pushActiveToDevice(
    _ActiveGatewayCast session,
    int gen, {
    required Duration startPosition,
    required bool reprobeTracks,
  }) async {
    session.busy = true;
    session.error = null;
    try {
      // Tear down previous proxy / transcode / playback session cleanly.
      await _cleanupMediaResources(session);

      final client = session.client;
      final isMediaBrowser = client is MediaBrowserClient;
      final caps = await _ensureFfmpeg();

      final PlaybackSource source;
      if (isMediaBrowser && session.selectedAudioIndex != null) {
        source =
            await client.castPlaybackSource(
              session.userId,
              session.item.id,
              audioStreamIndex: session.selectedAudioIndex,
              startPosition: startPosition,
            ) ??
            await client.playbackSource(
              session.userId,
              session.item.id,
              startPosition:
                  startPosition > Duration.zero ? startPosition : null,
            );
      } else {
        source = await client.playbackSource(
          session.userId,
          session.item.id,
          startPosition: startPosition > Duration.zero ? startPosition : null,
        );
      }
      if (_closed || gen != _generation) {
        await _safeStopUpstream(client, source.session);
        return;
      }
      session.playbackSession = source.session;

      if (reprobeTracks) {
        var audioTracks = List<PlaybackAudioTrack>.from(source.audioTracks);
        var subtitles = List<SubtitleSource>.from(source.subtitles);
        var subtitleOrdinals = <int, int>{};

        // Probe container tracks via ffprobe when FFmpeg is available and
        // server didn't provide embedded tracks (WebDAV / OpenList / fnOS / UGREEN).
        if (caps != null && caps.canProbe && audioTracks.isEmpty) {
          final probed = await probeDesktopMedia(
            ffprobePath: caps.ffprobePath!,
            inputUrlOrPath: source.url,
            headers: source.headers,
          );
          if (probed != null) {
            if (probed.audioTracks.isNotEmpty) {
              audioTracks = probed.audioTracks;
            }
            if (probed.subtitles.isNotEmpty) {
              subtitles = [...subtitles, ...probed.subtitles];
              subtitleOrdinals = probed.subtitleOrdinals;
            }
            if (session.duration <= Duration.zero &&
                probed.duration != null &&
                probed.duration! > Duration.zero) {
              session.duration = probed.duration!;
            }
          }
        }
        session.audioTracks = audioTracks;
        session.defaultAudioIndex =
            source.activeAudioStreamIndex ??
            (audioTracks.isNotEmpty ? audioTracks.first.index : null);
        session.selectedAudioIndex = session.defaultAudioIndex;
        session.subtitles = subtitles;
        session.subtitleOrdinals = subtitleOrdinals;
      }

      final activeSub = session.activeSubtitle;
      final needsLocalTranscode = _shouldUseLocalTranscode(
        session: session,
        caps: caps,
        isMediaBrowser: isMediaBrowser,
        activeSub: activeSub,
      );

      final LanCastMediaTarget target;
      if (needsLocalTranscode && caps != null && caps.canTranscode) {
        final subOrdinal = activeSub?.index == null
            ? null
            : session.subtitleOrdinals[activeSub!.index!];
        final transcode = await startDesktopCastTranscode(
          capabilities: caps,
          inputUrlOrPath: source.url,
          headers: source.headers,
          audioStreamIndex: session.selectedAudioIndex,
          subtitle: activeSub,
          subtitleOrdinal: subOrdinal,
          startPosition: startPosition,
        );
        if (_closed || gen != _generation) {
          await transcode.close();
          return;
        }
        session.transcodeSession = transcode;
        session.localTranscodeLabel = transcode.videoEncoder;
        target = await resolveLanCastTarget(
          targetDeviceHost: session.device.host,
          sourceUrl: source.url,
          headers: const {},
          filenameHint: session.item.name,
          localHlsDirectoryPath: transcode.hlsDirectoryPath,
          localHlsPlaylistName: transcode.playlistFileName,
        );
      } else {
        session.localTranscodeLabel = null;
        final subtitleUrl =
            activeSub != null &&
                activeSub.embedded != true &&
                activeSub.url.isNotEmpty
            ? activeSub.url
            : null;
        target = await resolveLanCastTarget(
          targetDeviceHost: session.device.host,
          sourceUrl: source.url,
          headers: source.headers,
          filenameHint: session.item.name,
          subtitleUrl: subtitleUrl,
        );
      }

      if (_closed || gen != _generation) {
        await target.close?.call();
        return;
      }
      session.mediaTarget = target;
      session.routeMode = target.routeMode;
      session.localRelayIp = target.localHostIp;
      session.mediaHost = Uri.tryParse(source.url)?.host;

      final metadata = DlnaMetadata(
        title: session.item.displayTitle,
        mimeType: target.mimeType,
        subtitleUrl: target.subtitleUri?.toString(),
        subtitleMimeType: target.subtitleUri == null
            ? null
            : inferDlnaSubtitleMimeType(target.subtitleUri!.path),
        duration: session.duration > Duration.zero ? session.duration : null,
      );

      await _transport.setAvTransportUri(
        session.device,
        target.mediaUri,
        metadata: metadata,
      );
      await _transport.play(session.device);

      if (startPosition > Duration.zero && session.transcodeSession == null) {
        try {
          await Future<void>.delayed(const Duration(milliseconds: 350));
          await _transport.seek(session.device, startPosition);
        } catch (_) {}
      }

      session.position = startPosition;
      session.transportState = DlnaTransportState.playing;
      session.hasSeenPlaying = false;
      session.startedAt = DateTime.now();
    } finally {
      session.busy = false;
    }
  }

  bool _shouldUseLocalTranscode({
    required _ActiveGatewayCast session,
    required DesktopFfmpegCapabilities? caps,
    required bool isMediaBrowser,
    required SubtitleSource? activeSub,
  }) {
    if (caps == null || !caps.canTranscode) return false;
    if (activeSub != null) {
      if (activeSub.embedded == true) return true;
      final lower = '${activeSub.codec ?? ''} ${activeSub.url}'.toLowerCase();
      if (lower.contains('ass') || lower.contains('ssa')) return true;
    }
    if (!isMediaBrowser &&
        session.selectedAudioIndex != null &&
        session.defaultAudioIndex != null &&
        session.selectedAudioIndex != session.defaultAudioIndex) {
      return true;
    }
    return false;
  }

  Future<void> _syncInitialVolume(_ActiveGatewayCast session, int gen) async {
    if (!session.volumeSupported) return;
    try {
      final vol = await _transport.getVolume(session.device);
      final muted = await _transport.getMute(session.device);
      if (_closed || gen != _generation || _active != session) return;
      session.volume = vol.clamp(0, 100);
      session.muted = muted;
    } catch (_) {
      if (_active == session) session.volumeSupported = false;
    }
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => unawaited(_pollOnce()),
    );
  }

  Future<void> _pollOnce() async {
    if (_closed || _polling) return;
    final session = _active;
    if (session == null || session.busy) return;
    _polling = true;
    final gen = _generation;
    try {
      final state = await _transport.getTransportInfo(session.device);
      final posInfo = await _transport.getPositionInfo(session.device);
      if (_closed || gen != _generation || _active != session) return;

      final offset = session.transcodeSession?.startOffset ?? Duration.zero;
      final effectivePos = posInfo.position + offset;
      session.transportState = state;
      if (effectivePos > Duration.zero || state == DlnaTransportState.playing) {
        session.position = effectivePos;
      }
      if (posInfo.duration > Duration.zero &&
          session.transcodeSession == null) {
        session.duration = posInfo.duration;
      }
      if (state == DlnaTransportState.playing) {
        session.hasSeenPlaying = true;
      }

      // Periodically persist playback progress every ~10 seconds.
      final now = DateTime.now();
      if (session.hasSeenPlaying &&
          now.difference(session.lastProgressSavedAt) >=
              const Duration(seconds: 10)) {
        await _persistProgress(session, force: false);
      }

      // Detect natural end-of-playback -> advance to next episode or stop.
      final elapsedSinceStart = now.difference(session.startedAt);
      if (session.hasSeenPlaying &&
          elapsedSinceStart > const Duration(seconds: 5) &&
          (state == DlnaTransportState.stopped ||
              state == DlnaTransportState.noMedia)) {
        final nearEnd =
            session.duration > Duration.zero &&
            session.position >=
                session.duration - const Duration(seconds: 15);
        await _persistProgress(session, force: true, completed: nearEnd);
        final idx = session.episodes.indexWhere((e) => e.id == session.item.id);
        if (nearEnd && idx >= 0 && idx + 1 < session.episodes.length) {
          final nextEp = await session.client.item(
            session.userId,
            session.episodes[idx + 1].id,
          );
          if (_closed || gen != _generation || _active != session) return;
          session.item = nextEp;
          session.position = Duration.zero;
          session.duration = nextEp.runtime ?? Duration.zero;
          session.selectedAudioIndex = null;
          session.selectedSubtitleIndex = null;
          session.audioTracks = const [];
          session.subtitles = const [];
          session.subtitleOrdinals = const {};
          await _pushActiveToDevice(
            session,
            gen,
            startPosition: Duration.zero,
            reprobeTracks: true,
          );
        } else {
          await _teardownActive(stopRemote: false);
        }
      }
    } catch (_) {
      // Transient DLNA poll failures should not immediately tear down casting.
    } finally {
      _polling = false;
    }
  }

  Future<void> _persistProgress(
    _ActiveGatewayCast session, {
    required bool force,
    bool completed = false,
  }) async {
    if (!force && session.position <= Duration.zero) return;
    session.lastProgressSavedAt = DateTime.now();
    try {
      if (session.server.profile.type == MediaServerType.jellyfin ||
          session.server.profile.type == MediaServerType.emby ||
          session.server.profile.type == MediaServerType.fnmovie) {
        await session.client.updatePlaybackPosition(
          session.userId,
          session.item.id,
          position: completed ? Duration.zero : session.position,
          played: completed ? true : null,
          session: session.playbackSession,
        );
      } else {
        await _progress.save(
          session.server,
          session.item.id,
          ProgressEntry(
            completed ? Duration.zero : session.position,
            completed,
            DateTime.now().toUtc(),
          ),
        );
      }
    } catch (_) {}
  }

  Future<void> _cleanupMediaResources(_ActiveGatewayCast session) async {
    final target = session.mediaTarget;
    session.mediaTarget = null;
    if (target != null) {
      try {
        await target.close?.call();
      } catch (_) {}
    }
    final transcode = session.transcodeSession;
    session.transcodeSession = null;
    if (transcode != null) {
      try {
        await transcode.close();
      } catch (_) {}
    }
    final playback = session.playbackSession;
    session.playbackSession = null;
    if (playback != null) {
      await _safeStopUpstream(session.client, playback);
    }
  }

  Future<void> _safeStopUpstream(
    MediaServerClient client,
    PlaybackSession? session,
  ) async {
    if (session == null) return;
    try {
      await client.stopTranscoding(session);
    } catch (_) {}
  }

  Future<void> _teardownActive({required bool stopRemote}) async {
    _pollTimer?.cancel();
    _pollTimer = null;
    final session = _active;
    _active = null;
    if (session == null) return;
    await _persistProgress(session, force: true);
    if (stopRemote) {
      try {
        await _transport.stop(session.device);
      } catch (_) {}
    }
    await _cleanupMediaResources(session);
  }

  Map<String, Object?> _encodeSession(
    _ActiveGatewayCast session,
    String owner,
  ) {
    String? registerArtwork(MediaImageResource image) =>
        _resources.registerImage(
          owner: owner,
          profile: session.server.profile,
          image: image,
        );

    final encodedItem = GatewayCodec.encodeItem(
      session.item,
      artworkUrl: registerArtwork,
    );
    final posterUrl = session.item.poster == null
        ? null
        : registerArtwork(session.item.poster!);

    return {
      'device': encodePublicDevice(session.device),
      'item': encodedItem,
      'serverId': session.server.id,
      'serverName': session.server.profile.name,
      'serverType': session.server.profile.type.name,
      'seriesId': session.seriesId,
      'episodes': [
        for (final ep in session.episodes)
          GatewayCodec.encodeItem(ep, artworkUrl: registerArtwork),
      ],
      'audioTracks': [
        for (final track in session.audioTracks)
          {
            'index': track.index,
            if (track.title != null) 'title': track.title,
            if (track.language != null) 'language': track.language,
          },
      ],
      'defaultAudioIndex': session.defaultAudioIndex,
      'selectedAudioIndex': session.selectedAudioIndex,
      'subtitles': [
        for (final sub in session.subtitles)
          {
            if (sub.title != null) 'title': sub.title,
            if (sub.language != null) 'language': sub.language,
            if (sub.codec != null) 'codec': sub.codec,
            if (sub.index != null) 'index': sub.index,
            if (sub.embedded != null) 'embedded': sub.embedded,
          },
      ],
      'selectedSubtitleIndex': session.selectedSubtitleIndex,
      'routeMode': session.routeMode.name,
      'localRelayIp': session.localRelayIp,
      'mediaHost': session.mediaHost,
      'localTranscodeLabel': session.localTranscodeLabel,
      'transportState': session.transportState.name,
      'positionMs': session.position.inMilliseconds,
      'durationMs': session.duration.inMilliseconds,
      'volume': session.volume,
      'muted': session.muted,
      'volumeSupported': session.volumeSupported,
      'posterUrl': posterUrl,
      'busy': session.busy,
      'error': session.error,
    };
  }
}

final class _ActiveGatewayCast {
  _ActiveGatewayCast({
    required this.server,
    required this.client,
    required this.userId,
    required this.device,
    required this.item,
    required this.seriesId,
    required this.episodes,
    required this.position,
    required this.duration,
  }) : volumeSupported = device.supportsVolume,
       startedAt = DateTime.now(),
       lastProgressSavedAt = DateTime.now();

  final BoundServer server;
  final MediaServerClient client;
  final String userId;
  DlnaDevice device;
  MediaItem item;
  final String? seriesId;
  List<MediaItem> episodes;
  List<PlaybackAudioTrack> audioTracks = const [];
  int? defaultAudioIndex;
  int? selectedAudioIndex;
  List<SubtitleSource> subtitles = const [];
  Map<int, int> subtitleOrdinals = const {};
  int? selectedSubtitleIndex;
  LanCastRouteMode routeMode = LanCastRouteMode.direct;
  String? localRelayIp;
  String? mediaHost;
  String? localTranscodeLabel;
  DlnaTransportState transportState = DlnaTransportState.transitioning;
  Duration position;
  Duration duration;
  int volume = 50;
  bool muted = false;
  bool volumeSupported;
  bool busy = false;
  String? error;
  bool hasSeenPlaying = false;
  DateTime startedAt;
  DateTime lastProgressSavedAt;

  PlaybackSession? playbackSession;
  LanCastMediaTarget? mediaTarget;
  DesktopTranscodeSession? transcodeSession;

  SubtitleSource? get activeSubtitle {
    final idx = selectedSubtitleIndex;
    if (idx == null || idx < 0 || idx >= subtitles.length) return null;
    return subtitles[idx];
  }
}
