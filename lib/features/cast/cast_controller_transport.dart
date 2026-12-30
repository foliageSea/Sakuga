part of 'cast_controller.dart';

mixin _CastControllerTransport on _CastControllerBase {
  Future<void> _pushCurrentToDevice({
    required DlnaDevice device,
    required Duration seekTo,
    required int generation,
    bool stopBeforePush = false,
    CastRoute initial = CastRoute.original,
    bool recovering = false,
  }) async {
    final rev = ++_pushRevision;
    bool stale() =>
        !ref.mounted || generation != _generation || rev != _pushRevision;
    final monitor = _monitor;
    if (!recovering) monitor.prepare(DateTime.now(), switching: stopBeforePush);
    try {
      await monitor.push(
        initial: initial,
        allowTranscode:
            ref.read(settingsProvider).castLocalTranscodeEnabled &&
            desktop_ffmpeg.isLocalFfmpegSupported,
        stale: stale,
        send: (route) async {
          state = state.copyWith(
            session: state.session?.copyWith(
              phase: monitor.phase,
              busy: true,
              failure: null,
            ),
          );
          await _sendRoute(
            device,
            seekTo,
            route,
            stale,
            stopBeforePush: stopBeforePush,
          );
        },
      );
    } catch (_) {
      if (!stale()) {
        await _failCast(monitor.failure ?? CastFailure.incompatible);
      }
    }
  }

  Future<void> _sendRoute(
    DlnaDevice device,
    Duration seekTo,
    CastRoute route,
    bool Function() isStale, {
    required bool stopBeforePush,
  }) async {
    final current = state.session;
    final res = _resources;
    if (current == null || res == null) return;
    res.upstream = res.playbackSource?.playMethod == PlayMethod.transcode;
    res.serverSubtitle = false;
    final forced = route.needsFfmpeg;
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
    final mode = castTranscodeMode(
      gateway: false,
      mediaBrowser: isMediaBrowser,
      selectedAudio: current.selectedAudioIndex,
      defaultAudio: current.defaultAudioIndex,
      subtitle: activeSub,
      subtitles: current.subtitles,
    );
    final wantsLocalBurnSubtitle = mode == CastTranscodeMode.burnSubtitle;
    if ((forced || mode != CastTranscodeMode.direct) &&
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
            (isBitmapSubtitleCodec(activeSub?.codec)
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
              forceVideo: route.encodeVideo,
              lowBitrate: route == CastRoute.lowBitrate,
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
            subtitleHandledByServer = true;
          }
        }
      }
    }

    if (forced && localSession == null) throw StateError('FFmpeg unavailable');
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
        res.upstream = true;
        res.serverSubtitle = needsServerSubtitle && activeSub != null;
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
        if (audioAdjusted != parsed) res.upstream = true;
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
      forceRelay: route == CastRoute.relay,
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

    _monitor.connecting(
      lanTarget.mediaUri,
      CastRoute.resolved(lanTarget, localSession?.videoEncoder, route),
      DateTime.now(),
    );
    state = state.copyWith(
      session: state.session?.copyWith(phase: _monitor.phase),
    );
    await gateway.setAvTransportUri(
      device,
      lanTarget.mediaUri,
      metadata: metadata,
    );
    if (isStale()) return;
    await gateway.play(device);
    if (isStale()) return;

    _monitor.pushed(DateTime.now(), seekTo, transcoding: localSession != null);
    final transcodeLabel = localSession == null
        ? null
        : switch (localSession.mode) {
            DesktopTranscodeMode.compatible || DesktopTranscodeMode.remux =>
              'FFmpeg (${localSession.videoEncoder})',
            DesktopTranscodeMode.burnTextSubtitle =>
              'FFmpeg (${localSession.videoEncoder} · ASS/SRT)',
            DesktopTranscodeMode.burnBitmapSubtitle =>
              'FFmpeg (${localSession.videoEncoder} · PGS/Bitmap)',
          };
    state = state.copyWith(
      session: state.session?.copyWith(
        diagnostics: res.diagnostics(
          current.selectedAudioIndex,
          _monitor.attempts,
        ),
        routeMode: lanTarget.routeMode,
        localRelayIp: lanTarget.localHostIp,
        mediaHost: Uri.tryParse(sourceUrl)?.host,
        localTranscodeLabel: transcodeLabel,
        phase: _monitor.phase,
        transportState: DlnaTransportState.transitioning,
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

  Future<void> _failCast(CastFailure failure) async {
    if (_monitor.phase != CastSessionPhase.failed) _monitor.fail(failure);
    _pollTimer?.cancel();
    final gen = _generation;
    state = state.copyWith(
      session: state.session?.copyWith(
        phase: _monitor.phase,
        diagnostics: _resources?.diagnostics(
          state.session?.selectedAudioIndex,
          _monitor.attempts,
        ),
        failure: failure,
        position: _monitor.confirmed,
        confirmed: _monitor.confirmed,
        busy: true,
      ),
    );
    await _persistProgress(finalStop: true);
    if (!ref.mounted || gen != _generation) return;
    await _cleanupResources(stopRemote: false);
    if (ref.mounted && gen == _generation) {
      state = state.copyWith(session: state.session?.copyWith(busy: false));
    }
  }

  Future<void> _pollOnce() async {
    final current = state.session;
    final monitor = _monitor;
    if (_pollingInFlight ||
        current == null ||
        current.busy ||
        !monitor.due(DateTime.now())) {
      return;
    }
    _pollingInFlight = true;
    final gen = _generation;
    final token = monitor.revision;
    bool stale() =>
        !ref.mounted ||
        gen != _generation ||
        monitor != _monitor ||
        token != monitor.revision;
    try {
      final res = _resources;
      final action = await monitor.poll(
        transport: ref.read(dlnaTransportGatewayProvider),
        device: current.device,
        stale: stale,
        duration: current.duration,
        saveInterval: CastPlaybackPolicy.native.saveInterval,
        offset: res?.localTranscodeSession?.startOffset,
        target: res?.lanTarget,
        update: (duration, transport) {
          final latest = state.session;
          if (latest == null) return;
          state = state.copyWith(
            session: latest.copyWith(
              duration: duration,
              transportState: transport == DlnaTransportState.unknown
                  ? latest.transportState
                  : transport,
              error: null,
            ),
          );
        },
      );
      if (stale()) return;
      final latest = state.session;
      if (latest == null) return;
      if (res != null &&
          !res.reported &&
          (monitor.phase == CastSessionPhase.playing ||
              monitor.phase == CastSessionPhase.paused)) {
        res.reported = true;
        if (res.client != null && res.playbackSource != null) {
          unawaited(
            res.client!
                .reportPlaybackStarted(
                  res.playbackSource!.session,
                  position: monitor.confirmed,
                  isPaused: monitor.phase == CastSessionPhase.paused,
                )
                .catchError((_) {}),
          );
        }
      }
      state = state.copyWith(
        session: latest.copyWith(
          phase: monitor.phase,
          failure: monitor.failure,
          diagnostics: res?.diagnostics(
            latest.selectedAudioIndex,
            monitor.attempts,
          ),
          position: monitor.display,
          confirmed: monitor.confirmed,
        ),
      );
      if (latest.phase != monitor.phase && res != null && !monitor.detached) {
        unawaited(_updateNotification());
      }
      switch (action) {
        case CastPollAction.none || CastPollAction.seek:
          break;
        case CastPollAction.saveProgress:
          await _persistProgress(finalStop: false);
        case CastPollAction.stopped:
          await _endSessionFromRemote(forcePlayed: false);
        case CastPollAction.completed:
          if (latest.hasNextEpisode &&
              ref.read(settingsProvider).autoPlayNextEpisode) {
            await nextEpisode();
          } else {
            await _endSessionFromRemote(forcePlayed: true);
          }
        case CastPollAction.rediscover:
          final bridge = ref.read(castPlatformBridgeProvider);
          try {
            await bridge.acquireMulticastLock();
            if (stale()) return;
            final devices = await ref.read(dlnaDiscoveryProvider)(
              timeout: const Duration(seconds: 2),
            );
            final device = devices
                .where((d) => d.udn == current.device.udn)
                .firstOrNull;
            if (!stale() && device != null) {
              state = state.copyWith(
                session: state.session?.copyWith(device: device),
              );
            }
          } catch (_) {
          } finally {
            await bridge.releaseMulticastLock();
          }
        case CastPollAction.failed:
          await _failCast(monitor.failure!);
        case CastPollAction.fallback:
          final route = monitor.fallback(
            DateTime.now(),
            allowTranscode:
                ref.read(settingsProvider).castLocalTranscodeEnabled &&
                desktop_ffmpeg.isLocalFfmpegSupported,
          );
          if (route == null) {
            await _failCast(CastFailure.startup);
          } else {
            await _pushCurrentToDevice(
              device: current.device,
              seekTo: monitor.display,
              generation: gen,
              initial: route,
              recovering: true,
            );
          }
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
    if (current == null || res == null || !res.reported) return;

    final position = current.confirmed ?? current.position;
    final duration = current.duration;
    final played =
        forcePlayed || CastPlaybackPolicy.native.isWatched(position, duration);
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

    if (stopRemote &&
        current != null &&
        !_monitor.detached &&
        _monitor.phase != CastSessionPhase.ended) {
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
