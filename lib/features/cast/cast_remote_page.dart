import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:sakuga_media/data/dlna/dlna_models.dart';

import '../../app/theme.dart';
import '../../data/media_server/media_models.dart';
import '../../data/media_server/playback_models.dart';
import '../../shared/app_toast.dart';
import '../../shared/localization.dart';
import '../../shared/media_widgets.dart';
import '../../shared/poster_background.dart';
import '../../shared/responsive_button.dart';
import '../downloads/offline_poster_image.dart';
import '../player/controls/player_slider.dart';
import '../player/controls/player_window_drag_region.dart';
import '../player/player_route.dart';
import 'cast_controller.dart';
import 'cast_device_sheet.dart';

/// Full-screen immersive DLNA remote control page.
///
/// Matches Sakuga's `overArtworkTheme` aesthetic: ambient poster backdrop,
/// frosted dark glass cards, transport + volume controls, audio/subtitle/episode
/// pickers, and one-tap handoff back to the local player or collapse to the
/// floating mini cast bar.
class CastRemotePage extends ConsumerStatefulWidget {
  const CastRemotePage({super.key});

  @override
  ConsumerState<CastRemotePage> createState() => _CastRemotePageState();
}

class _CastRemotePageState extends ConsumerState<CastRemotePage> {
  double? _scrubProgress;
  double? _scrubVolume;
  bool _closing = false;

  @override
  Widget build(BuildContext context) {
    ref.listen<CastSessionState?>(
      castControllerProvider.select((s) => s.session),
      (previous, next) {
        if (previous != null && next == null && mounted && !_closing) {
          _closing = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _collapse(context);
          });
        }
      },
    );
    final session = ref.watch(castControllerProvider.select((s) => s.session));
    final darkTheme = ref.watch(appThemesProvider).dark;

    if (session == null) {
      return FTheme(
        data: darkTheme,
        child: FScaffold(
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  FLucideIcons.cast,
                  size: 36,
                  color: darkTheme.colors.mutedForeground,
                ),
                const SizedBox(height: 12),
                Text(
                  context.l10n.castStopped,
                  style: darkTheme.typography.body.md,
                ),
                const SizedBox(height: 16),
                FButton(
                  builder: responsiveButtonContent,
                  mainAxisSize: MainAxisSize.min,
                  variant: .outline,
                  onPress: () => _collapse(context),
                  child: Text(context.l10n.back),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final posterBg =
        session.posterFilePath != null && session.posterFilePath!.isNotEmpty
        ? PosterBackground.file(session.posterFilePath!)
        : session.posterUrl != null
        ? PosterBackground(
            url: session.posterUrl!,
            headers: session.posterHeaders,
          )
        : null;

    final controller = ref.read(castControllerProvider.notifier);

    return FTheme(
      data: darkTheme,
      child: DefaultTextStyle(
        style: darkTheme.typography.body.md.copyWith(
          color: const Color(0xFFFFFFFF),
        ),
        child: CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.space): () {
              if (!session.busy) {
                unawaited(controller.togglePlayPause());
              }
            },
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () {
              if (!session.busy) {
                unawaited(controller.seekBy(const Duration(seconds: -15)));
              }
            },
            const SingleActivator(LogicalKeyboardKey.arrowRight): () {
              if (!session.busy) {
                unawaited(controller.seekBy(const Duration(seconds: 15)));
              }
            },
            const SingleActivator(LogicalKeyboardKey.arrowUp): () {
              if (session.volumeSupported) {
                unawaited(
                  controller.setVolume((session.volume + 5).clamp(0, 100)),
                );
              }
            },
            const SingleActivator(LogicalKeyboardKey.arrowDown): () {
              if (session.volumeSupported) {
                unawaited(
                  controller.setVolume((session.volume - 5).clamp(0, 100)),
                );
              }
            },
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                _collapse(context),
          },
          child: Focus(
            autofocus: true,
            child: Stack(
              fit: StackFit.expand,
              children: [
                const ColoredBox(color: Color(0xFF0A0C10)),
                if (posterBg != null)
                  PosterWindowBackground(background: posterBg),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0x240B0D12),
                        Color(0x480B0D12),
                        Color(0x88090B0F),
                      ],
                    ),
                  ),
                ),
                SafeArea(
                  child: Column(
                    children: [
                      _TopBar(
                        session: session,
                        onCollapse: () => _collapse(context),
                        onSwitchDevice: () => showCastDevicePicker(
                          context,
                          switchOnly: true,
                        ),
                        onShowDiagnostics: () =>
                            _showDiagnostics(context, session),
                      ),
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, constraints) {
                            final wide = constraints.maxWidth >= 760;
                            return SingleChildScrollView(
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                  minHeight: constraints.maxHeight,
                                ),
                                child: Center(
                                  child: Padding(
                                    padding: EdgeInsets.fromLTRB(
                                      wide ? 32 : 20,
                                      wide ? 8 : 4,
                                      wide ? 32 : 20,
                                      wide ? 28 : 16,
                                    ),
                                    child: ConstrainedBox(
                                      constraints: BoxConstraints(
                                        maxWidth: wide ? 900 : 440,
                                      ),
                                      child: wide
                                          ? Row(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.center,
                                              children: [
                                                Expanded(
                                                  flex: 5,
                                                  child: _MediaHeroColumn(
                                                    session: session,
                                                    wide: true,
                                                  ),
                                                ),
                                                const SizedBox(width: 36),
                                                Expanded(
                                                  flex: 7,
                                                  child: _ControlsColumn(
                                                    session: session,
                                                    wide: true,
                                                    scrubProgress:
                                                        _scrubProgress,
                                                    scrubVolume: _scrubVolume,
                                                    onScrubProgress: (v) =>
                                                        setState(
                                                          () =>
                                                              _scrubProgress = v,
                                                        ),
                                                    onCommitProgress: (v) {
                                                      setState(
                                                        () => _scrubProgress =
                                                            null,
                                                      );
                                                      final target = Duration(
                                                        milliseconds:
                                                            (session
                                                                        .duration
                                                                        .inMilliseconds *
                                                                    v)
                                                                .round(),
                                                      );
                                                      unawaited(
                                                        controller.seek(target),
                                                      );
                                                    },
                                                    onScrubVolume: (v) =>
                                                        setState(
                                                          () =>
                                                              _scrubVolume = v,
                                                        ),
                                                    onCommitVolume: (v) {
                                                      setState(
                                                        () =>
                                                            _scrubVolume = null,
                                                      );
                                                      unawaited(
                                                        controller.setVolume(
                                                          (v * 100).round(),
                                                        ),
                                                      );
                                                    },
                                                    onOpenAudio: () =>
                                                        _showAudioDialog(
                                                          context,
                                                          session,
                                                        ),
                                                    onOpenSubtitle: () =>
                                                        _showSubtitleDialog(
                                                          context,
                                                          session,
                                                        ),
                                                    onOpenEpisodes: () =>
                                                        _showEpisodesDialog(
                                                          context,
                                                          session,
                                                        ),
                                                    onSwitchToLocal: () =>
                                                        _switchToLocal(context),
                                                    onStopCast: () =>
                                                        _stopCast(context),
                                                  ),
                                                ),
                                              ],
                                            )
                                          : Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.stretch,
                                              children: [
                                                _MediaHeroColumn(
                                                  session: session,
                                                  wide: false,
                                                ),
                                                const SizedBox(height: 16),
                                                _ControlsColumn(
                                                  session: session,
                                                  wide: false,
                                                  scrubProgress: _scrubProgress,
                                                  scrubVolume: _scrubVolume,
                                                  onScrubProgress: (v) =>
                                                      setState(
                                                        () =>
                                                            _scrubProgress = v,
                                                      ),
                                                  onCommitProgress: (v) {
                                                    setState(
                                                      () =>
                                                          _scrubProgress = null,
                                                    );
                                                    final target = Duration(
                                                      milliseconds:
                                                          (session
                                                                      .duration
                                                                      .inMilliseconds *
                                                                  v)
                                                              .round(),
                                                    );
                                                    unawaited(
                                                      controller.seek(target),
                                                    );
                                                  },
                                                  onScrubVolume: (v) =>
                                                      setState(
                                                        () => _scrubVolume = v,
                                                      ),
                                                  onCommitVolume: (v) {
                                                    setState(
                                                      () => _scrubVolume = null,
                                                    );
                                                    unawaited(
                                                      controller.setVolume(
                                                        (v * 100).round(),
                                                      ),
                                                    );
                                                  },
                                                  onOpenAudio: () =>
                                                      _showAudioDialog(
                                                        context,
                                                        session,
                                                      ),
                                                  onOpenSubtitle: () =>
                                                      _showSubtitleDialog(
                                                        context,
                                                        session,
                                                      ),
                                                  onOpenEpisodes: () =>
                                                      _showEpisodesDialog(
                                                        context,
                                                        session,
                                                      ),
                                                  onSwitchToLocal: () =>
                                                      _switchToLocal(context),
                                                  onStopCast: () =>
                                                      _stopCast(context),
                                                ),
                                              ],
                                            ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _collapse(BuildContext context) {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/library');
    }
  }

  Future<void> _switchToLocal(BuildContext context) async {
    _closing = true;
    final resume = await ref
        .read(castControllerProvider.notifier)
        .switchToLocalPlayback();
    if (!context.mounted) return;
    if (resume == null) {
      _collapse(context);
      return;
    }
    context.replace(
      playerLocation(resume.itemId, startPosition: resume.position),
    );
  }

  Future<void> _stopCast(BuildContext context) async {
    _closing = true;
    await ref.read(castControllerProvider.notifier).stopCast();
    if (!context.mounted) return;
    _collapse(context);
  }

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
    final statusDotColor = session.error != null
        ? const Color(0xFFFB7185)
        : (session.busy ||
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
              enabled: !session.busy && session.duration > Duration.zero,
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
                Text(
                  session.busy ? l.castConnecting : stateLabel,
                  style: theme.typography.body.xs.copyWith(
                    color: const Color(0xCCFFFFFF),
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
                  enabled: session.hasPreviousEpisode && !session.busy,
                  onTap: () => unawaited(controller.previousEpisode()),
                ),
                _GlassIconCircle(
                  key: const ValueKey('cast-seek-back-15'),
                  icon: FLucideIcons.rotateCcw,
                  semanticsLabel: l.castSeekBack15,
                  badge: '15',
                  enabled: !session.busy,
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
                    enabled: !session.busy,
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
                        child: session.busy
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
                  enabled: !session.busy,
                  onTap: () => unawaited(
                    controller.seekBy(const Duration(seconds: 15)),
                  ),
                ),
                _GlassIconCircle(
                  key: const ValueKey('cast-next-episode'),
                  icon: FLucideIcons.skipForward,
                  semanticsLabel: l.castNextEpisode,
                  enabled: session.hasNextEpisode && !session.busy,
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
                  enabled: session.episodes.isNotEmpty,
                  onTap: onOpenEpisodes,
                ),
              ),
            ],
          ],
        ),

        // Desktop-only inline scrollable Episode Strip (all episodes + full list button)
        if (wide && session.episodes.isNotEmpty)
          _WideEpisodeStrip(
            episodes: session.episodes,
            activeItemId: session.item.id,
            title: l.episodes,
            onOpenAll: onOpenEpisodes,
            onSelectEpisode: (ep) {
              if (ep.id != session.item.id) {
                unawaited(controller.selectEpisode(ep));
              }
            },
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

class _WideEpisodeStrip extends StatefulWidget {
  const _WideEpisodeStrip({
    required this.episodes,
    required this.activeItemId,
    required this.title,
    required this.onOpenAll,
    required this.onSelectEpisode,
  });

  final List<MediaItem> episodes;
  final String activeItemId;
  final String title;
  final VoidCallback onOpenAll;
  final ValueChanged<MediaItem> onSelectEpisode;

  @override
  State<_WideEpisodeStrip> createState() => _WideEpisodeStripState();
}

class _WideEpisodeStripState extends State<_WideEpisodeStrip> {
  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActive());
  }

  @override
  void didUpdateWidget(covariant _WideEpisodeStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeItemId != widget.activeItemId) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToActive());
    }
  }

  void _scrollToActive() {
    if (!_scrollController.hasClients) return;
    final idx = widget.episodes.indexWhere((e) => e.id == widget.activeItemId);
    if (idx <= 0) return;
    final target = (idx * 140.0).clamp(
      0.0,
      _scrollController.position.maxScrollExtent,
    );
    _scrollController.jumpTo(target);
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return _TintedSurface(
      borderRadius: BorderRadius.circular(16),
      padding: const EdgeInsets.fromLTRB(14, 11, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                '${widget.title} (${widget.episodes.length})',
                style: theme.typography.body.xs.copyWith(
                  color: const Color(0xCCFFFFFF),
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              _HoverableTap(
                key: const ValueKey('cast-episodes-button'),
                borderRadius: BorderRadius.circular(8),
                onTap: widget.onOpenAll,
                builder: (hovered) => Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  child: Icon(
                    FLucideIcons.chevronRight,
                    size: 16,
                    color: hovered
                        ? const Color(0xFFFFFFFF)
                        : const Color(0x99FFFFFF),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 34,
            child: ListView.separated(
              controller: _scrollController,
              scrollDirection: Axis.horizontal,
              itemCount: widget.episodes.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (context, index) {
                final ep = widget.episodes[index];
                return _DesktopEpisodeChip(
                  episode: ep,
                  active: ep.id == widget.activeItemId,
                  onTap: () => widget.onSelectEpisode(ep),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _DesktopEpisodeChip extends StatelessWidget {
  const _DesktopEpisodeChip({
    required this.episode,
    required this.active,
    required this.onTap,
  });

  final MediaItem episode;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final primary = context.theme.colors.primary;
    final label = episode.episodeCode == null
        ? episode.name
        : '${episode.episodeCode} · ${episode.name}';
    return _HoverableTap(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      builder: (hovered) => ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 200),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: active
                ? primary.withValues(alpha: 0.22)
                : hovered
                ? const Color(0x22FFFFFF)
                : const Color(0x12FFFFFF),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: active ? primary : const Color(0x18FFFFFF),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.theme.typography.body.xs.copyWith(
                color: active ? primary : const Color(0xDDFFFFFF),
                fontWeight: active ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OptionCardButton extends StatelessWidget {
  const _OptionCardButton({
    required this.icon,
    required this.label,
    required this.valueLabel,
    required this.onTap,
    this.enabled = true,
    super.key,
  });

  final IconData icon;
  final String label;
  final String valueLabel;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return Semantics(
      button: true,
      enabled: enabled,
      label: '$label · $valueLabel',
      child: _HoverableTap(
        borderRadius: BorderRadius.circular(14),
        enabled: enabled,
        onTap: onTap,
        builder: (hovered) => Opacity(
          opacity: enabled ? 1.0 : 0.45,
          child: _TintedSurface(
            borderRadius: BorderRadius.circular(14),
            color: hovered ? const Color(0x2AFFFFFF) : const Color(0x18FFFFFF),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 17, color: const Color(0xE6FFFFFF)),
                const SizedBox(height: 5),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.typography.body.xs.copyWith(
                    color: const Color(0xF0FFFFFF),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  valueLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.typography.body.xs.copyWith(
                    color: const Color(0x99FFFFFF),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionPillButton extends StatelessWidget {
  const _ActionPillButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.destructive = false,
    super.key,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final color = destructive
        ? const Color(0xFFFDA4AF)
        : const Color(0xF0FFFFFF);
    return Semantics(
      button: true,
      label: label,
      child: _HoverableTap(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        builder: (hovered) => _TintedSurface(
          borderRadius: BorderRadius.circular(14),
          color: destructive
              ? (hovered ? const Color(0x36FB7185) : const Color(0x22FB7185))
              : (hovered ? const Color(0x28FFFFFF) : const Color(0x16FFFFFF)),
          borderColor: destructive ? const Color(0x44FB7185) : null,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.theme.typography.body.xs.copyWith(
                    color: color,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GlassIconCircle extends StatelessWidget {
  const _GlassIconCircle({
    required this.icon,
    required this.semanticsLabel,
    required this.onTap,
    this.size = 40,
    this.badge,
    this.iconColor,
    this.enabled = true,
    super.key,
  });

  final IconData icon;
  final String semanticsLabel;
  final VoidCallback onTap;
  final double size;
  final String? badge;
  final Color? iconColor;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: enabled,
    label: semanticsLabel,
    child: _HoverableTap(
      borderRadius: BorderRadius.circular(999),
      enabled: enabled,
      onTap: onTap,
      builder: (hovered) => Opacity(
        opacity: enabled ? 1.0 : 0.4,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: hovered ? const Color(0x2EFFFFFF) : const Color(0x18FFFFFF),
            shape: BoxShape.circle,
            border: Border.all(color: const Color(0x20FFFFFF)),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: badge != null ? 15 : 18,
                color: iconColor ?? const Color(0xEBFFFFFF),
              ),
              if (badge != null)
                Text(
                  badge!,
                  style: const TextStyle(
                    fontSize: 9,
                    height: 1.0,
                    color: Color(0xB3FFFFFF),
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _HoverableTap extends StatefulWidget {
  const _HoverableTap({
    required this.builder,
    required this.onTap,
    this.borderRadius,
    this.enabled = true,
    super.key,
  });

  final Widget Function(bool hovered) builder;
  final VoidCallback onTap;
  final BorderRadius? borderRadius;
  final bool enabled;

  @override
  State<_HoverableTap> createState() => _HoverableTapState();
}

class _HoverableTapState extends State<_HoverableTap> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) {
      return widget.builder(false);
    }
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: widget.builder(_hovered),
      ),
    );
  }
}

class _TintedSurface extends StatelessWidget {
  const _TintedSurface({
    required this.child,
    required this.borderRadius,
    this.padding,
    this.color,
    this.borderColor,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final Color? color;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: color ?? const Color(0x1AFFFFFF),
      borderRadius: borderRadius,
      border: Border.all(
        color: borderColor ?? const Color(0x1EFFFFFF),
      ),
    ),
    child: padding == null ? child : Padding(padding: padding!, child: child),
  );
}

class _SelectableOptionRow extends StatelessWidget {
  const _SelectableOptionRow({
    required this.title,
    required this.selected,
    required this.onTap,
    this.subtitle,
    super.key,
  });

  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final colors = theme.colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: selected
              ? colors.primary.withValues(alpha: 0.12)
              : colors.foreground.withValues(alpha: 0.04),
          borderRadius: theme.style.borderRadius.md,
          border: Border.all(
            color: selected ? colors.primary : colors.border,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.typography.body.sm.copyWith(
                        fontWeight: FontWeight.w600,
                        color: selected ? colors.primary : colors.foreground,
                      ),
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.typography.body.xs.copyWith(
                          color: colors.mutedForeground,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (selected) ...[
                const SizedBox(width: 8),
                Icon(FLucideIcons.check, size: 16, color: colors.primary),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _DiagRow extends StatelessWidget {
  const _DiagRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 86,
          child: Text(
            label,
            style: theme.typography.body.xs.copyWith(
              color: theme.colors.mutedForeground,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: theme.typography.body.xs.copyWith(
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}

String formatCastDuration(Duration d) {
  final totalSeconds = d.isNegative ? 0 : d.inSeconds;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }
  return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
}

String _audioTrackTitle(
  dynamic l,
  PlaybackAudioTrack track,
  int index,
) {
  final title = track.title?.trim();
  if (title != null && title.isNotEmpty) return title;
  final lang = track.language?.trim();
  if (lang != null && lang.isNotEmpty) return lang.toUpperCase();
  return '${l.audioTracks} ${index + 1}';
}

String _subtitleLabel(dynamic l, SubtitleSource sub, int index) {
  final title = sub.title?.trim();
  if (title != null && title.isNotEmpty) return title;
  final lang = sub.language?.trim();
  if (lang != null && lang.isNotEmpty) return lang.toUpperCase();
  return '${l.subtitles} ${index + 1}';
}

String? _subtitleFormatLabel(SubtitleSource sub) {
  final codec = sub.codec?.trim();
  if (codec != null && codec.isNotEmpty) {
    return switch (codec.toLowerCase()) {
      'subrip' || 'srt' => 'SRT',
      'webvtt' || 'vtt' => 'WebVTT',
      'hdmv_pgs_subtitle' || 'pgssub' || 'pgs' => 'PGS',
      'dvd_subtitle' || 'dvdsub' || 'vobsub' => 'VobSub',
      'dvb_subtitle' || 'dvbsub' => 'DVB',
      'mov_text' || 'tx3g' => 'TX3G',
      _ => codec.toUpperCase(),
    };
  }
  if (sub.url.isNotEmpty) {
    return inferSubtitleExtension(sub.url).toUpperCase();
  }
  return null;
}
