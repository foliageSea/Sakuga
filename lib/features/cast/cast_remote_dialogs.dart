part of 'cast_remote_page.dart';

extension _CastRemoteDialogs on _CastRemotePageState {
  Future<void> _showDiagnostics(BuildContext context) async {
    await showFDialog<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      builder: (context, style, animation) => FDialog(
        constraints: const BoxConstraints(maxWidth: 460, maxHeight: 610),
        animation: animation,
        builder: (context, style) => const _CastDiagnosticsPanel(),
      ),
    );
  }

  Future<void> _showAudioDialog(
    BuildContext context,
    CastSessionState session,
  ) async {
    final l = context.l10n;
    await showFDialog<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      builder: (context, style, animation) => FDialog(
        constraints: const BoxConstraints(maxWidth: 420, maxHeight: 480),
        animation: animation,
        builder: (context, style) {
          final theme = context.theme;
          final tracks = session.audioTracks;
          return Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  l.castAudioTrackTitle,
                  style: theme.typography.body.lg.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 14),
                if (tracks.isEmpty)
                  _SelectableOptionRow(
                    title: l.castAudioDefault,
                    selected: true,
                    onTap: () => Navigator.of(context).pop(),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: tracks.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final track = tracks[index];
                        final selected =
                            track.index == session.selectedAudioIndex ||
                            (session.selectedAudioIndex == null && index == 0);
                        return _SelectableOptionRow(
                          key: ValueKey('cast-audio-${track.index}'),
                          title: _audioTrackTitle(l, track, index),
                          subtitle: track.language,
                          selected: selected,
                          onTap: () {
                            Navigator.of(context).pop();
                            unawaited(
                              ref
                                  .read(castControllerProvider.notifier)
                                  .selectAudioTrack(track.index),
                            );
                          },
                        );
                      },
                    ),
                  ),
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerRight,
                  child: FButton(
                    builder: responsiveButtonContent,
                    mainAxisSize: MainAxisSize.min,
                    variant: .outline,
                    size: .sm,
                    onPress: () => Navigator.of(context).pop(),
                    child: Text(l.cancel),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _showSubtitleDialog(
    BuildContext context,
    CastSessionState session,
  ) async {
    final l = context.l10n;
    await showFDialog<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      builder: (context, style, animation) => FDialog(
        constraints: const BoxConstraints(maxWidth: 420, maxHeight: 500),
        animation: animation,
        builder: (context, style) {
          final theme = context.theme;
          final subs = session.subtitles;
          return Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  l.castSubtitleTitle,
                  style: theme.typography.body.lg.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 14),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: subs.length + 1,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      if (index == 0) {
                        return _SelectableOptionRow(
                          key: const ValueKey('cast-subtitle-off'),
                          title: l.castSubtitleOff,
                          selected: session.selectedSubtitleIndex == null,
                          onTap: () {
                            Navigator.of(context).pop();
                            unawaited(
                              ref
                                  .read(castControllerProvider.notifier)
                                  .selectSubtitle(null),
                            );
                          },
                        );
                      }
                      final subIdx = index - 1;
                      final sub = subs[subIdx];
                      final selected = session.selectedSubtitleIndex == subIdx;
                      return _SelectableOptionRow(
                        key: ValueKey('cast-subtitle-$subIdx'),
                        title: _subtitleLabel(l, sub, subIdx),
                        subtitle: _subtitleFormatLabel(sub),
                        selected: selected,
                        onTap: () {
                          Navigator.of(context).pop();
                          unawaited(
                            ref
                                .read(castControllerProvider.notifier)
                                .selectSubtitle(subIdx),
                          );
                        },
                      );
                    },
                  ),
                ),
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerRight,
                  child: FButton(
                    builder: responsiveButtonContent,
                    mainAxisSize: MainAxisSize.min,
                    variant: .outline,
                    size: .sm,
                    onPress: () => Navigator.of(context).pop(),
                    child: Text(l.cancel),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _showEpisodesDialog(
    BuildContext context,
    CastSessionState session,
  ) async {
    final l = context.l10n;
    if (session.episodes.isEmpty) {
      showAppToast(context, l.episodes);
      return;
    }
    await showFDialog<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      builder: (context, style, animation) => FDialog(
        constraints: const BoxConstraints(maxWidth: 440, maxHeight: 520),
        animation: animation,
        builder: (context, style) {
          final theme = context.theme;
          return Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  l.episodes,
                  style: theme.typography.body.lg.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 14),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: session.episodes.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, index) {
                      final ep = session.episodes[index];
                      final active = ep.id == session.item.id;
                      final title = ep.episodeCode == null
                          ? ep.name
                          : '${ep.episodeCode} · ${ep.name}';
                      return _SelectableOptionRow(
                        key: ValueKey('cast-episode-${ep.id}'),
                        title: title,
                        subtitle: ep.runtime == null
                            ? null
                            : formatCastDuration(ep.runtime!),
                        selected: active,
                        onTap: () {
                          Navigator.of(context).pop();
                          if (!active) {
                            unawaited(
                              ref
                                  .read(castControllerProvider.notifier)
                                  .selectEpisode(ep),
                            );
                          }
                        },
                      );
                    },
                  ),
                ),
                const SizedBox(height: 14),
                Align(
                  alignment: Alignment.centerRight,
                  child: FButton(
                    builder: responsiveButtonContent,
                    mainAxisSize: MainAxisSize.min,
                    variant: .outline,
                    size: .sm,
                    onPress: () => Navigator.of(context).pop(),
                    child: Text(l.cancel),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _CastDiagnosticsPanel extends ConsumerWidget {
  const _CastDiagnosticsPanel();

  String? _codec(String? name) => switch (name?.toLowerCase()) {
    'h264' || 'avc' || 'avc1' => 'H.264',
    'hevc' || 'h265' || 'hev1' => 'HEVC',
    'ac3' => 'AC-3',
    'eac3' => 'E-AC-3',
    _ => name?.toUpperCase(),
  };

  String? _change(String? from, String? to) {
    if (from == null || from == to) return to ?? from;
    return to == null ? from : '$from → $to';
  }

  String _rate(int bps) => bps >= 1000000
      ? '${(bps / 1000000).toStringAsFixed(2)} Mbps'
      : '${(bps / 1000).toStringAsFixed(0)} kbps';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final provider = castControllerProvider.select((s) => s.session);
    ref.listen(provider, (old, next) {
      if (next == null && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop();
      }
    });
    final session = ref.watch(provider);
    if (session == null) return const SizedBox.shrink();
    final l = context.l10n;
    final theme = context.theme;
    final d = session.diagnostics;
    final sub = session.activeSubtitle;
    final selected = session.selectedSubtitleIndex;
    final track = session.activeAudioTrack;
    final method = [
      if (d.upstream) l.castServerTranscode,
      if (d.encoder != null || session.localTranscodeLabel != null)
        d.encoder == 'copy'
            ? l.castRemux
            : kIsWeb
            ? l.castGatewayTranscode
            : l.castTranscodeLabel,
    ];
    final subMode = switch (d.subtitleMode) {
      'burn' => l.castBurned,
      'external' => l.castExternal,
      'server' => l.castServerTranscode,
      _ => null,
    };
    final status =
        castStatus(context, session) ??
        switch (session.transportState) {
          DlnaTransportState.playing => l.castPlaying,
          DlnaTransportState.paused => l.castPaused,
          DlnaTransportState.stopped ||
          DlnaTransportState.noMedia => l.castStopped,
          _ => null,
        };
    Widget group(List<(String, String?)> entries) {
      final rows = entries.where((e) => e.$2?.isNotEmpty == true).toList();
      if (rows.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (label, value) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: _DiagRow(label: label, value: value!),
            ),
        ],
      );
    }

    final live = !session.blocked && session.failure != CastFailure.network;
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l.castDiagnostics,
            style: theme.typography.body.lg.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 14),
          Flexible(
            child: SingleChildScrollView(
              key: const ValueKey('cast-diagnostics-content'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  group([
                    (
                      l.castDeviceLabel,
                      '${session.device.friendlyName} (${session.device.host})',
                    ),
                    (l.castStatusLabel, status),
                    if (!session.busy)
                      (
                        l.castMethod,
                        method.isEmpty ? l.castOriginal : method.join(' → '),
                      ),
                    if (!session.busy)
                      (
                        l.castRouteLabel,
                        session.routeMode == LanCastRouteMode.direct
                            ? l.castDirectRoute(session.serverName)
                            : l.castRelayRoute(session.localRelayIp ?? 'LAN'),
                      ),
                    if (!session.busy)
                      (l.castMediaHostLabel, session.mediaHost),
                    if (d.attempts > 0)
                      (l.castFallbacks, d.attempts.toString()),
                  ]),
                  if (!session.busy)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      child: ColoredBox(
                        color: theme.colors.border,
                        child: const SizedBox(height: 1),
                      ),
                    ),
                  if (!session.busy)
                    group([
                      (
                        l.castVideoCodec,
                        _change(_codec(d.video), _codec(d.outputVideo)),
                      ),
                      (
                        l.castResolution,
                        _change(d.resolution, d.outputResolution),
                      ),
                      (
                        l.castAudioCodec,
                        _change(_codec(d.audio), _codec(d.outputAudio)),
                      ),
                      if (track != null)
                        (
                          l.audioTracks,
                          _audioTrackTitle(
                            l,
                            track,
                            session.audioTracks.indexOf(track),
                          ),
                        ),
                      (
                        l.subtitles,
                        sub == null || selected == null
                            ? l.castSubtitleOff
                            : [
                                _subtitleLabel(l, sub, selected),
                                ?_subtitleFormatLabel(sub),
                                ?subMode,
                              ].join(' · '),
                      ),
                      if (d.bitrate != null)
                        (l.castInputRate, _rate(d.bitrate!)),
                      if (d.outputBitrate != null)
                        (l.castOutputRate, _rate(d.outputBitrate!)),
                      if (!session.busy && d.encoder != 'copy')
                        (
                          l.castEncoder,
                          d.encoder ?? session.localTranscodeLabel,
                        ),
                      if (live && d.speed != null)
                        (l.castSpeed, '${d.speed!.toStringAsFixed(2)}×'),
                    ]),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerRight,
            child: FButton(
              builder: responsiveButtonContent,
              mainAxisSize: MainAxisSize.min,
              variant: .outline,
              size: .sm,
              onPress: () => Navigator.of(context).pop(),
              child: Text(l.close),
            ),
          ),
        ],
      ),
    );
  }
}
