import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../../core/settings/settings.dart';
import '../../../data/media_server/media_models.dart';
import '../../../shared/localization.dart';
import '../../../shared/media_widgets.dart';
import '../../../shared/responsive_button.dart';
import 'player_skip_next_controller.dart';
import 'player_style.dart';

/// Bottom-right overlay inside [PlayerControls] that renders the Skip Intro /
/// Outro pill, Auto-skip Undo toast, or Next Up countdown card in both
/// fullscreen and windowed modes.
class PlayerSkipNextOverlay extends StatelessWidget {
  const PlayerSkipNextOverlay({
    required this.controller,
    required this.style,
    required this.controlsVisible,
    super.key,
  });

  final PlayerSkipNextController controller;
  final PlayerControlStyle style;
  final bool controlsVisible;

  bool get _isDesktopLike =>
      kIsWeb ||
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.linux;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final state = controller.state;
        final Widget? card;
        if (state.showNextUp) {
          card = _NextUpCard(
            key: const ValueKey('player-next-up-card'),
            episode: state.nextUpEpisode!,
            remainingSeconds: state.nextUpRemainingSeconds,
            progress: state.nextUpProgress,
            style: style,
            onPlayNow: () => unawaited(controller.playNextNow()),
            onCancel: controller.cancelNextUp,
          );
        } else if (state.activeSkipSegment case final segment?) {
          card = _SkipSegmentPill(
            key: const ValueKey('player-skip-segment-button'),
            segment: segment,
            style: style,
            showShortcutHint: _isDesktopLike,
            onSkip: () => unawaited(controller.skipActiveSegment()),
          );
        } else if (state.undoNotice case final undo?) {
          card = _SkipUndoBanner(
            key: const ValueKey('player-skip-undo-banner'),
            notice: undo,
            style: style,
            onUndo: () => unawaited(controller.undoAutoSkip()),
          );
        } else {
          card = null;
        }

        final bottomInset = controlsVisible ? _bottomOffsetFor(style) : 20.0;
        return Positioned(
          right: 0,
          bottom: 0,
          child: SafeArea(
            top: false,
            left: false,
            child: AnimatedPadding(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              padding: EdgeInsets.only(right: 16, bottom: bottomInset),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 180),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, animation) => FadeTransition(
                  opacity: animation,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, 0.12),
                      end: Offset.zero,
                    ).animate(animation),
                    child: child,
                  ),
                ),
                child: card ?? const SizedBox.shrink(),
              ),
            ),
          ),
        );
      },
    );
  }

  static double _bottomOffsetFor(PlayerControlStyle style) => switch (style) {
    PlayerControlStyle.classic => 104,
    PlayerControlStyle.floatingGlass => 116,
    PlayerControlStyle.cinema => 88,
    PlayerControlStyle.studio => 108,
    PlayerControlStyle.splitIsland => 112,
  };
}

class _SkipSegmentPill extends StatelessWidget {
  const _SkipSegmentPill({
    required this.segment,
    required this.style,
    required this.showShortcutHint,
    required this.onSkip,
    super.key,
  });

  final MediaSegment segment;
  final PlayerControlStyle style;
  final bool showShortcutHint;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final label = switch (segment.type) {
      MediaSegmentType.intro => l.skipIntro,
      MediaSegmentType.outro => l.skipOutro,
      MediaSegmentType.recap => l.skipRecap,
      MediaSegmentType.preview => l.skipPreview,
    };
    final radius = BorderRadius.circular(
      style == PlayerControlStyle.studio ? 8 : 999,
    );
    return PlayerSurfaceContainer(
      borderRadius: radius,
      color: const Color(0xC2141720),
      webFallbackColor: const Color(0xE0141720),
      borderColor: const Color(0x40FFFFFF),
      child: FButton(
        variant: .ghost,
        size: .sm,
        mainAxisSize: MainAxisSize.min,
        builder: responsiveButtonContent,
        onPress: onSkip,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            spacing: 8,
            children: [
              const Icon(
                FLucideIcons.skipForward,
                size: 16,
                color: Color(0xFFFFFFFF),
              ),
              Text(
                label,
                style: context.theme.typography.body.sm.copyWith(
                  color: const Color(0xFFFFFFFF),
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (showShortcutHint)
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0x26FFFFFF),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: const Color(0x33FFFFFF)),
                  ),
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                    child: Text(
                      'Enter',
                      style: TextStyle(
                        color: Color(0xD9FFFFFF),
                        fontSize: 10,
                        fontWeight: FontWeight.w500,
                      ),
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

class _SkipUndoBanner extends StatelessWidget {
  const _SkipUndoBanner({
    required this.notice,
    required this.style,
    required this.onUndo,
    super.key,
  });

  final SkipUndoNotice notice;
  final PlayerControlStyle style;
  final VoidCallback onUndo;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final title = switch (notice.segment.type) {
      MediaSegmentType.outro || MediaSegmentType.preview => l.skippedOutro,
      MediaSegmentType.intro || MediaSegmentType.recap => l.skippedIntro,
    };
    final radius = BorderRadius.circular(
      style == PlayerControlStyle.studio ? 8 : 999,
    );
    return PlayerSurfaceContainer(
      borderRadius: radius,
      color: const Color(0xC2141720),
      webFallbackColor: const Color(0xE0141720),
      borderColor: const Color(0x33FFFFFF),
      padding: const EdgeInsets.fromLTRB(14, 6, 8, 6),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        spacing: 10,
        children: [
          const Icon(
            FLucideIcons.fastForward,
            size: 14,
            color: Color(0xCCFFFFFF),
          ),
          Text(
            title,
            style: context.theme.typography.body.xs.copyWith(
              color: const Color(0xFFFFFFFF),
            ),
          ),
          FButton(
            key: const ValueKey('player-skip-undo-action'),
            variant: .secondary,
            size: .xs,
            mainAxisSize: MainAxisSize.min,
            builder: responsiveButtonContent,
            onPress: onUndo,
            child: Text(l.skipUndo),
          ),
        ],
      ),
    );
  }
}

class _NextUpCard extends StatelessWidget {
  const _NextUpCard({
    required this.episode,
    required this.remainingSeconds,
    required this.progress,
    required this.style,
    required this.onPlayNow,
    required this.onCancel,
    super.key,
  });

  final MediaItem episode;
  final int remainingSeconds;
  final double progress;
  final PlayerControlStyle style;
  final VoidCallback onPlayNow;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final maxWidth = (MediaQuery.sizeOf(context).width - 32).clamp(240.0, 320.0);
    final radius = BorderRadius.circular(
      style == PlayerControlStyle.studio ? 8 : 14,
    );
    final subtitle = episode.episodeCode != null
        ? '${episode.episodeCode} · ${episode.name}'
        : episode.name;
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth),
      child: PlayerSurfaceContainer(
        borderRadius: radius,
        color: const Color(0xD412151E),
        webFallbackColor: const Color(0xEA12151E),
        borderColor: const Color(0x38FFFFFF),
        child: ClipRRect(
          borderRadius: radius,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '${l.nextUpTitle} · ${l.nextUpCountdown(remainingSeconds)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.typography.body.xs.copyWith(
                              color: const Color(0xB8FFFFFF),
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        FButton.icon(
                          key: const ValueKey('player-next-up-cancel'),
                          variant: .ghost,
                          size: .xs,
                          semanticsLabel: l.cancel,
                          onPress: onCancel,
                          child: const Icon(
                            FLucideIcons.x,
                            size: 14,
                            color: Color(0xCCFFFFFF),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      spacing: 10,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        SizedBox(
                          width: 88,
                          child: AspectRatio(
                            aspectRatio: 16 / 9,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: Builder(
                                builder: (context) {
                                  final thumb =
                                      episode.poster ?? episode.backdrop;
                                  return MediaImage(
                                    url: thumb?.url(width: 240),
                                    headers: thumb?.headers ?? const {},
                                  );
                                },
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            spacing: 6,
                            children: [
                              Text(
                                subtitle,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.typography.body.sm.copyWith(
                                  color: const Color(0xFFFFFFFF),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: FButton(
                                  key: const ValueKey('player-next-up-play'),
                                  variant: .primary,
                                  size: .xs,
                                  mainAxisSize: MainAxisSize.min,
                                  builder: responsiveButtonContent,
                                  prefix: const Icon(
                                    FLucideIcons.play,
                                    size: 12,
                                  ),
                                  onPress: onPlayNow,
                                  child: Text(l.nextUpPlayNow),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              SizedBox(
                height: 3,
                child: LayoutBuilder(
                  builder: (context, constraints) => Stack(
                    children: [
                      const ColoredBox(color: Color(0x24FFFFFF)),
                      Positioned(
                        left: 0,
                        top: 0,
                        bottom: 0,
                        width: constraints.maxWidth * progress,
                        child: ColoredBox(color: theme.colors.primary),
                      ),
                    ],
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
