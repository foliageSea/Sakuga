part of 'player_controls.dart';

String formatPlayerDownloadSpeed(double bytesPerSecond) {
  if (bytesPerSecond >= 1024 * 1024 * 1024) {
    return '${(bytesPerSecond / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB/s';
  }
  if (bytesPerSecond >= 1024 * 1024) {
    return '${(bytesPerSecond / (1024 * 1024)).toStringAsFixed(1)} MB/s';
  }
  if (bytesPerSecond >= 1024) {
    return '${(bytesPerSecond / 1024).toStringAsFixed(1)} KB/s';
  }
  return '${bytesPerSecond.toStringAsFixed(0)} B/s';
}

String formatPlayerTime(Duration value) {
  final seconds = value.inSeconds.clamp(0, 1 << 31);
  final minutes = (seconds ~/ 60 % 60).toString().padLeft(2, '0');
  final remainder = (seconds % 60).toString().padLeft(2, '0');
  return seconds >= 3600
      ? '${seconds ~/ 3600}:$minutes:$remainder'
      : '${seconds ~/ 60}:$remainder';
}

class _CinemaTransportButton extends StatelessWidget {
  const _CinemaTransportButton({
    required this.label,
    required this.icon,
    required this.size,
    required this.iconSize,
    this.onPress,
    super.key,
  });

  final String label;
  final IconData icon;
  final double size;
  final double iconSize;
  final VoidCallback? onPress;

  @override
  Widget build(BuildContext context) {
    final enabled = onPress != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      child: SizedBox.square(
        dimension: size,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: const Color(0x70000000),
            shape: BoxShape.circle,
            border: Border.all(color: const Color(0x29FFFFFF)),
          ),
          child: FButton.icon(
            variant: .ghost,
            style: playerOverlayButtonStyleFor(PlayerControlStyle.cinema),
            semanticsLabel: label,
            onPress: onPress,
            child: Icon(
              icon,
              size: iconSize,
              color: enabled
                  ? const Color(0xFFFFFFFF)
                  : const Color(0x61FFFFFF),
            ),
          ),
        ),
      ),
    );
  }
}

class _PlayerMoreMenu extends StatelessWidget {
  const _PlayerMoreMenu({
    required this.style,
    required this.chapters,
    required this.position,
    required this.canSeek,
    required this.onSelectChapter,
    required this.displayMode,
    required this.playbackEnabled,
    required this.subtitleStyleAvailable,
    required this.showShortcuts,
    this.onDisplayModeChanged,
    this.onScreenshot,
    this.onConfigureSkipRule,
  });

  final PlayerControlStyle style;
  final List<MediaChapter> chapters;
  final Duration position;
  final bool canSeek;
  final Future<void> Function(Duration position) onSelectChapter;
  final PlayerVideoDisplayMode displayMode;
  final ValueChanged<PlayerVideoDisplayMode>? onDisplayModeChanged;
  final bool playbackEnabled;
  final bool subtitleStyleAvailable;
  final bool showShortcuts;
  final Future<void> Function()? onScreenshot;
  final VoidCallback? onConfigureSkipRule;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final hasActiveDisplayMode =
        onDisplayModeChanged != null &&
        displayMode != PlayerVideoDisplayMode.fit;
    return PlayerPopoverHold(
      builder: (context, control) => FPopoverMenu(
        control: control,
        maxHeight: playerPopoverMenuMaxHeight(context),
      menuAnchor: .bottomRight,
      childAnchor: .topRight,
      menuBuilder: (context, controller, _) => [
        FItemGroup(
          children: [
            if (chapters.isNotEmpty)
              FItem(
                key: const ValueKey('player-more-chapters'),
                prefix: const Icon(FLucideIcons.listOrdered, size: 16),
                title: Text(l.chapters),
                onPress: !canSeek
                    ? null
                    : () {
                        controller.hide();
                        unawaited(
                          showPlayerChaptersDialog(
                            context,
                            chapters: chapters,
                            position: position,
                            onSelectChapter: onSelectChapter,
                            enabled: canSeek,
                          ),
                        );
                      },
              ),
            if (onDisplayModeChanged case final onMode?)
              FItem(
                key: const ValueKey('player-more-display-mode'),
                prefix: const Icon(FLucideIcons.maximize2, size: 16),
                title: Text(l.videoDisplayMode),
                subtitle: Text(displayMode.label(l)),
                onPress: !playbackEnabled
                    ? null
                    : () {
                        controller.hide();
                        unawaited(
                          showPlayerDisplayModeDialog(
                            context,
                            mode: displayMode,
                            onChanged: onMode,
                            enabled: playbackEnabled,
                          ),
                        );
                      },
              ),
            if (subtitleStyleAvailable)
              FItem(
                key: const ValueKey('player-subtitle-style'),
                prefix: const Icon(FLucideIcons.slidersHorizontal, size: 16),
                title: Text(l.subtitleStyle),
                onPress: () {
                  controller.hide();
                  unawaited(showSubtitleStyleDialog(context));
                },
              ),
            if (showShortcuts)
              FItem(
                key: const ValueKey('player-shortcuts'),
                prefix: const Icon(FLucideIcons.keyboard, size: 16),
                title: Text(l.playbackShortcuts),
                onPress: () {
                  controller.hide();
                  unawaited(showPlayerShortcutDialog(context));
                },
              ),
            if (onConfigureSkipRule case final configureSkip?)
              FItem(
                key: const ValueKey('player-more-skip-rule'),
                prefix: const Icon(FLucideIcons.skipForward, size: 16),
                title: Text(l.seriesSkipRuleTitle),
                onPress: !playbackEnabled
                    ? null
                    : () {
                        controller.hide();
                        configureSkip();
                      },
              ),
            if (onScreenshot case final screenshot?)
              FItem(
                key: const ValueKey('player-screenshot'),
                prefix: const Icon(FLucideIcons.camera, size: 16),
                title: Text(
                  !kIsWeb && defaultTargetPlatform == TargetPlatform.android
                      ? l.saveScreenshot
                      : l.copyScreenshot,
                ),
                onPress: () {
                  controller.hide();
                  unawaited(screenshot());
                },
              ),
          ],
        ),
      ],
      builder: (context, controller, _) => FButton.icon(
        key: const ValueKey('player-more-menu'),
        variant: .ghost,
        size: .sm,
        style: playerOverlayButtonStyleFor(style),
        semanticsLabel: l.moreControls,
        onPress: controller.toggle,
        child: Icon(
          FLucideIcons.ellipsis,
          size: 18,
          color: hasActiveDisplayMode
              ? context.theme.colors.primary
              : const Color(0xFFFFFFFF),
        ),
      ),
    ),
    );
  }
}

class _StudioDivider extends StatelessWidget {
  const _StudioDivider();

  @override
  Widget build(BuildContext context) => Container(
    width: 1,
    height: 16,
    margin: const EdgeInsets.symmetric(horizontal: 4),
    color: const Color(0x26FFFFFF),
  );
}

class PlayerSubtitleStyleButton extends StatelessWidget {
  const PlayerSubtitleStyleButton({
    this.style = PlayerControlStyle.classic,
    super.key,
  });

  final PlayerControlStyle style;

  @override
  Widget build(BuildContext context) => PlayerControlButton(
    key: const ValueKey('player-subtitle-style'),
    style: style,
    label: context.l10n.subtitleStyle,
    icon: FLucideIcons.slidersHorizontal,
    onPress: () => showSubtitleStyleDialog(context),
  );
}

bool get isPlayerShortcutsSupported =>
    defaultTargetPlatform == TargetPlatform.macOS ||
    defaultTargetPlatform == TargetPlatform.windows ||
    defaultTargetPlatform == TargetPlatform.linux;

class PlayerShortcutsButton extends StatelessWidget {
  const PlayerShortcutsButton({
    this.style = PlayerControlStyle.classic,
    super.key,
  });

  final PlayerControlStyle style;

  @override
  Widget build(BuildContext context) => PlayerControlButton(
    key: const ValueKey('player-shortcuts'),
    style: style,
    label: context.l10n.playbackShortcuts,
    icon: FLucideIcons.keyboard,
    onPress: () => showPlayerShortcutDialog(context),
  );
}

class PlayerControlButton extends StatelessWidget {
  const PlayerControlButton({
    required this.label,
    required this.icon,
    this.onPress,
    this.iconSize = 18,
    this.style = PlayerControlStyle.classic,
    super.key,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPress;
  final double iconSize;
  final PlayerControlStyle style;

  @override
  Widget build(BuildContext context) => FButton.icon(
    variant: .ghost,
    size: .sm,
    style: playerOverlayButtonStyleFor(style),
    semanticsLabel: label,
    onPress: onPress,
    child: Icon(
      icon,
      size: iconSize,
      color: onPress == null
          ? const Color(0x61FFFFFF)
          : const Color(0xFFFFFFFF),
    ),
  );
}

class PlayerEpisodeButton extends StatelessWidget {
  const PlayerEpisodeButton({
    required this.itemId,
    required this.switching,
    required this.onSelectEpisode,
    this.menu = false,
    this.iconSize = 18,
    this.style = PlayerControlStyle.classic,
    super.key,
  });

  final ValueListenable<String?> itemId;
  final ValueListenable<bool> switching;
  final Future<void> Function(MediaItem) onSelectEpisode;
  final bool menu;
  final double iconSize;
  final PlayerControlStyle style;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: itemId,
    builder: (context, currentId, _) => ValueListenableBuilder(
      valueListenable: switching,
      builder: (context, busy, _) => Consumer(
        builder: (context, ref, _) {
          final userId = ref.watch(libraryViewsProvider).value?.userId;
          final item = userId == null || currentId == null
              ? null
              : ref
                    .watch(
                      libraryItemProvider((userId: userId, itemId: currentId)),
                    )
                    .value;
          final seriesId = item?.seriesId;
          if (userId == null || seriesId == null || seriesId.isEmpty) {
            return const SizedBox.shrink();
          }
          final query = (
            userId: userId,
            seriesId: seriesId,
            seasonId: null as String?,
          );
          final episodes = ref.watch(seriesEpisodesProvider(query));
          if (menu) {
            return PlayerControlButton(
              key: const ValueKey('player-episodes-menu'),
              style: style,
              label: context.l10n.selectEpisode,
              onPress: busy
                  ? null
                  : () => unawaited(
                      showPlayerEpisodeDrawer(
                        context,
                        userId: userId,
                        seriesId: seriesId,
                        itemId: itemId,
                        switching: switching,
                        onSelect: onSelectEpisode,
                      ),
                    ),
              icon: FLucideIcons.listVideo,
            );
          }
          final next = nextPlayerEpisode(episodes.value ?? const [], currentId);
          return PlayerControlButton(
            key: const ValueKey('player-next-episode'),
            style: style,
            label: context.l10n.nextEpisode,
            onPress: busy || next == null
                ? null
                : () => unawaited(onSelectEpisode(next)),
            iconSize: iconSize,
            icon: FLucideIcons.skipForward,
          );
        },
      ),
    ),
  );
}
