import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';

import '../../../core/settings/settings.dart';
import '../../../data/media_server/media_models.dart';
import '../../../shared/localization.dart';
import '../../../shared/widgets.dart';
import '../../detail/detail_providers.dart';
import '../../library/library_providers.dart';
import 'player_button_style.dart';
import 'player_chapter_menu.dart';
import 'player_display_mode.dart';
import 'player_episode_drawer.dart';
import 'player_gestures.dart';
import '../subtitles/player_subtitles.dart';
import 'player_controls_controller.dart';
import 'player_playback_speed.dart';
import 'player_seek_bar.dart';
import 'player_slider.dart';
import 'player_shortcuts.dart';
import 'player_skip_next_controller.dart';
import 'player_skip_next_overlay.dart';
import 'player_style.dart';
import 'player_super_resolution_effect.dart';
import 'player_trickplay_preview.dart';

part 'player_controls_bars.dart';
part 'player_controls_widgets.dart';

MediaItem? nextPlayerEpisode(List<MediaItem> episodes, String? itemId) {
  final index = episodes.indexWhere((episode) => episode.id == itemId);
  return index >= 0 && index + 1 < episodes.length ? episodes[index + 1] : null;
}

class PlayerControls extends ConsumerStatefulWidget {
  const PlayerControls({
    required this.controller,
    required this.onToggleFullscreen,
    required this.onExitFullscreen,
    required this.fullscreen,
    required this.header,
    required this.itemId,
    required this.switching,
    required this.onSelectEpisode,
    this.trackActions = const [],
    this.onScreenshot,
    this.onToggleStats,
    this.topLeftOverlay,
    this.superResolutionEffect,
    this.gesturesEnabled = true,
    this.playbackEnabled = true,
    this.keepVisibleWhilePaused = false,
    this.fullscreenAvailable = true,
    this.subtitleStyleAvailable = true,
    this.chapters = const [],
    this.trickplay,
    this.trickplayImageBuilder,
    this.displayMode = PlayerVideoDisplayMode.fit,
    this.onDisplayModeChanged,
    this.skipNextController,
    this.onConfigureSkipRule,
    super.key,
  });

  final PlayerControlsController controller;
  final Future<void> Function() onToggleFullscreen;
  final Future<void> Function() onExitFullscreen;
  final bool fullscreen;
  final Widget header;
  final ValueListenable<String?> itemId;
  final ValueListenable<bool> switching;
  final Future<void> Function(MediaItem) onSelectEpisode;
  final List<Widget> trackActions;
  final Future<void> Function()? onScreenshot;
  final VoidCallback? onToggleStats;
  final Widget? topLeftOverlay;
  final ValueListenable<SuperResolutionTransitionEvent?>? superResolutionEffect;
  final bool gesturesEnabled;
  final bool playbackEnabled;
  final bool keepVisibleWhilePaused;
  final bool fullscreenAvailable;
  final bool subtitleStyleAvailable;
  final List<MediaChapter> chapters;
  final MediaTrickplayInfo? trickplay;
  final TrickplayImageProviderBuilder? trickplayImageBuilder;
  final PlayerVideoDisplayMode displayMode;
  final ValueChanged<PlayerVideoDisplayMode>? onDisplayModeChanged;
  final PlayerSkipNextController? skipNextController;
  final VoidCallback? onConfigureSkipRule;

  @override
  ConsumerState<PlayerControls> createState() => _PlayerControlsState();
}

abstract class _PlayerControlsBase extends ConsumerState<PlayerControls> {
  Timer? _hideTimer;
  bool _visible = true;
  bool _pinnedByTouch = false;
  bool _hoveringBar = false;
  bool _overlayFocused = false;
  bool _interacting = false;
  final Set<Object> _overlayHolds = <Object>{};
  final _scrubPosition = ValueNotifier<Duration?>(null);
  Duration? _pendingSeek;
  Timer? _seekTimeout;
  int _seekRequest = 0;
  int _timelineRevision = 0;
  bool _seekDispatched = false;
  double _unmutedVolume = 100;

  bool get _canSeek;
  void _reveal();
  Duration _positionFor(double value);
  Future<void> _perform(Future<void> Function() action);
  void _previewSeek(int revision, double value);
  void _cancelScrub();
  Future<void> _commitSeek(Duration target);
  void _seekBy(int seconds);
  Future<void> _changeVolume(double value);
  Future<void> _changeRate(double rate);
  Future<void> _changeLongPressSpeed(double rate);
}

class _PlayerControlsState extends _PlayerControlsBase
    with _PlayerControlsBars {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onPlaybackChanged);
    widget.itemId.addListener(_onTimelineChanged);
    widget.switching.addListener(_onTimelineChanged);
    _scheduleHide();
  }

  @override
  void didUpdateWidget(PlayerControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onPlaybackChanged);
      widget.controller.addListener(_onPlaybackChanged);
    }
    if (oldWidget.itemId != widget.itemId) {
      oldWidget.itemId.removeListener(_onTimelineChanged);
      widget.itemId.addListener(_onTimelineChanged);
    }
    if (oldWidget.switching != widget.switching) {
      oldWidget.switching.removeListener(_onTimelineChanged);
      widget.switching.addListener(_onTimelineChanged);
    }
    if (oldWidget.playbackEnabled != widget.playbackEnabled ||
        oldWidget.controller != widget.controller ||
        oldWidget.itemId != widget.itemId ||
        oldWidget.switching != widget.switching) {
      _resetTimeline();
    }
  }

  @override
  bool get _canSeek =>
      widget.playbackEnabled &&
      !widget.switching.value &&
      widget.controller.duration > Duration.zero;

  void _onTimelineChanged() => setState(_resetTimeline);

  void _resetTimeline() {
    _timelineRevision++;
    _scrubPosition.value = null;
    _clearPendingSeek();
    _scheduleHide();
  }

  void _clearPendingSeek() {
    _seekRequest++;
    _seekTimeout?.cancel();
    _seekTimeout = null;
    _seekDispatched = false;
    _pendingSeek = null;
  }

  void _onPlaybackChanged() {
    if (!_canSeek && (_scrubPosition.value != null || _pendingSeek != null)) {
      setState(_resetTimeline);
    } else {
      _confirmSeek();
    }
    if (!widget.controller.playing) {
      _hideTimer?.cancel();
      _hideTimer = null;
      if (!_visible && mounted) setState(() => _visible = true);
    } else if (_hideTimer == null) {
      _scheduleHide();
    }
  }

  void _setOverlayHold(Object token, bool active) {
    final changed = active
        ? _overlayHolds.add(token)
        : _overlayHolds.remove(token);
    if (!changed) return;
    if (active) {
      _hideTimer?.cancel();
      _hideTimer = null;
      if (!_visible && mounted) setState(() => _visible = true);
    } else if (mounted) {
      _scheduleHide();
    }
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = null;
    if (!_visible ||
        !widget.controller.playing ||
        _pinnedByTouch ||
        _hoveringBar ||
        _overlayFocused ||
        _overlayHolds.isNotEmpty ||
        _interacting ||
        _scrubPosition.value != null ||
        _pendingSeek != null) {
      return;
    }
    _hideTimer = Timer(const Duration(seconds: 3), () {
      _hideTimer = null;
      if (mounted) setState(() => _visible = false);
    });
  }

  @override
  void _reveal() {
    if (!_visible) setState(() => _visible = true);
    _scheduleHide();
  }

  void _toggleControls(PointerDeviceKind kind) {
    if (widget.keepVisibleWhilePaused && !widget.controller.playing) {
      _reveal();
      return;
    }
    // On the web, a deliberate touch reveal stays open until dismissed.
    // Mouse hover and the native player keep their usual auto-hide behavior.
    _pinnedByTouch =
        kIsWeb &&
        !_visible &&
        (kind == PointerDeviceKind.touch || kind == PointerDeviceKind.stylus);
    setState(() => _visible = !_visible);
    _scheduleHide();
  }

  void _hoverBar(bool hovering) {
    _hoveringBar = hovering;
    if (hovering) {
      _hideTimer?.cancel();
    } else {
      _scheduleHide();
    }
  }

  @override
  Future<void> _perform(Future<void> Function() action) async {
    _reveal();
    try {
      await action();
    } catch (error) {
      if (mounted) notifyUser(context, failureMessage(context, error));
    }
  }

  @override
  Duration _positionFor(double value) => Duration(
    milliseconds: (widget.controller.duration.inMilliseconds * value).round(),
  );

  @override
  void _previewSeek(int revision, double value) {
    if (revision != _timelineRevision || !_canSeek) return;
    _scrubPosition.value = _positionFor(value);
    _reveal();
  }

  @override
  void _cancelScrub() {
    if (_scrubPosition.value == null) return;
    _scrubPosition.value = null;
    _scheduleHide();
  }

  void _confirmSeek() {
    final target = _pendingSeek;
    final controller = widget.controller;
    // Command completion alone does not mean the backend has moved yet. Native
    // playback reports position asynchronously; the browser also exposes seeking.
    if (target != null &&
        _seekDispatched &&
        !controller.seeking &&
        (controller.position - target).abs() <=
            const Duration(milliseconds: 250)) {
      setState(_clearPendingSeek);
      _scheduleHide();
    }
  }

  @override
  Future<void> _commitSeek(Duration target) async {
    if (!_canSeek) return;
    widget.skipNextController?.onUserSeek(target);
    final controller = widget.controller;
    setState(() {
      _clearPendingSeek();
      _scrubPosition.value = null;
      _pendingSeek = target;
    });
    _reveal();
    final request = _seekRequest;
    _seekTimeout = Timer(const Duration(seconds: 5), () {
      if (!mounted || request != _seekRequest) return;
      setState(_clearPendingSeek);
      _scheduleHide();
    });
    try {
      await controller.seek(target);
      if (!mounted || request != _seekRequest) return;
      _seekDispatched = true;
      _confirmSeek();
    } catch (error) {
      if (!mounted || request != _seekRequest) return;
      setState(_clearPendingSeek);
      _scheduleHide();
      notifyUser(context, failureMessage(context, error));
    }
  }

  @override
  void _seekBy(int seconds) {
    if (!_canSeek || _scrubPosition.value != null) return;
    final controller = widget.controller;
    final base = _pendingSeek ?? controller.position;
    final milliseconds = (base.inMilliseconds + seconds * 1000).clamp(
      0,
      controller.duration.inMilliseconds,
    );
    unawaited(_commitSeek(Duration(milliseconds: milliseconds)));
  }

  @override
  Future<void> _changeVolume(double value) =>
      _perform(() => widget.controller.setVolume(value.clamp(0, 100)));

  @override
  Future<void> _changeRate(double rate) =>
      _perform(() => widget.controller.setRate(rate));

  @override
  Future<void> _changeLongPressSpeed(double rate) async {
    _reveal();
    try {
      await ref
          .read(settingsProvider.notifier)
          .update((settings) => settings.copyWith(longPressSpeed: rate));
    } catch (error) {
      if (mounted) notifyUser(context, failureMessage(context, error));
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onPlaybackChanged);
    widget.itemId.removeListener(_onTimelineChanged);
    widget.switching.removeListener(_onTimelineChanged);
    _seekTimeout?.cancel();
    _hideTimer?.cancel();
    _scrubPosition.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final controlStyle = settings.playerControlStyle;
    final styleSpec = PlayerStyleSpec.of(controlStyle);
    Widget episodeButton({bool menu = false}) => PlayerEpisodeButton(
      itemId: widget.itemId,
      switching: widget.switching,
      onSelectEpisode: widget.onSelectEpisode,
      menu: menu,
      style: controlStyle,
    );
    return CallbackShortcuts(
      bindings: {
        if (widget.playbackEnabled) ...{
          const SingleActivator(LogicalKeyboardKey.space): () =>
              _perform(widget.controller.playOrPause),
          const SingleActivator(LogicalKeyboardKey.bracketLeft): () =>
              unawaited(
                _changeRate(
                  stepPlaybackSpeed(widget.controller.rate, faster: false),
                ),
              ),
          const SingleActivator(LogicalKeyboardKey.bracketRight): () =>
              unawaited(
                _changeRate(
                  stepPlaybackSpeed(widget.controller.rate, faster: true),
                ),
              ),
          const SingleActivator(LogicalKeyboardKey.backslash): () =>
              unawaited(_changeRate(1.0)),
          if (widget.onDisplayModeChanged case final onDisplayModeChanged?)
            const SingleActivator(
              LogicalKeyboardKey.keyA,
              includeRepeats: false,
            ): () {
              _reveal();
              onDisplayModeChanged(widget.displayMode.next);
            },
        },
        const SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
            _seekBy(-settings.seekBackwardSeconds),
        const SingleActivator(LogicalKeyboardKey.arrowRight): () =>
            _seekBy(settings.seekForwardSeconds),
        if (widget.onScreenshot case final screenshot?)
          const SingleActivator(
            LogicalKeyboardKey.keyS,
            includeRepeats: false,
          ): () =>
              unawaited(screenshot()),
        const SingleActivator(
          LogicalKeyboardKey.keyI,
          includeRepeats: false,
        ): ?widget.onToggleStats,
        const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
            _changeVolume(widget.controller.volume + 5),
        const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
            _changeVolume(widget.controller.volume - 5),
        const SingleActivator(LogicalKeyboardKey.keyF): () =>
            _perform(widget.onToggleFullscreen),
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (widget.fullscreen) _perform(widget.onExitFullscreen);
        },
        if (widget.skipNextController case final skipNext?)
          const SingleActivator(
            LogicalKeyboardKey.enter,
            includeRepeats: false,
          ): () {
            if (skipNext.hasVisiblePrimaryAction) {
              skipNext.handlePrimaryShortcut();
            }
          },
      },
      child: Focus(
        autofocus: true,
        onFocusChange: (focused) {
          _overlayFocused = !focused;
          _scheduleHide();
        },
        child: MouseRegion(
          cursor: _visible ? SystemMouseCursors.basic : SystemMouseCursors.none,
          onHover: (_) => _reveal(),
          child: Listener(
            onPointerSignal: (event) {
              if (event is PointerScrollEvent) {
                _changeVolume(
                  widget.controller.volume - event.scrollDelta.dy / 10,
                );
              }
            },
            child: Stack(
              fit: StackFit.expand,
              children: [
                ValueListenableBuilder<bool>(
                  valueListenable: widget.switching,
                  builder: (context, switching, _) => PlayerGestureSurface(
                    controller: widget.controller,
                    enabled: widget.gesturesEnabled && !switching,
                    longPressSpeed: settings.longPressSpeed,
                    onToggleFullscreen: widget.onToggleFullscreen,
                    onInteractionChanged: (active) {
                      _interacting = active;
                      _scheduleHide();
                    },
                    onTap: _toggleControls,
                  ),
                ),
                IgnorePointer(
                  ignoring: !_visible,
                  child: AnimatedOpacity(
                    opacity: _visible ? 1 : 0,
                    duration: const Duration(milliseconds: 160),
                    child: PlayerControlsKeepVisibleScope(
                      onOverlayChanged: _setOverlayHold,
                      child: Stack(
                        key: ValueKey('player-style-${controlStyle.name}'),
                        clipBehavior: Clip.none,
                        children: [
                        Positioned(
                          left: 0,
                          right: 0,
                          top: 0,
                          child: MouseRegion(
                            onEnter: (_) => _hoverBar(true),
                            onExit: (_) => _hoverBar(false),
                            child: _buildHeaderContainer(controlStyle),
                          ),
                        ),
                        if (controlStyle == PlayerControlStyle.cinema)
                          Positioned.fill(
                            child: Center(
                              child: MouseRegion(
                                onEnter: (_) => _hoverBar(true),
                                onExit: (_) => _hoverBar(false),
                                child: ListenableBuilder(
                                  listenable: widget.controller,
                                  builder: (context, _) =>
                                      _buildCinemaCenterTransport(
                                        context,
                                        settings,
                                      ),
                                ),
                              ),
                            ),
                          ),
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: MouseRegion(
                            onEnter: (_) => _hoverBar(true),
                            onExit: (_) => _hoverBar(false),
                            child: ListenableBuilder(
                              listenable: Listenable.merge([
                                widget.controller,
                                _scrubPosition,
                              ]),
                              builder: (context, _) => LayoutBuilder(
                                builder: (context, constraints) =>
                                    _buildBottomControls(
                                      context,
                                      style: controlStyle,
                                      narrow: constraints.maxWidth < 560,
                                      episodeButton: episodeButton,
                                    ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    ),
                  ),
                ),
                ListenableBuilder(
                  listenable: widget.controller,
                  builder: (context, _) => widget.controller.buffering
                      ? IgnorePointer(
                          child: Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const FCircularProgress(),
                                if (widget.controller.downloadBytesPerSecond
                                    case final speed?) ...[
                                  const SizedBox(height: 12),
                                  DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: const Color(0x99000000),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 4,
                                      ),
                                      child: Text(
                                        formatPlayerDownloadSpeed(speed),
                                        key: const ValueKey(
                                          'player-download-speed',
                                        ),
                                        style: context.theme.typography.body.sm
                                            .copyWith(
                                              color: const Color(0xFFFFFFFF),
                                            ),
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                if (widget.topLeftOverlay case final overlay?)
                  Positioned(
                    key: const ValueKey('player-top-left-overlay'),
                    left: 0,
                    top: 0,
                    child: IgnorePointer(
                      child: SafeArea(
                        right: false,
                        bottom: false,
                        child: AnimatedPadding(
                          duration: const Duration(milliseconds: 160),
                          curve: Curves.easeOutCubic,
                          padding: EdgeInsets.only(
                            left: 12,
                            top: _visible ? styleSpec.topOverlayOffset : 12,
                          ),
                          child: overlay,
                        ),
                      ),
                    ),
                  ),
                if (widget.superResolutionEffect case final effect?)
                  Positioned.fill(
                    key: const ValueKey('player-super-resolution-effect'),
                    child: PlayerSuperResolutionOverlay(effect: effect),
                  ),
                if (widget.skipNextController case final skipNext?)
                  PlayerSkipNextOverlay(
                    controller: skipNext,
                    style: controlStyle,
                    controlsVisible: _visible,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
