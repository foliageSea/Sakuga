part of 'downloads_page.dart';

class _OfflineEpisodesSection extends StatefulWidget {
  const _OfflineEpisodesSection({
    required this.episodes,
    required this.nextItemId,
    required this.progressEntries,
    required this.pendingItemIds,
    required this.onPlay,
    required this.onDelete,
  });

  final List<DownloadRecord> episodes;
  final String nextItemId;
  final Map<String, SavedPlaybackProgress> progressEntries;
  final Set<String> pendingItemIds;
  final ValueChanged<DownloadRecord> onPlay;
  final ValueChanged<DownloadRecord> onDelete;

  @override
  State<_OfflineEpisodesSection> createState() =>
      _OfflineEpisodesSectionState();
}

class _OfflineEpisodesSectionState extends State<_OfflineEpisodesSection> {
  final _scroll = ScrollController();
  String? _revealed;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  double _itemWidth(BuildContext context) =>
      isMobileLayout(context) ? 200 : 300;

  double _itemGap(BuildContext context) => isMobileLayout(context) ? 10 : 16;

  void _revealNext() {
    final key = '${widget.episodes.length}:${widget.nextItemId}';
    if (_revealed == key) return;
    _revealed = key;
    final index = widget.episodes.indexWhere(
      (e) => e.itemId == widget.nextItemId,
    );
    if (index <= 0) return;
    final width = _itemWidth(context);
    final gap = _itemGap(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      final target = (index * (width + gap) - gap * 2).clamp(
        0.0,
        position.maxScrollExtent,
      );
      _scroll.jumpTo(target);
    });
  }

  void _page(int direction) {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final target =
        (position.pixels + direction * position.viewportDimension * 0.9).clamp(
          0.0,
          position.maxScrollExtent,
        );
    _scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 320),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final mobile = isMobileLayout(context);
    final width = _itemWidth(context);
    final gap = _itemGap(context);
    _revealNext();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: EdgeInsets.only(top: mobile ? 28 : 24, bottom: 12),
          child: Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      l.episodes,
                      style: theme.typography.body.lg.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      l.libraryEpisodeCount(widget.episodes.length),
                      style: theme.typography.body.sm.copyWith(
                        color: theme.colors.mutedForeground,
                      ),
                    ),
                  ],
                ),
              ),
              if (!mobile && widget.episodes.isNotEmpty) ...[
                FButton.icon(
                  variant: .ghost,
                  size: .sm,
                  semanticsLabel: l.back,
                  onPress: () => _page(-1),
                  child: const Icon(FLucideIcons.chevronLeft),
                ),
                const SizedBox(width: 2),
                FButton.icon(
                  variant: .ghost,
                  size: .sm,
                  semanticsLabel: l.nextEpisode,
                  onPress: () => _page(1),
                  child: const Icon(FLucideIcons.chevronRight),
                ),
              ],
            ],
          ),
        ),
        ScrollConfiguration(
          behavior: ScrollConfiguration.of(
            context,
          ).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
          child: SingleChildScrollView(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (index, ep) in widget.episodes.indexed) ...[
                  if (index > 0) SizedBox(width: gap),
                  SizedBox(
                    width: width,
                    child: _OfflineEpisodeCard(
                      record: ep,
                      isNext: ep.itemId == widget.nextItemId,
                      savedProgress: widget.progressEntries[ep.itemId],
                      hasPendingSync: widget.pendingItemIds.contains(ep.itemId),
                      onPlay: () => widget.onPlay(ep),
                      onDelete: () => widget.onDelete(ep),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _OfflineEpisodeCard extends ConsumerStatefulWidget {
  const _OfflineEpisodeCard({
    required this.record,
    required this.isNext,
    required this.savedProgress,
    required this.hasPendingSync,
    required this.onPlay,
    required this.onDelete,
  });

  final DownloadRecord record;
  final bool isNext;
  final SavedPlaybackProgress? savedProgress;
  final bool hasPendingSync;
  final VoidCallback onPlay;
  final VoidCallback onDelete;

  @override
  ConsumerState<_OfflineEpisodeCard> createState() =>
      _OfflineEpisodeCardState();
}

class _OfflineEpisodeCardState extends ConsumerState<_OfflineEpisodeCard> {
  bool _hovered = false;

  static String _clock(Duration duration) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(duration.inHours)}:${two(duration.inMinutes % 60)}:'
        '${two(duration.inSeconds % 60)}';
  }

  @override
  Widget build(BuildContext context) {
    final record = widget.record;
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    final radius = theme.style.borderRadius.md;
    final thumbnailPath = ref
        .watch(
          _recordThumbnailPathProvider((
            recordId: record.id,
            thumbnailFileName: record.thumbnailFileName,
          )),
        )
        .value;
    final posterPath = ref
        .watch(
          _recordPosterPathProvider((
            recordId: record.id,
            posterFileName: record.posterFileName,
          )),
        )
        .value;
    final cardImagePath = thumbnailPath ?? posterPath;
    final localTicks = widget.savedProgress?.positionTicks;
    final runtimeTicks = record.snapshot.runtimeTicks ?? 0;
    final runtime = record.snapshot.runtime;
    final progress = localTicks != null && runtimeTicks > 0
        ? (localTicks / runtimeTicks).clamp(0.0, 1.0)
        : null;
    final played = widget.savedProgress?.played ?? false;
    final epNum = record.snapshot.indexNumber;
    final title = epNum != null
        ? l.episodeTitle(epNum, record.snapshot.name)
        : record.snapshot.name;
    final muted = theme.typography.body.sm.copyWith(
      color: colors.mutedForeground,
    );
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final hoverDuration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 160);

    Widget posterFace(BuildContext context, Widget poster) => Stack(
      fit: StackFit.expand,
      children: [
        poster,
        AnimatedOpacity(
          opacity: _hovered ? 1 : 0,
          duration: hoverDuration,
          child: const Center(
            child: DecoratedBox(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Color(0x80000000),
              ),
              child: Padding(
                padding: EdgeInsets.all(10),
                child: Icon(
                  FLucideIcons.play,
                  size: 22,
                  color: Color(0xFFFFFFFF),
                ),
              ),
            ),
          ),
        ),
        if (runtime != null && runtime > Duration.zero)
          Positioned(
            top: 8,
            right: 8,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0x99000000),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Text(
                  _clock(runtime),
                  style: theme.typography.body.xs.copyWith(
                    color: const Color(0xFFFFFFFF),
                  ),
                ),
              ),
            ),
          ),
        if (played)
          Positioned(
            top: 8,
            left: 8,
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Color(0x99000000),
              ),
              child: const Icon(
                FLucideIcons.check,
                size: 14,
                color: Color(0xFFFFFFFF),
              ),
            ),
          ),
        Positioned(
          left: 6,
          right: 6,
          bottom: progress != null && progress > 0 ? 10 : 6,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (widget.hasPendingSync) ...[
                Container(
                  padding: const EdgeInsets.all(5),
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Color(0x99000000),
                  ),
                  child: const Icon(
                    FLucideIcons.cloudUpload,
                    size: 13,
                    color: Color(0xFFFFFFFF),
                  ),
                ),
                const SizedBox(width: 6),
              ],
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.onDelete,
                child: Semantics(
                  button: true,
                  label: l.delete,
                  child: Container(
                    padding: const EdgeInsets.all(6),
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      color: Color(0x99000000),
                    ),
                    child: Icon(
                      FLucideIcons.trash2,
                      size: 14,
                      color: colors.destructive,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        if (progress != null && progress > 0)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: MediaProgressBar(value: progress),
          ),
        if (widget.isNext)
          IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                border: Border.all(color: colors.primary, width: 2),
                borderRadius: radius,
              ),
            ),
          ),
      ],
    );

    final thumbnail = AspectRatio(
      aspectRatio: 16 / 9,
      child: PosterHoverFrame(
        effect: PosterHoverEffect.none,
        borderRadius: radius,
        faceBuilder: posterFace,
        child: OfflinePosterImage(
          filePath: cardImagePath,
          borderRadius: BorderRadius.zero,
        ),
      ),
    );

    return Semantics(
      button: true,
      label: title,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onPlay,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              thumbnail,
              const SizedBox(height: 10),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.typography.body.md.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${downloadQualityLabel(context, record.quality)} · ${formatByteSize(record.totalBytes)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: muted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
