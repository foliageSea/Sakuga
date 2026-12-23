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
    final subtitle = subtitleParts.join(' · ');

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
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Top hairline progress bar
                SizedBox(
                  height: 2.5,
                  width: double.infinity,
                  child: Stack(
                    children: [
                      ColoredBox(
                        color: colors.foreground.withValues(alpha: 0.08),
                        child: const SizedBox.expand(),
                      ),
                      FractionallySizedBox(
                        widthFactor: session.progress,
                        alignment: Alignment.centerLeft,
                        child: ColoredBox(
                          color: primary,
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 8, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: GestureDetector(
                          key: const ValueKey('mini-cast-bar-expand-area'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () => unawaited(context.push(castRoutePath)),
                          child: Row(
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: SizedBox(
                                  width: 34,
                                  height: 44,
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      if (session.posterFilePath != null &&
                                          session.posterFilePath!.isNotEmpty)
                                        OfflinePosterImage(
                                          filePath: session.posterFilePath,
                                          borderRadius: BorderRadius.zero,
                                        )
                                      else if (session.posterUrl != null)
                                        MediaImage(
                                          url: session.posterUrl!,
                                          headers: session.posterHeaders,
                                        )
                                      else
                                        ColoredBox(
                                          color: colors.foreground.withValues(
                                            alpha: 0.08,
                                          ),
                                          child: Icon(
                                            FLucideIcons.cast,
                                            size: 16,
                                            color: primary,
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
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: theme.typography.body.xs
                                                .copyWith(
                                                  fontWeight: FontWeight.w600,
                                                  color: colors.foreground,
                                                ),
                                          ),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          formatCastDuration(session.position),
                                          style: theme.typography.body.xs
                                              .copyWith(
                                                color: colors.mutedForeground,
                                                fontFeatures: const [
                                                  FontFeature.tabularFigures(),
                                                ],
                                              ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.typography.body.xs.copyWith(
                                        color: colors.mutedForeground,
                                        fontSize: 11,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Semantics(
                        button: true,
                        label: session.isPlaying
                            ? l.pausePlayback
                            : l.playPlayback,
                        child: GestureDetector(
                          key: const ValueKey('mini-cast-bar-play-pause'),
                          onTap: () => unawaited(controller.togglePlayPause()),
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
                      const SizedBox(width: 4),
                      FButton.icon(
                        key: const ValueKey('mini-cast-bar-expand'),
                        variant: .ghost,
                        size: .sm,
                        semanticsLabel: l.castExpand,
                        onPress: () => unawaited(context.push(castRoutePath)),
                        child: const Icon(FLucideIcons.chevronUp, size: 16),
                      ),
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
