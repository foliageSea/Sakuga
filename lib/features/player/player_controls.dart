import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';

import '../../core/settings/settings.dart';
import '../../data/media_server/media_models.dart';
import '../../shared/localization.dart';
import '../../shared/widgets.dart';
import '../detail/detail_providers.dart';
import '../library/library_providers.dart';
import 'player_button_style.dart';
import 'player_episode_drawer.dart';
import 'player_gestures.dart';
import 'player_subtitles.dart';
import 'player_controls_controller.dart';
import 'player_seek_bar.dart';
import 'player_slider.dart';
import 'player_shortcuts.dart';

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
    this.onScreenshot,
    this.topLeftOverlay,
    this.gesturesEnabled = true,
    this.playbackEnabled = true,
    this.keepVisibleWhilePaused = false,
    this.fullscreenAvailable = true,
    this.subtitleStyleAvailable = true,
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
  final Future<void> Function()? onScreenshot;
  final Widget? topLeftOverlay;
  final bool gesturesEnabled;
  final bool playbackEnabled;
  final bool keepVisibleWhilePaused;
  final bool fullscreenAvailable;
  final bool subtitleStyleAvailable;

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

  void _scheduleHide() {
    _hideTimer?.cancel();
    _hideTimer = null;
    if (!_visible ||
        !widget.controller.playing ||
        _pinnedByTouch ||
        _hoveringBar ||
        _overlayFocused ||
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
    final l = context.l10n;
    final settings = ref.watch(settingsProvider);
    Widget episodeButton({bool menu = false}) => PlayerEpisodeButton(
      itemId: widget.itemId,
      switching: widget.switching,
      onSelectEpisode: widget.onSelectEpisode,
      menu: menu,
    );
    return CallbackShortcuts(
      bindings: {
        if (widget.playbackEnabled)
          const SingleActivator(LogicalKeyboardKey.space): () =>
              _perform(widget.controller.playOrPause),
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
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Positioned(
                          left: 0,
                          right: 0,
                          top: 0,
                          child: MouseRegion(
                            onEnter: (_) => _hoverBar(true),
                            onExit: (_) => _hoverBar(false),
                            child: DecoratedBox(
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Color(0x99000000),
                                    Color(0x00000000),
                                  ],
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
                          ),
                        ),
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: MouseRegion(
                            onEnter: (_) => _hoverBar(true),
                            onExit: (_) => _hoverBar(false),
                            child: DecoratedBox(
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Color(0x00000000),
                                    Color(0xCC000000),
                                  ],
                                ),
                              ),
                              child: SafeArea(
                                top: false,
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    4,
                                    16,
                                    12,
                                  ),
                                  child: ListenableBuilder(
                                    listenable: Listenable.merge([
                                      widget.controller,
                                      _scrubPosition,
                                    ]),
                                    builder: (context, _) => LayoutBuilder(
                                      builder: (context, constraints) {
                                        final revision = _timelineRevision;
                                        final controller = widget.controller;
                                        final duration =
                                            controller.duration.inMilliseconds;
                                        final position =
                                            _scrubPosition.value ??
                                            _pendingSeek ??
                                            controller.position;
                                        final narrow =
                                            constraints.maxWidth < 560;
                                        final time =
                                            '${formatPlayerTime(position)} / ${formatPlayerTime(controller.duration)}';
                                        return Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            KeyedSubtree(
                                              key: ValueKey(revision),
                                              child: PlayerSeekBar(
                                                key: const ValueKey(
                                                  'player-seek',
                                                ),
                                                enabled: _canSeek,
                                                value: duration > 0
                                                    ? position.inMilliseconds /
                                                          duration
                                                    : 0,
                                                bufferedValue: duration > 0
                                                    ? controller
                                                              .buffer
                                                              .inMilliseconds /
                                                          duration
                                                    : 0,
                                                semanticsLabel:
                                                    l.playbackPosition,
                                                formatValue: (value) =>
                                                    formatPlayerTime(
                                                      _positionFor(value),
                                                    ),
                                                onStart: (value) =>
                                                    _previewSeek(
                                                      revision,
                                                      value,
                                                    ),
                                                onUpdate: (value) =>
                                                    _previewSeek(
                                                      revision,
                                                      value,
                                                    ),
                                                onCommit: (value) {
                                                  if (revision ==
                                                      _timelineRevision) {
                                                    unawaited(
                                                      _commitSeek(
                                                        _positionFor(value),
                                                      ),
                                                    );
                                                  }
                                                },
                                                onCancel: () {
                                                  if (revision ==
                                                      _timelineRevision) {
                                                    _cancelScrub();
                                                  }
                                                },
                                              ),
                                            ),
                                            if (narrow)
                                              Align(
                                                alignment: Alignment.centerLeft,
                                                child: Text(
                                                  time,
                                                  style: context
                                                      .theme
                                                      .typography
                                                      .body
                                                      .xs
                                                      .copyWith(
                                                        color: const Color(
                                                          0xFFFFFFFF,
                                                        ),
                                                      ),
                                                ),
                                              ),
                                            Row(
                                              children: [
                                                PlayerControlButton(
                                                  key: const ValueKey(
                                                    'player-play-pause',
                                                  ),
                                                  label: controller.playing
                                                      ? l.pausePlayback
                                                      : l.playPlayback,
                                                  icon: controller.playing
                                                      ? FLucideIcons.pause
                                                      : FLucideIcons.play,
                                                  onPress:
                                                      widget.playbackEnabled
                                                      ? () => _perform(
                                                          controller
                                                              .playOrPause,
                                                        )
                                                      : null,
                                                ),
                                                episodeButton(),
                                                PlayerControlButton(
                                                  key: const ValueKey(
                                                    'player-mute',
                                                  ),
                                                  label: controller.volume == 0
                                                      ? l.unmute
                                                      : l.mute,
                                                  icon: controller.volume == 0
                                                      ? FLucideIcons.volumeX
                                                      : FLucideIcons.volume2,
                                                  onPress: () {
                                                    if (controller.volume > 0) {
                                                      _unmutedVolume =
                                                          controller.volume;
                                                    }
                                                    _changeVolume(
                                                      controller.volume == 0
                                                          ? _unmutedVolume
                                                          : 0,
                                                    );
                                                  },
                                                ),
                                                if (!narrow) ...[
                                                  SizedBox(
                                                    width: 80,
                                                    child: PlayerSlider(
                                                      key: const ValueKey(
                                                        'player-volume',
                                                      ),
                                                      value:
                                                          controller.volume /
                                                          100,
                                                      onChange: (value) =>
                                                          _changeVolume(
                                                            value * 100,
                                                          ),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 16),
                                                  Text(
                                                    time,
                                                    style: context
                                                        .theme
                                                        .typography
                                                        .body
                                                        .sm
                                                        .copyWith(
                                                          color: const Color(
                                                            0xFFFFFFFF,
                                                          ),
                                                        ),
                                                  ),
                                                ],
                                                const Spacer(),
                                                episodeButton(menu: true),
                                                if (widget
                                                    .subtitleStyleAvailable)
                                                  PlayerControlButton(
                                                    key: const ValueKey(
                                                      'player-subtitle-style',
                                                    ),
                                                    label: l.subtitleStyle,
                                                    icon: FLucideIcons
                                                        .slidersHorizontal,
                                                    onPress: () =>
                                                        showSubtitleStyleDialog(
                                                          context,
                                                        ),
                                                  ),
                                                PlayerControlButton(
                                                  key: const ValueKey(
                                                    'player-shortcuts',
                                                  ),
                                                  label: l.playbackShortcuts,
                                                  icon: FLucideIcons.keyboard,
                                                  onPress: () =>
                                                      showPlayerShortcutDialog(
                                                        context,
                                                      ),
                                                ),
                                                if (widget.onScreenshot
                                                    case final screenshot?)
                                                  PlayerControlButton(
                                                    key: const ValueKey(
                                                      'player-screenshot',
                                                    ),
                                                    label:
                                                        !kIsWeb &&
                                                            defaultTargetPlatform ==
                                                                TargetPlatform
                                                                    .android
                                                        ? l.saveScreenshot
                                                        : l.copyScreenshot,
                                                    icon: FLucideIcons.camera,
                                                    onPress: () =>
                                                        unawaited(screenshot()),
                                                  ),
                                                if (widget.fullscreenAvailable)
                                                  PlayerControlButton(
                                                    key: const ValueKey(
                                                      'player-fullscreen',
                                                    ),
                                                    label: widget.fullscreen
                                                        ? l.exitFullscreen
                                                        : l.enterFullscreen,
                                                    icon: widget.fullscreen
                                                        ? FLucideIcons.minimize
                                                        : FLucideIcons.maximize,
                                                    onPress: () => _perform(
                                                      widget.onToggleFullscreen,
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ],
                                        );
                                      },
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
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
                            top: _visible ? 56 : 12,
                          ),
                          child: overlay,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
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

class PlayerControlButton extends StatelessWidget {
  const PlayerControlButton({
    required this.label,
    required this.icon,
    this.onPress,
    this.iconSize = 18,
    super.key,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPress;
  final double iconSize;

  @override
  Widget build(BuildContext context) => FButton.icon(
    variant: .ghost,
    size: .sm,
    style: playerOverlayButtonStyle,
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
    super.key,
  });

  final ValueListenable<String?> itemId;
  final ValueListenable<bool> switching;
  final Future<void> Function(MediaItem) onSelectEpisode;
  final bool menu;
  final double iconSize;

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
