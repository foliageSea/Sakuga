part of 'cast_remote_page.dart';

extension _CastRemoteDialogs on _CastRemotePageState {
  Future<void> _showDiagnostics(
    BuildContext context,
    CastSessionState session,
  ) async {
    final l = context.l10n;
    await showFDialog<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      builder: (context, style, animation) => FDialog(
        constraints: const BoxConstraints(maxWidth: 420),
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
                  l.castDiagnostics,
                  style: theme.typography.body.lg.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 14),
                _DiagRow(
                  label: l.castDeviceLabel,
                  value:
                      '${session.device.friendlyName} (${session.device.host})',
                ),
                const SizedBox(height: 8),
                _DiagRow(
                  label: l.castRouteLabel,
                  value: session.routeMode == LanCastRouteMode.direct
                      ? l.castDirectRoute(session.serverName)
                      : l.castRelayRoute(session.localRelayIp ?? 'LAN'),
                ),
                if (session.mediaHost != null) ...[
                  const SizedBox(height: 8),
                  _DiagRow(
                    label: l.castMediaHostLabel,
                    value: session.mediaHost!,
                  ),
                ],
                if (session.localTranscodeLabel != null) ...[
                  const SizedBox(height: 8),
                  _DiagRow(
                    label: l.castTranscodeLabel,
                    value: session.localTranscodeLabel!,
                  ),
                ],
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
