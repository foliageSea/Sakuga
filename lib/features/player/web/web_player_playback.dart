part of 'web_player_page.dart';

mixin _WebPlayerPlayback on _WebPlayerPageBase {
  @override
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
            _prepareSkipNextForActive(candidate, generation);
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

  @override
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
    _feedSkipNextProgress(active);
  }

  Duration _timelinePosition(_ActivePlayback active) => _controller.hasTimeline
      ? _controller.position + active.source.positionOffset
      : active.source.initialPosition;

  @override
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

  @override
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

  @override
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

  @override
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
