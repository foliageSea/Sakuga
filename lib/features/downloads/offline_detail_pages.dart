part of 'downloads_page.dart';

/// Completely offline-capable detail page for a downloaded movie or standalone
/// video item.
class OfflineMovieDetailPage extends ConsumerWidget {
  const OfflineMovieDetailPage({required this.itemId, super.key});

  final String itemId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (itemId.isNotEmpty) {
      ref.listen(
        immersiveScrolledProvider('/downloads/item/$itemId'),
        (_, _) {},
      );
    }
    final l = context.l10n;
    final colors = context.theme.colors;
    final dlState = ref.watch(downloadManagerProvider);
    final record = dlState.completedRecords
        .where((r) => r.itemId == itemId)
        .firstOrNull;

    if (record == null) {
      return PageContent(
        fill: true,
        children: [Expanded(child: EmptyNotice(l.emptyDownloads))],
      );
    }

    final posterPath = ref
        .watch(
          _recordPosterPathProvider((
            recordId: record.id,
            posterFileName: record.posterFileName,
          )),
        )
        .value;
    final backdropPath = ref
        .watch(
          _recordBackdropPathProvider((
            recordId: record.id,
            backdropFileName: record.backdropFileName,
          )),
        )
        .value;
    final localTicks = ref
        .watch(
          localPlaybackProgressTicksProvider((
            serverId: record.serverId,
            userId: record.userId,
            itemId: record.itemId,
          )),
        )
        .value;
    final hasResume = localTicks != null && localTicks > 0;
    final movieItem = record.snapshot.toMediaItem(
      playbackPosition: hasResume
          ? Duration(microseconds: localTicks ~/ 10)
          : null,
    );
    final metaText =
        '${downloadQualityLabel(context, record.quality)} · ${formatByteSize(record.totalBytes)}';

    final actionRow = Row(
      children: [
        Expanded(
          child: FButton(
            builder: responsiveButtonContent,
            prefix: const Icon(FLucideIcons.play),
            onPress: () => context.push(playerLocation(record.itemId)),
            child: Text(
              hasResume ? l.continueWatching : l.playPlayback,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        const SizedBox(width: 8),
        FButton.icon(
          variant: .outline,
          semanticsLabel: l.delete,
          onPress: () async {
            final confirmed = await _confirmDeleteDownloads(
              context,
              body: l.downloadDeleteItemConfirmBody(
                record.snapshot.name,
                formatByteSize(record.totalBytes),
              ),
            );
            if (!confirmed || !context.mounted) return;
            await ref
                .read(downloadManagerProvider.notifier)
                .deleteRecords([record.id]);
            if (context.mounted && context.canPop()) {
              context.pop();
            }
          },
          child: Icon(FLucideIcons.trash2, color: colors.destructive),
        ),
      ],
    );

    final inset = ImmersiveScope.insetOf(context);
    return PageScrollView(
      scrollbars: false,
      flushTop: inset != null,
      maxWidth: inset == null ? 1440 : double.infinity,
      animate: false,
      slivers: [
        SliverToBoxAdapter(
          child: _OfflineSeriesHero(
            seriesItem: movieItem,
            posterPath: posterPath,
            backdropPath: backdropPath,
            heroTag: _offlineItemHeroTag(record.itemId),
            metaText: metaText,
            playButton: actionRow,
          ),
        ),
      ],
    );
  }
}

/// Completely offline-capable detail page for a downloaded series.
class OfflineSeriesDetailPage extends ConsumerWidget {
  const OfflineSeriesDetailPage({required this.seriesId, super.key});

  final String seriesId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (seriesId.isNotEmpty) {
      ref.listen(
        immersiveScrolledProvider('/downloads/series/$seriesId'),
        (_, _) {},
      );
    }
    final l = context.l10n;
    final dlState = ref.watch(downloadManagerProvider);
    final syncState = ref.watch(offlineProgressSyncProvider);

    final episodes = dlState.completedRecords
        .where(
          (r) =>
              (r.seriesId ?? r.snapshot.seriesId) == seriesId,
        )
        .toList()
      ..sort((a, b) {
        final sA = a.snapshot.parentIndexNumber ?? 0;
        final sB = b.snapshot.parentIndexNumber ?? 0;
        if (sA != sB) return sA.compareTo(sB);
        return (a.snapshot.indexNumber ?? 0)
            .compareTo(b.snapshot.indexNumber ?? 0);
      });

    if (episodes.isEmpty) {
      return PageContent(
        fill: true,
        children: [Expanded(child: EmptyNotice(l.emptyDownloads))],
      );
    }

    final first = episodes.first;
    final posterRecord = episodes.firstWhere(
      (e) => e.posterFileName != null && e.posterFileName!.isNotEmpty,
      orElse: () => first,
    );
    final backdropRecord = episodes.firstWhere(
      (e) => e.backdropFileName != null && e.backdropFileName!.isNotEmpty,
      orElse: () => first,
    );
    final seriesName = first.snapshot.seriesName ?? first.snapshot.name;
    final totalBytes = episodes.fold(0, (s, e) => s + e.totalBytes);
    final posterPath = ref
        .watch(
          _recordPosterPathProvider((
            recordId: posterRecord.id,
            posterFileName: posterRecord.posterFileName,
          )),
        )
        .value;
    final backdropPath = ref
        .watch(
          _recordBackdropPathProvider((
            recordId: backdropRecord.id,
            backdropFileName: backdropRecord.backdropFileName,
          )),
        )
        .value;
    final progressEntries =
        ref
            .watch(
              localPlaybackProgressEntriesProvider((
                serverId: first.serverId,
                userId: first.userId,
              )),
            )
            .value ??
        const {};
    final next = resolveNextEpisode([
      for (final ep in episodes)
        ep.snapshot.toMediaItem(
          playbackPosition: switch (progressEntries[ep.itemId]?.positionTicks) {
            final ticks? when ticks > 0 => Duration(microseconds: ticks ~/ 10),
            _ => null,
          },
          played: progressEntries[ep.itemId]?.played ?? false,
          lastPlayedAt: progressEntries[ep.itemId]?.lastPlayedAt,
        ),
    ]);
    final primaryEpisode = next?.episode ?? first.snapshot.toMediaItem();
    final primaryNumber = primaryEpisode.indexNumber;
    final primaryLabel = primaryNumber == null
        ? l.playPlayback
        : (next?.resume ?? false)
        ? l.resumeEpisodeNumber(primaryNumber)
        : l.playEpisodeNumber(primaryNumber);

    final metaText =
        '${l.downloadCachedCount(episodes.length)} · ${formatByteSize(totalBytes)}';
    final seriesItem = MediaItem(
      id: seriesId,
      name: seriesName,
      type: MediaType.series,
      productionYear: first.snapshot.productionYear,
      communityRating: first.snapshot.communityRating,
      officialRating: first.snapshot.officialRating,
      genres: first.snapshot.genres,
      overview: first.snapshot.overview,
    );
    final playButton = FButton(
      builder: responsiveButtonContent,
      prefix: const Icon(FLucideIcons.play),
      onPress: () => context.push(playerLocation(primaryEpisode.id)),
      child: Text(
        primaryLabel,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );

    final inset = ImmersiveScope.insetOf(context);
    return PageScrollView(
      scrollbars: false,
      flushTop: inset != null,
      maxWidth: inset == null ? 1440 : double.infinity,
      animate: false,
      slivers: [
        SliverToBoxAdapter(
          child: _OfflineSeriesHero(
            seriesItem: seriesItem,
            posterPath: posterPath,
            backdropPath: backdropPath,
            heroTag: _offlineSeriesHeroTag(seriesId),
            metaText: metaText,
            playButton: playButton,
          ),
        ),
        SliverToBoxAdapter(
          child: _OfflineEpisodesSection(
            episodes: episodes,
            nextItemId: primaryEpisode.id,
            progressEntries: progressEntries,
            pendingItemIds: syncState.pendingItemIds,
            onPlay: (ep) => context.push(playerLocation(ep.itemId)),
            onDelete: (ep) async {
              final epNum = ep.snapshot.indexNumber;
              final title = epNum != null
                  ? l.episodeTitle(epNum, ep.snapshot.name)
                  : ep.snapshot.name;
              final confirmed = await _confirmDeleteDownloads(
                context,
                body: l.downloadDeleteItemConfirmBody(
                  title,
                  formatByteSize(ep.totalBytes),
                ),
              );
              if (!confirmed || !context.mounted) return;
              await ref
                  .read(downloadManagerProvider.notifier)
                  .deleteRecords([ep.id]);
            },
          ),
        ),
      ],
    );
  }
}

class _OfflineSeriesHero extends StatelessWidget {
  const _OfflineSeriesHero({
    required this.seriesItem,
    required this.posterPath,
    required this.backdropPath,
    required this.metaText,
    required this.playButton,
    this.heroTag,
  });

  final MediaItem seriesItem;
  final String? posterPath;
  final String? backdropPath;
  final String metaText;
  final Widget playButton;
  final Object? heroTag;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final colors = theme.colors;
    final mobile = isMobileLayout(context);
    final inset = ImmersiveScope.insetOf(context);
    final pageInset = pagePadding(context);
    final artHeight = headerArtworkHeight(context);
    final radius = theme.style.borderRadius.md;
    final overview = seriesItem.overview?.trim() ?? '';

    Widget heroBackdrop() {
      if (backdropPath != null && backdropPath!.isNotEmpty) {
        return OfflinePosterImage(
          filePath: backdropPath,
          borderRadius: BorderRadius.zero,
        );
      }
      if (posterPath == null) return const SizedBox.shrink();
      return ClipRect(
        child: ImageFiltered(
          imageFilter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
          child: Opacity(
            opacity: colors.brightness == Brightness.dark ? 0.55 : 0.32,
            child: OfflinePosterImage(
              filePath: posterPath,
              borderRadius: BorderRadius.zero,
            ),
          ),
        ),
      );
    }

    final posterImage = OfflinePosterImage(
      filePath: posterPath,
      borderRadius: heroTag == null ? radius : BorderRadius.zero,
    );
    final poster = AspectRatio(
      aspectRatio: 2 / 3,
      child: heroTag == null
          ? posterImage
          : PosterHero(
              tag: heroTag!,
              borderRadius: radius,
              child: posterImage,
            ),
    );

    if (mobile) {
      const posterBottom = 88.0;
      final posterWidth = ((artHeight - posterBottom - 96) * 2 / 3).clamp(
        36.0,
        80.0,
      );
      final topBleed = inset == null ? pageInset : 0.0;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: artHeight - topBleed,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  top: -topBleed,
                  left: -pageInset,
                  right: -pageInset,
                  bottom: 0,
                  child: BannerBottomFade(child: heroBackdrop()),
                ),
                if (inset != null)
                  BannerChromeScrim(inset: inset, horizontalBleed: pageInset),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: posterBottom,
                  child: Center(
                    child: SizedBox(width: posterWidth, child: poster),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: MediaTitleArt(
                    item: seriesItem,
                    onDark: false,
                    center: true,
                    keyPrefix: 'offline-detail',
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          MediaMetaRow(item: seriesItem, center: true),
          const SizedBox(height: 4),
          Text(
            metaText,
            textAlign: TextAlign.center,
            style: theme.typography.body.sm.copyWith(
              color: colors.mutedForeground,
            ),
          ),
          const SizedBox(height: 18),
          playButton,
          if (overview.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              overview,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.typography.body.sm.copyWith(
                color: colors.foreground,
                height: 1.6,
              ),
            ),
          ],
        ],
      );
    }

    final bleed = inset == null ? 0.0 : pageInset;
    final background = Stack(
      fit: StackFit.expand,
      children: [
        heroBackdrop(),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [Color(0x99000000), Color(0x00000000)],
              stops: [0, 0.6],
            ),
          ),
        ),
        if (inset != null) BannerChromeScrim(inset: inset),
      ],
    );

    return ClipRRect(
      borderRadius: theme.style.borderRadius.lg,
      clipBehavior: inset == null ? Clip.antiAlias : Clip.none,
      child: SizedBox(
        height: artHeight,
        child: Stack(
          clipBehavior: Clip.none,
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              left: -bleed,
              right: -bleed,
              child: BannerBottomFade(child: background),
            ),
            Positioned(
              left: 32,
              right: 32,
              bottom: 28,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  SizedBox(width: 150, child: poster),
                  const SizedBox(width: 28),
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final title = MediaTitleArt(
                          item: seriesItem,
                          onDark: true,
                          keyPrefix: 'offline-detail',
                        );
                        final details = [
                          MediaMetaRow(item: seriesItem, wideBanner: true),
                          const SizedBox(height: 6),
                          Text(
                            metaText,
                            style: theme.typography.body.sm.copyWith(
                              color: colors.brightness == Brightness.dark
                                  ? const Color(0xCCFFFFFF)
                                  : colors.mutedForeground,
                            ),
                          ),
                          if (overview.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            Text(
                              overview,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: theme.typography.body.sm.copyWith(
                                color: colors.brightness == Brightness.dark
                                    ? const Color(0xE6FFFFFF)
                                    : colors.foreground,
                                height: 1.6,
                              ),
                            ),
                          ],
                        ];
                        if (constraints.maxWidth < 720) {
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              title,
                              const SizedBox(height: 12),
                              ...details,
                              const SizedBox(height: 20),
                              ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxWidth: 360,
                                ),
                                child: playButton,
                              ),
                            ],
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            SizedBox(
                              width: 320,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Align(
                                    alignment: Alignment.bottomLeft,
                                    child: title,
                                  ),
                                  const SizedBox(height: 20),
                                  playButton,
                                ],
                              ),
                            ),
                            const SizedBox(width: 40),
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: details,
                              ),
                            ),
                          ],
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
    );
  }
}
