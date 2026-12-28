part of 'detail_page.dart';

class _Seasons extends ConsumerWidget {
  const _Seasons({required this.userId, required this.series});
  final String userId;
  final MediaItem series;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = (userId: userId, seriesId: series.id);
    final seasons = ref.watch(seriesSeasonsProvider(query));
    final heading = SliverToBoxAdapter(
      child: Padding(
        padding: const EdgeInsets.only(top: 24, bottom: 12),
        child: _SectionTitle(context.l10n.seasons),
      ),
    );
    return seasons.when(
      data: (values) {
        if (values.isEmpty) {
          return _Episodes(userId: userId, seriesId: series.id);
        }
        if (isMobileLayout(context) && values.length > 1) {
          return _SeasonTabsEpisodes(
            userId: userId,
            series: series,
            seasons: values,
          );
        }
        return SliverMainAxisGroup(
          slivers: [
            heading,
            SliverToBoxAdapter(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  const gap = 16.0;
                  // Phones fill the row evenly instead of leaving a ragged gap.
                  final mobile = isMobileLayout(context);
                  final columns = ((constraints.maxWidth + gap) / (128 + gap))
                      .floor()
                      .clamp(2, 4);
                  final width = mobile
                      ? (constraints.maxWidth - gap * (columns - 1)) / columns
                      : 168.0;
                  return Wrap(
                    spacing: gap,
                    runSpacing: 20,
                    children: [
                      for (final season in values)
                        SizedBox(
                          width: width,
                          child: _SeasonCard(season: season, series: series),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        );
      },
      loading: () => SliverMainAxisGroup(
        slivers: [
          heading,
          const SliverToBoxAdapter(child: LoadingNotice()),
        ],
      ),
      error: (error, _) => SliverMainAxisGroup(
        slivers: [
          heading,
          SliverToBoxAdapter(
            child: ErrorNotice(
              error,
              onRetry: () => ref.invalidate(seriesSeasonsProvider(query)),
            ),
          ),
        ],
      ),
    );
  }
}

/// Phone layout for multi-season series: season tabs switch the episodes
/// listed in place instead of opening a separate season page.
class _SeasonTabsEpisodes extends StatefulWidget {
  const _SeasonTabsEpisodes({
    required this.userId,
    required this.series,
    required this.seasons,
  });

  final String userId;
  final MediaItem series;
  final List<MediaItem> seasons;

  @override
  State<_SeasonTabsEpisodes> createState() => _SeasonTabsEpisodesState();
}

class _SeasonTabsEpisodesState extends State<_SeasonTabsEpisodes> {
  String? _selected;

  /// The first regular season, so specials are not the default.
  String get _seasonId {
    final selected = _selected;
    if (selected != null && widget.seasons.any((s) => s.id == selected)) {
      return selected;
    }
    return widget.seasons
        .firstWhere(
          (season) => season.indexNumber != 0,
          orElse: () => widget.seasons.first,
        )
        .id;
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final seasonId = _seasonId;
    final tabs = Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (final season in widget.seasons)
              GestureDetector(
                key: ValueKey('detail-season-tab-${season.id}'),
                behavior: HitTestBehavior.opaque,
                onTap: () => setState(() => _selected = season.id),
                child: Semantics(
                  button: true,
                  selected: season.id == seasonId,
                  child: Padding(
                    padding: const EdgeInsets.only(
                      right: 22,
                      top: 4,
                      bottom: 4,
                    ),
                    child: Text(
                      detailItemTitle(context, season),
                      style: theme.typography.body.md.copyWith(
                        fontWeight: season.id == seasonId
                            ? FontWeight.w600
                            : FontWeight.w400,
                        color: season.id == seasonId
                            ? theme.colors.foreground
                            : theme.colors.mutedForeground,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    return _Episodes(
      key: ValueKey('detail-season-episodes-$seasonId'),
      userId: widget.userId,
      seriesId: widget.series.id,
      seasonId: seasonId,
      tabs: tabs,
    );
  }
}

class _SeasonCard extends StatelessWidget {
  const _SeasonCard({required this.season, required this.series});
  final MediaItem season;
  final MediaItem series;

  @override
  Widget build(BuildContext context) {
    final label = detailItemTitle(context, season);
    final preview = MediaItem(
      id: season.id,
      name: label,
      type: MediaType.season,
      poster: season.poster ?? series.poster,
      backdrop: season.backdrop ?? series.backdrop,
      logo: season.logo,
      seriesId: season.seriesId ?? series.id,
      seriesName: season.seriesName ?? series.name,
      indexNumber: season.indexNumber,
      childCount: season.childCount,
      recursiveItemCount: season.recursiveItemCount,
      productionYear: season.productionYear,
      communityRating: season.communityRating,
      officialRating: season.officialRating,
      genres: season.genres,
      overview: season.overview,
      runtime: season.runtime,
    );
    final count = season.childCount ?? season.recursiveItemCount;
    final metadata = [
      if (season.productionYear != null) '${season.productionYear}',
      if (count != null) context.l10n.libraryEpisodeCount(count),
    ].join(' · ');
    return MediaPreviewCard(
      key: ValueKey('detail-season-${season.id}'),
      aspectRatio: 2 / 3,
      item: preview,
      subtitle: metadata.isNotEmpty ? metadata : null,
      overview: '',
      tiltOnHover: true,
      heroTag: posterHeroTag(season.id),
      onTap: () => context.push(
        '/library/${season.id}',
        extra: DetailRouteExtra(
          item: preview,
          posterUrl: preview.poster?.url(),
          seriesId: series.id,
        ),
      ),
    );
  }
}

class _Episodes extends ConsumerStatefulWidget {
  const _Episodes({
    required this.userId,
    required this.seriesId,
    this.seasonId,
    this.tabs,
    super.key,
  });
  final String userId;
  final String seriesId;
  final String? seasonId;

  /// Season switcher shown between the heading and the episodes on phones.
  final Widget? tabs;

  @override
  ConsumerState<_Episodes> createState() => _EpisodesState();
}

class _EpisodesState extends ConsumerState<_Episodes> {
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

  /// Brings the next episode into view once per episode list.
  void _revealNext(List<MediaItem> episodes, String? nextId) {
    final key = '${widget.seasonId}:${episodes.length}:$nextId';
    if (nextId == null || _revealed == key) return;
    _revealed = key;
    final index = episodes.indexWhere((e) => e.id == nextId);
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
    final query = (
      userId: widget.userId,
      seriesId: widget.seriesId,
      seasonId: widget.seasonId,
    );
    final episodes = ref.watch(seriesEpisodesProvider(query));
    final mobile = isMobileLayout(context);
    final values = episodes.value;
    final hasEpisodes = values != null && values.isNotEmpty;
    final count = values == null
        ? null
        : Text(
            l.libraryEpisodeCount(values.length),
            style: theme.typography.body.sm.copyWith(
              color: theme.colors.mutedForeground,
            ),
          );
    final server = ref.watch(activeServerProvider);
    final client =
        ref.watch(libraryViewsProvider).value?.client ??
        (server == null ? null : ref.watch(mediaServerClientProvider(server)));
    final header = Padding(
      padding: EdgeInsets.only(top: mobile ? 28 : 24, bottom: 12),
      child: Row(
        children: [
          Expanded(
            child: Wrap(
              spacing: 12,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [_SectionTitle(l.episodes), ?count],
            ),
          ),
          if (supportsOfflineDownloadFor(server) && hasEpisodes && server != null)
            FButton(
              key: const ValueKey('detail-episodes-batch-download'),
              variant: .ghost,
              size: .sm,
              mainAxisSize: MainAxisSize.min,
              prefix: const Icon(FLucideIcons.download, size: 15),
              onPress: () => showDownloadConfigSheet(
                context: context,
                server: server,
                userId: widget.userId,
                title: values.first.seriesName ?? l.episodes,
                items: values,
                seriesId: widget.seriesId,
                seasonId: widget.seasonId,
              ),
              child: Text(l.downloadBatch),
            ),
          if (!mobile && hasEpisodes) ...[
            FButton.icon(
              key: const ValueKey('detail-episodes-prev'),
              variant: .ghost,
              size: .sm,
              semanticsLabel: l.back,
              onPress: () => _page(-1),
              child: const Icon(FLucideIcons.chevronLeft),
            ),
            const SizedBox(width: 2),
            FButton.icon(
              key: const ValueKey('detail-episodes-next'),
              variant: .ghost,
              size: .sm,
              semanticsLabel: l.nextEpisode,
              onPress: () => _page(1),
              child: const Icon(FLucideIcons.chevronRight),
            ),
          ],
        ],
      ),
    );
    final Widget body = episodes.when(
      data: (values) {
        if (values.isEmpty) {
          return EmptyNotice(l.noItems);
        }
        final nextId = resolveNextEpisode(values)?.episode.id;
        _revealNext(values, nextId);
        final width = _itemWidth(context);
        final gap = _itemGap(context);
        return ScrollConfiguration(
          behavior: ScrollConfiguration.of(context)
              .copyWith(dragDevices: PointerDeviceKind.values.toSet()),
          child: SingleChildScrollView(
            key: const ValueKey('detail-episodes-row'),
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final (index, episode) in values.indexed) ...[
                  if (index > 0) SizedBox(width: gap),
                  SizedBox(
                    width: width,
                    child: _EpisodeCard(
                      item: episode,
                      next: episode.id == nextId,
                      client: client,
                      server: server,
                      userId: widget.userId,
                      seriesId: widget.seriesId,
                      seasonId: widget.seasonId,
                      episodes: values,
                      episodeIndex: index,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
      loading: () => const LoadingNotice(),
      error: (error, _) => ErrorNotice(
        error,
        onRetry: () => ref.invalidate(seriesEpisodesProvider(query)),
      ),
    );
    return SliverMainAxisGroup(
      slivers: [
        SliverToBoxAdapter(child: header),
        if (widget.tabs case final tabs?) SliverToBoxAdapter(child: tabs),
        SliverToBoxAdapter(child: body),
      ],
    );
  }
}

class _EpisodeCard extends ConsumerWidget {
  const _EpisodeCard({
    required this.item,
    this.next = false,
    this.client,
    this.server,
    this.userId,
    this.seriesId,
    this.seasonId,
    this.episodes = const [],
    this.episodeIndex = 0,
  });

  final MediaItem item;
  final bool next;
  final MediaServerClient? client;
  final ServerProfile? server;
  final String? userId;
  final String? seriesId;
  final String? seasonId;
  final List<MediaItem> episodes;
  final int episodeIndex;

  Future<void> _showContextMenu(BuildContext context, WidgetRef ref) async {
    final activeClient = client;
    final activeUserId = userId;
    if (activeClient == null || activeUserId == null) return;
    final l = context.l10n;
    final upToHere = episodes
        .take(episodeIndex + 1)
        .where((e) => !e.played)
        .toList();
    final title = item.indexNumber == null
        ? item.name
        : l.episodeTitle(item.indexNumber!, item.name);

    final action = await showFSheet<String>(
      context: context,
      side: .btt,
      useRootNavigator: true,
      builder: (sheetContext) => DecoratedBox(
        decoration: BoxDecoration(
          color: sheetContext.theme.colors.background,
          border: Border(
            top: BorderSide(color: sheetContext.theme.colors.border),
          ),
        ),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: sheetContext.theme.typography.body.md.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 12),
                FItemGroup(
                  children: [
                    FItem(
                      key: ValueKey('episode-menu-toggle-${item.id}'),
                      prefix: Icon(
                        item.played ? FLucideIcons.undo2 : FLucideIcons.check,
                      ),
                      title: Text(
                        item.played ? l.markAsUnplayed : l.markAsPlayed,
                      ),
                      onPress: () => Navigator.of(sheetContext).pop('toggle'),
                    ),
                    if (upToHere.isNotEmpty)
                      FItem(
                        key: ValueKey('episode-menu-up-to-here-${item.id}'),
                        prefix: const Icon(FLucideIcons.listChecks),
                        title: Text(l.markUpToHerePlayed),
                        onPress: () =>
                            Navigator.of(sheetContext).pop('up_to_here'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!context.mounted || action == null) return;
    if (action == 'toggle') {
      try {
        await setMediaItemsPlayed(
          ref: ref,
          client: activeClient,
          userId: activeUserId,
          itemIds: [item.id],
          played: !item.played,
        );
      } catch (error) {
        if (context.mounted) {
          showAppToast(
          context,
          failureMessage(context, error),
          type: AppToastType.error,
        );
        }
      }
      return;
    }
    if (action == 'up_to_here' && upToHere.isNotEmpty) {
      final confirmed = await showPlayedConfirmDialog(
        context,
        title: l.markUpToHerePlayed,
        message: l.markUpToHerePlayedConfirm(upToHere.length),
        confirmLabel: l.markAsPlayed,
      );
      if (confirmed != true || !context.mounted) return;
      try {
        await setMediaItemsPlayed(
          ref: ref,
          client: activeClient,
          userId: activeUserId,
          itemIds: [for (final ep in upToHere) ep.id],
          played: true,
        );
      } catch (error) {
        if (context.mounted) {
          showAppToast(
          context,
          failureMessage(context, error),
          type: AppToastType.error,
        );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final number = item.indexNumber;
    final activeClient = client;
    final activeUserId = userId;
    return MediaPreviewCard(
      key: ValueKey('detail-episode-${item.id}'),
      item: item,
      title: number == null
          ? item.name
          : context.l10n.episodeTitle(number, item.name),
      playOnTap: true,
      highlighted: next,
      posterActionTrailing: true,
      topLeftActionBuilder: activeClient != null && activeUserId != null
          ? (context, hovered) => EpisodePlayedBadge(
              key: ValueKey('detail-episode-played-toggle-${item.id}'),
              client: activeClient,
              userId: activeUserId,
              item: item,
              cardHovered: hovered,
              playedKey: ValueKey('detail-episode-played-${item.id}'),
            )
          : null,
      onContextMenu: activeClient != null && activeUserId != null
          ? (_) => _showContextMenu(context, ref)
          : null,
      posterAction:
          supportsOfflineDownloadFor(server) && server != null && userId != null
          ? EpisodeDownloadBadge(
              server: server!,
              userId: userId!,
              item: item,
              seriesId: seriesId,
              seasonId: seasonId,
            )
          : null,
      titleKey: ValueKey('detail-episode-title-${item.id}'),
      overviewKey: ValueKey('detail-episode-overview-${item.id}'),
      durationKey: ValueKey('detail-episode-duration-${item.id}'),
      playedKey: ValueKey('detail-episode-played-${item.id}'),
      highlightKey: ValueKey('detail-episode-next-${item.id}'),
      onTap: () => context.push(playerLocation(item.id)),
    );
  }
}

