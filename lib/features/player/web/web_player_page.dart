import 'dart:async';

import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:web/web.dart' as web;

import '../../../core/settings/settings.dart';
import '../../../data/gateway/gateway_api.dart';
import '../../../data/gateway/gateway_client.dart';
import '../../../data/media_server/media_models.dart';
import '../../../data/media_server/playback_models.dart';
import '../../../data/media_server/server_profile.dart';
import '../../../shared/localization.dart';
import '../../../shared/responsive_button.dart';
import '../../../shared/widgets.dart';
import '../../cast/cast_controller.dart';
import '../../cast/cast_device_sheet.dart';
import '../../cast/cast_platform.dart';
import '../../detail/detail_providers.dart';
import '../../home/home_providers.dart';
import '../../library/library_providers.dart';
import '../controls/player_button_style.dart';
import '../controls/player_controls.dart';
import '../controls/player_display_mode.dart';
import '../controls/player_quality.dart';
import '../controls/player_stats.dart';
import '../controls/player_style.dart';
import '../controls/player_super_resolution_effect.dart';
import '../playback_progress_repository.dart';
import '../player_route.dart';
import '../subtitles/player_subtitle_selection.dart';
import '../subtitles/player_subtitles.dart';
import 'web_player_screenshot.dart';
import 'web_screenshot_preview.dart';
import 'web_super_resolution.dart';
import 'web_video_controller.dart';

// This callback can refresh the library even after the player route goes away.
final _refreshPlaybackProvider = Provider((ref) {
  return (_ActivePlayback active) {
    if (!ref.mounted) return;
    final userId = active.userId;
    ref.invalidate(
      libraryItemProvider((userId: userId, itemId: active.item.id)),
    );
    final seriesId = active.item.seriesId;
    if (seriesId != null && seriesId.isNotEmpty) {
      ref.invalidate(libraryItemProvider((userId: userId, itemId: seriesId)));
    }
    ref.invalidate(resumeItemsProvider);
    ref.invalidate(libraryItemsProvider);
    ref.invalidate(seriesEpisodesProvider);
    ref.invalidate(seriesSeasonsProvider);
    ref.invalidate(localPlaybackProgressTicksProvider);
    ref.invalidate(localPlaybackProgressEntriesProvider);
  };
});

// Only reapply cue appearance when a subtitle setting changes.
WebSubtitleStyle _subtitleStyle(AppSettings settings) => (
  fontSize: settings.subtitleFontSize,
  backgroundOpacity: settings.subtitleBackgroundOpacity,
  verticalPosition: settings.subtitleVerticalPosition,
  shadowStrength: settings.subtitleShadowStrength,
);

/// Web player shares the Flutter controls, but delegates all media to <video>.
class PlayerPage extends ConsumerStatefulWidget {
  const PlayerPage({
    super.key,
    this.itemId,
    this.initialStartPosition,
    this.createController,
  });

  final String? itemId;
  final Duration? initialStartPosition;
  final WebVideoController Function()? createController;

  @override
  ConsumerState<PlayerPage> createState() => _WebPlayerPageState();
}

class _WebPlayerPageState extends ConsumerState<PlayerPage>
    with WidgetsBindingObserver {
  late final _controller =
      widget.createController?.call() ?? WebVideoController();
  final _switching = ValueNotifier(false);
  final _screenshotSubtitles = GlobalKey();
  bool _copyingScreenshot = false;
  late final void Function(_ActivePlayback) _refreshPlayback;
  late final ValueNotifier<String?> _itemId;
  _ActivePlayback? _active;
  MediaItem? _item;
  PlaybackQuality? _quality;
  Timer? _heartbeat;
  int _generation = 0;
  SubtitleSource? _subtitle;
  bool _subtitlesAutomatic = true;
  Future<void> _opening = Future<void>.value();
  void Function()? _cancelTimelineWait;
  int _subtitleRevision = 0;
  bool _subtitleLoading = false;
  _PlaybackSnapshot? _retrySnapshot;
  bool _loading = true;
  bool _failed = false;
  bool _unsupported = false;
  bool _exiting = false;
  bool _handlingError = false;
  WebUpscalerBackend _upscalerBackend = WebUpscalerBackend.none;
  WebSuperResolutionMode _superResolutionMode = WebSuperResolutionMode.off;
  bool _switchingSuperResolution = false;
  final _superResolutionEffect = ValueNotifier<SuperResolutionTransitionEvent?>(
    null,
  );
  int _superResolutionEffectId = 0;
  bool _showStats = false;
  PlayerVideoDisplayMode _displayMode = PlayerVideoDisplayMode.fit;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _itemId = ValueNotifier(widget.itemId);
    _refreshPlayback = ref.read(_refreshPlaybackProvider);
    _controller.setSubtitleStyle(_subtitleStyle(ref.read(settingsProvider)));
    _controller.onSuperResolutionLost = _onSuperResolutionLost;
    _controller.addListener(_onVideoChanged);
    _heartbeat = Timer.periodic(const Duration(seconds: 12), (_) {
      final active = _active;
      if (active != null && active.started && !_failed) {
        _checkpoint(active, 'progress');
      }
    });
    unawaited(_detectSuperResolutionBackend());
    unawaited(_open());
  }

  Future<void> _detectSuperResolutionBackend() async {
    final backend = await _controller.detectSuperResolutionBackend();
    if (mounted && !_exiting && backend != _upscalerBackend) {
      setState(() => _upscalerBackend = backend);
    }
  }

  void _onSuperResolutionLost() {
    if (!mounted || _exiting) return;
    setState(() => _superResolutionMode = WebSuperResolutionMode.off);
    _notify(context.l10n.superResolutionError);
  }

  Future<void> _setSuperResolution(WebSuperResolutionMode mode) async {
    if (_exiting || _switchingSuperResolution || mode == _superResolutionMode) {
      return;
    }
    final previousMode = _superResolutionMode;
    setState(() => _switchingSuperResolution = true);
    try {
      final activeBackend = await _controller.setSuperResolution(mode);
      if (!mounted || _exiting) return;
      final resolvedBackend = activeBackend != WebUpscalerBackend.none
          ? activeBackend
          : _upscalerBackend;
      setState(() {
        _superResolutionMode = mode;
        _upscalerBackend = resolvedBackend;
      });
      _emitSuperResolutionEffect(
        previousMode: previousMode,
        nextMode: mode,
        backend: resolvedBackend,
      );
    } catch (_) {
      if (mounted && !_exiting) _notify(context.l10n.superResolutionError);
    } finally {
      if (mounted) setState(() => _switchingSuperResolution = false);
    }
  }

  void _emitSuperResolutionEffect({
    required WebSuperResolutionMode previousMode,
    required WebSuperResolutionMode nextMode,
    required WebUpscalerBackend backend,
  }) {
    final l = context.l10n;
    final kind = nextMode == WebSuperResolutionMode.off
        ? SuperResolutionTransitionKind.disabled
        : previousMode == WebSuperResolutionMode.off
        ? SuperResolutionTransitionKind.enabled
        : SuperResolutionTransitionKind.switched;
    final title = switch (kind) {
      SuperResolutionTransitionKind.enabled => l.superResolutionEnabled,
      SuperResolutionTransitionKind.switched => l.superResolutionSwitched,
      SuperResolutionTransitionKind.disabled => l.superResolutionDisabled,
    };
    final subtitle = kind == SuperResolutionTransitionKind.disabled
        ? l.superResolutionOriginalQuality
        : _WebSuperResolutionMenu._label(
            context,
            nextMode,
            isWebGpu: backend == WebUpscalerBackend.webgpu,
          );
    _superResolutionEffect.value = SuperResolutionTransitionEvent(
      id: ++_superResolutionEffectId,
      kind: kind,
      title: title,
      subtitle: subtitle,
    );
  }

  @override
  void didUpdateWidget(covariant PlayerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Embedding apps may update the route's item without recreating this page.
    if (oldWidget.itemId != widget.itemId && widget.itemId != _itemId.value) {
      unawaited(_open(itemId: widget.itemId, changeItem: true));
    }
  }

  Future<void> _open({
    String? itemId,
    bool changeItem = false,
    bool autoPlay = false,
    _PlaybackSnapshot? snapshot,
    _PlaybackSnapshot? rollback,
    String? switchError,
  }) {
    if (!mounted || _exiting) return Future<void>.value();
    final generation = ++_generation;
    _cancelTimelineWait?.call();
    final previous = _active;
    final canKeepPrevious =
        !changeItem &&
        rollback != null &&
        previous != null &&
        !previous.closed &&
        _controller.errorCode == null;
    if (changeItem) _itemId.value = itemId;
    final stopping = canKeepPrevious ? null : _detach();
    _switching.value = true;
    setState(() {
      _loading = true;
      _failed = false;
      _unsupported = false;
      _handlingError = false;
      _retrySnapshot = null;
      if (changeItem) _item = null;
    });
    if (canKeepPrevious) unawaited(_controller.pause());

    // Serialise playback POSTs even when a route/server change supersedes one.
    // A late response still owns a gateway lease and must be retired.
    return _opening = _opening.then((_) async {
      if (!_current(generation)) return;
      try {
        await stopping?.timeout(const Duration(seconds: 2), onTimeout: () {});
        if (!_current(generation)) return;
        final id = _itemId.value;
        if (id == null || id.isEmpty) {
          throw const FormatException('Missing item');
        }
        final library = await ref.read(libraryViewsProvider.future);
        if (!_current(generation)) return;
        final upstream = library.client;
        if (upstream is! GatewayMediaServerClient) {
          throw const FormatException('Missing gateway client');
        }
        final item =
            previous != null &&
                !changeItem &&
                previous.client.server.id == upstream.server.id
            ? previous.item
            : await upstream.item(library.userId, id);
        if (!_current(generation)) return;
        var requested =
            snapshot ??
            _PlaybackSnapshot(
              position: item.playbackPosition,
              autoPlay: autoPlay,
              quality: _quality,
            );
        var recovering = false;
        var triedFallback = false;
        while (_current(generation)) {
          PlaybackSource? source;
          var installed = false;
          try {
            source = await upstream.openPlayback(
              library.userId,
              id,
              startPosition: requested.position,
              maxStreamingBitrate: requested.quality?.bitrate,
              maxVideoHeight: requested.quality?.height,
              forceTranscode: requested.forced,
              mediaSourceId: requested.mediaSourceId,
              audioStreamIndex: requested.audioIndex,
            );
            if (!_current(generation)) return;
            final session = source.session as GatewayPlaybackSession;
            final retired = _detach();
            if (canKeepPrevious) {
              // Give the old upstream Stopped event a head start, so it
              // normally cannot race the new lease's Started event.
              await retired.timeout(
                const Duration(seconds: 2),
                onTimeout: () {},
              );
              if (!_current(generation)) return;
            }
            final candidate = _ActivePlayback(
              client: upstream,
              userId: library.userId,
              item: item,
              source: source,
              forced: requested.forced,
              audioIndex: requested.audioIndex,
            );
            installed = true;
            _active = candidate;
            _controller.load(source, hls: session.format == 'hls');
            if (_controller.errorCode case final code?) {
              throw _MediaLoadFailure(code);
            }
            // Initial loads keep the existing click-to-play flow; the browser
            // may defer preload until a user gesture. Only wait for media data
            // before committing a switch that has a previous choice to recover.
            if (rollback != null) await _waitForTimeline();
            if (!_current(generation) || _active != candidate) return;
            if (_controller.errorCode case final code?) {
              throw _MediaLoadFailure(code);
            }
            setState(() {
              _item = item;
              _quality = requested.quality;
              _loading = false;
            });
            _restoreSubtitle(candidate, requested);
            if (requested.autoPlay) unawaited(_continuePlayback());
            if (recovering && switchError != null) _notify(switchError);
            return;
          } catch (error) {
            if (!_current(generation)) return;
            // A direct-play decode failure can still be negotiated as HLS.
            if (error is _MediaLoadFailure &&
                error.unsupported &&
                !requested.forced &&
                !triedFallback &&
                (source?.session as GatewayPlaybackSession?)?.format ==
                    'file' &&
                upstream.server.type.supportsPlaybackQuality) {
              triedFallback = true;
              requested = requested.forceHls();
              unawaited(_detach(failed: true));
              continue;
            }
            // The existing element was not replaced if negotiation failed.
            if (source == null &&
                canKeepPrevious &&
                !recovering &&
                _active == previous &&
                _controller.errorCode == null &&
                _rejectedBeforeAllocation(error)) {
              setState(() => _loading = false);
              if (rollback.autoPlay) unawaited(_continuePlayback());
              if (switchError != null) _notify(switchError);
              return;
            }
            if (rollback != null && !recovering) {
              // A malformed/lost success response may have created a lease
              // and fenced the old one. Re-negotiate instead of resuming it.
              if (installed) unawaited(_detach(failed: true));
              recovering = true;
              requested = rollback;
              continue;
            }
            unawaited(_detach(failed: true));
            _failOpen(error, requested);
            return;
          } finally {
            if (source != null && !installed) {
              unawaited(_release(upstream, source.session));
            }
          }
        }
      } catch (error) {
        if (!_current(generation)) return;
        if (canKeepPrevious &&
            _active == previous &&
            _controller.errorCode == null) {
          setState(() => _loading = false);
          if (rollback.autoPlay) unawaited(_continuePlayback());
          if (switchError != null) _notify(switchError);
        } else {
          _failOpen(error, snapshot);
        }
      } finally {
        if (_current(generation)) {
          setState(() => _switching.value = false);
        }
      }
    });
  }

  static bool _rejectedBeforeAllocation(Object error) =>
      error is GatewayFailure &&
      error is! GatewayPlaybackResponseFailure &&
      error.code != 'network' &&
      error.code != 'timeout';

  SubtitleSource? _preferredSubtitle(_ActivePlayback active) {
    SubtitleSource? preferred;
    var rank = -1;
    for (final track in active.source.subtitles) {
      final tier = chineseSubtitleTier(
        language: track.language,
        title: track.title,
      );
      if (tier != null && tier > rank) {
        rank = tier;
        preferred = track;
      }
    }
    return preferred;
  }

  void _restoreSubtitle(_ActivePlayback active, _PlaybackSnapshot snapshot) {
    _subtitlesAutomatic = snapshot.subtitlesAutomatic;
    if (snapshot.subtitlesAutomatic) {
      unawaited(
        _selectSubtitle(
          active,
          _preferredSubtitle(active),
          automatic: true,
          restore: true,
        ),
      );
      return;
    }
    if (snapshot.subtitleIndex == null) return;
    if (snapshot.mediaSourceId != null &&
        snapshot.mediaSourceId == active.source.mediaSourceId) {
      for (final track in active.source.subtitles) {
        if (track.index == snapshot.subtitleIndex) {
          unawaited(_selectSubtitle(active, track, restore: true));
          return;
        }
      }
    }
    _notifySubtitleError();
  }

  void _notify(String message) => notifyUser(context, message);

  Future<void> _copyScreenshot() async {
    if (_copyingScreenshot || _loading || _failed || _exiting) return;
    _copyingScreenshot = true;
    try {
      final subtitles = _screenshotSubtitles.currentContext?.findRenderObject();
      if (subtitles is! RenderRepaintBoundary) {
        throw StateError('No screenshot layer available');
      }
      final preview = await copyWebPlayerScreenshot(
        video: _controller.video,
        subtitles: subtitles,
        pixelRatio: MediaQuery.devicePixelRatioOf(context),
        browserSubtitleText: _controller.browserSubtitleText,
        subtitleStyle: _subtitleStyle(ref.read(settingsProvider)),
        drawVideoFrame: _controller.drawUpscaledFrame,
      );
      if (!mounted || _exiting) return;
      if (preview == null) {
        _notify(context.l10n.screenshotCopied);
      } else {
        await showWebScreenshotPreview(context, preview);
      }
    } catch (_) {
      if (mounted && !_exiting) _notify(context.l10n.screenshotFailed);
    } finally {
      _copyingScreenshot = false;
    }
  }

  void _notifySubtitleError() => _notify(context.l10n.subtitleError);

  void _failOpen(Object error, _PlaybackSnapshot? retry) {
    setState(() {
      _loading = false;
      _failed = true;
      _unsupported =
          error is GatewayFailure && error.code == 'unsupported' ||
          error is _MediaLoadFailure && error.unsupported;
      _retrySnapshot = retry;
    });
  }

  Future<void> _waitForTimeline() {
    final ready = Completer<void>();
    Timer? timeout;
    late final VoidCallback changed;
    void finish([Object? error]) {
      if (ready.isCompleted) return;
      timeout?.cancel();
      _controller.removeListener(changed);
      _cancelTimelineWait = null;
      if (error == null) {
        ready.complete();
      } else {
        ready.completeError(error);
      }
    }

    changed = () {
      if (_controller.errorCode case final code?) {
        finish(_MediaLoadFailure(code));
      } else if (_controller.hasPlayableTimeline) {
        finish();
      }
    };
    _cancelTimelineWait = finish;
    _controller.addListener(changed);
    timeout = Timer(
      const Duration(seconds: 20),
      () => finish(TimeoutException('Media timeline was not ready')),
    );
    changed();
    return ready.future;
  }

  bool _current(int generation) =>
      mounted && !_exiting && generation == _generation;

  Future<void> _continuePlayback() async {
    try {
      await _controller.play();
    } catch (_) {
      // A browser may block playback after an async source change. The user
      // can resume from the bottom toolbar instead.
    }
  }

  void _onVideoChanged() {
    if (!mounted || _exiting) return;
    final active = _active;
    if (active == null) return;
    // During negotiation the previous element is paused; during source load
    // _waitForTimeline owns errors until the candidate is committed.
    if (_loading) return;
    final error = _controller.errorCode;
    if (error != null && !_handlingError) {
      _handlingError = true;
      final failure = _MediaLoadFailure(error);
      final snapshot = _snapshot(active);
      // Don't start another transcode for a network error or an HLS failure.
      if (failure.unsupported &&
          !active.forced &&
          (active.source.session as GatewayPlaybackSession).format == 'file' &&
          active.client.server.type.supportsPlaybackQuality) {
        // Avoid re-entering load() from a synchronous controller notification.
        scheduleMicrotask(() {
          if (!mounted || _active != active || _exiting || _switching.value) {
            return;
          }
          unawaited(_open(snapshot: snapshot.forceHls()));
        });
        return;
      }
      _failOpen(failure, snapshot);
      unawaited(_controller.pause());
      unawaited(_finish(active, failed: true));
      return;
    }
    if (_failed || active.closed) return;
    final isPlaying = _controller.playing;
    if (_controller.hasTimeline && _controller.hasPlayed && !active.started) {
      active.started = true;
      active.paused = !isPlaying;
      _checkpoint(active, 'started');
    } else if (active.started && _controller.ended) {
      if (!active.completed) {
        active.completed = true;
        active.paused = true;
        _checkpoint(active, 'progress');
      }
    } else if (active.started && active.paused == isPlaying) {
      active.completed = false;
      active.paused = !isPlaying;
      _checkpoint(active, isPlaying ? 'progress' : 'paused');
    }
  }

  Duration _timelinePosition(_ActivePlayback active) => _controller.hasTimeline
      ? _controller.position + active.source.positionOffset
      : active.source.initialPosition;

  void _checkpoint(_ActivePlayback active, String event) {
    if (active.closed || active.checkpointPending) return;
    final position = _timelinePosition(active);
    final paused = active.paused;
    final completed = active.completed;
    final volume = _controller.volume;
    active.checkpointPending = true;
    active.tail = active.tail
        .then((_) async {
          if (active.closed && event != 'started') return;
          try {
            await _sendStarted(active, position, paused, volume);
            if (event == 'started' || active.closed) return;
            await active.client.playbackEvent(
              active.source.session,
              event: event,
              position: position,
              paused: paused,
              completed: completed,
              failed: false,
              volume: volume,
            );
          } catch (_) {
            // Transient failures must not prevent future checkpoints or cleanup.
          }
        })
        .whenComplete(() => active.checkpointPending = false);
  }

  Future<void> _sendStarted(
    _ActivePlayback active,
    Duration position,
    bool paused,
    double volume,
  ) async {
    if (active.startAcknowledged) return;
    await active.client.playbackEvent(
      active.source.session,
      event: 'started',
      position: position,
      paused: paused,
      completed: false,
      failed: false,
      volume: volume,
    );
    active.startAcknowledged = true;
  }

  Future<void> _finish(_ActivePlayback active, {required bool failed}) {
    if (active.closed) return active.tail;
    active.closed = true;
    if (!active.started) {
      return active.tail = _release(active.client, active.source.session);
    }
    final position = _timelinePosition(active);
    final volume = _controller.volume;
    final played = !failed && (active.completed || _controller.ended);
    return active.tail = active.tail.then((_) async {
      try {
        await _sendStarted(active, position, true, volume);
        await active.client.playbackEvent(
          active.source.session,
          event: 'stopped',
          position: position,
          paused: true,
          completed: played,
          failed: failed,
          volume: volume,
        );
      } catch (_) {
        await _release(active.client, active.source.session);
      }
    });
  }

  static Future<void> _release(
    GatewayMediaServerClient client,
    PlaybackSession session,
  ) async {
    try {
      await client.stopTranscoding(session);
    } catch (_) {
      // Browser shutdown can abort network requests; the server also expires sessions.
    }
  }

  Future<void> _detach({bool? failed}) {
    final active = _active;
    _active = null;
    _subtitleRevision++;
    _subtitle = null;
    _subtitleLoading = false;
    final stopping = active == null
        ? Future<void>.value()
        : _finish(
            active,
            failed: failed ?? _failed,
          ).whenComplete(() => _refreshPlayback(active));
    _controller.unload();
    return stopping;
  }

  _PlaybackSnapshot _snapshot(_ActivePlayback active) => _PlaybackSnapshot(
    position: _timelinePosition(active),
    quality: _quality,
    autoPlay: _controller.playRequested || _controller.playing,
    forced: active.forced,
    mediaSourceId: active.source.mediaSourceId,
    audioIndex: active.audioIndex,
    subtitlesAutomatic: _subtitlesAutomatic,
    subtitleIndex: _subtitle?.index,
  );

  Future<void> _setQuality(
    _ActivePlayback active,
    PlaybackQuality? quality,
  ) async {
    if (_exiting ||
        _switching.value ||
        _failed ||
        _active != active ||
        quality == _quality) {
      return;
    }
    final snapshot = _snapshot(active);
    await _open(
      snapshot: snapshot.withQuality(quality),
      rollback: snapshot,
      switchError: context.l10n.playbackError,
    );
  }

  Future<void> _setAudio(_ActivePlayback active, int? index) async {
    if (_exiting ||
        _switching.value ||
        _failed ||
        _active != active ||
        index == active.audioIndex ||
        active.source.mediaSourceId == null ||
        (index != null &&
            !active.source.audioTracks.any((track) => track.index == index))) {
      return;
    }
    final snapshot = _snapshot(active);
    await _open(
      snapshot: snapshot.withAudio(index),
      rollback: snapshot,
      switchError: context.l10n.audioTrackError,
    );
  }

  Future<void> _selectEpisode(MediaItem episode) async {
    if (_exiting || _switching.value || episode.id == _itemId.value) return;
    final playing = _controller.playRequested || _controller.playing;
    final opening = _open(
      itemId: episode.id,
      changeItem: true,
      autoPlay: playing,
    );
    // Replace this history entry so reload opens the newly selected episode.
    context.replace(playerLocation(episode.id));
    await opening;
  }

  Future<void> _selectSubtitle(
    _ActivePlayback active,
    SubtitleSource? track, {
    bool automatic = false,
    bool restore = false,
  }) async {
    if (_active != active ||
        _failed ||
        _exiting ||
        (!restore && _switching.value)) {
      return;
    }
    if (!_subtitleLoading && _subtitle == track) {
      if (_subtitlesAutomatic != automatic) {
        setState(() => _subtitlesAutomatic = automatic);
      }
      return;
    }
    final revision = ++_subtitleRevision;
    bool current() =>
        mounted &&
        !_exiting &&
        _active == active &&
        revision == _subtitleRevision;
    setState(() => _subtitleLoading = track != null);
    try {
      final selected = await _controller.selectSubtitle(
        track,
        context.l10n.externalSubtitle,
      );
      if (selected && current()) {
        setState(() {
          _subtitle = track;
          _subtitlesAutomatic = automatic;
        });
      }
    } catch (_) {
      // The DOM controller only replaces a visible track on successful load.
      if (current()) _notifySubtitleError();
    } finally {
      if (current()) setState(() => _subtitleLoading = false);
    }
  }

  Future<void> _exit({bool navigate = true}) async {
    if (_exiting) return;
    _exiting = true;
    _generation++;
    _cancelTimelineWait?.call();
    unawaited(_detach());
    if (_controller.fullscreen) {
      try {
        await _controller.exitFullscreen();
      } catch (_) {
        // Browser controls can exit fullscreen concurrently with navigation.
      }
    }
    if (!mounted || !navigate) return;
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/home');
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final active = _active;
    if (active != null &&
        active.started &&
        (state == AppLifecycleState.hidden ||
            state == AppLifecycleState.paused)) {
      _checkpoint(active, 'progress');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _generation++;
    _exiting = true;
    _heartbeat?.cancel();
    _cancelTimelineWait?.call();
    _controller.removeListener(_onVideoChanged);
    unawaited(_detach());
    _controller.dispose();
    _superResolutionEffect.dispose();
    _itemId.dispose();
    _switching.dispose();
    super.dispose();
  }

  Widget _header(BuildContext context) {
    final l = context.l10n;
    final item = _item;
    final active = _active;
    final enabled = !_loading && !_failed && !_switching.value;
    final controlStyle = ref.watch(
      settingsProvider.select((s) => s.playerControlStyle),
    );
    return PlayerHeaderBar(
      leading: PlayerControlButton(
        style: controlStyle,
        label: l.back,
        icon: FLucideIcons.arrowLeft,
        onPress: () => unawaited(_exit()),
      ),
      title: item == null
          ? null
          : Text(
              item.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.theme.typography.body.md.copyWith(
                color: const Color(0xffffffff),
              ),
            ),
      actions: [
        if (isDlnaCastSupported && (_itemId.value?.isNotEmpty ?? false))
          FButton.icon(
            key: const ValueKey('player-cast'),
            variant: .ghost,
            style: playerOverlayButtonStyleFor(controlStyle),
            size: .sm,
            semanticsLabel: l.castAction,
            onPress: _exiting ? null : _castCurrentItem,
            child: Icon(
              FLucideIcons.cast,
              size: 18,
              color: ref.watch(castControllerProvider.select((s) => s.isCasting))
                  ? context.theme.colors.primary
                  : const Color(0xFFFFFFFF),
            ),
          ),
        if (_upscalerBackend != WebUpscalerBackend.none)
          _WebSuperResolutionMenu(
            mode: _superResolutionMode,
            backend: _upscalerBackend,
            enabled: enabled && !_switchingSuperResolution,
            onChanged: _setSuperResolution,
          ),
        if (active != null && active.client.server.type.supportsPlaybackQuality)
          PlayerQualityMenu(
            selected: _quality,
            enabled: enabled,
            onChanged: (quality) => _setQuality(active, quality),
          ),
        PlayerShortcutsButton(style: controlStyle),
        PlayerStatsButton(
          active: _showStats,
          style: controlStyle,
          onPressed: _toggleStats,
        ),
      ],
    );
  }

  void _toggleStats() {
    if (!mounted || _exiting) return;
    setState(() => _showStats = !_showStats);
  }

  Future<void> _castCurrentItem() async {
    final itemId = _itemId.value;
    if (itemId == null || itemId.isEmpty || _exiting || !mounted) return;
    final active = _active;
    final resumePosition = active != null
        ? _controller.position + active.source.positionOffset
        : Duration.zero;
    final wasPlaying = _controller.playing;
    if (wasPlaying) {
      await _controller.pause();
    }
    if (!mounted) return;
    final started = await showCastDevicePicker(
      context,
      itemId: itemId,
      startPosition: resumePosition,
      replaceCurrentRoute: true,
      beforeStartCast: () async {
        await _controller.pause();
      },
    );
    if (!started && wasPlaying && mounted && !_exiting) {
      await _controller.play();
    }
  }

  Future<PlayerStatsSnapshot> _readWebStats() async {
    final active = _active;
    final session = active?.source.session;
    final format = session is GatewayPlaybackSession
        ? (session.format == 'hls' ? 'HLS' : 'HTTP')
        : null;
    final metrics = _controller.readVideoMetrics();
    final dropped = metrics.droppedFrames;
    final total = metrics.totalFrames;
    final double? dropRate = dropped != null && total != null && total > 0
        ? (dropped / total) * 100
        : (dropped == 0 ? 0.0 : null);
    final bufferAhead = _controller.buffer - _controller.position;
    final mode = _superResolutionMode;
    final backend = _upscalerBackend;
    String? shaderSummary;
    var shaderChain = const <String>[];
    if (mode != WebSuperResolutionMode.off) {
      if (backend == WebUpscalerBackend.webgpu) {
        shaderSummary = mode == WebSuperResolutionMode.efficiency
            ? context.l10n.superResolutionEfficiency
            : context.l10n.superResolutionQuality;
        shaderChain = mode == WebSuperResolutionMode.efficiency
            ? const ['WebGPU · Anime4K Mode A']
            : const ['WebGPU · Anime4K Mode A+A'];
      } else if (backend == WebUpscalerBackend.webgl2) {
        shaderSummary = mode == WebSuperResolutionMode.efficiency
            ? context.l10n.superResolutionWebGlEfficiency
            : context.l10n.superResolutionWebGlQuality;
        shaderChain = mode == WebSuperResolutionMode.efficiency
            ? const ['WebGL2 · Adaptive Sharpen']
            : const ['WebGL2 · Edge Boost'];
      }
    }
    return PlayerStatsSnapshot(
      playMethod: active?.source.playMethod,
      streamFormat: format,
      videoWidth: metrics.width,
      videoHeight: metrics.height,
      droppedFrames: dropped,
      dropRatePercent: dropRate,
      cacheDurationSeconds: bufferAhead > Duration.zero
          ? bufferAhead.inMilliseconds / 1000
          : null,
      shaderChain: shaderChain,
      shaderSummary: shaderSummary,
    );
  }

  List<Widget> _trackActions(BuildContext context) {
    final l = context.l10n;
    final active = _active;
    final subtitles = active?.source.subtitles ?? const <SubtitleSource>[];
    final audio = active?.source.audioTracks ?? const <PlaybackAudioTrack>[];
    final enabled = !_loading && !_failed && !_switching.value;
    final controlStyle = ref.watch(
      settingsProvider.select((s) => s.playerControlStyle),
    );
    return [
      if (active != null &&
          active.client.server.type.supportsPlaybackQuality &&
          (active.source.mediaSourceId?.isNotEmpty ?? false) &&
          audio.length >= 2)
        _WebTrackMenu(
          controlKey: const ValueKey('web-audio-menu'),
          label: l.audioTracks,
          icon: FLucideIcons.audioLines,
          enabled: enabled,
          style: controlStyle,
          choices: [
            _WebTrackChoice(
              key: const ValueKey('web-audio-auto'),
              label: l.audioAutomatic,
              selected: active.audioIndex == null,
              onSelect: () => unawaited(_setAudio(active, null)),
            ),
            for (final (ordinal, track) in audio.indexed)
              _WebTrackChoice(
                key: ValueKey('web-audio-${track.index}'),
                label: _trackLabel(
                  track.title,
                  track.language,
                  '${l.audioTrack} ${ordinal + 1}',
                ),
                selected: active.audioIndex == track.index,
                onSelect: () => unawaited(_setAudio(active, track.index)),
              ),
          ],
        ),
      if (active != null && subtitles.isNotEmpty)
        _WebTrackMenu(
          controlKey: const ValueKey('web-subtitles-menu'),
          label: l.subtitles,
          icon: FLucideIcons.captions,
          enabled: enabled,
          style: controlStyle,
          showSubtitleStyle: true,
          choices: [
            _WebTrackChoice(
              key: const ValueKey('web-subtitle-auto'),
              label: l.subtitlesAutomatic,
              selected: _subtitlesAutomatic,
              onSelect: () => unawaited(
                _selectSubtitle(
                  active,
                  _preferredSubtitle(active),
                  automatic: true,
                ),
              ),
            ),
            _WebTrackChoice(
              key: const ValueKey('web-subtitle-off'),
              label: l.subtitlesOff,
              selected: !_subtitlesAutomatic && _subtitle == null,
              onSelect: () => unawaited(_selectSubtitle(active, null)),
            ),
            for (final (ordinal, track) in subtitles.indexed)
              _WebTrackChoice(
                key: ValueKey(
                  'web-subtitle-${track.index ?? 'legacy-$ordinal'}',
                ),
                label: _trackLabel(
                  track.title,
                  track.language,
                  '${l.subtitleTrack} ${ordinal + 1}',
                ),
                selected: !_subtitlesAutomatic && identical(_subtitle, track),
                onSelect: () => unawaited(_selectSubtitle(active, track)),
              ),
          ],
        ),
    ];
  }

  static String _trackLabel(String? title, String? language, String fallback) {
    if (title != null && title.trim().isNotEmpty) return title.trim();
    if (language != null && language.trim().isNotEmpty) return language.trim();
    return fallback;
  }

  void _setDisplayMode(PlayerVideoDisplayMode mode) {
    if (_displayMode == mode) return;
    _controller.setDisplayMode(mode);
    setState(() => _displayMode = mode);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    ref.listen(settingsProvider.select(_subtitleStyle), (_, style) {
      _controller.setSubtitleStyle(style);
    });
    ref.listen(activeServerProvider.select((server) => server?.id), (
      previous,
      next,
    ) {
      if (previous == next || _exiting) return;
      unawaited(_open(itemId: _itemId.value, changeItem: true));
    });
    return PopScope<void>(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) unawaited(_exit(navigate: false));
      },
      child: ColoredBox(
        color: const Color(0xff000000),
        child: Stack(
          fit: StackFit.expand,
          children: [
            IgnorePointer(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final size = _displayMode.viewportSize(constraints.biggest);
                  return Center(
                    child: SizedBox(
                      width: size.width,
                      height: size.height,
                      child: HtmlElementView.fromTagName(
                        tagName: 'div',
                        onElementCreated: (element) =>
                            _controller.attach(element as web.HTMLElement),
                      ),
                    ),
                  );
                },
              ),
            ),
            if (!_loading && !_failed)
              RepaintBoundary(
                key: _screenshotSubtitles,
                child: _WebSubtitleOverlay(controller: _controller),
              ),
            ListenableBuilder(
              listenable: _controller.fullscreenState,
              builder: (context, _) => PlayerControls(
                controller: _controller,
                onToggleFullscreen: _controller.toggleFullscreen,
                onExitFullscreen: _controller.exitFullscreen,
                fullscreen: _controller.fullscreen,
                fullscreenAvailable: _controller.supportsFullscreen,
                gesturesEnabled: !_loading && !_failed,
                playbackEnabled:
                    _active != null && !_loading && !_failed && !_exiting,
                onScreenshot: _active != null && !_loading && !_failed
                    ? _copyScreenshot
                    : null,
                onToggleStats: _toggleStats,
                topLeftOverlay: _showStats
                    ? PlayerStatsOverlay(readStats: _readWebStats)
                    : null,
                superResolutionEffect: _superResolutionEffect,
                keepVisibleWhilePaused: true,
                header: _header(context),
                trackActions: _trackActions(context),
                itemId: _itemId,
                switching: _switching,
                onSelectEpisode: _selectEpisode,
                chapters: _item?.chapters ?? const [],
                trickplay: _item?.trickplay,
                displayMode: _displayMode,
                onDisplayModeChanged: _setDisplayMode,
              ),
            ),
            if (_loading)
              const IgnorePointer(child: Center(child: FCircularProgress()))
            else if (_failed)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 360),
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: const Color(0xe6000000),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _unsupported
                                  ? l.webUnsupportedPlayback
                                  : l.playbackError,
                              textAlign: TextAlign.center,
                              style: const TextStyle(color: Color(0xffffffff)),
                            ),
                            const SizedBox(height: 12),
                            FButton(
                              key: const ValueKey('web-player-retry'),
                              mainAxisSize: MainAxisSize.min,
                              builder: responsiveButtonContent,
                              onPress: () =>
                                  unawaited(_open(snapshot: _retrySnapshot)),
                              child: Text(l.retry),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _WebSubtitleOverlay extends ConsumerWidget {
  const _WebSubtitleOverlay({required this.controller});

  final WebVideoController controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final style = ref.watch(settingsProvider.select(_subtitleStyle));
    return IgnorePointer(
      child: ValueListenableBuilder<String>(
        valueListenable: controller.subtitleText,
        builder: (context, text, _) => text.isEmpty
            ? const SizedBox.shrink()
            : LayoutBuilder(
                builder: (context, constraints) => SubtitlePlacement(
                  position: style.verticalPosition,
                  videoAspectRatio: controller.videoAspectRatio,
                  child: SubtitleCaption(
                    text: text,
                    fontSize: style.fontSize,
                    backgroundOpacity: style.backgroundOpacity,
                    shadowStrength: style.shadowStrength,
                    textScaler: TextScaler.linear(
                      subtitleTextScale(constraints),
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

class _WebTrackMenu extends StatelessWidget {
  const _WebTrackMenu({
    required this.controlKey,
    required this.label,
    required this.icon,
    required this.enabled,
    required this.choices,
    this.style = PlayerControlStyle.classic,
    this.showSubtitleStyle = false,
  });

  final Key controlKey;
  final String label;
  final IconData icon;
  final bool enabled;
  final List<_WebTrackChoice> choices;
  final PlayerControlStyle style;
  final bool showSubtitleStyle;

  @override
  Widget build(BuildContext context) {
    final menuStyle = context.theme.popoverMenuStyle;
    final itemGroupStyle = menuStyle.itemGroupStyle;
    return PlayerPopoverHold(
      builder: (context, control) => FPopover(
        control: control,
        style: menuStyle,
      popoverClipBehavior: Clip.antiAlias,
      constraints: FPortalConstraints(
        minWidth: menuStyle.minWidth,
        maxWidth: menuStyle.maxWidth,
      ),
      popoverAnchor: .bottomRight,
      childAnchor: .topRight,
      popoverBuilder: (context, controller) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: playerPopoverMenuMaxHeight(context),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: SingleChildScrollView(
                physics: const ClampingScrollPhysics(),
                child: FItemGroup(
                  style: itemGroupStyle,
                  divider: FItemDivider.full,
                  children: [
                    for (final choice in choices)
                      FItem(
                        key: choice.key,
                        title: Text(
                          choice.label,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        selected: choice.selected,
                        suffix: choice.selected
                            ? const Icon(FLucideIcons.check, size: 16)
                            : null,
                        onPress: !enabled
                            ? null
                            : () {
                                controller.hide();
                                choice.onSelect();
                              },
                      ),
                  ],
                ),
              ),
            ),
            if (showSubtitleStyle) ...[
              Container(height: 1, color: context.theme.colors.border),
              FItemGroup(
                style: itemGroupStyle,
                children: [
                  FItem(
                    key: const ValueKey('subtitle-style'),
                    title: Text(context.l10n.subtitleStyle),
                    prefix: const Icon(
                      FLucideIcons.slidersHorizontal,
                      size: 16,
                    ),
                    onPress: () {
                      controller.hide();
                      unawaited(showSubtitleStyleDialog(context));
                    },
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      builder: (_, controller, _) => PlayerControlButton(
        key: controlKey,
        style: style,
        label: label,
        icon: icon,
        onPress: enabled ? controller.toggle : null,
      ),
    ),
    );
  }
}

class _WebTrackChoice {
  const _WebTrackChoice({
    required this.key,
    required this.label,
    required this.selected,
    required this.onSelect,
  });

  final Key key;
  final String label;
  final bool selected;
  final VoidCallback onSelect;
}

class _WebSuperResolutionMenu extends StatelessWidget {
  const _WebSuperResolutionMenu({
    required this.mode,
    required this.backend,
    required this.enabled,
    required this.onChanged,
  });

  final WebSuperResolutionMode mode;
  final WebUpscalerBackend backend;
  final bool enabled;
  final Future<void> Function(WebSuperResolutionMode mode) onChanged;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final isWebGpu = backend == WebUpscalerBackend.webgpu;
    return PlayerPopoverHold(
      builder: (context, control) => FPopoverMenu(
        control: control,
        maxHeight: playerPopoverMenuMaxHeight(context, maxHeight: 320),
      menuAnchor: .topRight,
      childAnchor: .bottomRight,
      menuBuilder: (context, controller, _) => [
        FItemGroup(
          children: [
            for (final value in WebSuperResolutionMode.values)
              FItem(
                key: ValueKey('web-super-resolution-${value.name}'),
                title: Text(_label(context, value, isWebGpu: isWebGpu)),
                subtitle: switch (_subtitle(
                  context,
                  value,
                  isWebGpu: isWebGpu,
                )) {
                  final text? => Text(text),
                  null => null,
                },
                selected: mode == value,
                suffix: mode == value
                    ? const Icon(FLucideIcons.check, size: 16)
                    : null,
                onPress: () {
                  controller.hide();
                  unawaited(onChanged(value));
                },
              ),
          ],
        ),
      ],
      builder: (context, controller, _) => FButton(
        key: const ValueKey('web-super-resolution-menu'),
        variant: .ghost,
        style: playerOverlayButtonStyle,
        size: .sm,
        onPress: enabled ? controller.toggle : null,
        semanticsLabel: l.superResolution,
        mainAxisSize: MainAxisSize.min,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SuperResolutionIcon(
              size: 18,
              color: mode == WebSuperResolutionMode.off
                  ? const Color(0xFFFFFFFF)
                  : context.theme.colors.primary,
            ),
            if (mode != WebSuperResolutionMode.off) ...[
              const SizedBox(width: 6),
              Text(
                _activeLabel(context, mode, isWebGpu: isWebGpu),
                style: context.theme.typography.body.xs.copyWith(
                  color: const Color(0xFFFFFFFF),
                ),
              ),
            ],
          ],
        ),
      ),
    ),
    );
  }

  static String _label(
    BuildContext context,
    WebSuperResolutionMode mode, {
    required bool isWebGpu,
  }) => switch (mode) {
    WebSuperResolutionMode.off => context.l10n.superResolutionOff,
    WebSuperResolutionMode.efficiency =>
      isWebGpu
          ? context.l10n.superResolutionEfficiency
          : context.l10n.superResolutionWebGlEfficiency,
    WebSuperResolutionMode.quality =>
      isWebGpu
          ? context.l10n.superResolutionQuality
          : context.l10n.superResolutionWebGlQuality,
  };

  static String? _subtitle(
    BuildContext context,
    WebSuperResolutionMode mode, {
    required bool isWebGpu,
  }) => switch (mode) {
    WebSuperResolutionMode.off => null,
    WebSuperResolutionMode.efficiency =>
      isWebGpu
          ? context.l10n.superResolutionWebGpuEfficiencySubtitle
          : context.l10n.superResolutionWebGlEfficiencySubtitle,
    WebSuperResolutionMode.quality =>
      isWebGpu
          ? context.l10n.superResolutionWebGpuQualitySubtitle
          : context.l10n.superResolutionWebGlQualitySubtitle,
  };

  static String _activeLabel(
    BuildContext context,
    WebSuperResolutionMode mode, {
    required bool isWebGpu,
  }) => switch (mode) {
    WebSuperResolutionMode.off => '',
    WebSuperResolutionMode.efficiency =>
      isWebGpu
          ? context.l10n.superResolutionEfficiencyActive
          : context.l10n.superResolutionWebGlEfficiencyActive,
    WebSuperResolutionMode.quality =>
      isWebGpu
          ? context.l10n.superResolutionQualityActive
          : context.l10n.superResolutionWebGlQualityActive,
  };
}

class _MediaLoadFailure implements Exception {
  const _MediaLoadFailure(this.code);
  final int code;
  bool get unsupported => code == 3 || code == 4;
}

class _PlaybackSnapshot {
  const _PlaybackSnapshot({
    required this.position,
    required this.autoPlay,
    this.quality,
    this.forced = false,
    this.mediaSourceId,
    this.audioIndex,
    this.subtitlesAutomatic = true,
    this.subtitleIndex,
  });

  final Duration? position;
  final bool autoPlay;
  final PlaybackQuality? quality;
  final bool forced;
  final String? mediaSourceId;
  final int? audioIndex;
  final bool subtitlesAutomatic;
  final int? subtitleIndex;

  _PlaybackSnapshot forceHls() => _PlaybackSnapshot(
    position: position,
    autoPlay: autoPlay,
    quality: quality,
    forced: true,
    mediaSourceId: mediaSourceId,
    audioIndex: audioIndex,
    subtitlesAutomatic: subtitlesAutomatic,
    subtitleIndex: subtitleIndex,
  );

  _PlaybackSnapshot withQuality(PlaybackQuality? quality) => _PlaybackSnapshot(
    position: position,
    autoPlay: autoPlay,
    quality: quality,
    mediaSourceId: mediaSourceId,
    audioIndex: audioIndex,
    subtitlesAutomatic: subtitlesAutomatic,
    subtitleIndex: subtitleIndex,
  );

  _PlaybackSnapshot withAudio(int? index) => _PlaybackSnapshot(
    position: position,
    autoPlay: autoPlay,
    quality: quality,
    mediaSourceId: mediaSourceId,
    audioIndex: index,
    subtitlesAutomatic: subtitlesAutomatic,
    subtitleIndex: subtitleIndex,
  );
}

class _ActivePlayback {
  _ActivePlayback({
    required this.client,
    required this.userId,
    required this.item,
    required this.source,
    required this.forced,
    required this.audioIndex,
  });

  final GatewayMediaServerClient client;
  final String userId;
  final MediaItem item;
  final PlaybackSource source;
  final bool forced;
  final int? audioIndex;
  bool started = false;
  bool startAcknowledged = false;
  bool paused = true;
  bool completed = false;
  bool closed = false;
  bool checkpointPending = false;
  Future<void> tail = Future.value();
}
