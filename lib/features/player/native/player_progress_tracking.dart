part of 'player_page.dart';

mixin _PlayerProgressTracking on _PlayerPageBase {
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

  @override
  Future<void> _stopTracking({bool failed = false}) async {
    if (!_tracking || _stopped) return _syncTail;
    _stopped = true;
    _progressTimer?.cancel();
    final stopping = _checkpoint(stopped: true, failed: failed);
    _tracking = false;
    await stopping;
  }
}
