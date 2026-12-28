part of 'cast_controller.dart';

mixin _CastControllerTransport on _CastControllerBase {
  Future<void> _pushCurrentToDevice({
    required DlnaDevice device,
    required Duration seekTo,
    required int generation,
    bool stopBeforePush = false,
  }) async {
    final current = state.session;
    final res = _resources;
    if (current == null || res == null) return;
    final pushRev = ++_pushRevision;
    bool isStale() =>
        !ref.mounted || generation != _generation || pushRev != _pushRevision;

    res.pendingInitialSeek = null;
    res.pendingInitialSeekAttempts = 0;
    res.pendingInitialSeekStartedAt = null;

    final gateway = ref.read(dlnaTransportGatewayProvider);
    if (stopBeforePush) {
      try {
        await gateway.stop(device);
      } catch (_) {}
      if (isStale()) return;
    }

    // Close previous LAN proxy before creating a new one (e.g. subtitle/audio switch).
    final prevTarget = res.lanTarget;
    res.lanTarget = null;
    if (prevTarget?.close != null) {
      await prevTarget!.close!();
      if (isStale()) return;
    }

    // Stop any previous negotiated transcode session before starting a new one.
    final prevTranscode = res.activeTranscodeSession;
    res.activeTranscodeSession = null;
    if (prevTranscode != null && res.client != null) {
      try {
        await res.client!.stopTranscoding(prevTranscode);
      } catch (_) {}
      if (isStale()) return;
    }

    // Stop any previous local FFmpeg transcode session before starting a new one.
    final prevLocalTranscode = res.localTranscodeSession;
    res.localTranscodeSession = null;
    res.localTranscodeOffset = Duration.zero;
    if (prevLocalTranscode != null) {
      try {
        await prevLocalTranscode.close();
      } catch (_) {}
      if (isStale()) return;
    }

    final activeSubIdx = current.selectedSubtitleIndex;
    final activeSub = current.activeSubtitle;
    final hasEmbeddedSubtitles = current.subtitles.any(
      (s) => s.embedded != false,
    );
    final audioChanged =
        current.selectedAudioIndex != null &&
        current.selectedAudioIndex != current.defaultAudioIndex;

    String sourceUrl;
    Map<String, String> headers;
    var subtitleHandledByServer = false;
    DesktopTranscodeSession? localSession;
    if (res.localMediaPath != null) {
      sourceUrl = Uri.file(res.localMediaPath!).toString();
      headers = const {};
    } else {
      sourceUrl = res.playbackSource!.url;
      headers = res.playbackSource!.headers;
    }

    // Prefer local FFmpeg transcode/remux across all server types (including
    // Jellyfin/Emby) when enabled and supported locally, offloading transcoding
    // from the media server. Falls back to Jellyfin/Emby server-side
    // PlaybackInfo negotiation when local FFmpeg is unavailable or fails.
    final isMediaBrowser = res.client is MediaBrowserClient;
    final wantsLocalBurnSubtitle =
        activeSub != null &&
        (activeSub.embedded == true ||
            (activeSub.embedded == false && isAssLikeSubtitle(activeSub)) ||
            (isMediaBrowser && activeSub.url.isNotEmpty));
    final wantsLocalRemux =
        audioChanged || (activeSub == null && hasEmbeddedSubtitles);
    if ((wantsLocalBurnSubtitle || wantsLocalRemux) &&
        desktop_ffmpeg.isLocalFfmpegSupported) {
      final settings = ref.read(settingsProvider);
      if (settings.castLocalTranscodeEnabled) {
        final nativeLibDir = await ref
            .read(castPlatformBridgeProvider)
            .getNativeLibraryDir();
        if (isStale()) return;
        final caps = await desktop_ffmpeg.detectDesktopFfmpeg(
          customFfmpegPath: settings.ffmpegPath,
          androidNativeLibDir: nativeLibDir,
        );
        if (isStale()) return;
        final canHandleSub =
            !wantsLocalBurnSubtitle ||
            (isBitmapSubtitleCodec(activeSub.codec)
                ? (caps?.hasOverlayFilter ?? false)
                : (caps?.hasSubtitlesFilter ?? false));
        if (caps != null && caps.canTranscode && canHandleSub) {
          final inputForFfmpeg = res.localMediaPath ?? sourceUrl;
          final subForFfmpeg = wantsLocalBurnSubtitle ? activeSub : null;
          final subOrdinal = subForFfmpeg?.index != null
              ? res.subtitleOrdinals[subForFfmpeg!.index!]
              : null;
          final externalSubLocal =
              wantsLocalBurnSubtitle && activeSubIdx != null
              ? res.localSubtitlePaths[activeSubIdx]
              : null;
          try {
            localSession = await desktop_ffmpeg.startDesktopCastTranscode(
              capabilities: caps,
              inputUrlOrPath: inputForFfmpeg,
              headers: headers,
              audioStreamIndex: current.selectedAudioIndex,
              subtitle: subForFfmpeg,
              subtitleOrdinal: subOrdinal,
              externalSubtitleLocalPath: externalSubLocal,
              startPosition: seekTo,
            );
          } catch (_) {
            localSession = null;
          }
          if (isStale()) {
            if (localSession != null) {
              unawaited(localSession.close().catchError((_) {}));
            }
            return;
          }
          if (localSession != null) {
            res.localTranscodeSession = localSession;
            res.localTranscodeOffset = seekTo;
            subtitleHandledByServer = true;
          }
        }
      }
    }

    if (localSession == null && res.localMediaPath == null) {
      final client = res.client;
      final needsServerSubtitle =
          activeSub?.index != null ||
          (activeSub == null && hasEmbeddedSubtitles);

      PlaybackSource? negotiated;
      if (client is MediaBrowserClient &&
          (needsServerSubtitle || audioChanged)) {
        final rawSession = res.playbackSource?.session;
        final mediaSourceId =
            res.playbackSource?.mediaSourceId ??
            (rawSession is MediaBrowserPlaybackSession
                ? rawSession.mediaSourceId
                : null);
        try {
          negotiated = await client.castPlaybackSource(
            res.userId,
            res.itemId,
            mediaSourceId: mediaSourceId,
            audioStreamIndex: current.selectedAudioIndex,
            subtitleStreamIndex: activeSub?.index,
            startPosition: seekTo,
          );
        } catch (_) {
          negotiated = null;
        }
        if (isStale()) {
          if (negotiated != null) {
            unawaited(
              client.stopTranscoding(negotiated.session).catchError((_) {}),
            );
          }
          return;
        }
      }

      if (negotiated != null) {
        res.activeTranscodeSession = negotiated.session;
        sourceUrl = negotiated.url;
        headers = negotiated.headers;
        subtitleHandledByServer = needsServerSubtitle;
      } else {
        final rawUrl = res.playbackSource!.url;
        final parsed = Uri.parse(rawUrl);
        final audioAdjusted =
            (current.serverType == MediaServerType.jellyfin ||
                current.serverType == MediaServerType.emby)
            ? applyJellyfinEmbyAudioTrack(
                parsed,
                selectedAudioIndex: current.selectedAudioIndex,
                defaultAudioIndex: current.defaultAudioIndex,
              )
            : parsed;
        sourceUrl = audioAdjusted.toString();
        headers = res.playbackSource!.headers;
      }
    }

    final subtitleLocalPath =
        !subtitleHandledByServer && activeSubIdx != null
        ? res.localSubtitlePaths[activeSubIdx]
        : null;
    final subtitleUrl =
        !subtitleHandledByServer &&
            subtitleLocalPath == null &&
            activeSub != null &&
            activeSub.url.isNotEmpty
        ? normalizeDlnaSubtitleUrl(
            activeSub.url,
            serverType: current.serverType,
          )
        : null;

    final resolver = ref.read(lanCastResolverProvider);
    final lanTarget = await resolver(
      targetDeviceHost: device.host,
      sourceUrl: sourceUrl,
      headers: headers,
      filenameHint: current.item.name,
      localFilePath: localSession == null ? res.localMediaPath : null,
      localHlsDirectoryPath: localSession?.hlsDirectoryPath,
      localHlsPlaylistName: localSession?.playlistFileName ?? 'index.m3u8',
      subtitleUrl: subtitleUrl,
      subtitleLocalPath: subtitleLocalPath,
    );
    if (isStale()) {
      if (lanTarget.close != null) await lanTarget.close!();
      return;
    }
    res.lanTarget = lanTarget;

    final displayTitle = current.item.episodeCode == null
        ? current.item.name
        : '${current.item.seriesName ?? current.item.name} · ${current.item.episodeCode} ${current.item.name}';
    final metadata = DlnaMetadata(
      title: displayTitle,
      mimeType: lanTarget.mimeType,
      subtitleUrl: lanTarget.subtitleUri?.toString(),
      duration: current.duration > Duration.zero ? current.duration : null,
    );

    await gateway.setAvTransportUri(
      device,
      lanTarget.mediaUri,
      metadata: metadata,
    );
    if (isStale()) return;
    await gateway.play(device);
    if (isStale()) return;

    if (localSession == null && seekTo > const Duration(seconds: 2)) {
      res.pendingInitialSeek = seekTo;
      res.pendingInitialSeekAttempts = 0;
      res.pendingInitialSeekStartedAt = DateTime.now();
      // Some renderers need a brief moment after Play before accepting Seek.
      // Only fire the eager seek if the renderer already reports ready;
      // otherwise let _pollOnce issue and verify the seek once playback starts.
      await Future<void>.delayed(const Duration(milliseconds: 350));
      if (isStale()) return;
      try {
        final transport = await gateway.getTransportInfo(device);
        if (isStale()) return;
        final posInfo = await gateway.getPositionInfo(device);
        if (isStale()) return;
        final ready =
            posInfo.position > Duration.zero ||
            (posInfo.duration > Duration.zero &&
                (transport == DlnaTransportState.playing ||
                    transport == DlnaTransportState.paused));
        if (ready) {
          res.pendingInitialSeekAttempts++;
          await gateway.seek(device, seekTo);
        }
      } catch (_) {}
    }

    if (isStale()) return;
    _consecutiveStoppedPolls = 0;
    _consecutivePollErrors = 0;
    final transcodeLabel = localSession == null
        ? null
        : switch (localSession.mode) {
            DesktopTranscodeMode.remux => 'FFmpeg (${localSession.videoEncoder})',
            DesktopTranscodeMode.burnTextSubtitle =>
              'FFmpeg (${localSession.videoEncoder} · ASS/SRT)',
            DesktopTranscodeMode.burnBitmapSubtitle =>
              'FFmpeg (${localSession.videoEncoder} · PGS/Bitmap)',
          };
    state = state.copyWith(
      session: state.session?.copyWith(
        routeMode: lanTarget.routeMode,
        localRelayIp: lanTarget.localHostIp,
        mediaHost: lanTarget.mediaUri.host,
        localTranscodeLabel: transcodeLabel,
        transportState: DlnaTransportState.playing,
        busy: false,
        error: null,
      ),
    );
  }

  Future<void> _syncInitialVolume(DlnaDevice device, int generation) async {
    if (!device.supportsVolume) return;
    final gateway = ref.read(dlnaTransportGatewayProvider);
    try {
      final volume = await gateway.getVolume(device);
      final muted = await gateway.getMute(device);
      if (!ref.mounted || generation != _generation) return;
      state = state.copyWith(
        session: state.session?.copyWith(
          volume: volume,
          muted: muted,
          volumeSupported: true,
        ),
      );
    } catch (_) {
      if (!ref.mounted || generation != _generation) return;
      state = state.copyWith(
        session: state.session?.copyWith(volumeSupported: false),
      );
    }
  }

  void _startPolling() {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(_pollInterval, (_) => unawaited(_pollOnce()));
  }

  Future<void> _pollOnce() async {
    if (_pollingInFlight) return;
    final current = state.session;
    if (current == null || current.busy) return;
    _pollingInFlight = true;
    final gen = _generation;

    try {
      final gateway = ref.read(dlnaTransportGatewayProvider);
      final posInfo = await gateway.getPositionInfo(current.device);
      final transport = await gateway.getTransportInfo(current.device);
      if (!ref.mounted || gen != _generation) return;
      _consecutivePollErrors = 0;

      final latest = state.session;
      if (latest == null) return;

      if (transport == DlnaTransportState.playing) {
        _hasObservedPlaying = true;
      }

      final res = _resources;
      final localOffset =
          res != null && res.isLocalTranscoding
          ? res.localTranscodeOffset
          : Duration.zero;
      final isLocalTranscode = res != null && res.isLocalTranscoding;
      final nextDuration = isLocalTranscode
          ? (latest.duration > Duration.zero
                ? latest.duration
                : posInfo.duration)
          : (posInfo.duration > Duration.zero
                ? posInfo.duration
                : latest.duration);
      final hasRemotePosition =
          posInfo.position > Duration.zero ||
          transport == DlnaTransportState.playing;
      final remotePosition = localOffset + posInfo.position;
      var nextPosition = hasRemotePosition ? remotePosition : latest.position;
      final pendingInitial = res?.pendingInitialSeek;
      if (pendingInitial != null && res != null) {
        final now = DateTime.now();
        // Only treat the initial seek as reached based on the actual remote
        // position reported by the renderer — never the local fallback value
        // while the renderer is still TRANSITIONING at 00:00.
        final reachedInitial =
            posInfo.position > Duration.zero &&
            (remotePosition - pendingInitial).abs() <=
                const Duration(seconds: 8);
        final timedOut =
            res.pendingInitialSeekStartedAt != null &&
            now.difference(res.pendingInitialSeekStartedAt!) >
                _initialSeekTimeout;
        if (reachedInitial ||
            timedOut ||
            res.pendingInitialSeekAttempts >= _maxInitialSeekAttempts) {
          res.pendingInitialSeek = null;
          res.pendingInitialSeekAttempts = 0;
          res.pendingInitialSeekStartedAt = null;
        } else {
          final ready =
              posInfo.position > Duration.zero ||
              (posInfo.duration > Duration.zero &&
                  (transport == DlnaTransportState.playing ||
                      transport == DlnaTransportState.paused));
          if (ready) {
            res.pendingInitialSeekAttempts++;
            try {
              await gateway.seek(current.device, pendingInitial);
            } catch (_) {}
            if (!ref.mounted || gen != _generation) return;
          }
          nextPosition = pendingInitial;
        }
      }
      if (_seekHoldUntil != null) {
        final now = DateTime.now();
        final target = _pendingSeekTarget;
        final reachedTarget =
            target != null &&
            (nextPosition - target).abs() <= const Duration(seconds: 3);
        if (reachedTarget || !now.isBefore(_seekHoldUntil!)) {
          _seekHoldUntil = null;
          _pendingSeekTarget = null;
        } else {
          nextPosition = latest.position;
        }
      }

      state = state.copyWith(
        session: latest.copyWith(
          position: nextPosition,
          duration: nextDuration,
          transportState: transport == DlnaTransportState.unknown
              ? latest.transportState
              : transport,
          error: null,
        ),
      );

      final now = DateTime.now();
      if (now.difference(_lastProgressSyncAt) >= _progressSyncInterval) {
        _lastProgressSyncAt = now;
        await _persistProgress(finalStop: false);
      }

      // Auto-advance or disconnect when the receiver finishes or stops.
      final remoteStopped =
          transport == DlnaTransportState.stopped ||
          transport == DlnaTransportState.noMedia;
      if (!remoteStopped) {
        _consecutiveStoppedPolls = 0;
      } else if (_hasObservedPlaying &&
          _seekHoldUntil == null &&
          res?.pendingInitialSeek == null) {
        final reachedEnd =
            nextDuration > const Duration(seconds: 30) &&
            nextPosition.inMilliseconds >= nextDuration.inMilliseconds * 0.94;
        if (reachedEnd) {
          if (latest.hasNextEpisode) {
            _hasObservedPlaying = false;
            _consecutiveStoppedPolls = 0;
            await _persistProgress(finalStop: true, forcePlayed: true);
            if (!ref.mounted || gen != _generation) return;
            await nextEpisode();
          } else {
            await _endSessionFromRemote(forcePlayed: true);
          }
          return;
        }
        _consecutiveStoppedPolls++;
        if (_consecutiveStoppedPolls >= _maxConsecutiveStoppedPolls) {
          await _endSessionFromRemote(forcePlayed: false);
          return;
        }
      }
    } catch (_) {
      if (!ref.mounted || gen != _generation) return;
      // Tolerate transient LAN hiccups, but disconnect once the receiver stays
      // unreachable across consecutive polls.
      _consecutivePollErrors++;
      if (_consecutivePollErrors >= _maxConsecutivePollErrors) {
        await _endSessionFromRemote(forcePlayed: false);
      }
    } finally {
      _pollingInFlight = false;
    }
  }

  Future<void> _persistProgress({
    required bool finalStop,
    bool forcePlayed = false,
  }) async {
    final current = state.session;
    final res = _resources;
    if (current == null || res == null) return;

    final position = current.position;
    final duration = current.duration;
    final played =
        forcePlayed ||
        (duration > const Duration(seconds: 30) &&
            position.inMilliseconds >= duration.inMilliseconds * 0.9);
    final positionTicks = played ? 0 : position.inMicroseconds * 10;

    try {
      final repo = ref.read(playbackProgressRepositoryProvider);
      await repo.save(
        serverId: res.serverId,
        userId: res.userId,
        itemId: res.itemId,
        positionTicks: positionTicks,
        played: played,
        pendingSync: current.isOffline,
      );
    } catch (_) {}

    final client = res.client;
    final source = res.playbackSource;
    if (client != null && source != null) {
      try {
        if (finalStop) {
          await client.reportPlaybackStopped(
            source.session,
            position: position,
            failed: false,
            volume: current.volume.toDouble(),
          );
        } else {
          await client.reportPlaybackProgress(
            source.session,
            position: position,
            isPaused: !current.isPlaying,
            volume: current.volume.toDouble(),
          );
        }
      } catch (_) {}
      try {
        await client.updatePlaybackPosition(
          res.userId,
          res.itemId,
          position: position,
          played: played,
          session: source.session,
        );
      } catch (_) {}
    }

    if (finalStop && ref.mounted) {
      ref.invalidate(resumeItemsProvider);
      ref.invalidate(libraryItemsProvider);
      ref.invalidate(seriesEpisodesProvider);
      ref.invalidate(seriesSeasonsProvider);
      ref.invalidate(localPlaybackProgressTicksProvider);
      ref.invalidate(localPlaybackProgressEntriesProvider);
      ref.invalidate(
        libraryItemProvider((userId: res.userId, itemId: res.itemId)),
      );
      if (res.seriesId != null && res.seriesId!.isNotEmpty) {
        ref.invalidate(
          libraryItemProvider((userId: res.userId, itemId: res.seriesId!)),
        );
      }
    }
  }

  Future<void> _cleanupResources({required bool stopRemote}) async {
    final current = state.session;
    final res = _resources;
    _resources = null;

    if (stopRemote && current != null) {
      try {
        await ref.read(dlnaTransportGatewayProvider).stop(current.device);
      } catch (_) {}
    }

    if (res?.lanTarget?.close != null) {
      try {
        await res!.lanTarget!.close!();
      } catch (_) {}
    }
    if (res?.localTranscodeSession != null) {
      try {
        await res!.localTranscodeSession!.close();
      } catch (_) {}
    }
    if (res?.activeTranscodeSession != null && res?.client != null) {
      try {
        await res!.client!.stopTranscoding(res.activeTranscodeSession!);
      } catch (_) {}
    }
    await _closePlaybackSession(res?.client, res?.playbackSource);

    try {
      await ref.read(castPlatformBridgeProvider).stopForegroundNotification();
    } catch (_) {}
  }

  Future<void> _closePlaybackSession(
    MediaServerClient? client,
    PlaybackSource? source,
  ) async {
    if (client != null && source != null) {
      try {
        await client.stopTranscoding(source.session);
      } catch (_) {}
    }
  }

  Future<void> _updateNotification() async {
    final current = state.session;
    if (current == null) return;
    final title = current.item.episodeCode == null
        ? current.item.name
        : '${current.item.episodeCode} · ${current.item.name}';
    await ref.read(castPlatformBridgeProvider).updateForegroundNotification(
          title: title,
          subtitle: current.device.friendlyName,
          playing: current.isPlaying,
        );
  }

  @override
  void _setSessionError(String message) {
    if (!ref.mounted) return;
    state = state.copyWith(
      session: state.session?.copyWith(busy: false, error: message),
    );
  }
}
