part of 'player_page.dart';

mixin _PlayerPageControls on _PlayerPageBase {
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

  @override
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
    _skipNext.dispose();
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
    ref.listen(skipRuleRevisionProvider, (_, _) {
      final serverId = _serverId;
      final seriesId = _seriesId;
      if (serverId != null &&
          serverId.isNotEmpty &&
          seriesId != null &&
          seriesId.isNotEmpty &&
          !_exiting) {
        unawaited(
          ref
              .read(skipRuleRepositoryProvider)
              .load(serverId: serverId, seriesId: seriesId)
              .then((rule) {
                if (!mounted || _exiting) return;
                _manualSkipRule = rule;
                final chapters = _itemChapters.isNotEmpty
                    ? _itemChapters
                    : _embeddedChapters;
                final duration = _player.state.duration > Duration.zero
                    ? _player.state.duration
                    : (_runtimeTicks != null && _runtimeTicks! > 0
                          ? Duration(microseconds: _runtimeTicks! ~/ 10)
                          : null);
                _skipNext.updateSegments(
                  resolveMediaSegments(
                    serverSegments: _serverSegments,
                    chapters: chapters,
                    manualRule: _manualSkipRule,
                    totalDuration: duration,
                  ),
                );
              })
              .catchError((_) {}),
        );
      }
    });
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
                    chapters: (item?.chapters.isNotEmpty ?? false)
                        ? item!.chapters
                        : _embeddedChapters,
                    trickplay: item?.trickplay,
                    displayMode: _displayMode,
                    onDisplayModeChanged: (mode) =>
                        _setDisplayMode(state, mode),
                    skipNextController: _skipNext,
                    onConfigureSkipRule:
                        (_seriesId != null &&
                                _seriesId!.isNotEmpty &&
                                _serverId != null &&
                                _serverId!.isNotEmpty)
                            ? () => unawaited(_openSkipRuleDialog())
                            : null,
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
        if (isPlayerShortcutsSupported)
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
