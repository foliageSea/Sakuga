part of 'player_controls.dart';

mixin _PlayerControlsBars on _PlayerControlsBase {
  Widget _buildHeaderContainer(PlayerControlStyle style) {
    return switch (style) {
      PlayerControlStyle.classic => DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x99000000), Color(0x00000000)],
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
      PlayerControlStyle.floatingGlass => SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          child: widget.header is PlayerHeaderBar
              ? widget.header
              : Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: PlayerSurfaceContainer(
                    borderRadius: BorderRadius.circular(999),
                    blurSigma: 18,
                    color: const Color(0x8F101218),
                    webFallbackColor: const Color(0xC2101218),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    child: widget.header,
                  ),
                ),
        ),
      ),
      PlayerControlStyle.cinema => DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x85000000), Color(0x00000000)],
          ),
        ),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: widget.header,
          ),
        ),
      ),
      PlayerControlStyle.studio => DecoratedBox(
        decoration: const BoxDecoration(
          color: Color(0xD10C0D10),
          border: Border(bottom: BorderSide(color: Color(0x1AFFFFFF))),
        ),
        child: SafeArea(
          bottom: false,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: widget.header,
          ),
        ),
      ),
      PlayerControlStyle.splitIsland => SafeArea(
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          child: widget.header is PlayerHeaderBar
              ? widget.header
              : Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: PlayerSurfaceContainer(
                    borderRadius: BorderRadius.circular(999),
                    blurSigma: 14,
                    color: const Color(0xAD0E0F14),
                    webFallbackColor: const Color(0xCC0E0F14),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    child: widget.header,
                  ),
                ),
        ),
      ),
    };
  }

  Widget _buildCinemaCenterTransport(
    BuildContext context,
    AppSettings settings,
  ) {
    final l = context.l10n;
    final controller = widget.controller;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: 24,
      children: [
        _CinemaTransportButton(
          key: const ValueKey('player-seek-backward'),
          label: l.seekBackward,
          icon: FLucideIcons.rotateCcw,
          size: 44,
          iconSize: 20,
          onPress: _canSeek
              ? () => _seekBy(-settings.seekBackwardSeconds)
              : null,
        ),
        _CinemaTransportButton(
          key: const ValueKey('player-play-pause'),
          label: controller.playing ? l.pausePlayback : l.playPlayback,
          icon: controller.playing ? FLucideIcons.pause : FLucideIcons.play,
          size: 60,
          iconSize: 26,
          onPress: widget.playbackEnabled
              ? () => _perform(controller.playOrPause)
              : null,
        ),
        _CinemaTransportButton(
          key: const ValueKey('player-seek-forward'),
          label: l.seekForward,
          icon: FLucideIcons.rotateCw,
          size: 44,
          iconSize: 20,
          onPress: _canSeek ? () => _seekBy(settings.seekForwardSeconds) : null,
        ),
      ],
    );
  }

  Widget _buildBottomControls(
    BuildContext context, {
    required PlayerControlStyle style,
    required bool narrow,
    required Widget Function({bool menu}) episodeButton,
  }) {
    final l = context.l10n;
    final revision = _timelineRevision;
    final controller = widget.controller;
    final duration = controller.duration.inMilliseconds;
    final position =
        _scrubPosition.value ?? _pendingSeek ?? controller.position;
    final time =
        '${formatPlayerTime(position)} / ${formatPlayerTime(controller.duration)}';
    final timeStyle = context.theme.typography.body.sm.copyWith(
      color: const Color(0xFFFFFFFF),
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final compactTimeStyle = context.theme.typography.body.xs.copyWith(
      color: const Color(0xFFFFFFFF),
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    Widget seekBar({bool compact = false}) => KeyedSubtree(
      key: ValueKey(revision),
      child: PlayerSeekBar(
        key: const ValueKey('player-seek'),
        style: style,
        compact: compact,
        enabled: _canSeek,
        value: duration > 0 ? position.inMilliseconds / duration : 0,
        bufferedValue: duration > 0
            ? controller.buffer.inMilliseconds / duration
            : 0,
        duration: controller.duration,
        chapters: widget.chapters,
        trickplay: widget.trickplay,
        trickplayImageBuilder: widget.trickplayImageBuilder,
        semanticsLabel: l.playbackPosition,
        formatValue: (value) => formatPlayerTime(_positionFor(value)),
        onStart: (value) => _previewSeek(revision, value),
        onUpdate: (value) => _previewSeek(revision, value),
        onCommit: (value) {
          if (revision == _timelineRevision) {
            unawaited(_commitSeek(_positionFor(value)));
          }
        },
        onCancel: () {
          if (revision == _timelineRevision) {
            _cancelScrub();
          }
        },
      ),
    );

    Widget playPauseButton() => PlayerControlButton(
      key: const ValueKey('player-play-pause'),
      style: style,
      label: controller.playing ? l.pausePlayback : l.playPlayback,
      icon: controller.playing ? FLucideIcons.pause : FLucideIcons.play,
      onPress: widget.playbackEnabled
          ? () => _perform(controller.playOrPause)
          : null,
    );

    Widget muteButton() => PlayerControlButton(
      key: const ValueKey('player-mute'),
      style: style,
      label: controller.volume == 0 ? l.unmute : l.mute,
      icon: controller.volume == 0
          ? FLucideIcons.volumeX
          : FLucideIcons.volume2,
      onPress: () {
        if (controller.volume > 0) {
          _unmutedVolume = controller.volume;
        }
        _changeVolume(controller.volume == 0 ? _unmutedVolume : 0);
      },
    );

    Widget volumeSlider({double width = 80}) => SizedBox(
      width: width,
      child: PlayerSlider(
        key: const ValueKey('player-volume'),
        value: controller.volume / 100,
        onChange: (value) => _changeVolume(value * 100),
      ),
    );

    Widget? screenshotButton() => switch (widget.onScreenshot) {
      final screenshot? => PlayerControlButton(
        key: const ValueKey('player-screenshot'),
        style: style,
        label: !kIsWeb && defaultTargetPlatform == TargetPlatform.android
            ? l.saveScreenshot
            : l.copyScreenshot,
        icon: FLucideIcons.camera,
        onPress: () => unawaited(screenshot()),
      ),
      null => null,
    };

    Widget? fullscreenButton() => widget.fullscreenAvailable
        ? PlayerControlButton(
            key: const ValueKey('player-fullscreen'),
            style: style,
            label: widget.fullscreen ? l.exitFullscreen : l.enterFullscreen,
            icon: widget.fullscreen
                ? FLucideIcons.minimize
                : FLucideIcons.maximize,
            onPress: () => _perform(widget.onToggleFullscreen),
          )
        : null;

    Widget? chaptersButton() => widget.chapters.isEmpty
        ? null
        : PlayerChapterButton(
            chapters: widget.chapters,
            position: position,
            enabled: _canSeek,
            style: style,
            onSelectChapter: _commitSeek,
          );

    Widget speedButton() => PlayerSpeedMenu(
      rate: controller.rate,
      enabled: widget.playbackEnabled,
      style: style,
      longPressSpeed: ref.watch(
        settingsProvider.select((s) => s.longPressSpeed),
      ),
      onLongPressSpeedChanged: _changeLongPressSpeed,
      onChanged: _changeRate,
    );

    Widget? displayModeButton() => switch (widget.onDisplayModeChanged) {
      final onChanged? => PlayerDisplayModeMenu(
        mode: widget.displayMode,
        enabled: widget.playbackEnabled,
        style: style,
        onChanged: (mode) {
          _reveal();
          onChanged(mode);
        },
      ),
      null => null,
    };

    Widget? moreMenuButton({required bool includeCinemaItems}) {
      final hasChapters = narrow && widget.chapters.isNotEmpty;
      final hasDisplayMode = narrow && widget.onDisplayModeChanged != null;
      final hasScreenshot =
          (narrow || includeCinemaItems) && widget.onScreenshot != null;
      final hasSkipRule = widget.onConfigureSkipRule != null;
      final hasSubtitleStyle =
          includeCinemaItems && widget.subtitleStyleAvailable;
      final showShortcuts =
          includeCinemaItems && isPlayerShortcutsSupported;
      if (!hasChapters &&
          !hasDisplayMode &&
          !hasScreenshot &&
          !hasSkipRule &&
          !hasSubtitleStyle &&
          !showShortcuts) {
        return null;
      }
      return _PlayerMoreMenu(
        style: style,
        chapters: hasChapters ? widget.chapters : const [],
        position: position,
        canSeek: _canSeek,
        onSelectChapter: _commitSeek,
        displayMode: widget.displayMode,
        onDisplayModeChanged: hasDisplayMode
            ? (mode) {
                _reveal();
                widget.onDisplayModeChanged!(mode);
              }
            : null,
        playbackEnabled: widget.playbackEnabled,
        subtitleStyleAvailable: hasSubtitleStyle,
        showShortcuts: showShortcuts,
        onScreenshot: hasScreenshot ? widget.onScreenshot : null,
        onConfigureSkipRule: widget.onConfigureSkipRule,
      );
    }

    List<Widget> scrollableTrailingTools({bool includeCinemaItems = false}) => [
      if (!narrow) ?chaptersButton(),
      episodeButton(menu: true),
      speedButton(),
      if (!narrow) ?displayModeButton(),
      ...widget.trackActions,
      if (!narrow && !includeCinemaItems) ?screenshotButton(),
      ?moreMenuButton(includeCinemaItems: includeCinemaItems),
    ];

    List<Widget> allTrailingTools() => [
      ...scrollableTrailingTools(),
      ?fullscreenButton(),
    ];

    Widget trailingToolsBar(List<Widget> children, {Widget? pinnedTrailing}) =>
        Expanded(
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: children,
                  ),
                ),
              ),
              ?pinnedTrailing,
            ],
          ),
        );

    switch (style) {
      case PlayerControlStyle.classic:
        return DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x00000000), Color(0xCC000000)],
            ),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  seekBar(),
                  if (narrow)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(time, style: compactTimeStyle),
                    ),
                  Row(
                    children: [
                      playPauseButton(),
                      episodeButton(),
                      muteButton(),
                      if (!narrow) ...[
                        volumeSlider(),
                        const SizedBox(width: 16),
                        Text(time, style: timeStyle),
                      ],
                      const SizedBox(width: 8),
                      trailingToolsBar(
                        scrollableTrailingTools(),
                        pinnedTrailing: fullscreenButton(),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );

      case PlayerControlStyle.floatingGlass:
        return SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.fromLTRB(12, 0, 12, narrow ? 10 : 16),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: narrow ? double.infinity : 720,
                ),
                child: PlayerSurfaceContainer(
                  borderRadius: BorderRadius.circular(18),
                  blurSigma: 20,
                  color: const Color(0x9E101218),
                  webFallbackColor: const Color(0xCC101218),
                  padding: EdgeInsets.fromLTRB(
                    narrow ? 12 : 16,
                    narrow ? 6 : 8,
                    narrow ? 12 : 16,
                    narrow ? 8 : 10,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      seekBar(compact: true),
                      if (narrow)
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: const EdgeInsets.only(left: 4, bottom: 2),
                            child: Text(time, style: compactTimeStyle),
                          ),
                        ),
                      Row(
                        children: [
                          playPauseButton(),
                          episodeButton(),
                          muteButton(),
                          if (!narrow) ...[
                            volumeSlider(width: 72),
                            const SizedBox(width: 12),
                            Text(time, style: compactTimeStyle),
                          ],
                          const SizedBox(width: 8),
                          trailingToolsBar(
                            scrollableTrailingTools(),
                            pinnedTrailing: fullscreenButton(),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );

      case PlayerControlStyle.cinema:
        return DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0x00000000), Color(0xBA000000)],
            ),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    spacing: 10,
                    children: [
                      Text(
                        formatPlayerTime(position),
                        style: compactTimeStyle,
                      ),
                      Expanded(child: seekBar(compact: true)),
                      Text(
                        formatPlayerTime(controller.duration),
                        style: compactTimeStyle.copyWith(
                          color: const Color(0xB3FFFFFF),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      muteButton(),
                      if (!narrow) volumeSlider(width: 76),
                      episodeButton(),
                      const SizedBox(width: 8),
                      trailingToolsBar(
                        scrollableTrailingTools(includeCinemaItems: true),
                        pinnedTrailing: fullscreenButton(),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );

      case PlayerControlStyle.studio:
        return DecoratedBox(
          decoration: const BoxDecoration(
            color: Color(0xE00C0D10),
            border: Border(top: BorderSide(color: Color(0x1CFFFFFF))),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: 12,
                vertical: narrow ? 6 : 8,
              ),
              child: narrow
                  ? Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        seekBar(compact: true),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: const EdgeInsets.only(left: 4, bottom: 2),
                            child: Text(time, style: compactTimeStyle),
                          ),
                        ),
                        Row(
                          children: [
                            playPauseButton(),
                            episodeButton(),
                            muteButton(),
                            const SizedBox(width: 8),
                            trailingToolsBar(
                              scrollableTrailingTools(),
                              pinnedTrailing: fullscreenButton(),
                            ),
                          ],
                        ),
                      ],
                    )
                  : Row(
                      spacing: 4,
                      children: [
                        playPauseButton(),
                        episodeButton(),
                        const _StudioDivider(),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: Text(time, style: compactTimeStyle),
                        ),
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 6),
                            child: seekBar(compact: true),
                          ),
                        ),
                        muteButton(),
                        volumeSlider(width: 64),
                        const _StudioDivider(),
                        ...allTrailingTools(),
                      ],
                    ),
            ),
          ),
        );

      case PlayerControlStyle.splitIsland:
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              spacing: 8,
              children: [
                Row(
                  spacing: 8,
                  children: [
                    PlayerSurfaceContainer(
                      borderRadius: BorderRadius.circular(999),
                      blurSigma: 12,
                      color: const Color(0xAD0E0F14),
                      webFallbackColor: const Color(0xCC0E0F14),
                      shadow: false,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      child: Text(
                        formatPlayerTime(position),
                        style: compactTimeStyle,
                      ),
                    ),
                    Expanded(child: seekBar(compact: true)),
                    PlayerSurfaceContainer(
                      borderRadius: BorderRadius.circular(999),
                      blurSigma: 12,
                      color: const Color(0xAD0E0F14),
                      webFallbackColor: const Color(0xCC0E0F14),
                      shadow: false,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      child: Text(
                        formatPlayerTime(controller.duration),
                        style: compactTimeStyle.copyWith(
                          color: const Color(0xBFFFFFFF),
                        ),
                      ),
                    ),
                  ],
                ),
                Row(
                  children: [
                    PlayerSurfaceContainer(
                      key: const ValueKey('player-bottom-left-island'),
                      borderRadius: BorderRadius.circular(999),
                      blurSigma: 14,
                      color: const Color(0xAD0E0F14),
                      webFallbackColor: const Color(0xCC0E0F14),
                      padding: const EdgeInsets.all(4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          playPauseButton(),
                          episodeButton(),
                          muteButton(),
                          if (!narrow)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                              ),
                              child: volumeSlider(width: 68),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Align(
                        alignment: AlignmentDirectional.centerEnd,
                        child: PlayerSurfaceContainer(
                          key: const ValueKey('player-bottom-right-island'),
                          borderRadius: BorderRadius.circular(999),
                          blurSigma: 14,
                          color: const Color(0xAD0E0F14),
                          webFallbackColor: const Color(0xCC0E0F14),
                          padding: const EdgeInsets.all(4),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Flexible(
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: scrollableTrailingTools(),
                                  ),
                                ),
                              ),
                              ?fullscreenButton(),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
    }
  }
}
