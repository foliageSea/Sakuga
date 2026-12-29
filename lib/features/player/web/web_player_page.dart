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
import '../controls/player_skip_next_controller.dart';
import '../controls/player_skip_rule_dialog.dart';
import '../controls/player_stats.dart';
import '../controls/player_style.dart';
import '../controls/player_super_resolution_effect.dart';
import '../playback_progress_repository.dart';
import '../player_route.dart';
import '../skip_rule_repository.dart';
import '../subtitles/player_subtitle_selection.dart';
import '../subtitles/player_subtitles.dart';
import 'web_player_screenshot.dart';
import 'web_screenshot_preview.dart';
import 'web_super_resolution.dart';
import 'web_video_controller.dart';

part 'web_player_controls.dart';
part 'web_player_menus.dart';
part 'web_player_playback.dart';
part 'web_player_skip_next.dart';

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

abstract class _WebPlayerPageBase extends ConsumerState<PlayerPage>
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
  late final PlayerSkipNextController _skipNext;
  List<MediaSegment> _serverSegments = const [];
  SeriesSkipRule? _manualSkipRule;

  void _initSkipNext();
  void _prepareSkipNextForActive(_ActivePlayback active, int generation);
  void _feedSkipNextProgress(_ActivePlayback active);
  Future<void> _detectSuperResolutionBackend();
  void _onSuperResolutionLost();
  void _restoreSubtitle(_ActivePlayback active, _PlaybackSnapshot snapshot);
  void _notify(String message);
  Future<void> _open({
    String? itemId,
    bool changeItem = false,
    bool autoPlay = false,
    _PlaybackSnapshot? snapshot,
    _PlaybackSnapshot? rollback,
    String? switchError,
  });
  void _onVideoChanged();
  void _checkpoint(_ActivePlayback active, String event);
  Future<void> _detach();
  _PlaybackSnapshot _snapshot(_ActivePlayback active);
  Future<void> _exit();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _itemId = ValueNotifier(widget.itemId);
    _refreshPlayback = ref.read(_refreshPlaybackProvider);
    _initSkipNext();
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

  @override
  void didUpdateWidget(covariant PlayerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Embedding apps may update the route's item without recreating this page.
    if (oldWidget.itemId != widget.itemId && widget.itemId != _itemId.value) {
      unawaited(_open(itemId: widget.itemId, changeItem: true));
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
    _skipNext.dispose();
    _superResolutionEffect.dispose();
    _itemId.dispose();
    _switching.dispose();
    super.dispose();
  }
}

class _WebPlayerPageState extends _WebPlayerPageBase
    with _WebPlayerPlayback, _WebPlayerControls, _WebPlayerSkipNext {
  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    ref.listen(settingsProvider.select(_subtitleStyle), (_, style) {
      _controller.setSubtitleStyle(style);
    });
    ref.listen(
      settingsProvider.select(
        (s) => (
          s.skipIntroBehavior,
          s.skipOutroBehavior,
          s.autoPlayNextEpisode,
        ),
      ),
      (_, next) => _skipNext.updatePreferences(
        skipIntro: next.$1,
        skipOutro: next.$2,
        autoPlayNext: next.$3,
      ),
    );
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
                skipNextController: _skipNext,
                onConfigureSkipRule:
                    (_active?.item.seriesId?.isNotEmpty ?? false)
                    ? () => unawaited(_openSkipRuleDialog())
                    : null,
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
