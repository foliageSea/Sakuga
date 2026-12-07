import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:web/web.dart' as web;

import '../../data/gateway/gateway_api.dart';
import '../../data/gateway/gateway_client.dart';
import '../../data/media_server/media_models.dart';
import '../../data/media_server/playback_models.dart';
import '../../data/media_server/server_profile.dart';
import '../../shared/localization.dart';
import '../../shared/responsive_button.dart';
import '../../shared/widgets.dart';
import '../detail/detail_providers.dart';
import '../home/home_providers.dart';
import '../library/library_providers.dart';
import 'player_controls.dart';
import 'player_quality.dart';
import 'player_route.dart';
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
  };
});

/// Web player shares the Flutter controls, but delegates all media to <video>.
class PlayerPage extends ConsumerStatefulWidget {
  const PlayerPage({super.key, this.itemId});

  final String? itemId;

  @override
  ConsumerState<PlayerPage> createState() => _WebPlayerPageState();
}

class _WebPlayerPageState extends ConsumerState<PlayerPage>
    with WidgetsBindingObserver {
  final _controller = WebVideoController();
  final _switching = ValueNotifier(false);
  late final void Function(_ActivePlayback) _refreshPlayback;
  late final ValueNotifier<String?> _itemId;
  _ActivePlayback? _active;
  MediaItem? _item;
  PlaybackQuality? _quality;
  Timer? _heartbeat;
  int _generation = 0;
  int? _subtitleIndex;
  bool _loading = true;
  bool _prompt = true;
  bool _failed = false;
  bool _unsupported = false;
  bool _exiting = false;
  bool _handlingError = false;
  bool _playRequested = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _itemId = ValueNotifier(widget.itemId);
    _refreshPlayback = ref.read(_refreshPlaybackProvider);
    _controller.addListener(_onVideoChanged);
    _heartbeat = Timer.periodic(const Duration(seconds: 12), (_) {
      final active = _active;
      if (active != null && active.started && !_failed) {
        _checkpoint(active, 'progress');
      }
    });
    unawaited(_open());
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
    Duration? resumeAt,
    bool forceTranscode = false,
    bool autoPlay = false,
    bool preserveSubtitle = false,
  }) async {
    if (!mounted || _exiting) return;
    final generation = ++_generation;
    final preferredSubtitle = preserveSubtitle ? _subtitleIndex : null;
    final stopping = _detach();
    if (changeItem) _itemId.value = itemId;
    _switching.value = true;
    setState(() {
      _loading = true;
      _prompt = true;
      _playRequested = false;
      _failed = false;
      _unsupported = false;
      _handlingError = false;
      _subtitleIndex = null;
      if (changeItem) _item = null;
    });
    GatewayMediaServerClient? client;
    PlaybackSource? source;
    try {
      // Start the new request once the previous playback has reported its last
      // position. In case of network loss, the API's expiry still owns cleanup.
      await stopping.timeout(const Duration(seconds: 2), onTimeout: () {});
      if (!_current(generation)) return;
      final id = _itemId.value;
      if (id == null || id.isEmpty) throw const FormatException('Missing item');
      final library = await ref.read(libraryViewsProvider.future);
      if (!_current(generation)) return;
      final upstream = library.client;
      if (upstream is! GatewayMediaServerClient) {
        throw const FormatException('Missing gateway client');
      }
      client = upstream;
      final item = await upstream.item(library.userId, id);
      if (!_current(generation)) return;
      source = await upstream.openPlayback(
        library.userId,
        id,
        startPosition: resumeAt ?? item.playbackPosition,
        maxStreamingBitrate: _quality?.bitrate,
        maxVideoHeight: _quality?.height,
        forceTranscode: forceTranscode,
      );
      if (!_current(generation)) return;
      final session = source.session as GatewayPlaybackSession;
      _item = item;
      final active = _ActivePlayback(
        client: upstream,
        userId: library.userId,
        item: item,
        source: source,
        forced: forceTranscode,
      );
      _active = active;
      _controller.load(source, hls: session.format == 'hls');
      if (!_current(generation) || _active != active) return;
      if (preferredSubtitle != null &&
          preferredSubtitle < source.subtitles.length) {
        _selectSubtitle(preferredSubtitle);
      }
      setState(() => _loading = false);
      if (autoPlay && !_failed) unawaited(_play());
    } catch (error) {
      if (!_current(generation)) return;
      setState(() {
        _loading = false;
        _failed = true;
        _unsupported = error is GatewayFailure && error.code == 'unsupported';
      });
      if (_active != null) unawaited(_detach());
    } finally {
      if (client != null &&
          source != null &&
          !_current(generation) &&
          _active?.source != source) {
        // A response may arrive *after* navigation or a newer open.
        unawaited(_release(client, source.session));
      }
      if (_current(generation)) _switching.value = false;
    }
  }

  bool _current(int generation) =>
      mounted && !_exiting && generation == _generation;

  Future<void> _play() async {
    final generation = _generation;
    _playRequested = true;
    try {
      await _controller.play();
    } catch (_) {
      // A play() rejected for lack of user activation is not a media failure.
      if (_current(generation) && !_failed) setState(() => _prompt = true);
    }
  }

  void _onVideoChanged() {
    if (!mounted || _exiting) return;
    final active = _active;
    if (active == null) return;
    final error = _controller.errorCode;
    if (error != null && !_handlingError) {
      _handlingError = true;
      // Don't start another transcode for a network error or an HLS failure.
      final unsupported = error == 3 || error == 4;
      if (unsupported &&
          !active.forced &&
          (active.source.session as GatewayPlaybackSession).format == 'file' &&
          active.client.server.type.supportsPlaybackQuality) {
        final resumeAt = _timelinePosition(active);
        final autoPlay = active.started || _playRequested || !_prompt;
        // Avoid re-entering load() from a synchronous controller notification.
        scheduleMicrotask(() {
          if (!mounted || _active != active || _exiting) return;
          unawaited(
            _open(
              resumeAt: resumeAt,
              forceTranscode: true,
              autoPlay: autoPlay,
              preserveSubtitle: true,
            ),
          );
        });
        return;
      }
      setState(() {
        _loading = false;
        _failed = true;
        _unsupported = unsupported;
      });
      unawaited(_finish(active, failed: true));
      return;
    }
    if (_failed || active.closed) return;
    final isPlaying = _controller.playing;
    if (isPlaying && _prompt) setState(() => _prompt = false);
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

  Future<void> _detach() {
    final active = _active;
    _active = null;
    final stopping = active == null
        ? Future<void>.value()
        : _finish(
            active,
            failed: _failed,
          ).whenComplete(() => _refreshPlayback(active));
    _controller.unload();
    return stopping;
  }

  Future<void> _setQuality(PlaybackQuality? quality) async {
    final active = _active;
    if (!_exiting &&
        !_switching.value &&
        active != null &&
        quality != _quality) {
      final resumeAt = _timelinePosition(active);
      final playing = _controller.playing;
      _quality = quality;
      await _open(
        resumeAt: resumeAt,
        autoPlay: playing,
        preserveSubtitle: true,
      );
    }
  }

  Future<void> _selectEpisode(MediaItem episode) async {
    if (_exiting || _switching.value || episode.id == _itemId.value) return;
    final playing = _controller.playing;
    final opening = _open(
      itemId: episode.id,
      changeItem: true,
      autoPlay: playing,
    );
    // Replace this history entry so reload opens the newly selected episode.
    context.replace(playerLocation(episode.id));
    await opening;
  }

  void _selectSubtitle(int? index) {
    final active = _active;
    if (active == null) return;
    try {
      _controller.selectSubtitle(
        index == null ? null : active.source.subtitles[index],
        context.l10n.externalSubtitle,
      );
      setState(() => _subtitleIndex = index);
    } catch (_) {
      notifyUser(context, context.l10n.subtitleError);
    }
  }

  Future<void> _exit({bool navigate = true}) async {
    if (_exiting) return;
    _exiting = true;
    _generation++;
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
    _controller.removeListener(_onVideoChanged);
    unawaited(_detach());
    _controller.dispose();
    _itemId.dispose();
    _switching.dispose();
    super.dispose();
  }

  Widget _header(BuildContext context) {
    final l = context.l10n;
    final item = _item;
    final active = _active;
    final subtitles = active?.source.subtitles ?? const <SubtitleSource>[];
    return Row(
      spacing: 8,
      children: [
        PlayerControlButton(
          label: l.back,
          icon: FLucideIcons.arrowLeft,
          onPress: () => unawaited(_exit()),
        ),
        Expanded(
          child: item == null
              ? const SizedBox.shrink()
              : Text(
                  item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.theme.typography.body.md.copyWith(
                    color: const Color(0xffffffff),
                  ),
                ),
        ),
        if (active != null && active.client.server.type.supportsPlaybackQuality)
          PlayerQualityMenu(
            selected: _quality,
            enabled: !_loading && !_switching.value,
            onChanged: _setQuality,
          ),
        if (subtitles.isNotEmpty && !_failed)
          FPopoverMenu(
            menuBuilder: (_, controller, _) => [
              FItemGroup(
                children: [
                  FItem(
                    title: Text(l.subtitlesOff),
                    onPress: () {
                      controller.hide();
                      _selectSubtitle(null);
                    },
                  ),
                  for (var i = 0; i < subtitles.length; i++)
                    FItem(
                      title: Text(
                        subtitles[i].title ??
                            subtitles[i].language ??
                            l.externalSubtitle,
                      ),
                      selected: _subtitleIndex == i,
                      suffix: _subtitleIndex == i
                          ? const Icon(FLucideIcons.check)
                          : null,
                      onPress: () {
                        controller.hide();
                        _selectSubtitle(i);
                      },
                    ),
                ],
              ),
            ],
            builder: (context, controller, child) => PlayerControlButton(
              key: const ValueKey('web-subtitles-menu'),
              label: l.subtitles,
              icon: FLucideIcons.captions,
              onPress: controller.toggle,
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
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
              child: HtmlElementView.fromTagName(
                tagName: 'div',
                onElementCreated: (element) =>
                    _controller.attach(element as web.HTMLElement),
              ),
            ),
            ListenableBuilder(
              listenable: _controller.fullscreenState,
              builder: (context, _) => PlayerControls(
                controller: _controller,
                onToggleFullscreen: _controller.toggleFullscreen,
                onExitFullscreen: _controller.exitFullscreen,
                fullscreen: _controller.fullscreen,
                fullscreenAvailable: _controller.supportsFullscreen,
                subtitleStyleAvailable: false,
                gesturesEnabled: !_loading && !_failed,
                header: _header(context),
                itemId: _itemId,
                switching: _switching,
                onSelectEpisode: _selectEpisode,
              ),
            ),
            if (_loading)
              const IgnorePointer(child: Center(child: FCircularProgress()))
            else if (_failed)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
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
                        builder: responsiveButtonContent,
                        onPress: () => unawaited(
                          _open(
                            resumeAt: _active == null
                                ? null
                                : _timelinePosition(_active!),
                          ),
                        ),
                        child: Text(l.retry),
                      ),
                    ],
                  ),
                ),
              )
            else if (_prompt)
              Center(
                child: FButton(
                  key: const ValueKey('web-player-start'),
                  builder: responsiveButtonContent,
                  prefix: const Icon(FLucideIcons.play),
                  onPress: () => unawaited(_play()),
                  child: Text(l.webPlayPrompt),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ActivePlayback {
  _ActivePlayback({
    required this.client,
    required this.userId,
    required this.item,
    required this.source,
    required this.forced,
  });

  final GatewayMediaServerClient client;
  final String userId;
  final MediaItem item;
  final PlaybackSource source;
  final bool forced;
  bool started = false;
  bool startAcknowledged = false;
  bool paused = true;
  bool completed = false;
  bool closed = false;
  bool checkpointPending = false;
  Future<void> tail = Future.value();
}
