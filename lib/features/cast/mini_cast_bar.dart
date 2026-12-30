import 'dart:async';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../shared/localization.dart';
import '../../shared/media_widgets.dart';
import '../downloads/offline_poster_image.dart';
import 'cast_controller.dart';
import 'cast_device_sheet.dart';
import 'cast_remote_page.dart';

/// Floating mini cast bar mounted in `AppShell` so users can keep browsing
/// the library while controlling an active DLNA cast session.
class MiniCastBar extends ConsumerWidget {
  const MiniCastBar({super.key});

  /// Approximate vertical height including margins so `AppShell` can reserve
  /// scroll padding underneath.
  static const double reservedHeight = 76.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(castControllerProvider.select((s) => s.session));
    if (session == null) return const SizedBox.shrink();

    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    final dark = colors.brightness == Brightness.dark;
    final primary = colors.primary;
    final controller = ref.read(castControllerProvider.notifier);

    final title = session.item.seriesName ?? session.item.name;
    final subtitleParts = <String>[
      if (session.item.episodeCode != null) session.item.episodeCode!,
      session.device.friendlyName,
    ];
    final subtitle = castStatus(context, session) ?? subtitleParts.join(' · ');

    return KeyedSubtree(
      key: const ValueKey('mini-cast-bar'),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: dark
                  ? const Color(0xCC15171D)
                  : const Color(0xE8FFFFFF),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: dark
                    ? const Color(0x26FFFFFF)
                    : colors.border,
              ),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x33000000),
                  blurRadius: 20,
                  offset: Offset(0, 8),
                ),
              ],
            ),
            child: Stack(
              children: [
                // Soft feathered card-background progress fill with smooth transition
                Positioned.fill(
                  child: IgnorePointer(
                    child: TweenAnimationBuilder<double>(
                      tween: Tween<double>(
                        end: session.progress.clamp(0.0, 1.0),
                      ),
                      duration: const Duration(milliseconds: 520),
                      curve: Curves.easeOutCubic,
                      builder: (context, animatedProgress, child) {
                        if (animatedProgress <= 0.0005) {
                          return const SizedBox.shrink();
                        }
                        return FractionallySizedBox(
                          widthFactor: animatedProgress,
                          heightFactor: 1.0,
                          alignment: Alignment.centerLeft,
                          child: child,
                        );
                      },
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.centerLeft,
                                end: Alignment.centerRight,
                                stops: const [0.0, 0.72, 0.92, 1.0],
                                colors: [
                                  primary.withValues(
                                    alpha: dark ? 0.06 : 0.05,
                                  ),
                                  primary.withValues(
                                    alpha: dark ? 0.13 : 0.10,
                                  ),
                                  primary.withValues(
                                    alpha: dark ? 0.08 : 0.06,
                                  ),
                                  primary.withValues(alpha: 0.0),
                                ],
                              ),
                            ),
                          ),
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            height: 1.5,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  stops: const [0.0, 0.85, 1.0],
                                  colors: [
                                    primary.withValues(
                                      alpha: dark ? 0.24 : 0.20,
                                    ),
                                    primary.withValues(
                                      alpha: dark ? 0.52 : 0.42,
                                    ),
                                    primary.withValues(alpha: 0.0),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 9, 8, 9),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            key: const ValueKey('mini-cast-bar-expand'),
                            behavior: HitTestBehavior.opaque,
                            onTap: () => unawaited(context.push(castRoutePath)),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                SizedBox(
                                  width: 34,
                                  height: 44,
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      Hero(
                                        tag: 'cast-poster-${session.item.id}',
                                        child: ClipRRect(
                                          borderRadius: BorderRadius.circular(8),
                                          child: session.posterFilePath != null &&
                                                  session
                                                      .posterFilePath!
                                                      .isNotEmpty
                                              ? OfflinePosterImage(
                                                  filePath:
                                                      session.posterFilePath,
                                                  borderRadius:
                                                      BorderRadius.zero,
                                                )
                                              : session.posterUrl != null
                                              ? MediaImage(
                                                  url: session.posterUrl!,
                                                  headers:
                                                      session.posterHeaders,
                                                )
                                              : ColoredBox(
                                                  color: colors.foreground
                                                      .withValues(alpha: 0.08),
                                                  child: Icon(
                                                    FLucideIcons.cast,
                                                    size: 16,
                                                    color: primary,
                                                  ),
                                                ),
                                        ),
                                      ),
                                      Positioned(
                                        right: 3,
                                        bottom: 3,
                                        child: Container(
                                          width: 7,
                                          height: 7,
                                          decoration: BoxDecoration(
                                            color: primary,
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: const Color(0xCC000000),
                                              width: 1,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.typography.body.xs
                                            .copyWith(
                                              fontWeight: FontWeight.w600,
                                              color: colors.foreground,
                                            ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        subtitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.typography.body.xs
                                            .copyWith(
                                              color: colors.mutedForeground,
                                              fontSize: 11,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  formatCastDuration(session.position),
                                  style: theme.typography.body.xs.copyWith(
                                    color: colors.mutedForeground,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Semantics(
                        button: true,
                        label: session.isPlaying
                            ? l.pausePlayback
                            : l.playPlayback,
                        child: MouseRegion(
                          cursor: SystemMouseCursors.click,
                          child: GestureDetector(
                            key: const ValueKey('mini-cast-bar-play-pause'),
                            onTap: session.blocked
                                ? null
                                : () => unawaited(controller.togglePlayPause()),
                            child: Container(
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                color: primary,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                session.isPlaying
                                    ? FLucideIcons.pause
                                    : FLucideIcons.play,
                                size: 16,
                                color: colors.primaryForeground,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FButton.icon(
                        key: const ValueKey('mini-cast-bar-stop'),
                        variant: .ghost,
                        size: .sm,
                        semanticsLabel: l.castStop,
                        onPress: () => unawaited(controller.stopCast()),
                        child: const Icon(FLucideIcons.x, size: 15),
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
}
