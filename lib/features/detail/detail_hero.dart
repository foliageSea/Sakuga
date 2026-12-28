part of 'detail_page.dart';

class _Hero extends StatelessWidget {
  const _Hero({
    required this.client,
    required this.item,
    this.posterUrl,
    this.fallbackItem,
    this.userId,
    this.seriesId,
    this.seasonId,
    this.pending = false,
  });

  final MediaServerClient client;
  final MediaItem item;
  final String? posterUrl;
  final MediaItem? fallbackItem;

  /// The only season of a series, whose episodes drive the play action.
  final String? seasonId;

  /// Account used to resolve the primary play action of series and seasons.
  final String? userId;

  /// Parent series of a season, needed to load its episodes for playback.
  final String? seriesId;

  /// Whether [item] is the tapped card's preview while full metadata loads.
  /// Phone artwork waits for the real backdrop instead of swapping images.
  final bool pending;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final mobile = isMobileLayout(context);
    final seriesDetail = item.isSeries || item.type == MediaType.season;
    final poster = AspectRatio(
      aspectRatio: 2 / 3,
      child: PosterHero(
        tag: posterHeroTag(item.id),
        borderRadius: theme.style.borderRadius.md,
        child: MediaImage(
          url: posterUrl ?? (item.poster ?? fallbackItem?.poster)?.url(),
          headers: (item.poster ?? fallbackItem?.poster)?.headers ?? const {},
        ),
      ),
    );
    final backdropImage =
        item.backdrop ??
        fallbackItem?.backdrop ??
        item.poster ??
        fallbackItem?.poster;
    final backdrop = MediaImage(
      key: const ValueKey('detail-desktop-art'),
      url: backdropImage?.url(width: 1920),
      headers: backdropImage?.headers ?? const {},
    );
    final playButton = seriesDetail
        ? _PlayButton(
            userId: userId,
            seriesId: item.isSeries
                ? item.id
                : seriesId ?? item.seriesId ?? fallbackItem?.seriesId,
            seasonId: item.isSeries ? seasonId : item.id,
          )
        : item.type == MediaType.movie
        ? FButton(
            key: const ValueKey('detail-play'),
            builder: responsiveButtonContent,
            size: .lg,
            prefix: const Icon(FLucideIcons.play),
            onPress: pending
                ? null
                : () => context.push(playerLocation(item.id)),
            child: Text(
              !item.played &&
                      (item.playbackPosition ?? Duration.zero) > Duration.zero
                  ? context.l10n.continueWatching
                  : context.l10n.playPlayback,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          )
        : null;
    final overview = item.overview?.trim() ?? '';
    final inset = ImmersiveScope.insetOf(context);
    final pageInset = pagePadding(context);
    final artHeight = headerArtworkHeight(context);
    if (mobile) {
      // Keep the backdrop independent of the 2:3 poster flight. The poster
      // has a stable slot above the title, even while metadata is loading.
      const posterBottom = 88.0; // The 80 px title slot and an 8 px gap.
      final posterWidth = ((artHeight - posterBottom - 96) * 2 / 3).clamp(
        36.0,
        80.0,
      );
      final topBleed = inset == null ? pageInset : 0.0;
      final mobileArt =
          item.backdrop ??
          fallbackItem?.backdrop ??
          (pending ? null : item.poster ?? fallbackItem?.poster);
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
                  child: BannerBottomFade(
                    child: mobileArt == null
                        ? const SizedBox.shrink()
                        : MediaImage(
                            key: const ValueKey('detail-mobile-art'),
                            url: mobileArt.url(width: 1280),
                            headers: mobileArt.headers,
                          ),
                  ),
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
                    item: item,
                    fallbackItem: fallbackItem,
                    onDark: false,
                    center: true,
                    pending: pending,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          MediaMetaRow(item: item, center: true),
          if (playButton != null) ...[
            const SizedBox(height: 18),
            if ((!pending &&
                    userId != null &&
                    (item.type == MediaType.movie || seriesDetail)) ||
                (supportsOfflineDownloadFor(client.server) &&
                    !pending &&
                    userId != null) ||
                (isDlnaCastSupported &&
                    !pending &&
                    userId != null &&
                    (item.type == MediaType.movie || seriesDetail)) ||
                (!pending &&
                    client.server.type.supportsDirectoryMetadata &&
                    (item.type == MediaType.movie || seriesDetail)))
              Row(
                children: [
                  Expanded(child: playButton),
                  if (isDlnaCastSupported &&
                      !pending &&
                      userId != null &&
                      (item.type == MediaType.movie || seriesDetail)) ...[
                    const SizedBox(width: 8),
                    _DetailCastButton(
                      userId: userId!,
                      item: item,
                      seriesId: item.isSeries
                          ? item.id
                          : seriesId ?? item.seriesId ?? fallbackItem?.seriesId,
                      seasonId: item.isSeries ? seasonId : item.id,
                    ),
                  ],
                  if (!pending &&
                      userId != null &&
                      (item.type == MediaType.movie || seriesDetail)) ...[
                    const SizedBox(width: 8),
                    _DetailPlayedButton(
                      client: client,
                      userId: userId!,
                      item: item,
                      seriesId: item.isSeries
                          ? item.id
                          : seriesId ?? item.seriesId ?? fallbackItem?.seriesId,
                      seasonId: item.isSeries ? seasonId : item.id,
                      displayName: detailItemTitle(context, item),
                    ),
                  ],
                  if (supportsOfflineDownloadFor(client.server) &&
                      !pending &&
                      userId != null) ...[
                    const SizedBox(width: 8),
                    if (item.type == MediaType.movie)
                      _MovieDownloadButton(
                        server: client.server,
                        userId: userId!,
                        item: item,
                      )
                    else if (seriesDetail)
                      _SeriesDownloadButton(
                        server: client.server,
                        userId: userId!,
                        seriesId: item.isSeries
                            ? item.id
                            : seriesId ??
                                item.seriesId ??
                                fallbackItem?.seriesId,
                        seasonId: item.isSeries ? seasonId : item.id,
                        title: detailItemTitle(context, item),
                      ),
                  ],
                  if (!pending &&
                      client.server.type.supportsDirectoryMetadata &&
                      (item.type == MediaType.movie || seriesDetail)) ...[
                    const SizedBox(width: 8),
                    _WebDavMetadataMatchButton(
                      server: client.server,
                      item: item,
                      seriesId: item.isSeries
                          ? item.id
                          : seriesId ?? item.seriesId ?? fallbackItem?.seriesId,
                      displayName: detailItemTitle(context, item),
                    ),
                  ],
                ],
              )
            else
              playButton,
          ],
          if (overview.isNotEmpty) ...[
            const SizedBox(height: 14),
            _Overview(text: overview, maxLines: 2),
          ],
        ],
      );
    }
    final bleed = inset == null ? 0.0 : pageInset;
    final background = Stack(
      fit: StackFit.expand,
      children: [
        backdrop,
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
                          item: item,
                          fallbackItem: fallbackItem,
                          onDark: true,
                        );
                        final details = [
                          MediaMetaRow(item: item, wideBanner: true),
                          if (overview.isNotEmpty) ...[
                            const SizedBox(height: 12),
                            _Overview(text: overview, maxLines: 3, wide: true),
                          ],
                        ];
                        final showPlayed =
                            !pending &&
                            userId != null &&
                            (item.type == MediaType.movie || seriesDetail);
                        final showWebDavMatch =
                            !pending &&
                            client.server.type.supportsDirectoryMetadata &&
                            (item.type == MediaType.movie || seriesDetail);
                        final showDownloads =
                            supportsOfflineDownloadFor(client.server) &&
                            !pending &&
                            userId != null;
                        final showCast =
                            isDlnaCastSupported &&
                            !pending &&
                            userId != null &&
                            (item.type == MediaType.movie || seriesDetail);
                        final actionRow = playButton == null
                            ? null
                            : (showPlayed ||
                                  showDownloads ||
                                  showCast ||
                                  showWebDavMatch)
                            ? Row(
                                children: [
                                  Expanded(child: playButton),
                                  if (showCast) ...[
                                    const SizedBox(width: 8),
                                    _DetailCastButton(
                                      userId: userId!,
                                      item: item,
                                      seriesId: item.isSeries
                                          ? item.id
                                          : seriesId ??
                                                item.seriesId ??
                                                fallbackItem?.seriesId,
                                      seasonId: item.isSeries
                                          ? seasonId
                                          : item.id,
                                    ),
                                  ],
                                  if (showPlayed) ...[
                                    const SizedBox(width: 8),
                                    _DetailPlayedButton(
                                      client: client,
                                      userId: userId!,
                                      item: item,
                                      seriesId: item.isSeries
                                          ? item.id
                                          : seriesId ??
                                                item.seriesId ??
                                                fallbackItem?.seriesId,
                                      seasonId: item.isSeries
                                          ? seasonId
                                          : item.id,
                                      displayName: detailItemTitle(
                                        context,
                                        item,
                                      ),
                                    ),
                                  ],
                                  if (showDownloads) ...[
                                    const SizedBox(width: 8),
                                    if (item.type == MediaType.movie)
                                      _MovieDownloadButton(
                                        server: client.server,
                                        userId: userId!,
                                        item: item,
                                      )
                                    else if (seriesDetail)
                                      _SeriesDownloadButton(
                                        server: client.server,
                                        userId: userId!,
                                        seriesId: item.isSeries
                                            ? item.id
                                            : seriesId ??
                                                item.seriesId ??
                                                fallbackItem?.seriesId,
                                        seasonId:
                                            item.isSeries ? seasonId : item.id,
                                        title: detailItemTitle(context, item),
                                      ),
                                  ],
                                  if (showWebDavMatch) ...[
                                    const SizedBox(width: 8),
                                    _WebDavMetadataMatchButton(
                                      server: client.server,
                                      item: item,
                                      seriesId: item.isSeries
                                          ? item.id
                                          : seriesId ??
                                              item.seriesId ??
                                              fallbackItem?.seriesId,
                                      displayName:
                                          detailItemTitle(context, item),
                                    ),
                                  ],
                                ],
                              )
                            : playButton;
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
                                child: actionRow,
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
                                  ?actionRow,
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

/// Keeps the overlaid controls readable when no detail artwork is shown.
class _DetailEmptyChromeScrim extends StatelessWidget {
  const _DetailEmptyChromeScrim(this.inset);

  final double inset;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: const [
              Color(0xB3000000),
              Color(0x99000000),
              Color(0x00000000),
            ],
            stops: [0, (inset / constraints.maxHeight).clamp(0.0, 1.0), 1],
          ),
        ),
      ),
    ),
  );
}

/// A clamped synopsis that offers the full text in a dialog only when it
/// actually overflows.
class _Overview extends StatelessWidget {
  const _Overview({
    required this.text,
    required this.maxLines,
    this.wide = false,
  });

  final String text;
  final int maxLines;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final darkBanner = wide && theme.colors.brightness == Brightness.dark;
    final style = wide
        ? bannerSynopsisStyle(context)
        : theme.typography.body.sm.copyWith(
            color: theme.colors.foreground,
            height: 1.6,
          );
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(text: text, style: style),
          maxLines: maxLines,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout(maxWidth: constraints.maxWidth);
        final overflows = painter.didExceedMaxLines;
        painter.dispose();
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            SizedBox(
              width: double.infinity,
              child: Text(
                text,
                key: const ValueKey('detail-overview'),
                maxLines: maxLines,
                overflow: TextOverflow.ellipsis,
                style: style,
              ),
            ),
            if (overflows)
              Semantics(
                button: true,
                child: MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    key: const ValueKey('detail-overview-more'),
                    behavior: HitTestBehavior.opaque,
                    onTap: () => _showFullOverview(context),
                    child: Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        context.l10n.showMore,
                        style: style.copyWith(
                          fontWeight: FontWeight.w600,
                          color: darkBanner
                              ? const Color(0xFFFFFFFF)
                              : theme.colors.primary,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Future<void> _showFullOverview(BuildContext context) {
    final l = context.l10n;
    return showFDialog<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      builder: (context, style, animation) => FDialog(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640),
        animation: animation,
        builder: (context, style) => Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l.synopsis,
                style: context.theme.typography.body.lg.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: Text(
                    text,
                    key: const ValueKey('detail-overview-full'),
                    style: context.theme.typography.body.sm.copyWith(
                      height: 1.6,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Align(
                alignment: Alignment.centerRight,
                child: FButton(
                  key: const ValueKey('detail-overview-close'),
                  variant: .outline,
                  mainAxisSize: MainAxisSize.min,
                  onPress: () => Navigator.of(context).pop(),
                  child: Text(l.close),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
