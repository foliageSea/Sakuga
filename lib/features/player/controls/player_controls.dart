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
import 'player_style.dart';
import 'player_super_resolution_effect.dart';
import 'player_trickplay_preview.dart';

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

  @override
  ConsumerState<PlayerControls> createState() => _PlayerControlsState();
}

class _PlayerControlsState extends ConsumerState<PlayerControls> {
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

  Future<void> _perform(Future<void> Function() action) async {
    _reveal();
    try {
      await action();
    } catch (error) {
      if (mounted) notifyUser(context, failureMessage(context, error));
    }
  }

  Duration _positionFor(double value) => Duration(
    milliseconds: (widget.controller.duration.inMilliseconds * value).round(),
  );

  void _previewSeek(int revision, double value) {
    if (revision != _timelineRevision || !_canSeek) return;
    _scrubPosition.value = _positionFor(value);
    _reveal();
  }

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

  Future<void> _commitSeek(Duration target) async {
    if (!_canSeek) return;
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

  Future<void> _changeVolume(double value) =>
      _perform(() => widget.controller.setVolume(value.clamp(0, 100)));

  Future<void> _changeRate(double rate) =>
      _perform(() => widget.controller.setRate(rate));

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
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildHeaderContainer(PlayerControlStyle style) {
    return switch (style) {
      PlayerControlStyle.classic => DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x99000000), Color(0x00000000)],
          ),
        ),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: widget.header,
          ),
        ),
      ),
      PlayerControlStyle.floatingGlass => SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          child: widget.header is PlayerHeaderBar
              ? widget.header
              : Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: PlayerSurfaceContainer(
                    borderRadius: BorderRadius.circular(999),
                    blurSigma: 18,
                    color: const Color(0x8F101218),
                    webFallbackColor: const Color(0xC2101218),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    child: widget.header,
                  ),
                ),
        ),
      ),
      PlayerControlStyle.cinema => DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x85000000), Color(0x00000000)],
          ),
        ),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: widget.header,
          ),
        ),
      ),
      PlayerControlStyle.studio => DecoratedBox(
        decoration: const BoxDecoration(
          color: Color(0xD10C0D10),
          border: Border(bottom: BorderSide(color: Color(0x1AFFFFFF))),
        ),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: widget.header,
          ),
        ),
      ),
      PlayerControlStyle.splitIsland => SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          child: widget.header is PlayerHeaderBar
              ? widget.header
              : Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: PlayerSurfaceContainer(
                    borderRadius: BorderRadius.circular(999),
                    blurSigma: 14,
                    color: const Color(0xAD0E0F14),
                    webFallbackColor: const Color(0xCC0E0F14),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    child: widget.header,
                  ),
                ),
        ),
      ),
    };
  }

  Widget _buildCinemaCenterTransport(
    BuildContext context,
    AppSettings settings,
  ) {
    final l = context.l10n;
    final controller = widget.controller;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 24,
      children: [
        _CinemaTransportButton(
          key: const ValueKey('player-seek-backward'),
          label: l.seekBackward,
          icon: FLucideIcons.rotateCcw,
          size: 44,
          iconSize: 20,
          onPress: _canSeek
              ? () => _seekBy(-settings.seekBackwardSeconds)
              : null,
        ),
        _CinemaTransportButton(
          key: const ValueKey('player-play-pause'),
          label: controller.playing ? l.pausePlayback : l.playPlayback,
          icon: controller.playing ? FLucideIcons.pause : FLucideIcons.play,
          size: 60,
          iconSize: 26,
          onPress: widget.playbackEnabled
              ? () => _perform(controller.playOrPause)
              : null,
        ),
        _CinemaTransportButton(
          key: const ValueKey('player-seek-forward'),
          label: l.seekForward,
          icon: FLucideIcons.rotateCw,
          size: 44,
          iconSize: 20,
          onPress: _canSeek ? () => _seekBy(settings.seekForwardSeconds) : null,
        ),
      ],
    );
  }

  Widget _buildBottomControls(
    BuildContext context, {
    required PlayerControlStyle style,
    required bool narrow,
    required Widget Function({bool menu}) episodeButton,
  }) {
    final l = context.l10n;
    final revision = _timelineRevision;
    final controller = widget.controller;
    final duration = controller.duration.inMilliseconds;
    final position =
        _scrubPosition.value ?? _pendingSeek ?? controller.position;
    final time =
        '${formatPlayerTime(position)} / ${formatPlayerTime(controller.duration)}';
    final timeStyle = context.theme.typography.body.sm.copyWith(
      color: const Color(0xFFFFFFFF),
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final compactTimeStyle = context.theme.typography.body.xs.copyWith(
      color: const Color(0xFFFFFFFF),
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    Widget seekBar({bool compact = false}) => KeyedSubtree(
      key: ValueKey(revision),
      child: PlayerSeekBar(
        key: const ValueKey('player-seek'),
        style: style,
        compact: compact,
        enabled: _canSeek,
        value: duration > 0 ? position.inMilliseconds / duration : 0,
        bufferedValue: duration > 0
            ? controller.buffer.inMilliseconds / duration
            : 0,
        duration: controller.duration,
        chapters: widget.chapters,
        trickplay: widget.trickplay,
        trickplayImageBuilder: widget.trickplayImageBuilder,
        semanticsLabel: l.playbackPosition,
        formatValue: (value) => formatPlayerTime(_positionFor(value)),
        onStart: (value) => _previewSeek(revision, value),
        onUpdate: (value) => _previewSeek(revision, value),
        onCommit: (value) {
          if (revision == _timelineRevision) {
            unawaited(_commitSeek(_positionFor(value)));
          }
        },
        onCancel: () {
          if (revision == _timelineRevision) {
            _cancelScrub();
          }
        },
      ),
    );

    Widget playPauseButton() => PlayerControlButton(
      key: const ValueKey('player-play-pause'),
      style: style,
      label: controller.playing ? l.pausePlayback : l.playPlayback,
      icon: controller.playing ? FLucideIcons.pause : FLucideIcons.play,
      onPress: widget.playbackEnabled
          ? () => _perform(controller.playOrPause)
          : null,
    );

    Widget muteButton() => PlayerControlButton(
      key: const ValueKey('player-mute'),
      style: style,
      label: controller.volume == 0 ? l.unmute : l.mute,
      icon: controller.volume == 0
          ? FLucideIcons.volumeX
          : FLucideIcons.volume2,
      onPress: () {
        if (controller.volume > 0) {
          _unmutedVolume = controller.volume;
        }
        _changeVolume(controller.volume == 0 ? _unmutedVolume : 0);
      },
    );

    Widget volumeSlider({double width = 80}) => SizedBox(
      width: width,
      child: PlayerSlider(
        key: const ValueKey('player-volume'),
        value: controller.volume / 100,
        onChange: (value) => _changeVolume(value * 100),
      ),
    );

    Widget? screenshotButton() => switch (widget.onScreenshot) {
      final screenshot? => PlayerControlButton(
        key: const ValueKey('player-screenshot'),
        style: style,
        label: !kIsWeb && defaultTargetPlatform == TargetPlatform.android
            ? l.saveScreenshot
            : l.copyScreenshot,
        icon: FLucideIcons.camera,
        onPress: () => unawaited(screenshot()),
      ),
      null => null,
    };

    Widget? fullscreenButton() => widget.fullscreenAvailable
        ? PlayerControlButton(
            key: const ValueKey('player-fullscreen'),
            style: style,
            label: widget.fullscreen ? l.exitFullscreen : l.enterFullscreen,
            icon: widget.fullscreen
                ? FLucideIcons.minimize
                : FLucideIcons.maximize,
            onPress: () => _perform(widget.onToggleFullscreen),
          )
        : null;

    Widget? chaptersButton() => widget.chapters.isEmpty
        ? null
        : PlayerChapterButton(
            chapters: widget.chapters,
            position: position,
            enabled: _canSeek,
            style: style,
            onSelectChapter: _commitSeek,
          );

    Widget speedButton() => PlayerSpeedMenu(
      rate: controller.rate,
      enabled: widget.playbackEnabled,
      style: style,
      longPressSpeed: ref.watch(
        settingsProvider.select((s) => s.longPressSpeed),
      ),
      onLongPressSpeedChanged: _changeLongPressSpeed,
      onChanged: _changeRate,
    );

    Widget? displayModeButton() => switch (widget.onDisplayModeChanged) {
      final onChanged? => PlayerDisplayModeMenu(
        mode: widget.displayMode,
        enabled: widget.playbackEnabled,
        style: style,
        onChanged: (mode) {
          _reveal();
          onChanged(mode);
        },
      ),
      null => null,
    };

    Widget? moreMenuButton({required bool includeCinemaItems}) {
      final hasChapters = narrow && widget.chapters.isNotEmpty;
      final hasDisplayMode = narrow && widget.onDisplayModeChanged != null;
      final hasScreenshot =
          (narrow || includeCinemaItems) && widget.onScreenshot != null;
      if (!hasChapters &&
          !hasDisplayMode &&
          !hasScreenshot &&
          !includeCinemaItems) {
        return null;
      }
      return _PlayerMoreMenu(
        style: style,
        chapters: hasChapters ? widget.chapters : const [],
        position: position,
        canSeek: _canSeek,
        onSelectChapter: _commitSeek,
        displayMode: widget.displayMode,
        onDisplayModeChanged: hasDisplayMode
            ? (mode) {
                _reveal();
                widget.onDisplayModeChanged!(mode);
              }
            : null,
        playbackEnabled: widget.playbackEnabled,
        subtitleStyleAvailable:
            includeCinemaItems && widget.subtitleStyleAvailable,
        showShortcuts: includeCinemaItems,
        onScreenshot: hasScreenshot ? widget.onScreenshot : null,
      );
    }

    List<Widget> scrollableTrailingTools({bool includeCinemaItems = false}) => [
      if (!narrow) ?chaptersButton(),
      episodeButton(menu: true),
      speedButton(),
      if (!narrow) ?displayModeButton(),
      ...widget.trackActions,
      if (!narrow && !includeCinemaItems) ?screenshotButton(),
      ?moreMenuButton(includeCinemaItems: includeCinemaItems),
    ];

    List<Widget> allTrailingTools() => [
      ...scrollableTrailingTools(),
      ?fullscreenButton(),
    ];

    Widget trailingToolsBar(List<Widget> children, {Widget? pinnedTrailing}) =>
        Expanded(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: children,
                  ),
                ),
              ),
              ?pinnedTrailing,
            ],
          ),
        );

    switch (style) {
      case PlayerControlStyle.classic:
        return DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x00000000), Color(0xCC000000)],
            ),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  seekBar(),
                  if (narrow)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(time, style: compactTimeStyle),
                    ),
                  Row(
                    children: [
                      playPauseButton(),
                      episodeButton(),
                      muteButton(),
                      if (!narrow) ...[
                        volumeSlider(),
                        const SizedBox(width: 16),
                        Text(time, style: timeStyle),
                      ],
                      const SizedBox(width: 8),
                      trailingToolsBar(
                        scrollableTrailingTools(),
                        pinnedTrailing: fullscreenButton(),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );

      case PlayerControlStyle.floatingGlass:
        return SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(12, 0, 12, narrow ? 10 : 16),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: narrow ? double.infinity : 720,
                ),
                child: PlayerSurfaceContainer(
                  borderRadius: BorderRadius.circular(18),
                  blurSigma: 20,
                  color: const Color(0x9E101218),
                  webFallbackColor: const Color(0xCC101218),
                  padding: EdgeInsets.fromLTRB(
                    narrow ? 12 : 16,
                    narrow ? 6 : 8,
                    narrow ? 12 : 16,
                    narrow ? 8 : 10,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      seekBar(compact: true),
                      if (narrow)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: const EdgeInsets.only(left: 4, bottom: 2),
                            child: Text(time, style: compactTimeStyle),
                          ),
                        ),
                      Row(
                        children: [
                          playPauseButton(),
                          episodeButton(),
                          muteButton(),
                          if (!narrow) ...[
                            volumeSlider(width: 72),
                            const SizedBox(width: 12),
                            Text(time, style: compactTimeStyle),
                          ],
                          const SizedBox(width: 8),
                          trailingToolsBar(
                            scrollableTrailingTools(),
                            pinnedTrailing: fullscreenButton(),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );

      case PlayerControlStyle.cinema:
        return DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x00000000), Color(0xBA000000)],
            ),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    spacing: 10,
                    children: [
                      Text(
                        formatPlayerTime(position),
                        style: compactTimeStyle,
                      ),
                      Expanded(child: seekBar(compact: true)),
                      Text(
                        formatPlayerTime(controller.duration),
                        style: compactTimeStyle.copyWith(
                          color: const Color(0xB3FFFFFF),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      muteButton(),
                      if (!narrow) volumeSlider(width: 76),
                      episodeButton(),
                      const SizedBox(width: 8),
                      trailingToolsBar(
                        scrollableTrailingTools(includeCinemaItems: true),
                        pinnedTrailing: fullscreenButton(),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );

      case PlayerControlStyle.studio:
        return DecoratedBox(
          decoration: const BoxDecoration(
            color: Color(0xE00C0D10),
            border: Border(top: BorderSide(color: Color(0x1CFFFFFF))),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 12,
                vertical: narrow ? 6 : 8,
              ),
              child: narrow
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        seekBar(compact: true),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: const EdgeInsets.only(left: 4, bottom: 2),
                            child: Text(time, style: compactTimeStyle),
                          ),
                        ),
                        Row(
                          children: [
                            playPauseButton(),
                            episodeButton(),
                            muteButton(),
                            const SizedBox(width: 8),
                            trailingToolsBar(
                              scrollableTrailingTools(),
                              pinnedTrailing: fullscreenButton(),
                            ),
                          ],
                        ),
                      ],
                    )
                  : Row(
                      spacing: 4,
                      children: [
                        playPauseButton(),
                        episodeButton(),
                        const _StudioDivider(),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Text(time, style: compactTimeStyle),
                        ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: seekBar(compact: true),
                          ),
                        ),
                        muteButton(),
                        volumeSlider(width: 64),
                        const _StudioDivider(),
                        ...allTrailingTools(),
                      ],
                    ),
            ),
          ),
        );

      case PlayerControlStyle.splitIsland:
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                Row(
                  spacing: 8,
                  children: [
                    PlayerSurfaceContainer(
                      borderRadius: BorderRadius.circular(999),
                      blurSigma: 12,
                      color: const Color(0xAD0E0F14),
                      webFallbackColor: const Color(0xCC0E0F14),
                      shadow: false,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      child: Text(
                        formatPlayerTime(position),
                        style: compactTimeStyle,
                      ),
                    ),
                    Expanded(child: seekBar(compact: true)),
                    PlayerSurfaceContainer(
                      borderRadius: BorderRadius.circular(999),
                      blurSigma: 12,
                      color: const Color(0xAD0E0F14),
                      webFallbackColor: const Color(0xCC0E0F14),
                      shadow: false,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      child: Text(
                        formatPlayerTime(controller.duration),
                        style: compactTimeStyle.copyWith(
                          color: const Color(0xBFFFFFFF),
                        ),
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    PlayerSurfaceContainer(
                      key: const ValueKey('player-bottom-left-island'),
                      borderRadius: BorderRadius.circular(999),
                      blurSigma: 14,
                      color: const Color(0xAD0E0F14),
                      webFallbackColor: const Color(0xCC0E0F14),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 4,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          playPauseButton(),
                          episodeButton(),
                          muteButton(),
                          if (!narrow)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              child: volumeSlider(width: 68),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: PlayerSurfaceContainer(
                          key: const ValueKey('player-bottom-right-island'),
                          borderRadius: BorderRadius.circular(999),
                          blurSigma: 14,
                          color: const Color(0xAD0E0F14),
                          webFallbackColor: const Color(0xCC0E0F14),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 4,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: scrollableTrailingTools(),
                                  ),
                                ),
                              ),
                              ?fullscreenButton(),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
    }
  }
}

String formatPlayerDownloadSpeed(double bytesPerSecond) {
  if (bytesPerSecond >= 1024 * 1024 * 1024) {
    return '${(bytesPerSecond / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB/s';
  }
  if (bytesPerSecond >= 1024 * 1024) {
    return '${(bytesPerSecond / (1024 * 1024)).toStringAsFixed(1)} MB/s';
  }
  if (bytesPerSecond >= 1024) {
    return '${(bytesPerSecond / 1024).toStringAsFixed(1)} KB/s';
  }
  return '${bytesPerSecond.toStringAsFixed(0)} B/s';
}

String formatPlayerTime(Duration value) {
  final seconds = value.inSeconds.clamp(0, 1 << 31);
  final minutes = (seconds ~/ 60 % 60).toString().padLeft(2, '0');
  final remainder = (seconds % 60).toString().padLeft(2, '0');
  return seconds >= 3600
      ? '${seconds ~/ 3600}:$minutes:$remainder'
      : '${seconds ~/ 60}:$remainder';
}

class _CinemaTransportButton extends StatelessWidget {
  const _CinemaTransportButton({
    required this.label,
    required this.icon,
    required this.size,
    required this.iconSize,
    this.onPress,
    super.key,
  });

  final String label;
  final IconData icon;
  final double size;
  final double iconSize;
  final VoidCallback? onPress;

  @override
  Widget build(BuildContext context) {
    final enabled = onPress != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: SizedBox.square(
        dimension: size,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0x70000000),
            shape: BoxShape.circle,
            border: Border.all(color: const Color(0x29FFFFFF)),
          ),
          child: FButton.icon(
            variant: .ghost,
            style: playerOverlayButtonStyleFor(PlayerControlStyle.cinema),
            semanticsLabel: label,
            onPress: onPress,
            child: Icon(
              icon,
              size: iconSize,
              color: enabled
                  ? const Color(0xFFFFFFFF)
                  : const Color(0x61FFFFFF),
            ),
          ),
        ),
      ),
    );
  }
}

class _PlayerMoreMenu extends StatelessWidget {
  const _PlayerMoreMenu({
    required this.style,
    required this.chapters,
    required this.position,
    required this.canSeek,
    required this.onSelectChapter,
    required this.displayMode,
    required this.playbackEnabled,
    required this.subtitleStyleAvailable,
    required this.showShortcuts,
    this.onDisplayModeChanged,
    this.onScreenshot,
  });

  final PlayerControlStyle style;
  final List<MediaChapter> chapters;
  final Duration position;
  final bool canSeek;
  final Future<void> Function(Duration position) onSelectChapter;
  final PlayerVideoDisplayMode displayMode;
  final ValueChanged<PlayerVideoDisplayMode>? onDisplayModeChanged;
  final bool playbackEnabled;
  final bool subtitleStyleAvailable;
  final bool showShortcuts;
  final Future<void> Function()? onScreenshot;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final hasActiveDisplayMode =
        onDisplayModeChanged != null &&
        displayMode != PlayerVideoDisplayMode.fit;
    return PlayerPopoverHold(
      builder: (context, control) => FPopoverMenu(
        control: control,
        maxHeight: playerPopoverMenuMaxHeight(context),
      menuAnchor: .bottomRight,
      childAnchor: .topRight,
      menuBuilder: (context, controller, _) => [
        FItemGroup(
          children: [
            if (chapters.isNotEmpty)
              FItem(
                key: const ValueKey('player-more-chapters'),
                prefix: const Icon(FLucideIcons.listOrdered, size: 16),
                title: Text(l.chapters),
                onPress: !canSeek
                    ? null
                    : () {
                        controller.hide();
                        unawaited(
                          showPlayerChaptersDialog(
                            context,
                            chapters: chapters,
                            position: position,
                            onSelectChapter: onSelectChapter,
                            enabled: canSeek,
                          ),
                        );
                      },
              ),
            if (onDisplayModeChanged case final onMode?)
              FItem(
                key: const ValueKey('player-more-display-mode'),
                prefix: const Icon(FLucideIcons.maximize2, size: 16),
                title: Text(l.videoDisplayMode),
                subtitle: Text(displayMode.label(l)),
                onPress: !playbackEnabled
                    ? null
                    : () {
                        controller.hide();
                        unawaited(
                          showPlayerDisplayModeDialog(
                            context,
                            mode: displayMode,
                            onChanged: onMode,
                            enabled: playbackEnabled,
                          ),
                        );
                      },
              ),
            if (subtitleStyleAvailable)
              FItem(
                key: const ValueKey('player-subtitle-style'),
                prefix: const Icon(FLucideIcons.slidersHorizontal, size: 16),
                title: Text(l.subtitleStyle),
                onPress: () {
                  controller.hide();
                  unawaited(showSubtitleStyleDialog(context));
                },
              ),
            if (showShortcuts)
              FItem(
                key: const ValueKey('player-shortcuts'),
                prefix: const Icon(FLucideIcons.keyboard, size: 16),
                title: Text(l.playbackShortcuts),
                onPress: () {
                  controller.hide();
                  unawaited(showPlayerShortcutDialog(context));
                },
              ),
            if (onScreenshot case final screenshot?)
              FItem(
                key: const ValueKey('player-screenshot'),
                prefix: const Icon(FLucideIcons.camera, size: 16),
                title: Text(
                  !kIsWeb && defaultTargetPlatform == TargetPlatform.android
                      ? l.saveScreenshot
                      : l.copyScreenshot,
                ),
                onPress: () {
                  controller.hide();
                  unawaited(screenshot());
                },
              ),
          ],
        ),
      ],
      builder: (context, controller, _) => FButton.icon(
        key: const ValueKey('player-more-menu'),
        variant: .ghost,
        size: .sm,
        style: playerOverlayButtonStyleFor(style),
        semanticsLabel: l.moreControls,
        onPress: controller.toggle,
        child: Icon(
          FLucideIcons.ellipsis,
          size: 18,
          color: hasActiveDisplayMode
              ? context.theme.colors.primary
              : const Color(0xFFFFFFFF),
        ),
      ),
    ),
    );
  }
}

class _StudioDivider extends StatelessWidget {
  const _StudioDivider();

  @override
  Widget build(BuildContext context) => Container(
    width: 1,
    height: 16,
    margin: const EdgeInsets.symmetric(horizontal: 4),
    color: const Color(0x26FFFFFF),
  );
}

class PlayerSubtitleStyleButton extends StatelessWidget {
  const PlayerSubtitleStyleButton({
    this.style = PlayerControlStyle.classic,
    super.key,
  });

  final PlayerControlStyle style;

  @override
  Widget build(BuildContext context) => PlayerControlButton(
    key: const ValueKey('player-subtitle-style'),
    style: style,
    label: context.l10n.subtitleStyle,
    icon: FLucideIcons.slidersHorizontal,
    onPress: () => showSubtitleStyleDialog(context),
  );
}

class PlayerShortcutsButton extends StatelessWidget {
  const PlayerShortcutsButton({
    this.style = PlayerControlStyle.classic,
    super.key,
  });

  final PlayerControlStyle style;

  @override
  Widget build(BuildContext context) => PlayerControlButton(
    key: const ValueKey('player-shortcuts'),
    style: style,
    label: context.l10n.playbackShortcuts,
    icon: FLucideIcons.keyboard,
    onPress: () => showPlayerShortcutDialog(context),
  );
}

class PlayerControlButton extends StatelessWidget {
  const PlayerControlButton({
    required this.label,
    required this.icon,
    this.onPress,
    this.iconSize = 18,
    this.style = PlayerControlStyle.classic,
    super.key,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPress;
  final double iconSize;
  final PlayerControlStyle style;

  @override
  Widget build(BuildContext context) => FButton.icon(
    variant: .ghost,
    size: .sm,
    style: playerOverlayButtonStyleFor(style),
    semanticsLabel: label,
    onPress: onPress,
    child: Icon(
      icon,
      size: iconSize,
      color: onPress == null
          ? const Color(0x61FFFFFF)
          : const Color(0xFFFFFFFF),
    ),
  );
}

class PlayerEpisodeButton extends StatelessWidget {
  const PlayerEpisodeButton({
    required this.itemId,
    required this.switching,
    required this.onSelectEpisode,
    this.menu = false,
    this.iconSize = 18,
    this.style = PlayerControlStyle.classic,
    super.key,
  });

  final ValueListenable<String?> itemId;
  final ValueListenable<bool> switching;
  final Future<void> Function(MediaItem) onSelectEpisode;
  final bool menu;
  final double iconSize;
  final PlayerControlStyle style;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: itemId,
    builder: (context, currentId, _) => ValueListenableBuilder(
      valueListenable: switching,
      builder: (context, busy, _) => Consumer(
        builder: (context, ref, _) {
          final userId = ref.watch(libraryViewsProvider).value?.userId;
          final item = userId == null || currentId == null
              ? null
              : ref
                    .watch(
                      libraryItemProvider((userId: userId, itemId: currentId)),
                    )
                    .value;
          final seriesId = item?.seriesId;
          if (userId == null || seriesId == null || seriesId.isEmpty) {
            return const SizedBox.shrink();
          }
          final query = (
            userId: userId,
            seriesId: seriesId,
            seasonId: null as String?,
          );
          final episodes = ref.watch(seriesEpisodesProvider(query));
          if (menu) {
            return PlayerControlButton(
              key: const ValueKey('player-episodes-menu'),
              style: style,
              label: context.l10n.selectEpisode,
              onPress: busy
                  ? null
                  : () => unawaited(
                      showPlayerEpisodeDrawer(
                        context,
                        userId: userId,
                        seriesId: seriesId,
                        itemId: itemId,
                        switching: switching,
                        onSelect: onSelectEpisode,
                      ),
                    ),
              icon: FLucideIcons.listVideo,
            );
          }
          final next = nextPlayerEpisode(episodes.value ?? const [], currentId);
          return PlayerControlButton(
            key: const ValueKey('player-next-episode'),
            style: style,
            label: context.l10n.nextEpisode,
            onPress: busy || next == null
                ? null
                : () => unawaited(onSelectEpisode(next)),
            iconSize: iconSize,
            icon: FLucideIcons.skipForward,
          );
        },
      ),
    ),
  );
}
