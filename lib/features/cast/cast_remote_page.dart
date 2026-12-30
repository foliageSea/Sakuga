import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:sakuga_media/data/dlna/dlna_models.dart';

import '../../app/theme.dart';
import '../../core/settings/settings.dart';
import '../../data/media_server/media_models.dart';
import '../../data/media_server/playback_models.dart';
import '../../shared/app_toast.dart';
import '../../shared/localization.dart';
import '../../shared/media_preview_card.dart';
import '../../shared/media_widgets.dart';
import '../../shared/poster_background.dart';
import '../../shared/responsive_button.dart';
import '../downloads/offline_poster_image.dart';
import '../player/controls/player_slider.dart';
import '../player/controls/player_window_drag_region.dart';
import '../player/player_route.dart';
import 'cast_controller.dart';
import 'cast_device_sheet.dart';


part 'cast_remote_dialogs.dart';
part 'cast_remote_controls.dart';
part 'cast_remote_widgets.dart';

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
              if (!session.blocked) {
                unawaited(controller.togglePlayPause());
              }
            },
            const SingleActivator(LogicalKeyboardKey.arrowLeft): () {
              if (!session.blocked) {
                unawaited(controller.seekBy(const Duration(seconds: -15)));
              }
            },
            const SingleActivator(LogicalKeyboardKey.arrowRight): () {
              if (!session.blocked) {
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
                        onSwitchDevice: () =>
                            showCastDevicePicker(context, switchOnly: true),
                        onShowDiagnostics: () => _showDiagnostics(context),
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
}
