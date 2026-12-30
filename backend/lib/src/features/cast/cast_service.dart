import 'dart:async';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:sakuga_media/data/cast/cast_diagnostics.dart';
import 'package:sakuga_media/data/cast/cast_playback.dart';
import 'package:sakuga_media/data/cast/cast_tracks.dart';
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
    bool autoNext = true,
    bool allowTranscode = true,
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

    if (_closed || gen != _generation) throw const ApiError(503, 'server');
    final session = _ActiveGatewayCast(
      autoNext: autoNext,
      allowTranscode: allowTranscode,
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
      if (_closed || gen != _generation || _active != session)
        throw const ApiError(503, 'server');
      _startPolling();
      if (!session.monitor.detached)
        unawaited(_syncInitialVolume(session, gen));
      return {
        'ffmpegAvailable': _ffmpegCaps?.canTranscode == true,
        'session': _encodeSession(session, owner),
      };
    } catch (error) {
      if (_active == session) await _teardownActive(stopRemote: false);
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
    if (session.busy ||
        (session.monitor.phase.blocked &&
            action != 'retry' &&
            action != 'compatible' &&
            action != 'switchDevice')) {
      throw const ApiError(409, 'invalid');
    }
    switch (action) {
      case 'retry':
      case 'compatible':
        if (session.monitor.phase != CastSessionPhase.failed ||
            (action == 'compatible' &&
                (!session.allowTranscode || _ffmpegCaps?.canTranscode != true)))
          throw ApiError.invalid;
        await _pushActiveToDevice(
          session,
          gen,
          startPosition: session.monitor.confirmed,
          reprobeTracks: session.audioTracks.isEmpty,
          initial: action == 'compatible'
              ? CastRoute.compatible
              : CastRoute.original,
        );
        _startPolling();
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
        final target = Duration(
          milliseconds: session.duration > Duration.zero
              ? positionMs.clamp(0, session.duration.inMilliseconds)
              : positionMs,
        );
        session.monitor.seek(target, DateTime.now());
        if (session.transcodeSession != null) {
          await _pushActiveToDevice(
            session,
            gen,
            startPosition: target,
            initial: session.monitor.route,
            reprobeTracks: false,
          );
        } else {
          session.position = target;
          try {
            await _transport.seek(session.device, target);
          } catch (_) {}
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
          if (!session.monitor.detached) {
            try {
              await _transport.stop(session.device);
            } catch (_) {}
          }
          if (_closed || gen != _generation || _active != session)
            return {'session': null};
          session.device = nextDevice;
          session.volumeSupported = nextDevice.supportsVolume;
          await _pushActiveToDevice(
            session,
            gen,
            startPosition: session.monitor.confirmed,
            reprobeTracks: false,
          );
          unawaited(_syncInitialVolume(session, gen));
        }
      case 'selectEpisode':
        if (episodeId == null || episodeId.isEmpty) throw ApiError.invalid;
        await _switchEpisode(session, gen, episodeId);
      case 'next':
      case 'previous':
        final episode = session.episodes.adjacentEpisode(
          session.item.id,
          previous: action == 'previous',
        );
        if (episode == null) throw ApiError.invalid;
        await _switchEpisode(session, gen, episode.id);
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

  Future<void> _switchEpisode(
    _ActiveGatewayCast session,
    int gen,
    String id, {
    bool completed = false,
  }) async {
    final previous = session.item;
    bool stale() =>
        _closed ||
        gen != _generation ||
        _active != session ||
        session.item != previous;
    // An unavailable next episode must not lose the current completion.
    // Manual switches only finalize after the requested item resolves.
    if (completed) {
      await _persistProgress(session, force: true, completed: true);
      if (stale()) return;
    }
    final episode = await session.client.item(session.userId, id);
    if (stale()) return;
    if (!completed) {
      await _persistProgress(session, force: true);
      if (stale()) return;
    }
    session.finalized = false;
    session.monitor = CastSession(Duration.zero, DateTime.now());
    session.item = episode;
    session.position = Duration.zero;
    session.duration = episode.runtime ?? Duration.zero;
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
    CastRoute initial = CastRoute.original,
    bool recovering = false,
  }) async {
    final monitor = session.monitor;
    bool stale() =>
        _closed ||
        gen != _generation ||
        _active != session ||
        session.monitor != monitor;
    session.busy = true;
    session.error = null;
    if (!recovering) {
      monitor.prepare(DateTime.now(), switching: session.mediaTarget != null);
    }
    try {
      await monitor.push(
        initial: initial,
        allowTranscode: session.allowTranscode,
        stale: stale,
        send: (route) =>
            _sendRoute(session, gen, startPosition, reprobeTracks, route),
      );
    } catch (_) {
      if (!stale()) {
        if (monitor.phase != CastSessionPhase.failed)
          monitor.fail(CastFailure.incompatible);
        await _failSession(session);
      }
    } finally {
      session.busy = false;
    }
  }

  Future<void> _failSession(_ActiveGatewayCast session) async {
    session.lastDiagnostics = session.diagnostics;
    session.position = session.monitor.confirmed;
    session.busy = true;
    try {
      await _persistProgress(session, force: true);
      await _cleanupMediaResources(session);
    } finally {
      session.busy = false;
    }
  }

  Future<void> _sendRoute(
    _ActiveGatewayCast session,
    int gen,
    Duration startPosition,
    bool reprobeTracks,
    CastRoute route,
  ) async {
    session.lastDiagnostics = null;
    // Tear down previous proxy / transcode / playback session cleanly.
    await _cleanupMediaResources(session);

    final client = session.client;
    final isMediaBrowser = client is MediaBrowserClient;
    final caps = await _ensureFfmpeg();
    if (_closed || gen != _generation || _active != session) return;
    final forced = route.needsFfmpeg;
    if (forced && (!session.allowTranscode || caps?.canTranscode != true))
      throw StateError('FFmpeg unavailable');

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
            startPosition: startPosition > Duration.zero ? startPosition : null,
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
    session.upstream = source.playMethod == PlayMethod.transcode;
    if (reprobeTracks || isMediaBrowser) session.facts = source.facts;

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
          session.facts = probed.facts;
          if (probed.audioTracks.isNotEmpty) {
            audioTracks = probed.audioTracks;
          }
          if (probed.subtitles.isNotEmpty) {
            subtitles = mergeCastSubtitles(subtitles, probed.subtitles);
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
      session.defaultAudioIndex = defaultCastAudioIndex(
        audioTracks,
        source.activeAudioStreamIndex,
      );
      session.selectedAudioIndex = session.defaultAudioIndex;
      session.subtitles = subtitles;
      session.subtitleOrdinals = subtitleOrdinals;
    }

    final activeSub = session.activeSubtitle;
    final mode = castTranscodeMode(
      gateway: true,
      mediaBrowser: isMediaBrowser,
      selectedAudio: session.selectedAudioIndex,
      defaultAudio: session.defaultAudioIndex,
      subtitle: activeSub,
      subtitles: session.subtitles,
    );

    final LanCastMediaTarget target;
    if ((forced || mode != CastTranscodeMode.direct) &&
        session.allowTranscode &&
        caps != null &&
        caps.canTranscode) {
      final subOrdinal = activeSub?.index == null
          ? null
          : session.subtitleOrdinals[activeSub!.index!];
      final transcode = await startDesktopCastTranscode(
        capabilities: caps,
        forceVideo: route.encodeVideo,
        lowBitrate: route == CastRoute.lowBitrate,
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
        forceRelay: route == CastRoute.relay,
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

    session.monitor.connecting(
      target.mediaUri,
      CastRoute.resolved(target, session.transcodeSession?.videoEncoder, route),
      DateTime.now(),
    );
    await _transport.setAvTransportUri(
      session.device,
      target.mediaUri,
      metadata: metadata,
    );
    if (_closed || gen != _generation || _active != session) return;
    await _transport.play(session.device);
    if (_closed || gen != _generation || _active != session) return;
    session.position = startPosition;
    session.transportState = DlnaTransportState.transitioning;
    session.monitor.pushed(
      DateTime.now(),
      startPosition,
      transcoding: session.transcodeSession != null,
    );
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
    if (session == null || session.busy || !session.monitor.due(DateTime.now()))
      return;
    _polling = true;
    final gen = _generation;
    final monitor = session.monitor;
    bool stale() =>
        _closed ||
        gen != _generation ||
        _active != session ||
        session.monitor != monitor;
    try {
      final action = await monitor.poll(
        transport: _transport,
        device: session.device,
        stale: stale,
        saveInterval: CastPlaybackPolicy.gateway.saveInterval,
        duration: session.duration,
        offset: session.transcodeSession?.startOffset,
        target: session.mediaTarget,
        update: (duration, state) {
          session.duration = duration;
          session.transportState = state;
          session.position = monitor.display;
        },
      );
      if (stale() || session.busy) return;
      switch (action) {
        case CastPollAction.none || CastPollAction.seek:
          break;
        case CastPollAction.saveProgress:
          await _persistProgress(session, force: false);
        case CastPollAction.stopped:
          await _teardownActive(stopRemote: false);
        case CastPollAction.completed:
          final next = session.autoNext
              ? session.episodes.adjacentEpisode(session.item.id)
              : null;
          if (next == null) {
            await _teardownActive(stopRemote: false, completed: true);
          } else {
            try {
              await _switchEpisode(session, gen, next.id, completed: true);
            } catch (_) {
              if (!stale())
                await _teardownActive(stopRemote: false, completed: true);
            }
          }
        case CastPollAction.failed:
          await _failSession(session);
        case CastPollAction.rediscover:
          try {
            await discover(timeout: const Duration(seconds: 2));
            if (!stale())
              session.device =
                  _devicesByUdn[session.device.udn] ?? session.device;
          } catch (_) {}
        case CastPollAction.fallback:
          final route = monitor.fallback(
            DateTime.now(),
            allowTranscode:
                session.allowTranscode && _ffmpegCaps?.canTranscode == true,
          );
          if (route == null) {
            monitor.fail(CastFailure.startup);
            await _failSession(session);
          } else {
            await _pushActiveToDevice(
              session,
              gen,
              startPosition: monitor.display,
              reprobeTracks: false,
              initial: route,
              recovering: true,
            );
          }
      }
    } finally {
      _polling = false;
    }
  }

  Future<void> _persistProgress(
    _ActiveGatewayCast session, {
    required bool force,
    bool completed = false,
  }) async {
    if (session.finalized ||
        !session.monitor.hasPlayed ||
        (!force && session.monitor.confirmed <= Duration.zero)) {
      return;
    }
    if (completed) session.finalized = true;
    try {
      if (session.server.profile.type == MediaServerType.jellyfin ||
          session.server.profile.type == MediaServerType.emby ||
          session.server.profile.type == MediaServerType.fnmovie) {
        await session.client.updatePlaybackPosition(
          session.userId,
          session.item.id,
          position: completed ? Duration.zero : session.monitor.confirmed,
          played: completed ? true : null,
          session: session.playbackSession,
        );
      } else {
        await _progress.save(
          session.server,
          session.item.id,
          ProgressEntry(
            completed ? Duration.zero : session.monitor.confirmed,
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

  Future<void> _teardownActive({
    required bool stopRemote,
    bool completed = false,
  }) async {
    _pollTimer?.cancel();
    _pollTimer = null;
    final session = _active;
    _active = null;
    if (session == null) return;
    await _persistProgress(session, force: true, completed: completed);
    if (stopRemote &&
        !session.monitor.detached &&
        session.monitor.phase != CastSessionPhase.ended) {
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
      'diagnostics': session.diagnostics.toJson(),
      'localTranscodeLabel': session.localTranscodeLabel,
      'canTranscode':
          session.allowTranscode && _ffmpegCaps?.canTranscode == true,
      'phase': session.monitor.phase.name,
      'failure': session.monitor.failure?.name,
      'confirmedMs': session.monitor.confirmed.inMilliseconds,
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
    required this.autoNext,
    required this.allowTranscode,
    required this.position,
    required this.duration,
  }) : volumeSupported = device.supportsVolume;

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
  CastDiagnostics? lastDiagnostics;
  CastDiagnostics get diagnostics =>
      lastDiagnostics ??
      CastDiagnostics.snapshot(
        input: facts,
        audioIndex: selectedAudioIndex,
        transcode: transcodeSession,
        upstream: upstream,
        externalSubtitle: mediaTarget?.subtitleUri != null,
        attempts: monitor.attempts,
      );
  StreamFacts facts = const StreamFacts();
  bool upstream = false;
  String? localTranscodeLabel;
  DlnaTransportState transportState = DlnaTransportState.transitioning;
  Duration position;
  Duration duration;
  int volume = 50;
  bool muted = false;
  bool volumeSupported;
  bool finalized = false;
  bool busy = false;
  String? error;
  final bool autoNext, allowTranscode;
  late CastSession monitor = CastSession(position, DateTime.now());

  PlaybackSession? playbackSession;
  LanCastMediaTarget? mediaTarget;
  DesktopTranscodeSession? transcodeSession;

  SubtitleSource? get activeSubtitle =>
      selectedCastSubtitle(subtitles, selectedSubtitleIndex);
}
