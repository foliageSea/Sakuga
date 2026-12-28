part of 'cast_controller.dart';

mixin _CastControllerWeb on _CastControllerBase {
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
}
