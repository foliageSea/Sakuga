import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../../core/settings/settings.dart';
import '../../../data/media_server/media_models.dart';
import '../../../shared/localization.dart';
import 'player_controls.dart' show PlayerControlButton, formatPlayerTime;
import 'player_style.dart';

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
    return FPopoverMenu(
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
    );
  }
}
