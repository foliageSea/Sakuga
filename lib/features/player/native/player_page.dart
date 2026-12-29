import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../../data/media_server/media_server_client.dart';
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
import '../../downloads/download_manager.dart';
import '../../downloads/download_models.dart';
import '../../downloads/download_platform.dart';
import '../../downloads/offline_progress_sync.dart';
import '../../home/home_providers.dart';
import '../../library/library_providers.dart';
import 'player_assets.dart';
import '../controls/player_audio.dart';
import '../controls/player_button_style.dart';
import 'player_gpu_usage.dart';
import '../playback_progress_repository.dart';
import '../controls/player_controls.dart';
import '../controls/player_controls_controller.dart';
import '../controls/player_display_mode.dart';
import 'player_exit.dart';
import 'player_errors.dart';
import '../subtitles/player_subtitles.dart';
import '../subtitles/player_subtitle_rendering.dart';
import '../subtitles/player_subtitle_selection_controller.dart';
import '../controls/player_track_format.dart';
import '../controls/player_quality.dart';
import '../controls/player_skip_next_controller.dart';
import '../controls/player_skip_rule_dialog.dart';
import '../controls/player_stats.dart';
import '../skip_rule_repository.dart';
import 'player_buffer.dart';
import '../../../core/settings/settings.dart';
import 'player_native_stats.dart';
import 'player_screenshot.dart';
import '../controls/player_style.dart';
import '../controls/player_super_resolution_effect.dart';
import 'player_super_resolution.dart';

part 'player_menus.dart';
part 'player_page_controls.dart';
part 'player_progress_tracking.dart';
part 'player_skip_next.dart';

// This provider outlives the route so pending saves can refresh the library
// after the player is disposed, while still respecting container disposal.
final _refreshPlaybackProvider = Provider((ref) {
  return (String? userId, String? itemId, String? seriesId) {
    if (!ref.mounted) return;
    ref.invalidate(resumeItemsProvider);
    ref.invalidate(libraryItemsProvider);
    ref.invalidate(seriesEpisodesProvider);
    ref.invalidate(seriesSeasonsProvider);
    ref.invalidate(localPlaybackProgressTicksProvider);
    ref.invalidate(localPlaybackProgressEntriesProvider);
    if (userId != null && itemId != null) {
      ref.invalidate(libraryItemProvider((userId: userId, itemId: itemId)));
    }
    if (userId != null && seriesId != null && seriesId.isNotEmpty) {
      ref.invalidate(libraryItemProvider((userId: userId, itemId: seriesId)));
    }
  };
});

/// Full-screen media player.
class PlayerPage extends ConsumerStatefulWidget {
  const PlayerPage({this.itemId, this.initialStartPosition, super.key});

  /// The media item to play. Null on the dev route, which plays
  /// [DEV_MEDIA_URL] instead of a library item.
  final String? itemId;

  /// Optional explicit resume position (e.g. handoff from DLNA casting).
  final Duration? initialStartPosition;

  @override
  ConsumerState<PlayerPage> createState() => _PlayerPageState();
}


const _devMediaUrl = String.fromEnvironment('DEV_MEDIA_URL');
const _localSaveInterval = Duration(seconds: 5);
const _serverSyncInterval = Duration(seconds: 10);
const _exitSyncTimeout = Duration(seconds: 7);

int _durationToTicks(Duration duration) => duration.inMicroseconds * 10;

abstract class _PlayerPageBase extends ConsumerState<PlayerPage>
    with WidgetsBindingObserver {
  late final Player _player;
  late final SubtitleRenderingController _subtitleRendering;
  late final SubtitleSelectionController _subtitleSelection;
  late final SuperResolutionController _superResolution;
  final _superResolutionEffect = ValueNotifier<SuperResolutionTransitionEvent?>(
    null,
  );
  int _superResolutionEffectId = 0;
  late final NativePlayerStatsReader _statsReader;
  late final PlaybackErrorGate _errorGate;
  late final VideoController _controller;
  late final MediaKitControlsController _controlsController;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  bool _loading = true;
  Object? _error;
  int _openGeneration = 0;
  Tracks _tracks = const Tracks();
  Track _track = const Track();
  PlayerAssets? _assets;
  MediaServerClient? _client;
  PlaybackSession? _playbackSession;
  PlayMethod? _playMethod;
  bool _offlinePlayback = false;
  DownloadRecord? _offlineRecord;
  bool _showStats = false;
  String? _serverId;
  String? _userId;
  String? _progressItemId;
  String? _seriesId;
  int? _runtimeTicks;
  Duration _position = Duration.zero;
  Duration _initialPosition = Duration.zero;
  Duration _positionOffset = Duration.zero;
  Duration? _pendingStartPosition;
  bool _fallbackStartSeekIssued = false;
  DateTime? _fileLoadedAt;
  List<SubtitleSource> _pendingSubtitles = const [];
  String _externalSubtitleLabel = '';
  bool _subtitlesAttached = false;
  int _subtitleMediaReadyGeneration = -1;
  bool _receivedPlayerPosition = false;
  bool _completed = false;
  bool _playing = false;
  bool _tracking = false;
  bool _stopped = false;
  bool _exiting = false;
  bool _backgroundCheckpointed = false;

  /// User resolution/bitrate cap; null keeps maximum quality. It stays in
  /// effect for later episodes opened in this player.
  PlaybackQuality? _quality;
  bool _switchingQuality = false;
  PlayerVideoDisplayMode _displayMode = PlayerVideoDisplayMode.fit;
  int _lastLocalSaveTicks = -1;
  int _lastReportedTicks = -1;
  Timer? _progressTimer;
  Future<void> _localTail = Future.value();
  Future<void> _syncTail = Future.value();
  int _progressRevision = 0;
  late final PlaybackProgressRepository _progressRepository;
  late final ValueNotifier<String?> _currentItemId;
  final _switchingEpisode = ValueNotifier(false);
  late final PlayerSkipNextController _skipNext;
  List<MediaChapter> _itemChapters = const [];
  List<MediaChapter> _embeddedChapters = const [];
  List<MediaSegment> _serverSegments = const [];
  SeriesSkipRule? _manualSkipRule;
  String? _seriesTitle;

  Future<void> _openMedia({Duration? resumeAt});
  Future<void> _setQuality(PlaybackQuality? quality, int generation);
  Future<void> _stopTracking({bool failed = false});
  Future<void> _exitPlayer({bool navigate = true});
  Future<void> _selectEpisode(MediaItem episode);
  Future<void> _openSkipRuleDialog();

  String _errorForLog(Object error) => redactPlaybackError(
    error,
    secrets: [_client?.server.accessToken ?? '', _client?.server.apiKey ?? ''],
  );

  NativePlayer get _nativePlayer {
    final platform = _player.platform;
    if (platform is NativePlayer) return platform;
    throw UnsupportedError('Native playback controls are unavailable');
  }
}

class _PlayerPageState extends _PlayerPageBase
    with _PlayerProgressTracking, _PlayerPageControls, _PlayerSkipNext {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _currentItemId = ValueNotifier(widget.itemId);
    _progressRepository = ref.read(playbackProgressRepositoryProvider);
    _player = Player(configuration: subtitlePlayerConfiguration);
    _initSkipNext();
    _subtitleRendering = SubtitleRenderingController(
      getProperty: (name) => _nativePlayer.getProperty(name),
      setProperty: (name, value) => _nativePlayer.setProperty(name, value),
    )..addListener(_onSubtitleRenderingChanged);
    _subtitleSelection = SubtitleSelectionController(
      setTrack: (track) async {
        _subtitleRendering.reset();
        await _player.setSubtitleTrack(track);
        if (!mounted || _exiting) return;
        _syncSubtitleRendering();
      },
    );
    _superResolution = SuperResolutionController(
      applyShader: _applySuperResolution,
    )..addListener(_onSuperResolutionChanged);
    _statsReader = NativePlayerStatsReader(
      getProperty: (name) => _nativePlayer.getProperty(name),
    );
    _errorGate = PlaybackErrorGate(
      isStopped: () async {
        final native = _nativePlayer;
        return isPlaybackAborted(
          idle: await native.getProperty('idle-active') == 'yes',
          endReached: await native.getProperty('eof-reached') == 'yes',
          position: _player.state.position,
          duration: _player.state.duration,
        );
      },
      onFatal: (error) {
        if (!mounted || _exiting) return;
        setState(() {
          _loading = false;
          _error = error;
        });
      },
    );
    _controller = VideoController(_player);
    _controlsController = MediaKitControlsController(_player);
    _tracks = _player.state.tracks;
    _track = _player.state.track;
    _subscriptions.add(
      _player.stream.playing.listen((playing) {
        final changed = playing != _playing;
        _playing = playing;
        if (playing && mounted) setState(() => _loading = false);
        if (changed && _tracking) unawaited(_checkpoint(report: true));
        _feedSkipNextProgress();
      }),
    );
    _subscriptions.add(
      _player.stream.position.listen((position) {
        final pending = _pendingStartPosition;
        if (pending != null) {
          final threshold = _resumeThreshold(pending);
          final loadedAt = _fileLoadedAt;
          final settleExpired =
              loadedAt != null &&
              DateTime.now().difference(loadedAt) >= const Duration(seconds: 3);
          if (position >= threshold || settleExpired) {
            _pendingStartPosition = null;
            _position = position;
            _receivedPlayerPosition = true;
          }
        } else {
          _position = position;
          if (position > Duration.zero && _completed) {
            _completed = false;
          }
          if (_position + _positionOffset > Duration.zero ||
              _initialPosition == Duration.zero) {
            _receivedPlayerPosition = true;
          }
        }
        if (_tracking) {
          final currentTicks = _positionTicks;
          if ((currentTicks - _lastReportedTicks).abs() >=
              _durationToTicks(const Duration(seconds: 15))) {
            _lastLocalSaveTicks = currentTicks;
            unawaited(_checkpoint(report: true));
          } else if ((currentTicks - _lastLocalSaveTicks).abs() >=
              _durationToTicks(_localSaveInterval)) {
            _lastLocalSaveTicks = currentTicks;
            unawaited(_checkpoint());
          }
        }
        _feedSkipNextProgress();
      }),
    );
    _subscriptions.add(
      _player.stream.duration.listen((duration) {
        if (duration <= Duration.zero) return;
        _fileLoadedAt ??= DateTime.now();
        unawaited(_onMediaLoaded(duration, _openGeneration));
      }),
    );
    _subscriptions.add(
      _player.stream.completed.listen((completed) {
        if (!completed) return;
        _completed = true;
        if (_tracking) unawaited(_checkpoint(report: true));
        _feedSkipNextProgress();
      }),
    );
    _subscriptions.add(
      _player.stream.error.listen((error) {
        debugPrint('PLAYER_ERROR ${_errorForLog(error)}');
        if (isExternalSubtitleLoadError(
          error,
          _pendingSubtitles.map((subtitle) => subtitle.url),
        )) {
          return;
        }
        _errorGate.report(error);
      }),
    );
    _subscriptions.add(
      _player.stream.tracks.listen((tracks) {
        if (mounted) {
          setState(() => _tracks = tracks);
          unawaited(
            _subtitleSelection.updateTracks(tracks.subtitle).catchError((
              Object error,
              StackTrace stackTrace,
            ) {
              debugPrint(
                'PLAYER_SUBTITLE_SELECT_ERROR ${_errorForLog(error)}\n$stackTrace',
              );
            }),
          );
          _syncSubtitleRendering();
        }
      }),
    );
    _subscriptions.add(
      _player.stream.track.listen((track) {
        if (mounted) {
          setState(() => _track = track);
          _syncSubtitleRendering();
        }
      }),
    );
    unawaited(_openMedia(resumeAt: widget.initialStartPosition));
  }

  static Duration _resumeThreshold(Duration target) =>
      target > const Duration(seconds: 2)
      ? target - const Duration(seconds: 2)
      : Duration(microseconds: target.inMicroseconds ~/ 2);

  Future<void> _activateSubtitleSelection() async {
    try {
      await _subtitleSelection.activate(_player.state.tracks.subtitle);
    } catch (error, stackTrace) {
      // Subtitle selection must not abort video startup or an unawaited
      // duration callback. Later metadata updates can retry the selection.
      debugPrint(
        'PLAYER_SUBTITLE_SELECT_ERROR ${_errorForLog(error)}\n$stackTrace',
      );
    }
  }

  Future<void> _onMediaLoaded(Duration duration, int generation) async {
    if (!mounted ||
        generation != _openGeneration ||
        _subtitleMediaReadyGeneration != generation) {
      return;
    }
    await _activateSubtitleSelection();
    if (!mounted || generation != _openGeneration) return;
    if (!_subtitlesAttached && _pendingSubtitles.isNotEmpty) {
      _subtitlesAttached = true;
      for (final subtitle in _pendingSubtitles) {
        if (!mounted || generation != _openGeneration) return;
        try {
          await _nativePlayer.command([
            'sub-add',
            subtitle.url,
            'auto',
            subtitle.title ?? _externalSubtitleLabel,
            subtitle.language ?? 'und',
          ]);
        } catch (error, stackTrace) {
          debugPrint(
            'PLAYER_SUBTITLE_ADD_ERROR ${_errorForLog(error)}\n$stackTrace',
          );
        }
      }
    }
    _recomputeSkipSegments();
    unawaited(_loadEmbeddedMkvChapters(generation));
    final pending = _pendingStartPosition;
    if (pending == null) return;
    if (pending >= duration) {
      _pendingStartPosition = null;
      return;
    }
    if (!_fallbackStartSeekIssued &&
        _player.state.position < _resumeThreshold(pending)) {
      _fallbackStartSeekIssued = true;
      await _player.seek(pending);
    }
  }

  @override
  Future<void> _openMedia({Duration? resumeAt}) async {
    if (_exiting || !mounted) return;
    if (_tracking) {
      await _stopTracking(failed: _error != null)
          .timeout(_exitSyncTimeout, onTimeout: () {});
    }
    if (_exiting || !mounted) return;
    final generation = ++_openGeneration;
    final subtitleSelectionReady = _subtitleSelection.reset();
    _subtitleMediaReadyGeneration = -1;
    _subtitleRendering.reset();
    _statsReader.reset();
    _errorGate.reset();
    if (mounted) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    MediaServerClient? openedClient;
    PlaybackSource? source;
    var tracked = false;
    try {
      await subtitleSelectionReady;
      if (!mounted || generation != _openGeneration) return;
      final assets = await PlayerAssets.prepare();
      if (!mounted || generation != _openGeneration) return;
      _assets = assets;
      final platform = _nativePlayer;
      await platform.setProperty('sub-fonts-dir', assets.fontsDirectory.path);
      await platform.setProperty('sub-font', 'MiSans');
      // Preserve script styles/positioning and allow MKV font attachments.
      await platform.setProperty('sub-ass-override', 'no');
      await platform.setProperty('embeddedfonts', 'yes');
      await platform.setProperty('secondary-sid', 'no');
      await platform.setProperty('secondary-sub-visibility', 'no');
      await platform.setProperty('sub-visibility', 'yes');
      await applyPlaybackBuffer(
        platform.setProperty,
        ref.read(settingsProvider).playbackBufferMiB,
      );
      await _superResolution.syncCurrent();
      if (!mounted || generation != _openGeneration) return;

      if (_devMediaUrl.isNotEmpty) {
        _playMethod = PlayMethod.directPlay;
        await _player.open(Media(_devMediaUrl), play: true);
        if (!mounted || generation != _openGeneration) return;
        _subtitleMediaReadyGeneration = generation;
        await _activateSubtitleSelection();
        return;
      }

      final itemId = _currentItemId.value;
      if (itemId == null || itemId.isEmpty) {
        throw const FormatException('Missing media item');
      }

      // Offline-first: play the local cached file directly when available.
      if (isOfflineDownloadsSupported) {
        final activeServer = ref.read(activeServerProvider);
        final cached = ref.read(downloadManagerProvider).findCompleted(
          itemId,
          serverId: activeServer?.id,
          userId: activeServer?.userId,
        );
        if (cached != null) {
          final storage = ref.read(downloadStorageProvider);
          final localMediaPath = await storage.resolveMediaPath(cached);
          if (!mounted || generation != _openGeneration) return;
          if (localMediaPath != null) {
            final localSubs = <SubtitleSource>[];
            for (final sub in cached.subtitles) {
              final subPath = await storage.resolveSubtitlePath(cached, sub);
              if (subPath != null) {
                localSubs.add(
                  SubtitleSource(
                    url: Uri.file(subPath).toString(),
                    title: sub.title,
                    language: sub.language,
                    index: sub.index,
                    embedded: false,
                  ),
                );
              }
            }
            if (!mounted || generation != _openGeneration) return;
            final localTicks = await _loadLocalProgress(
              serverId: cached.serverId,
              userId: cached.userId,
              itemId: itemId,
            );
            if (!mounted || generation != _openGeneration) return;
            final startPosition = resumeAt ??
                (localTicks != null
                    ? Duration(microseconds: localTicks ~/ 10)
                    : Duration.zero);
            _offlinePlayback = true;
            _offlineRecord = cached;
            _client = null;
            _playbackSession = null;
            _playMethod = PlayMethod.directPlay;
            _serverId = cached.serverId;
            _userId = cached.userId;
            _progressItemId = itemId;
            _seriesId = cached.seriesId ?? cached.snapshot.seriesId;
            _runtimeTicks = cached.snapshot.runtimeTicks;
            _position = startPosition;
            _initialPosition = startPosition;
            _positionOffset = Duration.zero;
            _pendingStartPosition =
                startPosition > Duration.zero ? startPosition : null;
            _fallbackStartSeekIssued = false;
            _fileLoadedAt = null;
            _completed = false;
            _pendingSubtitles = localSubs;
            _externalSubtitleLabel = context.l10n.externalSubtitle;
            _subtitlesAttached = false;
            _receivedPlayerPosition = false;
            final offlineItem = cached.snapshot.toMediaItem();
            _prepareSkipNextForItem(
              generation: generation,
              itemId: itemId,
              isEpisode: offlineItem.isEpisode || _seriesId != null,
              itemChapters: offlineItem.chapters,
              client: null,
              serverId: cached.serverId,
              userId: cached.userId,
              seriesId: _seriesId,
              seriesTitle: offlineItem.seriesName ?? offlineItem.name,
              initialResumePosition: startPosition,
              knownDuration: offlineItem.runtime,
            );
            await _player.open(
              Media(
                Uri.file(localMediaPath).toString(),
                start: _pendingStartPosition,
              ),
              play: true,
            );
            if (!mounted || generation != _openGeneration) return;
            _subtitleMediaReadyGeneration = generation;
            await _activateSubtitleSelection();
            if (!mounted || generation != _openGeneration) return;
            if (_player.state.duration > Duration.zero) {
              _fileLoadedAt ??= DateTime.now();
              await _onMediaLoaded(_player.state.duration, generation);
            }
            if (!mounted || generation != _openGeneration) return;
            _syncSubtitleRendering();
            tracked = true;
            await _startTracking();
            return;
          }
        }
      }

      _offlinePlayback = false;
      _offlineRecord = null;
      final library = await ref.read(libraryViewsProvider.future);
      if (!mounted || generation != _openGeneration) return;
      final item = await library.client.item(library.userId, itemId);
      if (!mounted || generation != _openGeneration) return;
      final serverPosition = item.playbackPosition;
      final localTicks = await _loadLocalProgress(
        serverId: library.client.server.id,
        userId: library.userId,
        itemId: itemId,
      );
      final startPosition =
          resumeAt ??
          (localTicks == null
              ? serverPosition
              : Duration(microseconds: localTicks ~/ 10));
      if (!mounted || generation != _openGeneration) return;
      openedClient = library.client;
      source = await library.client.playbackSource(
        library.userId,
        itemId,
        startPosition: startPosition,
        maxStreamingBitrate: _quality?.bitrate,
        maxVideoHeight: _quality?.height,
      );
      if (!mounted || generation != _openGeneration) return;
      _client = library.client;
      _playbackSession = source.session;
      _playMethod = source.playMethod;
      _serverId = library.client.server.id;
      _userId = library.userId;
      _progressItemId = itemId;
      _seriesId = item.seriesId;
      _runtimeTicks = item.runtime == null
          ? null
          : _durationToTicks(item.runtime!);
      _position = source.initialPosition;
      _initialPosition = source.initialPosition;
      _positionOffset = source.positionOffset;
      _pendingStartPosition = source.startPosition > Duration.zero
          ? source.startPosition
          : null;
      _fallbackStartSeekIssued = false;
      _fileLoadedAt = null;
      _completed = false;
      _pendingSubtitles = source.subtitles;
      _externalSubtitleLabel = context.l10n.externalSubtitle;
      _subtitlesAttached = false;
      _receivedPlayerPosition = false;
      _prepareSkipNextForItem(
        generation: generation,
        itemId: itemId,
        isEpisode: item.isEpisode || item.seriesId != null,
        itemChapters: item.chapters,
        client: library.client,
        serverId: library.client.server.id,
        userId: library.userId,
        seriesId: item.seriesId,
        seriesTitle: item.seriesName ?? item.name,
        initialResumePosition: source.initialPosition,
        knownDuration: item.runtime,
      );
      await _player.open(
        Media(
          source.url,
          httpHeaders: source.headers,
          start: _pendingStartPosition,
        ),
        play: true,
      );
      if (!mounted || generation != _openGeneration) return;
      _subtitleMediaReadyGeneration = generation;
      await _activateSubtitleSelection();
      if (!mounted || generation != _openGeneration) return;
      if (_player.state.duration > Duration.zero) {
        _fileLoadedAt ??= DateTime.now();
        await _onMediaLoaded(_player.state.duration, generation);
      }
      if (!mounted || generation != _openGeneration) return;
      _syncSubtitleRendering();
      // From here a Stopped report (and its cleanup) owns this session.
      tracked = true;
      await _startTracking();
    } catch (error, stackTrace) {
      debugPrint('PLAYER_OPEN_ERROR ${_errorForLog(error)}\n$stackTrace');
      if (mounted && generation == _openGeneration) {
        setState(() {
          _loading = false;
          _error = error;
        });
      }
    } finally {
      // Superseded, disposed or failed opens never send a Stopped report.
      if (!tracked) _releaseUntrackedSource(openedClient, source);
    }
  }

  Future<int?> _loadLocalProgress({
    required String serverId,
    required String userId,
    required String itemId,
  }) => _progressRepository.tryLoad(
    serverId: serverId,
    userId: userId,
    itemId: itemId,
  );

  /// A negotiated stream that never reached playback tracking will not send a
  /// Stopped report, so release any transcoding job it may have started.
  void _releaseUntrackedSource(
    MediaServerClient? client,
    PlaybackSource? source,
  ) {
    if (client == null || source == null) return;
    unawaited(
      client.stopTranscoding(source.session).catchError((
        Object error,
        StackTrace stackTrace,
      ) {
        debugPrint(
          'PLAYER_TRANSCODE_CLEANUP_ERROR ${_errorForLog(error)}\n$stackTrace',
        );
      }),
    );
  }

  /// Renegotiates the current item with a new bitrate cap and resumes from the
  /// current position. Also usable after a failed open as a manual fallback.
  @override
  Future<void> _setQuality(PlaybackQuality? quality, int generation) async {
    if (!mounted ||
        generation != _openGeneration ||
        _loading ||
        _switchingQuality ||
        _switchingEpisode.value ||
        _exiting ||
        quality == _quality) {
      return;
    }
    final resumeAt = Duration(microseconds: _positionTicks ~/ 10);
    _switchingQuality = true;
    setState(() => _quality = quality);
    try {
      try {
        await _player.pause();
      } catch (error) {
        debugPrint('PLAYER_PAUSE_ON_QUALITY_ERROR ${_errorForLog(error)}');
      }
      await _openMedia(resumeAt: resumeAt);
    } finally {
      _switchingQuality = false;
      if (mounted) setState(() {});
    }
  }

  @override
  Future<void> _exitPlayer({bool navigate = true}) async {
    if (_exiting) return;
    _exiting = true;
    _openGeneration++;
    final stopping = _stopTracking(failed: _error != null);
    if (!mounted) return;
    final refreshLibrary = ref.read(_refreshPlaybackProvider);
    final userId = _userId;
    final itemId = _progressItemId;
    final seriesId = _seriesId;
    void refresh() {
      refreshLibrary(userId, itemId, seriesId);
    }

    unawaited(
      _player.pause().catchError((Object error, StackTrace stackTrace) {
        debugPrint(
          'PLAYER_PAUSE_ON_EXIT_ERROR ${_errorForLog(error)}\n$stackTrace',
        );
      }),
    );
    leavePlayer(
      localSave: _localTail,
      serverSync: stopping,
      refresh: refresh,
      navigate: () {
        if (!navigate) return;
        if (context.canPop()) {
          context.pop();
        } else {
          context.go('/home');
        }
      },
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!_tracking) return;
    switch (state) {
      case AppLifecycleState.inactive:
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        if (!_backgroundCheckpointed) {
          _backgroundCheckpointed = true;
          unawaited(_checkpoint(report: true));
        }
      case AppLifecycleState.detached:
        unawaited(_stopTracking(failed: _error != null));
      case AppLifecycleState.resumed:
        _backgroundCheckpointed = false;
    }
  }
}
