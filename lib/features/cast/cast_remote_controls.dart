part of 'cast_remote_page.dart';

class _TopBar extends StatelessWidget {
  const _TopBar({
    required this.session,
    required this.onCollapse,
    required this.onSwitchDevice,
    required this.onShowDiagnostics,
  });

  final CastSessionState session;
  final VoidCallback onCollapse;
  final VoidCallback onSwitchDevice;
  final VoidCallback onShowDiagnostics;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final statusDotColor =
        session.error != null || session.phase == CastSessionPhase.failed
        ? const Color(0xFFFB7185)
        : (session.blocked ||
              session.transportState == DlnaTransportState.transitioning)
        ? const Color(0xFFFBBF24)
        : const Color(0xFF4ADE80);
    return Stack(
      children: [
        const Positioned.fill(
          child: PlayerWindowDragRegion(
            fullscreen: false,
            child: SizedBox.expand(),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
          child: Row(
            children: [
              _GlassIconCircle(
                key: const ValueKey('cast-remote-collapse'),
                icon: FLucideIcons.chevronDown,
                semanticsLabel: l.castCollapse,
                onTap: onCollapse,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Center(
                  child: _HoverableTap(
                    key: const ValueKey('cast-device-pill'),
                    borderRadius: BorderRadius.circular(999),
                    onTap: onSwitchDevice,
                    builder: (hovered) => _TintedSurface(
                      borderRadius: BorderRadius.circular(999),
                      color: hovered
                          ? const Color(0x40FFFFFF)
                          : const Color(0x24FFFFFF),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 7,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: statusDotColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              session.device.friendlyName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.theme.typography.body.xs.copyWith(
                                color: const Color(0xFFFFFFFF),
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Icon(
                            FLucideIcons.chevronDown,
                            size: 14,
                            color: Color(0x99FFFFFF),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              _GlassIconCircle(
                key: const ValueKey('cast-diagnostics-button'),
                icon: FLucideIcons.info,
                semanticsLabel: l.castDiagnostics,
                onTap: onShowDiagnostics,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _MediaHeroColumn extends StatelessWidget {
  const _MediaHeroColumn({required this.session, required this.wide});

  final CastSessionState session;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final title = session.item.seriesName ?? session.item.name;
    final subtitle = session.item.episodeCode != null
        ? '${session.item.episodeCode} · ${session.item.name}'
        : session.serverName;

    return Column(
      crossAxisAlignment: wide
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.center,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            boxShadow: const [
              BoxShadow(
                color: Color(0x55000000),
                blurRadius: 28,
                offset: Offset(0, 12),
              ),
            ],
          ),
          child: SizedBox(
            width: wide ? 220 : 132,
            child: AspectRatio(
              aspectRatio: 2 / 3,
              child: Hero(
                tag: 'cast-poster-${session.item.id}',
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(18),
                  child: session.posterFilePath != null &&
                          session.posterFilePath!.isNotEmpty
                      ? OfflinePosterImage(
                          filePath: session.posterFilePath,
                          borderRadius: BorderRadius.zero,
                        )
                      : session.posterUrl != null
                      ? MediaImage(
                          url: session.posterUrl!,
                          headers: session.posterHeaders,
                        )
                      : const ColoredBox(
                          color: Color(0xFF1C2029),
                          child: Center(
                            child: Icon(
                              FLucideIcons.film,
                              size: 36,
                              color: Color(0x66FFFFFF),
                            ),
                          ),
                        ),
                ),
              ),
            ),
          ),
        ),
        SizedBox(height: wide ? 16 : 12),
        Text(
          title,
          textAlign: wide ? TextAlign.start : TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.typography.body.lg.copyWith(
            color: const Color(0xFFFFFFFF),
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          subtitle,
          textAlign: wide ? TextAlign.start : TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: theme.typography.body.xs.copyWith(
            color: const Color(0xB3FFFFFF),
          ),
        ),
      ],
    );
  }
}

class _ControlsColumn extends ConsumerWidget {
  const _ControlsColumn({
    required this.session,
    required this.wide,
    required this.scrubProgress,
    required this.scrubVolume,
    required this.onScrubProgress,
    required this.onCommitProgress,
    required this.onScrubVolume,
    required this.onCommitVolume,
    required this.onOpenAudio,
    required this.onOpenSubtitle,
    required this.onOpenEpisodes,
    required this.onSwitchToLocal,
    required this.onStopCast,
  });

  final CastSessionState session;
  final bool wide;
  final double? scrubProgress;
  final double? scrubVolume;
  final ValueChanged<double> onScrubProgress;
  final ValueChanged<double> onCommitProgress;
  final ValueChanged<double> onScrubVolume;
  final ValueChanged<double> onCommitVolume;
  final VoidCallback onOpenAudio;
  final VoidCallback onOpenSubtitle;
  final VoidCallback onOpenEpisodes;
  final VoidCallback onSwitchToLocal;
  final VoidCallback onStopCast;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final theme = context.theme;
    final primary = theme.colors.primary;
    final controller = ref.read(castControllerProvider.notifier);

    final effectiveProgress = scrubProgress ?? session.progress;
    final displayPosition = scrubProgress != null && session.duration > Duration.zero
        ? Duration(
            milliseconds:
                (session.duration.inMilliseconds * scrubProgress!).round(),
          )
        : session.position;
    final effectiveVolume =
        scrubVolume ?? (session.muted ? 0.0 : session.volume / 100.0);
    final displayVolumePct = (effectiveVolume * 100).round();

    final stateLabel = switch (session.transportState) {
      DlnaTransportState.playing => l.castPlaying,
      DlnaTransportState.paused => l.castPaused,
      DlnaTransportState.transitioning => l.castConnecting,
      DlnaTransportState.stopped ||
      DlnaTransportState.noMedia => l.castStopped,
      DlnaTransportState.unknown => l.castPlaying,
    };

    final activeAudio = session.activeAudioTrack;
    final audioShort = activeAudio == null
        ? l.castAudioDefault
        : _audioTrackTitle(l, activeAudio, 0);
    final activeSub = session.activeSubtitle;
    final subShort = activeSub == null
        ? l.castSubtitleOff
        : _subtitleLabel(l, activeSub, session.selectedSubtitleIndex ?? 0);
    final epShort = session.item.episodeCode ?? l.episodes;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: wide ? 18 : 14,
      children: [
        // Borderless Timeline & Transport
        Column(
          children: [
            PlayerSlider(
              key: const ValueKey('cast-seek-slider'),
              value: effectiveProgress,
              enabled: !session.blocked && session.duration > Duration.zero,
              onChange: onScrubProgress,
              onEnd: onCommitProgress,
              tooltipBuilder: (value) => Text(
                formatCastDuration(
                  Duration(
                    milliseconds:
                        (session.duration.inMilliseconds * value).round(),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  formatCastDuration(displayPosition),
                  style: theme.typography.body.xs.copyWith(
                    color: const Color(0xA6FFFFFF),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                Flexible(
                  child: Text(
                    castStatus(context, session) ?? stateLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.body.xs.copyWith(
                      color: const Color(0xCCFFFFFF),
                    ),
                  ),
                ),
                Text(
                  formatCastDuration(session.duration),
                  style: theme.typography.body.xs.copyWith(
                    color: const Color(0xA6FFFFFF),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            SizedBox(height: wide ? 20 : 14),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _GlassIconCircle(
                  key: const ValueKey('cast-prev-episode'),
                  icon: FLucideIcons.skipBack,
                  semanticsLabel: l.castPreviousEpisode,
                  enabled: session.hasPreviousEpisode && !session.blocked,
                  onTap: () => unawaited(controller.previousEpisode()),
                ),
                _GlassIconCircle(
                  key: const ValueKey('cast-seek-back-15'),
                  icon: FLucideIcons.rotateCcw,
                  semanticsLabel: l.castSeekBack15,
                  badge: '15',
                  enabled: !session.blocked,
                  onTap: () => unawaited(
                    controller.seekBy(const Duration(seconds: -15)),
                  ),
                ),
                Semantics(
                  button: true,
                  label: session.isPlaying ? l.pausePlayback : l.playPlayback,
                  child: _HoverableTap(
                    key: const ValueKey('cast-play-pause'),
                    borderRadius: BorderRadius.circular(999),
                    enabled: !session.blocked,
                    onTap: () => unawaited(controller.togglePlayPause()),
                    builder: (hovered) => AnimatedScale(
                      scale: hovered ? 1.05 : 1.0,
                      duration: const Duration(milliseconds: 120),
                      child: Container(
                        width: 58,
                        height: 58,
                        decoration: BoxDecoration(
                          color: primary,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: primary.withValues(alpha: 0.35),
                              blurRadius: 18,
                              offset: const Offset(0, 6),
                            ),
                          ],
                        ),
                        child:
                            session.blocked &&
                                session.phase != CastSessionPhase.failed
                            ? const Center(
                                child: SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: FCircularProgress(),
                                ),
                              )
                            : Icon(
                                session.isPlaying
                                    ? FLucideIcons.pause
                                    : FLucideIcons.play,
                                size: 24,
                                color: theme.colors.primaryForeground,
                              ),
                      ),
                    ),
                  ),
                ),
                _GlassIconCircle(
                  key: const ValueKey('cast-seek-forward-15'),
                  icon: FLucideIcons.rotateCw,
                  semanticsLabel: l.castSeekForward15,
                  badge: '15',
                  enabled: !session.blocked,
                  onTap: () =>
                      unawaited(controller.seekBy(const Duration(seconds: 15))),
                ),
                _GlassIconCircle(
                  key: const ValueKey('cast-next-episode'),
                  icon: FLucideIcons.skipForward,
                  semanticsLabel: l.castNextEpisode,
                  enabled: session.hasNextEpisode && !session.blocked,
                  onTap: () => unawaited(controller.nextEpisode()),
                ),
              ],
            ),
          ],
        ),

        // Borderless Volume Row
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2),
          child: session.volumeSupported
              ? Row(
                  children: [
                    _GlassIconCircle(
                      key: const ValueKey('cast-mute-toggle'),
                      icon: session.muted || displayVolumePct == 0
                          ? FLucideIcons.volumeX
                          : FLucideIcons.volume2,
                      size: 34,
                      iconColor: session.muted
                          ? const Color(0xFFFB7185)
                          : const Color(0xE6FFFFFF),
                      semanticsLabel: session.muted ? l.castUnmute : l.castMute,
                      onTap: () => unawaited(controller.toggleMute()),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: PlayerSlider(
                        key: const ValueKey('cast-volume-slider'),
                        value: effectiveVolume,
                        onChange: onScrubVolume,
                        onEnd: onCommitVolume,
                      ),
                    ),
                    const SizedBox(width: 10),
                    SizedBox(
                      width: 36,
                      child: Text(
                        '$displayVolumePct%',
                        textAlign: TextAlign.right,
                        style: theme.typography.body.xs.copyWith(
                          color: const Color(0xCCFFFFFF),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                )
              : Row(
                  children: [
                    const Icon(
                      FLucideIcons.volumeX,
                      size: 16,
                      color: Color(0x80FFFFFF),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        l.castVolumeUnsupported,
                        style: theme.typography.body.xs.copyWith(
                          color: const Color(0x80FFFFFF),
                        ),
                      ),
                    ),
                  ],
                ),
        ),

        // Media Options Row: Audio Track, Subtitles, (and Episodes on narrow)
        Row(
          children: [
            Expanded(
              child: _OptionCardButton(
                key: const ValueKey('cast-audio-button'),
                icon: FLucideIcons.headphones,
                label: l.audioTracks,
                valueLabel: audioShort,
                enabled: !session.blocked,
                onTap: onOpenAudio,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _OptionCardButton(
                key: const ValueKey('cast-subtitle-button'),
                icon: FLucideIcons.captions,
                label: l.subtitles,
                valueLabel: subShort,
                enabled: !session.blocked,
                onTap: onOpenSubtitle,
              ),
            ),
            if (!wide) ...[
              const SizedBox(width: 10),
              Expanded(
                child: _OptionCardButton(
                  key: const ValueKey('cast-episodes-button'),
                  icon: FLucideIcons.listVideo,
                  label: l.episodes,
                  valueLabel: epShort,
                  enabled: !session.blocked && session.episodes.isNotEmpty,
                  onTap: onOpenEpisodes,
                ),
              ),
            ],
          ],
        ),

        // Desktop-only inline scrollable Episode Strip matching the detail page
        if (wide && session.episodes.isNotEmpty)
          _WideEpisodeStrip(
            episodes: session.episodes,
            activeItemId: session.item.id,
            title: l.episodes,
            enabled: !session.blocked,
            onOpenAll: onOpenEpisodes,
            onSelectEpisode: (ep) {
              if (ep.id != session.item.id) {
                unawaited(controller.selectEpisode(ep));
              }
            },
          ),

        if (session.phase == CastSessionPhase.failed && !session.busy)
          Row(
            children: [
              Expanded(
                child: _ActionPillButton(
                  key: const ValueKey('cast-retry'),
                  icon: FLucideIcons.refreshCw,
                  label: l.castRetry,
                  onTap: () => unawaited(controller.retryCast()),
                ),
              ),
              if (session.canTranscode &&
                  ref.watch(settingsProvider).castLocalTranscodeEnabled) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: _ActionPillButton(
                    key: const ValueKey('cast-compatible'),
                    icon: FLucideIcons.tv,
                    label: l.castCompatible,
                    onTap: () =>
                        unawaited(controller.retryCast(compatible: true)),
                  ),
                ),
              ],
            ],
          ),
        // Session Actions Row: Switch to Local + Stop Casting
        Row(
          children: [
            Expanded(
              child: _ActionPillButton(
                key: const ValueKey('cast-switch-local'),
                icon: FLucideIcons.smartphone,
                label: l.castSwitchToLocal,
                onTap: onSwitchToLocal,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _ActionPillButton(
                key: const ValueKey('cast-stop'),
                icon: FLucideIcons.power,
                label: l.castStop,
                destructive: true,
                onTap: onStopCast,
              ),
            ),
          ],
        ),

        if (session.error != null)
          Text(
            session.error!,
            textAlign: TextAlign.center,
            style: theme.typography.body.xs.copyWith(
              color: const Color(0xFFFB7185),
            ),
          ),
      ],
    );
  }
}

String? castStatus(BuildContext context, CastSessionState session) {
  final l = context.l10n;
  if (session.failure == CastFailure.seek) return l.castSeekFailed;
  return switch (session.phase) {
    CastSessionPhase.preparing => l.castPreparing,
    CastSessionPhase.connecting => l.castConnecting,
    CastSessionPhase.buffering => l.castBuffering,
    CastSessionPhase.switching => l.castSwitching,
    CastSessionPhase.seeking => l.castSeeking,
    CastSessionPhase.recovering => l.castRecovering,
    CastSessionPhase.reconnecting => l.castReconnecting,
    CastSessionPhase.failed => switch (session.failure) {
      CastFailure.network => l.castNetwork,
      CastFailure.otherMedia => l.castOtherMedia,
      CastFailure.unverified => l.castUnverified,
      CastFailure.startup => l.castStartup,
      _ => l.castIncompatible,
    },
    _ => session.busy ? l.castConnecting : null,
  };
}
