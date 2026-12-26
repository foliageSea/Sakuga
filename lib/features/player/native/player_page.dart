import 'dart:async';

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
import '../controls/player_stats.dart';
import 'player_buffer.dart';
import '../../../core/settings/settings.dart';
import 'player_native_stats.dart';
import 'player_screenshot.dart';
import '../controls/player_style.dart';
import '../controls/player_super_resolution_effect.dart';
import 'player_super_resolution.dart';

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

class _PlayerPageState extends ConsumerState<PlayerPage>
    with WidgetsBindingObserver {
  static const _devMediaUrl = String.fromEnvironment('DEV_MEDIA_URL');
  static const _localSaveInterval = Duration(seconds: 5);
  static const _serverSyncInterval = Duration(seconds: 10);
  static const _exitSyncTimeout = Duration(seconds: 7);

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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _currentItemId = ValueNotifier(widget.itemId);
    _progressRepository = ref.read(playbackProgressRepositoryProvider);
    _player = Player(configuration: subtitlePlayerConfiguration);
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

  String _errorForLog(Object error) => redactPlaybackError(
    error,
    secrets: [_client?.server.accessToken ?? '', _client?.server.apiKey ?? ''],
  );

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

  Future<void> _startTracking() async {
    _tracking = true;
    _stopped = false;
    _lastLocalSaveTicks = _positionTicks;
    _lastReportedTicks = _positionTicks;
    await _checkpoint(started: true);
    if (!_tracking || _stopped || !mounted) return;
    _progressTimer?.cancel();
    _progressTimer = Timer.periodic(
      _serverSyncInterval,
      (_) => unawaited(_checkpoint(report: true)),
    );
  }

  Future<void> _checkpoint({
    bool started = false,
    bool report = false,
    bool stopped = false,
    bool failed = false,
  }) {
    final client = _client;
    final session = _playbackSession;
    final serverId = _serverId;
    final userId = _userId;
    final itemId = _progressItemId;
    if (_offlinePlayback) {
      if (!_tracking || serverId == null || userId == null || itemId == null) {
        return Future.value();
      }
      final rawTicks = _positionTicks;
      final runtime = _runtimeTicks ?? _durationToTicks(_player.state.duration);
      final finished =
          !failed &&
          (_completed || (runtime > 0 && rawTicks >= (runtime * 0.98).round()));
      final persistedTicks = finished ? 0 : rawTicks;
      final localSave = _serializeLocal(() async {
        if (failed && !_receivedPlayerPosition) return;
        try {
          await _progressRepository.save(
            serverId: serverId,
            userId: userId,
            itemId: itemId,
            positionTicks: persistedTicks,
            played: finished,
            pendingSync: true,
          );
          if (mounted) {
            ref.invalidate(
              localPlaybackProgressTicksProvider((
                serverId: serverId,
                userId: userId,
                itemId: itemId,
              )),
            );
            ref.invalidate(
              localPlaybackProgressEntriesProvider((
                serverId: serverId,
                userId: userId,
              )),
            );
            unawaited(
              ref.read(offlineProgressSyncProvider.notifier).refreshPending(),
            );
          }
        } catch (error, stackTrace) {
          debugPrint(
            'PLAYER_OFFLINE_PROGRESS_WRITE_ERROR ${_errorForLog(error)}\n$stackTrace',
          );
        }
      });
      if (!stopped) return localSave;
      return _serializeSync(() async {
        await localSave;
        if (!mounted) return;
        if (finished) {
          unawaited(
            ref.read(downloadManagerProvider.notifier).onItemWatched(
              serverId: serverId,
              userId: userId,
              itemId: itemId,
            ),
          );
        }
        unawaited(
          ref.read(offlineProgressSyncProvider.notifier).syncPending(),
        );
      });
    }
    if (!_tracking ||
        client == null ||
        session == null ||
        serverId == null ||
        userId == null ||
        itemId == null) {
      return Future.value();
    }

    final isFnMovie = client.server.type == MediaServerType.fnmovie;
    final syncsProgress = client.server.type.syncsPlaybackProgress;
    final skipProgress =
        (isFnMovie || !syncsProgress) && failed && !_receivedPlayerPosition;
    final rawTicks = _positionTicks;
    final runtime = _runtimeTicks ?? _durationToTicks(_player.state.duration);
    final finished =
        !failed &&
        (_completed || (runtime > 0 && rawTicks >= (runtime * 0.98).round()));
    final persistedTicks = finished ? 0 : rawTicks;
    final sessionTicks = finished && runtime > 0 ? runtime : rawTicks;
    final isPaused = !_playing;
    final volume = _controlsController.volume;
    final revision = ++_progressRevision;
    final localSave = _serializeLocal(() async {
      if (skipProgress) return;
      try {
        await _progressRepository.save(
          serverId: serverId,
          userId: userId,
          itemId: itemId,
          positionTicks: persistedTicks,
        );
        if (mounted) {
          ref.invalidate(
            localPlaybackProgressTicksProvider((
              serverId: serverId,
              userId: userId,
              itemId: itemId,
            )),
          );
          ref.invalidate(
            localPlaybackProgressEntriesProvider((
              serverId: serverId,
              userId: userId,
            )),
          );
        }
      } catch (error, stackTrace) {
        debugPrint(
          'PLAYER_LOCAL_PROGRESS_WRITE_ERROR ${_errorForLog(error)}\n$stackTrace',
        );
      }
    });

    if (!syncsProgress) {
      if (!stopped) return localSave;
      return _serializeSync(() async {
        await localSave;
        try {
          await client.stopTranscoding(session);
        } catch (error, stackTrace) {
          debugPrint(
            'PLAYER_STREAM_CLEANUP_ERROR ${_errorForLog(error)}\n$stackTrace',
          );
        }
      });
    }
    if (!started && !report && !stopped) return localSave;
    _lastReportedTicks = rawTicks;
    return _serializeSync(() async {
      await localSave;
      // On exit, discard queued periodic/pause reports and send only the
      // newest Stopped snapshot after any request already in flight.
      if (!stopped && revision != _progressRevision) return;
      try {
        try {
          if (stopped) {
            try {
              await client.reportPlaybackStopped(
                session,
                position: Duration(microseconds: sessionTicks ~/ 10),
                failed: failed,
                volume: volume,
              );
            } finally {
              // Do not leave a server transcoding job behind when switching
              // quality, changing episodes or leaving the player.
              try {
                await client.stopTranscoding(session);
              } catch (error, stackTrace) {
                debugPrint(
                  'PLAYER_TRANSCODE_CLEANUP_ERROR ${_errorForLog(error)}\n$stackTrace',
                );
              }
            }
          } else if (started) {
            await client.reportPlaybackStarted(
              session,
              position: Duration(microseconds: sessionTicks ~/ 10),
              isPaused: isPaused,
              volume: volume,
            );
          } else {
            await client.reportPlaybackProgress(
              session,
              position: Duration(microseconds: sessionTicks ~/ 10),
              isPaused: isPaused,
              volume: volume,
            );
          }
        } catch (error, stackTrace) {
          debugPrint(
            'PLAYER_SESSION_SYNC_ERROR ${_errorForLog(error)}\n$stackTrace',
          );
        }
        if (skipProgress) return;
        await client.updatePlaybackPosition(
          userId,
          itemId,
          position: Duration(
            microseconds: (isFnMovie ? sessionTicks : persistedTicks) ~/ 10,
          ),
          played: finished ? true : null,
          session: session,
        );
        await _clearLocalIfCurrent(
          revision: revision,
          serverId: serverId,
          userId: userId,
          itemId: itemId,
          positionTicks: persistedTicks,
        );
      } catch (error, stackTrace) {
        debugPrint(
          'PLAYER_PROGRESS_SYNC_ERROR ${_errorForLog(error)}\n$stackTrace',
        );
      }
    });
  }

  Future<void> _clearLocalIfCurrent({
    required int revision,
    required String serverId,
    required String userId,
    required String itemId,
    required int positionTicks,
  }) => _serializeLocal(() async {
    if (revision != _progressRevision) return;
    await _progressRepository.clearIfMatches(
      serverId: serverId,
      userId: userId,
      itemId: itemId,
      positionTicks: positionTicks,
    );
  });

  Future<void> _serializeLocal(Future<void> Function() operation) {
    final next = _localTail.then((_) => operation());
    _localTail = next.catchError((Object error, StackTrace stackTrace) {
      debugPrint(
        'PLAYER_LOCAL_PROGRESS_QUEUE_ERROR ${_errorForLog(error)}\n$stackTrace',
      );
    });
    return next;
  }

  Future<void> _serializeSync(Future<void> Function() operation) {
    final next = _syncTail.then((_) => operation());
    _syncTail = next.catchError((Object error, StackTrace stackTrace) {
      debugPrint(
        'PLAYER_PROGRESS_QUEUE_ERROR ${_errorForLog(error)}\n$stackTrace',
      );
    });
    return next;
  }

  int get _positionTicks => _durationToTicks(
    _receivedPlayerPosition ? _position + _positionOffset : _initialPosition,
  );

  static int _durationToTicks(Duration duration) =>
      duration.inMicroseconds * 10;

  Future<void> _stopTracking({bool failed = false}) async {
    if (!_tracking || _stopped) return _syncTail;
    _stopped = true;
    _progressTimer?.cancel();
    final stopping = _checkpoint(stopped: true, failed: failed);
    _tracking = false;
    await stopping;
  }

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

  NativePlayer get _nativePlayer {
    final platform = _player.platform;
    if (platform is NativePlayer) return platform;
    throw UnsupportedError('Native playback controls are unavailable');
  }

  void _onSuperResolutionChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _setSuperResolution(SuperResolutionMode mode) async {
    if (_exiting) return;
    final previousMode = _superResolution.mode;
    try {
      final applied = await _superResolution.setMode(mode);
      if (applied && mounted && !_exiting && previousMode != mode) {
        _emitSuperResolutionEffect(previousMode: previousMode, nextMode: mode);
      }
    } catch (error, stackTrace) {
      debugPrint('PLAYER_SHADER_ERROR ${_errorForLog(error)}\n$stackTrace');
      if (mounted && !_exiting) {
        notifyUser(context, context.l10n.superResolutionError);
      }
    }
  }

  void _emitSuperResolutionEffect({
    required SuperResolutionMode previousMode,
    required SuperResolutionMode nextMode,
  }) {
    final l = context.l10n;
    final kind = nextMode == SuperResolutionMode.off
        ? SuperResolutionTransitionKind.disabled
        : previousMode == SuperResolutionMode.off
        ? SuperResolutionTransitionKind.enabled
        : SuperResolutionTransitionKind.switched;
    final title = switch (kind) {
      SuperResolutionTransitionKind.enabled => l.superResolutionEnabled,
      SuperResolutionTransitionKind.switched => l.superResolutionSwitched,
      SuperResolutionTransitionKind.disabled => l.superResolutionDisabled,
    };
    final subtitle = kind == SuperResolutionTransitionKind.disabled
        ? l.superResolutionOriginalQuality
        : _superResolutionModeLabel(context, nextMode);
    _superResolutionEffect.value = SuperResolutionTransitionEvent(
      id: ++_superResolutionEffectId,
      kind: kind,
      title: title,
      subtitle: subtitle,
    );
  }

  Future<void> _applySuperResolution(SuperResolutionMode mode) async {
    final assets = _assets;
    if (assets == null) return;
    await _nativePlayer.command([
      'change-list',
      'glsl-shaders',
      mode == SuperResolutionMode.off ? 'clr' : 'set',
      mode == SuperResolutionMode.off ? '' : assets.shaderListValue(mode),
    ]);
  }

  Future<void> _setAudio(AudioTrack track, int generation) async {
    if (!mounted ||
        generation != _openGeneration ||
        _loading ||
        _switchingEpisode.value ||
        _exiting) {
      return;
    }
    if (track.id != 'auto' &&
        track.id != 'no' &&
        !_tracks.audio.contains(track)) {
      return;
    }
    try {
      await _player.setAudioTrack(track);
    } catch (error, stackTrace) {
      debugPrint('PLAYER_AUDIO_ERROR ${_errorForLog(error)}\n$stackTrace');
      if (mounted && generation == _openGeneration) {
        notifyUser(context, context.l10n.audioTrackError);
      }
    }
  }

  void _onSubtitleRenderingChanged() {
    if (mounted) setState(() {});
  }

  void _syncSubtitleRendering() {
    unawaited(
      _subtitleRendering
          .synchronize(
            _player.state.track.subtitle,
            _player.state.tracks.subtitle,
          )
          .catchError((Object error, StackTrace stackTrace) {
            debugPrint(
              'PLAYER_SUBTITLE_RENDER_ERROR ${_errorForLog(error)}\n$stackTrace',
            );
          }),
    );
  }

  Future<void> _setSubtitle(SubtitleTrack track, int generation) async {
    if (!mounted ||
        generation != _openGeneration ||
        _loading ||
        _switchingEpisode.value ||
        _exiting) {
      return;
    }
    if (track.id != 'auto' &&
        track.id != 'no' &&
        !_tracks.subtitle.any((candidate) => candidate.id == track.id)) {
      return;
    }
    try {
      await _subtitleSelection.select(track);
      if (!mounted || generation != _openGeneration) return;
      _syncSubtitleRendering();
    } catch (error, stackTrace) {
      debugPrint('PLAYER_SUBTITLE_ERROR ${_errorForLog(error)}\n$stackTrace');
      if (mounted && generation == _openGeneration) {
        _syncSubtitleRendering();
        notifyUser(context, context.l10n.subtitleError);
      }
    }
  }

  Future<void> _selectEpisode(MediaItem episode) async {
    if (_switchingEpisode.value ||
        _exiting ||
        episode.id == _currentItemId.value) {
      return;
    }
    _switchingEpisode.value = true;
    try {
      await _player.pause();
      await _stopTracking(failed: _error != null)
          .timeout(_exitSyncTimeout, onTimeout: () {});
      if (!mounted || _exiting) return;
      final userId = _userId;
      final previousId = _currentItemId.value;
      if (userId != null && previousId != null) {
        ref.invalidate(
          libraryItemProvider((userId: userId, itemId: previousId)),
        );
      }
      ref.invalidate(resumeItemsProvider);
      ref.invalidate(seriesEpisodesProvider);
      ref.invalidate(localPlaybackProgressTicksProvider);
      ref.invalidate(localPlaybackProgressEntriesProvider);
      _currentItemId.value = episode.id;
      setState(() {});
      await _openMedia();
    } catch (error, stackTrace) {
      debugPrint('PLAYER_EPISODE_ERROR ${_errorForLog(error)}\n$stackTrace');
      if (mounted) notifyUser(context, failureMessage(context, error));
    } finally {
      if (mounted) _switchingEpisode.value = false;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _openGeneration++;
    _progressTimer?.cancel();
    if (_tracking && !_stopped) {
      unawaited(_stopTracking(failed: _error != null));
    }
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _errorGate.reset();
    _subtitleSelection.dispose();
    _subtitleRendering.removeListener(_onSubtitleRenderingChanged);
    _subtitleRendering.dispose();
    _superResolution.removeListener(_onSuperResolutionChanged);
    _superResolution.dispose();
    _superResolutionEffect.dispose();
    _controlsController.dispose();
    unawaited(_player.dispose());
    _currentItemId.dispose();
    _switchingEpisode.dispose();
    super.dispose();
  }

  void _setDisplayMode(VideoState state, PlayerVideoDisplayMode mode) {
    if (_displayMode == mode) return;
    final current = state.videoViewParametersNotifier.value;
    // VideoViewParameters.copyWith cannot clear aspectRatio back to null, so
    // construct a fresh instance whenever the display mode changes.
    state.videoViewParametersNotifier.value = VideoViewParameters(
      width: current.width,
      height: current.height,
      fit: mode.boxFit,
      fill: current.fill,
      alignment: current.alignment,
      aspectRatio: mode.aspectRatio,
      filterQuality: current.filterQuality,
      controls: current.controls,
      subtitleViewConfiguration: current.subtitleViewConfiguration,
    );
    setState(() => _displayMode = mode);
  }

  @override
  Widget build(BuildContext context) {
    final item = _item;
    return PopScope<void>(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) unawaited(_exitPlayer(navigate: false));
      },
      child: ColoredBox(
        color: const Color(0xff000000),
        child: Stack(
          children: [
            Positioned.fill(
              child: Video(
                controller: _controller,
                subtitleViewConfiguration: const SubtitleViewConfiguration(
                  visible: false,
                ),
                controls: (state) => PlayerScreenshotSurface(
                  captureFrame: () => _player.screenshot(
                    format: 'image/png',
                    includeLibassSubtitles: _subtitleRendering.nativeRendering,
                  ),
                  subtitles: _subtitleRendering.flutterVisible
                      ? PlayerSubtitles(player: _player)
                      : const SizedBox.expand(),
                  controlsBuilder: (context, copyScreenshot) => PlayerControls(
                    // The image clipboard channel is not implemented on Windows.
                    onScreenshot:
                        defaultTargetPlatform == TargetPlatform.windows
                        ? null
                        : copyScreenshot,
                    onToggleStats: _toggleStats,
                    controller: _controlsController,
                    gesturesEnabled: !_loading && !_exiting && _error == null,
                    playbackEnabled:
                        !_loading &&
                        !_switchingQuality &&
                        !_exiting &&
                        _error == null,
                    onToggleFullscreen: state.toggleFullscreen,
                    onExitFullscreen: state.exitFullscreen,
                    fullscreen: state.isFullscreen(),
                    header: _buildHeader(item, () async {
                      if (state.isFullscreen()) await state.exitFullscreen();
                      await _exitPlayer();
                    }, fullscreen: state.isFullscreen()),
                    trackActions: _buildTrackActions(),
                    itemId: _currentItemId,
                    switching: _switchingEpisode,
                    onSelectEpisode: _selectEpisode,
                    topLeftOverlay: _buildTopLeftOverlay(),
                    superResolutionEffect: _superResolutionEffect,
                    chapters: item?.chapters ?? const [],
                    trickplay: item?.trickplay,
                    displayMode: _displayMode,
                    onDisplayModeChanged: (mode) =>
                        _setDisplayMode(state, mode),
                  ),
                ),
              ),
            ),
            if (_loading)
              const Positioned.fill(child: Center(child: FCircularProgress())),
            if (_error != null)
              Positioned.fill(
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 360),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            FLucideIcons.circleAlert,
                            color: Color(0xFFFFFFFF),
                            size: 32,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            context.l10n.playbackError,
                            textAlign: TextAlign.center,
                            style: context.theme.typography.body.md.copyWith(
                              color: const Color(0xFFFFFFFF),
                            ),
                          ),
                          const SizedBox(height: 16),
                          FButton(
                            builder: responsiveButtonContent,
                            variant: .outline,
                            onPress: _openMedia,
                            child: Text(context.l10n.retry),
                          ),
                        ],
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

  Widget _buildHeader(
    MediaItem? item,
    VoidCallback onBack, {
    required bool fullscreen,
  }) {
    final generation = _openGeneration;
    final controlStyle = ref.watch(
      settingsProvider.select((s) => s.playerControlStyle),
    );
    return PlayerHeaderBar(
      fullscreen: fullscreen,
      enableWindowDrag: true,
      leading: FButton.icon(
        key: const ValueKey('player-back'),
        variant: .ghost,
        style: playerOverlayButtonStyleFor(controlStyle),
        size: .sm,
        onPress: onBack,
        semanticsLabel: context.l10n.back,
        child: const Icon(
          FLucideIcons.arrowLeft,
          size: 18,
          color: Color(0xFFFFFFFF),
        ),
      ),
      title: item == null
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    _title(item),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.theme.typography.body.md.copyWith(
                      color: const Color(0xFFFFFFFF),
                    ),
                  ),
                ),
                if (_offlinePlayback) ...[
                  const SizedBox(width: 8),
                  DecoratedBox(
                    key: const ValueKey('player-offline-badge'),
                    decoration: BoxDecoration(
                      color: const Color(0x55FFFFFF),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      child: Text(
                        context.l10n.downloadOfflineBadge,
                        style: context.theme.typography.body.xs.copyWith(
                          color: const Color(0xFFFFFFFF),
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
      actions: [
        if (isDlnaCastSupported &&
            _devMediaUrl.isEmpty &&
            _currentItemId.value != null &&
            _currentItemId.value!.isNotEmpty)
          FButton.icon(
            key: const ValueKey('player-cast'),
            variant: .ghost,
            style: playerOverlayButtonStyleFor(controlStyle),
            size: .sm,
            semanticsLabel: context.l10n.castAction,
            onPress: _exiting ? null : _castCurrentItem,
            child: Icon(
              FLucideIcons.cast,
              size: 18,
              color: ref.watch(castControllerProvider.select((s) => s.isCasting))
                  ? context.theme.colors.primary
                  : const Color(0xFFFFFFFF),
            ),
          ),
        PlayerSuperResolutionMenu(
          mode: _superResolution.mode,
          enabled: !_exiting && !_superResolution.switching,
          style: controlStyle,
          onChanged: _setSuperResolution,
        ),
        if (!_offlinePlayback &&
            _devMediaUrl.isEmpty &&
            (ref.watch(activeServerProvider)?.type.supportsPlaybackQuality ??
                true))
          ValueListenableBuilder<bool>(
            valueListenable: _switchingEpisode,
            builder: (context, switching, _) => PlayerQualityMenu(
              selected: _quality,
              enabled:
                  !_loading && !_switchingQuality && !switching && !_exiting,
              style: controlStyle,
              onChanged: (quality) => _setQuality(quality, generation),
            ),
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
    final itemId = _currentItemId.value;
    if (itemId == null || itemId.isEmpty || _exiting || !mounted) return;
    final resumePosition = _receivedPlayerPosition
        ? _position + _positionOffset
        : _initialPosition;
    final wasPlaying = _playing;
    if (wasPlaying) {
      await _player.pause();
    }
    if (!mounted) return;
    final started = await showCastDevicePicker(
      context,
      itemId: itemId,
      startPosition: resumePosition,
      replaceCurrentRoute: true,
      beforeStartCast: () async {
        await _player.pause();
      },
    );
    if (!started && wasPlaying && mounted && !_exiting) {
      await _player.play();
    }
  }

  Widget? _buildTopLeftOverlay() {
    final showGpu = _superResolution.mode != SuperResolutionMode.off;
    if (!showGpu && !_showStats) return null;
    final stats = _showStats
        ? PlayerStatsOverlay(readStats: _readPlaybackStats)
        : null;
    if (!showGpu) return stats;
    if (stats == null) return const PlayerGpuUsage();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [const PlayerGpuUsage(), stats],
    );
  }

  Future<PlayerStatsSnapshot> _readPlaybackStats() {
    final bufferAhead = _player.state.buffer - _player.state.position;
    final mode = _superResolution.mode;
    return _statsReader.read(
      playMethod: _playMethod,
      superResolutionMode: mode,
      playing: _playing,
      bufferAhead: bufferAhead > Duration.zero ? bufferAhead : Duration.zero,
      shaderSummary: mode == SuperResolutionMode.off
          ? null
          : _superResolutionModeLabel(context, mode),
    );
  }

  static String _superResolutionModeLabel(
    BuildContext context,
    SuperResolutionMode mode,
  ) => switch (mode) {
    SuperResolutionMode.off => context.l10n.superResolutionOff,
    SuperResolutionMode.efficiency => context.l10n.superResolutionEfficiency,
    SuperResolutionMode.quality => context.l10n.superResolutionQuality,
    SuperResolutionMode.artCnnEfficiency =>
      context.l10n.superResolutionArtCnnEfficiency,
    SuperResolutionMode.artCnnQuality =>
      context.l10n.superResolutionArtCnnQuality,
    SuperResolutionMode.fsrcnnxEfficiency =>
      context.l10n.superResolutionFsrcnnxEfficiency,
    SuperResolutionMode.fsrcnnxQuality =>
      context.l10n.superResolutionFsrcnnxQuality,
  };

  List<Widget> _buildTrackActions() {
    final generation = _openGeneration;
    final controlStyle = ref.watch(
      settingsProvider.select((s) => s.playerControlStyle),
    );
    return [
      ValueListenableBuilder<bool>(
        valueListenable: _switchingEpisode,
        builder: (context, switching, _) => PlayerAudioMenu(
          tracks: _tracks.audio,
          selected: _track.audio,
          enabled: !_loading && !switching && !_exiting,
          style: controlStyle,
          onChanged: (track) => _setAudio(track, generation),
        ),
      ),
      _SubtitleMenu(
        tracks: _tracks.subtitle,
        selected: _subtitleSelection.automatic
            ? SubtitleTrack.auto()
            : _track.subtitle,
        showStyle: _subtitleRendering.flutterVisible,
        style: controlStyle,
        onChanged: (track) => _setSubtitle(track, generation),
      ),
    ];
  }

  /// The item the route asked for, once the library session is available.
  MediaItem? get _item {
    if (_offlinePlayback && _offlineRecord != null) {
      return _offlineRecord!.snapshot.toMediaItem();
    }
    final currentItemId = _currentItemId.value;
    if (currentItemId == null || currentItemId.isEmpty) return null;
    final userId = ref.watch(libraryViewsProvider).value?.userId;
    if (userId == null) return null;
    return ref
        .watch(libraryItemProvider((userId: userId, itemId: currentItemId)))
        .value;
  }

  String _title(MediaItem item) {
    final code = item.episodeCode;
    return code == null ? item.name : '$code · ${item.name}';
  }
}

class PlayerSuperResolutionMenu extends StatelessWidget {
  const PlayerSuperResolutionMenu({
    required this.mode,
    required this.onChanged,
    this.enabled = true,
    this.style = PlayerControlStyle.classic,
    super.key,
  });

  final SuperResolutionMode mode;
  final bool enabled;
  final PlayerControlStyle style;
  final Future<void> Function(SuperResolutionMode mode) onChanged;

  static const _groups = <List<SuperResolutionMode>>[
    [SuperResolutionMode.off],
    [SuperResolutionMode.efficiency, SuperResolutionMode.quality],
    [SuperResolutionMode.artCnnEfficiency, SuperResolutionMode.artCnnQuality],
    [SuperResolutionMode.fsrcnnxEfficiency, SuperResolutionMode.fsrcnnxQuality],
  ];

  @override
  Widget build(BuildContext context) => PlayerPopoverHold(
    builder: (context, control) => FPopoverMenu(
      control: control,
      maxHeight: playerPopoverMenuMaxHeight(context),
    menuAnchor: .topRight,
    childAnchor: .bottomRight,
    menuBuilder: (context, controller, _) => [
      for (final group in _groups)
        FItemGroup(
          children: [
            for (final value in group)
              FItem(
                key: ValueKey('super-resolution-${value.name}'),
                title: Text(_label(context, value)),
                subtitle: switch (_subtitle(context, value)) {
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
      key: const ValueKey('super-resolution-menu'),
      variant: .ghost,
      style: playerOverlayButtonStyleFor(style),
      size: .sm,
      onPress: enabled ? controller.toggle : null,
      semanticsLabel: context.l10n.superResolution,
      mainAxisSize: MainAxisSize.min,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SuperResolutionIcon(
            size: 18,
            color: mode == SuperResolutionMode.off
                ? const Color(0xFFFFFFFF)
                : context.theme.colors.primary,
          ),
          if (mode != SuperResolutionMode.off) ...[
            const SizedBox(width: 6),
            Text(
              _activeLabel(context, mode),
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

  String _label(BuildContext context, SuperResolutionMode mode) =>
      switch (mode) {
        SuperResolutionMode.off => context.l10n.superResolutionOff,
        SuperResolutionMode.efficiency =>
          context.l10n.superResolutionEfficiency,
        SuperResolutionMode.quality => context.l10n.superResolutionQuality,
        SuperResolutionMode.artCnnEfficiency =>
          context.l10n.superResolutionArtCnnEfficiency,
        SuperResolutionMode.artCnnQuality =>
          context.l10n.superResolutionArtCnnQuality,
        SuperResolutionMode.fsrcnnxEfficiency =>
          context.l10n.superResolutionFsrcnnxEfficiency,
        SuperResolutionMode.fsrcnnxQuality =>
          context.l10n.superResolutionFsrcnnxQuality,
      };

  String? _subtitle(BuildContext context, SuperResolutionMode mode) =>
      switch (mode) {
        SuperResolutionMode.off => null,
        SuperResolutionMode.efficiency =>
          context.l10n.superResolutionAnime4kEfficiencySubtitle,
        SuperResolutionMode.quality =>
          context.l10n.superResolutionAnime4kQualitySubtitle,
        SuperResolutionMode.artCnnEfficiency =>
          context.l10n.superResolutionArtCnnEfficiencySubtitle,
        SuperResolutionMode.artCnnQuality =>
          context.l10n.superResolutionArtCnnQualitySubtitle,
        SuperResolutionMode.fsrcnnxEfficiency =>
          context.l10n.superResolutionFsrcnnxEfficiencySubtitle,
        SuperResolutionMode.fsrcnnxQuality =>
          context.l10n.superResolutionFsrcnnxQualitySubtitle,
      };

  String _activeLabel(BuildContext context, SuperResolutionMode mode) =>
      switch (mode) {
        SuperResolutionMode.off => '',
        SuperResolutionMode.efficiency =>
          context.l10n.superResolutionEfficiencyActive,
        SuperResolutionMode.quality =>
          context.l10n.superResolutionQualityActive,
        SuperResolutionMode.artCnnEfficiency =>
          context.l10n.superResolutionArtCnnEfficiencyActive,
        SuperResolutionMode.artCnnQuality =>
          context.l10n.superResolutionArtCnnQualityActive,
        SuperResolutionMode.fsrcnnxEfficiency =>
          context.l10n.superResolutionFsrcnnxEfficiencyActive,
        SuperResolutionMode.fsrcnnxQuality =>
          context.l10n.superResolutionFsrcnnxQualityActive,
      };
}

class _SubtitleMenu extends StatelessWidget {
  const _SubtitleMenu({
    required this.tracks,
    required this.selected,
    required this.onChanged,
    required this.showStyle,
    required this.style,
  });

  final bool showStyle;
  final PlayerControlStyle style;
  final List<SubtitleTrack> tracks;
  final SubtitleTrack selected;
  final Future<void> Function(SubtitleTrack track) onChanged;

  @override
  Widget build(BuildContext context) {
    final choices = <SubtitleTrack>[
      SubtitleTrack.no(),
      SubtitleTrack.auto(),
      ...tracks.where((track) => track.id != 'no' && track.id != 'auto'),
    ];
    final labels = [
      for (var index = 0; index < choices.length; index++)
        formatSubtitleTrack(context.l10n, choices[index], index - 1),
    ];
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
      popoverBuilder: (context, controller) {
        final trackItems = [
          for (var index = 0; index < choices.length; index++)
            FItem(
              key: ValueKey('subtitle-${choices[index].id}'),
              title: Text(
                labels[index].title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: labels[index].details == null
                  ? null
                  : Text(labels[index].details!),
              selected: selected == choices[index],
              suffix: selected == choices[index]
                  ? const Icon(FLucideIcons.check, size: 16)
                  : null,
              onPress: () {
                controller.hide();
                unawaited(onChanged(choices[index]));
              },
            ),
        ];
        return ConstrainedBox(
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
                    children: trackItems,
                  ),
                ),
              ),
              if (showStyle) ...[
                Container(
                  height: 1,
                  color: context.theme.colors.border,
                ),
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
        );
      },
      builder: (context, controller, _) => FButton.icon(
        key: const ValueKey('subtitle-menu'),
        variant: .ghost,
        style: playerOverlayButtonStyleFor(style),
        size: .sm,
        onPress: controller.toggle,
        semanticsLabel: context.l10n.subtitles,
        child: Icon(
          selected.id == 'no'
              ? FLucideIcons.captionsOff
              : FLucideIcons.captions,
          size: 18,
          color: const Color(0xFFFFFFFF),
        ),
      ),
    ),
    );
  }
}
