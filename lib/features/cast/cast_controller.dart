import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sakuga_media/data/cast/cast_diagnostics.dart';
import 'package:sakuga_media/data/cast/cast_playback.dart';
import 'package:sakuga_media/data/cast/cast_tracks.dart';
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
import 'cast_platform.dart';
import 'desktop_ffmpeg_models.dart';
import 'desktop_ffmpeg_service_stub.dart'
    if (dart.library.io) 'desktop_ffmpeg_service_io.dart'
    as desktop_ffmpeg;
import 'lan_cast_proxy_stub.dart' show LanCastRouteMode;
import 'lan_cast_proxy_stub.dart'
    if (dart.library.io) 'lan_cast_proxy.dart'
    as lan_cast;

export 'package:sakuga_media/data/cast/cast_session.dart'
    show CastSessionPhase, CastFailure;
export 'package:sakuga_media/data/cast/cast_tracks.dart'
    show
        applyJellyfinEmbyAudioTrack,
        normalizeDlnaSubtitleUrl,
        pickDefaultCastSubtitleIndex;

export 'lan_cast_proxy_stub.dart'
    show DlnaTransportGateway, LanCastMediaTarget, LanCastRouteMode;

part 'cast_state.dart';
part 'cast_controller_web.dart';
part 'cast_controller_transport.dart';
part 'cast_controller_source.dart';

const _pollInterval = Duration(milliseconds: 1500);

abstract class _CastControllerBase extends Notifier<CastState> {
  Timer? _pollTimer;
  StreamSubscription<CastNotificationAction>? _notificationSub;
  _ActiveCastResources? _resources;
  CastSession _monitor = CastSession(Duration.zero, DateTime.now());
  bool _pollingInFlight = false;
  int _generation = 0;
  int _pushRevision = 0;

  Future<void> _endSessionFromRemote({required bool forcePlayed});
  Future<void> nextEpisode();
  void _setSessionError(String message);
}

class CastController extends _CastControllerBase
    with
        _CastControllerWeb,
        _CastControllerTransport,
        _CastControllerSource {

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
    bool compatible = false,
  }) async {
    if (!isDlnaCastSupported) return false;
    if (kIsWeb) {
      final rev = ++_webRevision;
      final server = ref.read(activeServerProvider);
      if (server == null) return false;
      _webPending++;
      try {
        final data = await ref
            .read(gatewayCastClientProvider)
            .startSession(
              serverId: server.id,
              itemId: itemId,
              deviceUdn: device.udn,
              autoNext: ref.read(settingsProvider).autoPlayNextEpisode,
              allowTranscode: ref
                  .read(settingsProvider)
                  .castLocalTranscodeEnabled,
              startPosition: startPosition,
            );
        if (!ref.mounted || rev != _webRevision) return false;
        _applyWebSession(data);
        return data != null && data.phase != CastSessionPhase.failed;
      } catch (error) {
        if (!ref.mounted || rev != _webRevision) return false;
        state = state.copyWith(scanError: error.toString());
        return false;
      } finally {
        _webPending--;
      }
    }
    final gen = ++_generation;
    _pollTimer?.cancel();
    _queuedSeek = null;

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
      final defaultAudioIndex = defaultCastAudioIndex(
        audioTracks,
        resolved.playbackSource?.activeAudioStreamIndex,
      );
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
          : pickDefaultCastSubtitleIndex(subtitles);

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
          confirmed: initialPos,
          phase: CastSessionPhase.preparing,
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

      _monitor = CastSession(initialPos, DateTime.now());
      _resources = _ActiveCastResources(
        facts: resolved.facts,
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
        initial: compatible ? CastRoute.compatible : CastRoute.original,
        generation: gen,
      );
      if (!ref.mounted || gen != _generation) return false;

      if (_monitor.phase == CastSessionPhase.failed) return false;
      // Read initial device volume/mute best-effort.
      unawaited(_syncInitialVolume(device, gen));

      _seekRunning = false;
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
    if (current == null || current.device.udn == newDevice.udn || current.busy) {
      return;
    }
    if (kIsWeb) {
      await _webControl(action: 'switchDevice', deviceUdn: newDevice.udn);
      return;
    }
    await startCast(
      device: newDevice,
      itemId: current.item.id,
      startPosition: current.confirmed ?? current.position,
      episodesHint: current.episodes,
      preferredAudioIndex: current.selectedAudioIndex,
      preferredSubtitleIndex: current.selectedSubtitleIndex,
    );
  }

  Future<void> retryCast({bool compatible = false}) async {
    final current = state.session;
    if (current == null ||
        current.busy ||
        current.phase != CastSessionPhase.failed) {
      return;
    }
    if (kIsWeb) {
      await _webControl(action: compatible ? 'compatible' : 'retry');
      return;
    }
    await startCast(
      device: current.device,
      itemId: current.item.id,
      startPosition: current.confirmed ?? current.position,
      episodesHint: current.episodes,
      preferredAudioIndex: current.selectedAudioIndex,
      preferredSubtitleIndex: current.selectedSubtitleIndex,
      compatible: compatible,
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
    if (state.session?.blocked == true) return;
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
    if (state.session?.blocked == true) return;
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

  bool _seekRunning = false;
  Duration? _queuedSeek;

  Future<void> seek(Duration position) async {
    final current = state.session;
    if (current == null || current.blocked) return;
    _queuedSeek = position;
    if (_seekRunning) return;
    final gen = _generation;
    _seekRunning = true;
    try {
      while (ref.mounted && gen == _generation && _queuedSeek != null) {
        final latest = _queuedSeek!;
        _queuedSeek = null;
        await _sendSeek(latest);
      }
    } finally {
      if (gen == _generation) _seekRunning = false;
    }
  }

  Future<void> _sendSeek(Duration position) async {
    if (state.session?.blocked == true) return;
    final current = state.session;
    if (current == null) return;
    final clamped = position < Duration.zero
        ? Duration.zero
        : (current.duration > Duration.zero && position > current.duration)
        ? current.duration
        : position;
    if (kIsWeb) {
      state = state.copyWith(
        session: current.copyWith(
          position: clamped,
          phase: CastSessionPhase.seeking,
        ),
      );
      await _webControl(action: 'seek', positionMs: clamped.inMilliseconds);
      return;
    }
    final res = _resources;
    _monitor.seek(clamped, DateTime.now());
    if (res != null && res.isLocalTranscoding) {
      final gen = _generation;
      state = state.copyWith(
        session: current.copyWith(position: clamped, busy: true, error: null),
      );
      try {
        await _pushCurrentToDevice(
          device: current.device,
          seekTo: clamped,
          initial: _monitor.route,
          generation: gen,
          stopBeforePush: true,
        );
      } catch (error) {
        _setSessionError(error.toString());
      }
      return;
    }
    state = state.copyWith(
      session: current.copyWith(
        position: clamped,
        phase: CastSessionPhase.seeking,
        error: null,
      ),
    );
    try {
      await ref
          .read(dlnaTransportGatewayProvider)
          .seek(current.device, clamped);
    } catch (_) {
      // The monitor retries and verifies the receiver position.
    }
  }

  Future<void> seekBy(Duration delta) async {
    final current = state.session;
    if (current == null) return;
    await seek(current.position + delta);
  }

  Future<void> setVolume(int volume) async {
    if (state.session?.blocked == true) return;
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
    if (state.session?.blocked == true) return;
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

  @override
  Future<void> nextEpisode() async {
    final current = state.session;
    final episode = current?.nextEpisode;
    if (episode != null) await selectEpisode(episode);
  }

  Future<void> previousEpisode() async {
    final current = state.session;
    final episode = current?.previousEpisode;
    if (episode != null) await selectEpisode(episode);
  }

  /// Switches audio track and re-pushes the stream from the current position.
  Future<void> selectAudioTrack(int streamIndex) async {
    if (state.session?.blocked == true) return;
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
    if (state.session?.blocked == true) return;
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
    _queuedSeek = null;
    if (kIsWeb) {
      _webRevision++;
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
    _pollTimer?.cancel();
    _pollTimer = null;
    await _persistProgress(finalStop: true);
    await _cleanupResources(stopRemote: true);
    if (!ref.mounted) return;
    state = state.copyWith(session: null);
  }

  /// Tears down the active session after the DLNA receiver stops playback or
  /// disconnects on its own.
  @override
  Future<void> _endSessionFromRemote({required bool forcePlayed}) async {
    _generation++;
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
    final resume = (
      itemId: current.item.id,
      position: current.confirmed ?? current.position,
    );
    await stopCast();
    return resume;
  }

  @visibleForTesting
  Future<void> pollOnceForTest() => _pollOnce();
}
