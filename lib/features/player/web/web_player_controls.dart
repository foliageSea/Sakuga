part of 'web_player_page.dart';

mixin _WebPlayerControls on _WebPlayerPageBase {
  @override
  Future<void> _detectSuperResolutionBackend() async {
    final backend = await _controller.detectSuperResolutionBackend();
    if (mounted && !_exiting && backend != _upscalerBackend) {
      setState(() => _upscalerBackend = backend);
    }
  }

  @override
  void _onSuperResolutionLost() {
    if (!mounted || _exiting) return;
    setState(() => _superResolutionMode = WebSuperResolutionMode.off);
    _notify(context.l10n.superResolutionError);
  }

  Future<void> _setSuperResolution(WebSuperResolutionMode mode) async {
    if (_exiting || _switchingSuperResolution || mode == _superResolutionMode) {
      return;
    }
    final previousMode = _superResolutionMode;
    setState(() => _switchingSuperResolution = true);
    try {
      final activeBackend = await _controller.setSuperResolution(mode);
      if (!mounted || _exiting) return;
      final resolvedBackend = activeBackend != WebUpscalerBackend.none
          ? activeBackend
          : _upscalerBackend;
      setState(() {
        _superResolutionMode = mode;
        _upscalerBackend = resolvedBackend;
      });
      _emitSuperResolutionEffect(
        previousMode: previousMode,
        nextMode: mode,
      );
    } catch (_) {
      if (mounted && !_exiting) _notify(context.l10n.superResolutionError);
    } finally {
      if (mounted) setState(() => _switchingSuperResolution = false);
    }
  }

  void _emitSuperResolutionEffect({
    required WebSuperResolutionMode previousMode,
    required WebSuperResolutionMode nextMode,
  }) {
    final l = context.l10n;
    final kind = nextMode == WebSuperResolutionMode.off
        ? SuperResolutionTransitionKind.disabled
        : previousMode == WebSuperResolutionMode.off
        ? SuperResolutionTransitionKind.enabled
        : SuperResolutionTransitionKind.switched;
    final title = switch (kind) {
      SuperResolutionTransitionKind.enabled => l.superResolutionEnabled,
      SuperResolutionTransitionKind.switched => l.superResolutionSwitched,
      SuperResolutionTransitionKind.disabled => l.superResolutionDisabled,
    };
    final subtitle = kind == SuperResolutionTransitionKind.disabled
        ? l.superResolutionOriginalQuality
        : _WebSuperResolutionMenu._label(context, nextMode);
    _superResolutionEffect.value = SuperResolutionTransitionEvent(
      id: ++_superResolutionEffectId,
      kind: kind,
      title: title,
      subtitle: subtitle,
    );
  }

  SubtitleSource? _preferredSubtitle(_ActivePlayback active) {
    SubtitleSource? preferred;
    var rank = -1;
    var preferredIsAss = false;
    for (final track in active.source.subtitles) {
      final tier = chineseSubtitleTier(
        language: track.language,
        title: track.title,
      );
      if (tier == null) continue;
      final isAss = WebVideoController.isAssSubtitleSource(track);
      if (tier > rank || (tier == rank && isAss && !preferredIsAss)) {
        rank = tier;
        preferred = track;
        preferredIsAss = isAss;
      }
    }
    return preferred;
  }

  @override
  void _restoreSubtitle(_ActivePlayback active, _PlaybackSnapshot snapshot) {
    _subtitlesAutomatic = snapshot.subtitlesAutomatic;
    if (snapshot.subtitlesAutomatic) {
      unawaited(
        _selectSubtitle(
          active,
          _preferredSubtitle(active),
          automatic: true,
          restore: true,
        ),
      );
      return;
    }
    if (snapshot.subtitleIndex == null) return;
    if (snapshot.mediaSourceId != null &&
        snapshot.mediaSourceId == active.source.mediaSourceId) {
      for (final track in active.source.subtitles) {
        if (track.index == snapshot.subtitleIndex) {
          unawaited(_selectSubtitle(active, track, restore: true));
          return;
        }
      }
    }
    _notifySubtitleError();
  }

  @override
  void _notify(String message) => notifyUser(context, message);

  Future<void> _copyScreenshot() async {
    if (_copyingScreenshot || _loading || _failed || _exiting) return;
    _copyingScreenshot = true;
    try {
      final subtitles = _screenshotSubtitles.currentContext?.findRenderObject();
      if (subtitles is! RenderRepaintBoundary) {
        throw StateError('No screenshot layer available');
      }
      final preview = await copyWebPlayerScreenshot(
        video: _controller.video,
        subtitles: subtitles,
        pixelRatio: MediaQuery.devicePixelRatioOf(context),
        browserSubtitleText: _controller.browserSubtitleText,
        subtitleStyle: _subtitleStyle(ref.read(settingsProvider)),
        drawVideoFrame: _controller.drawUpscaledFrame,
        drawSubtitleOverlay: _controller.drawAssSubtitleFrame,
      );
      if (!mounted || _exiting) return;
      if (preview == null) {
        _notify(context.l10n.screenshotCopied);
      } else {
        await showWebScreenshotPreview(context, preview);
      }
    } catch (_) {
      if (mounted && !_exiting) _notify(context.l10n.screenshotFailed);
    } finally {
      _copyingScreenshot = false;
    }
  }

  void _notifySubtitleError() => _notify(context.l10n.subtitleError);

  Future<void> _setQuality(
    _ActivePlayback active,
    PlaybackQuality? quality,
  ) async {
    if (_exiting ||
        _switching.value ||
        _failed ||
        _active != active ||
        quality == _quality) {
      return;
    }
    final snapshot = _snapshot(active);
    await _open(
      snapshot: snapshot.withQuality(quality),
      rollback: snapshot,
      switchError: context.l10n.playbackError,
    );
  }

  Future<void> _setAudio(_ActivePlayback active, int? index) async {
    if (_exiting ||
        _switching.value ||
        _failed ||
        _active != active ||
        index == active.audioIndex ||
        active.source.mediaSourceId == null ||
        (index != null &&
            !active.source.audioTracks.any((track) => track.index == index))) {
      return;
    }
    final snapshot = _snapshot(active);
    await _open(
      snapshot: snapshot.withAudio(index),
      rollback: snapshot,
      switchError: context.l10n.audioTrackError,
    );
  }

  Future<void> _selectEpisode(MediaItem episode) async {
    if (_exiting || _switching.value || episode.id == _itemId.value) return;
    final playing = _controller.playRequested || _controller.playing;
    final opening = _open(
      itemId: episode.id,
      changeItem: true,
      autoPlay: playing,
    );
    // Replace this history entry so reload opens the newly selected episode.
    context.replace(playerLocation(episode.id));
    await opening;
  }

  Future<void> _selectSubtitle(
    _ActivePlayback active,
    SubtitleSource? track, {
    bool automatic = false,
    bool restore = false,
  }) async {
    if (_active != active ||
        _failed ||
        _exiting ||
        (!restore && _switching.value)) {
      return;
    }
    if (!_subtitleLoading && _subtitle == track) {
      if (_subtitlesAutomatic != automatic) {
        setState(() => _subtitlesAutomatic = automatic);
      }
      return;
    }
    final revision = ++_subtitleRevision;
    bool current() =>
        mounted &&
        !_exiting &&
        _active == active &&
        revision == _subtitleRevision;
    setState(() => _subtitleLoading = track != null);
    try {
      final selected = await _controller.selectSubtitle(
        track,
        context.l10n.externalSubtitle,
      );
      if (selected && current()) {
        setState(() {
          _subtitle = track;
          _subtitlesAutomatic = automatic;
        });
      }
    } catch (_) {
      // The DOM controller only replaces a visible track on successful load.
      if (current()) _notifySubtitleError();
    } finally {
      if (current()) setState(() => _subtitleLoading = false);
    }
  }

  Widget _header(BuildContext context) {
    final l = context.l10n;
    final item = _item;
    final active = _active;
    final enabled = !_loading && !_failed && !_switching.value;
    final controlStyle = ref.watch(
      settingsProvider.select((s) => s.playerControlStyle),
    );
    return PlayerHeaderBar(
      leading: PlayerControlButton(
        style: controlStyle,
        label: l.back,
        icon: FLucideIcons.arrowLeft,
        onPress: () => unawaited(_exit()),
      ),
      title: item == null
          ? null
          : Text(
              item.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.theme.typography.body.md.copyWith(
                color: const Color(0xffffffff),
              ),
            ),
      actions: [
        if (isDlnaCastSupported && (_itemId.value?.isNotEmpty ?? false))
          FButton.icon(
            key: const ValueKey('player-cast'),
            variant: .ghost,
            style: playerOverlayButtonStyleFor(controlStyle),
            size: .sm,
            semanticsLabel: l.castAction,
            onPress: _exiting ? null : _castCurrentItem,
            child: Icon(
              FLucideIcons.cast,
              size: 18,
              color: ref.watch(castControllerProvider.select((s) => s.isCasting))
                  ? context.theme.colors.primary
                  : const Color(0xFFFFFFFF),
            ),
          ),
        if (_upscalerBackend == WebUpscalerBackend.webgpu)
          _WebSuperResolutionMenu(
            mode: _superResolutionMode,
            enabled: enabled && !_switchingSuperResolution,
            onChanged: _setSuperResolution,
          ),
        if (active != null && active.client.server.type.supportsPlaybackQuality)
          PlayerQualityMenu(
            selected: _quality,
            enabled: enabled,
            onChanged: (quality) => _setQuality(active, quality),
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
    final itemId = _itemId.value;
    if (itemId == null || itemId.isEmpty || _exiting || !mounted) return;
    final active = _active;
    final resumePosition = active != null
        ? _controller.position + active.source.positionOffset
        : Duration.zero;
    final wasPlaying = _controller.playing;
    if (wasPlaying) {
      await _controller.pause();
    }
    if (!mounted) return;
    final started = await showCastDevicePicker(
      context,
      itemId: itemId,
      startPosition: resumePosition,
      replaceCurrentRoute: true,
      beforeStartCast: () async {
        await _controller.pause();
      },
    );
    if (!started && wasPlaying && mounted && !_exiting) {
      await _controller.play();
    }
  }

  Future<PlayerStatsSnapshot> _readWebStats() async {
    final active = _active;
    final session = active?.source.session;
    final format = session is GatewayPlaybackSession
        ? (session.format == 'hls' ? 'HLS' : 'HTTP')
        : null;
    final metrics = _controller.readVideoMetrics();
    final dropped = metrics.droppedFrames;
    final total = metrics.totalFrames;
    final double? dropRate = dropped != null && total != null && total > 0
        ? (dropped / total) * 100
        : (dropped == 0 ? 0.0 : null);
    final bufferAhead = _controller.buffer - _controller.position;
    final mode = _superResolutionMode;
    final backend = _upscalerBackend;
    String? shaderSummary;
    var shaderChain = const <String>[];
    if (mode != WebSuperResolutionMode.off &&
        backend == WebUpscalerBackend.webgpu) {
      shaderSummary = mode == WebSuperResolutionMode.efficiency
          ? context.l10n.superResolutionEfficiency
          : context.l10n.superResolutionQuality;
      shaderChain = mode == WebSuperResolutionMode.efficiency
          ? const ['WebGPU · Anime4K Mode A']
          : const ['WebGPU · Anime4K Mode A+A'];
    }
    return PlayerStatsSnapshot(
      playMethod: active?.source.playMethod,
      streamFormat: format,
      videoWidth: metrics.width,
      videoHeight: metrics.height,
      droppedFrames: dropped,
      dropRatePercent: dropRate,
      cacheDurationSeconds: bufferAhead > Duration.zero
          ? bufferAhead.inMilliseconds / 1000
          : null,
      shaderChain: shaderChain,
      shaderSummary: shaderSummary,
    );
  }

  List<Widget> _trackActions(BuildContext context) {
    final l = context.l10n;
    final active = _active;
    final subtitles = active?.source.subtitles ?? const <SubtitleSource>[];
    final audio = active?.source.audioTracks ?? const <PlaybackAudioTrack>[];
    final enabled = !_loading && !_failed && !_switching.value;
    final controlStyle = ref.watch(
      settingsProvider.select((s) => s.playerControlStyle),
    );
    return [
      if (active != null &&
          active.client.server.type.supportsPlaybackQuality &&
          (active.source.mediaSourceId?.isNotEmpty ?? false) &&
          audio.length >= 2)
        _WebTrackMenu(
          controlKey: const ValueKey('web-audio-menu'),
          label: l.audioTracks,
          icon: FLucideIcons.audioLines,
          enabled: enabled,
          style: controlStyle,
          choices: [
            _WebTrackChoice(
              key: const ValueKey('web-audio-auto'),
              label: l.audioAutomatic,
              selected: active.audioIndex == null,
              onSelect: () => unawaited(_setAudio(active, null)),
            ),
            for (final (ordinal, track) in audio.indexed)
              _WebTrackChoice(
                key: ValueKey('web-audio-${track.index}'),
                label: _trackLabel(
                  track.title,
                  track.language,
                  '${l.audioTrack} ${ordinal + 1}',
                ),
                selected: active.audioIndex == track.index,
                onSelect: () => unawaited(_setAudio(active, track.index)),
              ),
          ],
        ),
      if (active != null && subtitles.isNotEmpty)
        _WebTrackMenu(
          controlKey: const ValueKey('web-subtitles-menu'),
          label: l.subtitles,
          icon: FLucideIcons.captions,
          enabled: enabled,
          style: controlStyle,
          showSubtitleStyle: !_controller.usingAssSubtitle.value,
          choices: [
            _WebTrackChoice(
              key: const ValueKey('web-subtitle-auto'),
              label: l.subtitlesAutomatic,
              selected: _subtitlesAutomatic,
              onSelect: () => unawaited(
                _selectSubtitle(
                  active,
                  _preferredSubtitle(active),
                  automatic: true,
                ),
              ),
            ),
            _WebTrackChoice(
              key: const ValueKey('web-subtitle-off'),
              label: l.subtitlesOff,
              selected: !_subtitlesAutomatic && _subtitle == null,
              onSelect: () => unawaited(_selectSubtitle(active, null)),
            ),
            for (final (ordinal, track) in subtitles.indexed)
              _WebTrackChoice(
                key: ValueKey(
                  'web-subtitle-${track.index ?? 'legacy-$ordinal'}',
                ),
                label: _trackLabel(
                  track.title,
                  track.language,
                  '${l.subtitleTrack} ${ordinal + 1}',
                ),
                selected: !_subtitlesAutomatic && identical(_subtitle, track),
                onSelect: () => unawaited(_selectSubtitle(active, track)),
              ),
          ],
        ),
    ];
  }

  static String _trackLabel(String? title, String? language, String fallback) {
    if (title != null && title.trim().isNotEmpty) return title.trim();
    if (language != null && language.trim().isNotEmpty) return language.trim();
    return fallback;
  }

  void _setDisplayMode(PlayerVideoDisplayMode mode) {
    if (_displayMode == mode) return;
    _controller.setDisplayMode(mode);
    setState(() => _displayMode = mode);
  }
}
