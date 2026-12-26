import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../../core/settings/settings.dart';
import '../../../data/media_server/media_models.dart';
import '../../../shared/localization.dart';
import '../../../shared/responsive_button.dart';
import 'player_controls.dart' show PlayerControlButton, formatPlayerTime;
import 'player_style.dart';

/// Opens a modal dialog to pick a chapter (used from the narrow overflow menu).
Future<void> showPlayerChaptersDialog(
  BuildContext context, {
  required List<MediaChapter> chapters,
  required Duration position,
  required Future<void> Function(Duration position) onSelectChapter,
  bool enabled = true,
}) async {
  if (chapters.isEmpty) return;
  final l = context.l10n;
  final activeIndex = chapterIndexAt(chapters, position);
  await showFDialog<void>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    builder: (context, style, animation) => FDialog(
      constraints: const BoxConstraints(maxWidth: 400, maxHeight: 480),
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
                l.chapters,
                style: theme.typography.body.lg.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: FItemGroup(
                    children: [
                      for (var i = 0; i < chapters.length; i++)
                        FItem(
                          key: ValueKey('player-chapter-item-$i'),
                          title: Text(
                            chapters[i].name.isEmpty
                                ? l.chapterNumber(i + 1)
                                : chapters[i].name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(
                            formatPlayerTime(chapters[i].startPosition),
                            textDirection: TextDirection.ltr,
                            style: const TextStyle(
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          selected: i == activeIndex,
                          suffix: i == activeIndex
                              ? const Icon(FLucideIcons.check, size: 16)
                              : null,
                          onPress: !enabled
                              ? null
                              : () {
                                  Navigator.of(context).pop();
                                  unawaited(
                                    onSelectChapter(chapters[i].startPosition),
                                  );
                                },
                        ),
                    ],
                  ),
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

/// Quick-jump chapter popover button shown when the active media item exposes
/// chapter markers.
class PlayerChapterButton extends StatelessWidget {
  const PlayerChapterButton({
    required this.chapters,
    required this.position,
    required this.onSelectChapter,
    this.enabled = true,
    this.style = PlayerControlStyle.classic,
    super.key,
  });

  final List<MediaChapter> chapters;
  final Duration position;
  final Future<void> Function(Duration position) onSelectChapter;
  final bool enabled;
  final PlayerControlStyle style;

  @override
  Widget build(BuildContext context) {
    if (chapters.isEmpty) return const SizedBox.shrink();
    final l = context.l10n;
    final activeIndex = chapterIndexAt(chapters, position);
    return PlayerPopoverHold(
      builder: (context, control) => FPopoverMenu(
        control: control,
        maxHeight: playerPopoverMenuMaxHeight(context),
      menuAnchor: .bottomRight,
      childAnchor: .topRight,
      menuBuilder: (context, controller, _) => [
        FItemGroup(
          children: [
            for (var i = 0; i < chapters.length; i++)
              FItem(
                key: ValueKey('player-chapter-item-$i'),
                title: Text(
                  chapters[i].name.isEmpty
                      ? l.chapterNumber(i + 1)
                      : chapters[i].name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(
                  formatPlayerTime(chapters[i].startPosition),
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                selected: i == activeIndex,
                suffix: i == activeIndex
                    ? const Icon(FLucideIcons.check, size: 16)
                    : null,
                onPress: !enabled
                    ? null
                    : () {
                        controller.hide();
                        unawaited(onSelectChapter(chapters[i].startPosition));
                      },
              ),
          ],
        ),
      ],
      builder: (_, controller, _) => PlayerControlButton(
        key: const ValueKey('player-chapters'),
        style: style,
        label: l.chapters,
        icon: FLucideIcons.listOrdered,
        onPress: enabled ? controller.toggle : null,
      ),
    ),
    );
  }
}
