import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';

import '../../core/app_exception.dart';
import '../../core/settings/settings.dart';
import '../../data/media_server/media_server_client.dart';
import '../../data/media_server/media_server_factory.dart';
import '../../data/media_server/media_models.dart';
import '../../data/media_server/server_profile.dart';
import '../../shared/app_toast.dart';
import '../../shared/immersive.dart';
import '../../shared/localization.dart';
import '../../shared/media_preview_card.dart';
import '../../shared/media_widgets.dart';
import '../../shared/poster_background.dart';
import '../../shared/responsive_button.dart';
import '../../shared/widgets.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:sakuga_media/data/metadata/metadata_models.dart';
import 'package:sakuga_media/data/webdav/webdav_protocol.dart';

import '../../data/gateway/gateway_api.dart';
import '../../data/gateway/gateway_metadata.dart';
import '../cast/cast_controller.dart';
import '../cast/cast_device_sheet.dart';
import '../cast/cast_platform.dart';
import '../downloads/download_config_sheet.dart';
import '../downloads/download_manager.dart';
import '../downloads/download_models.dart';
import '../downloads/download_platform.dart';
import '../metadata/metadata_match_dialog.dart';
import '../library/library_providers.dart';
import '../player/player_route.dart';
import 'detail_providers.dart';
import 'media_header.dart';
import 'played_status_button.dart';

/// Seed data carried from a tapped poster card so the detail header and
/// poster [Hero] render on the first frame while full metadata loads.
class DetailRouteExtra {
  const DetailRouteExtra({required this.item, this.posterUrl, this.seriesId});

  final MediaItem item;
  final String? posterUrl;
  final String? seriesId;
}

/// Builds a fade page for [DetailPage] so the poster [Hero] flies smoothly on
/// both push and pop without a competing slide or translate offset.
CustomTransitionPage<void> buildDetailTransitionPage(GoRouterState state) {
  final itemId = state.pathParameters['itemId'] ?? '';
  final extra = state.extra is DetailRouteExtra
      ? state.extra as DetailRouteExtra
      : null;
  return CustomTransitionPage<void>(
    key: state.pageKey,
    transitionDuration: const Duration(milliseconds: 300),
    reverseTransitionDuration: const Duration(milliseconds: 260),
    transitionsBuilder: (context, animation, secondaryAnimation, child) =>
        FadeTransition(
          opacity: CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          ),
          child: FadeTransition(
            opacity: ReverseAnimation(
              CurvedAnimation(
                parent: secondaryAnimation,
                curve: Curves.easeOutCubic,
                reverseCurve: Curves.easeInCubic,
              ),
            ),
            child: child,
          ),
        ),
    child: DetailPage(
      itemId: itemId,
      initialItem: extra?.item,
      initialPosterUrl: extra?.posterUrl,
      seriesId: extra?.seriesId,
    ),
  );
}

/// Route inputs needed to resolve the detail page's ambient poster background.
typedef DetailBackgroundSpec = ({
  String itemId,
  MediaItem? initialItem,
  String? initialPosterUrl,
});

bool _canReuseSeason(MediaServerClient client, MediaItem? preview) =>
    client.server.type == MediaServerType.ugreen &&
    preview?.type == MediaType.season;

/// Resolves the poster URL and auth headers for [spec], reusing the tapped
/// card's cached poster URL immediately before full metadata arrives.
PosterBackground? watchDetailPosterBackground(
  WidgetRef ref,
  DetailBackgroundSpec? spec,
) {
  if (spec == null || spec.itemId.isEmpty) return null;
  final preview = spec.initialItem?.id == spec.itemId ? spec.initialItem : null;
  final library = ref.watch(libraryViewsProvider);
  return library.when(
    data: (data) {
      final item = _canReuseSeason(data.client, preview)
          ? AsyncData(preview!)
          : ref.watch(
              libraryItemProvider((userId: data.userId, itemId: spec.itemId)),
            );
      final url = item.when(
        data: (value) {
          final poster = value.poster ?? preview?.poster;
          final reusePosterUrl =
              spec.initialPosterUrl != null &&
              poster?.cacheKey == preview?.poster?.cacheKey;
          return (reusePosterUrl ? spec.initialPosterUrl : null) ??
              poster?.url();
        },
        loading: () => spec.initialPosterUrl ?? preview?.poster?.url(),
        error: (_, _) => spec.initialPosterUrl ?? preview?.poster?.url(),
      );
      return url == null
          ? null
          : PosterBackground(
              url: url,
              headers:
                  (item.value?.poster ?? preview?.poster)?.headers ?? const {},
            );
    },
    loading: () {
      final server = ref.watch(activeServerProvider);
      if (server == null) return null;
      final url = spec.initialPosterUrl ?? preview?.poster?.url();
      return url == null
          ? null
          : PosterBackground(
              url: url,
              headers: preview?.poster?.headers ?? const {},
            );
    },
    error: (_, _) => null,
  );
}

class DetailPage extends ConsumerWidget {
  const DetailPage({
    required this.itemId,
    this.initialItem,
    this.initialPosterUrl,
    this.seriesId,
    super.key,
  });

  final String itemId;
  final MediaItem? initialItem;
  final String? initialPosterUrl;
  final String? seriesId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Keep this detail page's scroll state alive across tab switches while the
    // page stays mounted, and let it auto-dispose once the route is popped.
    if (itemId.isNotEmpty) {
      ref.listen(immersiveScrolledProvider('/library/$itemId'), (_, _) {});
    }
    final library = ref.watch(libraryViewsProvider);
    final preview = initialItem?.id == itemId ? initialItem : null;
    final content = library.when(
      data: (data) => _DetailBody(
        client: data.client,
        userId: data.userId,
        itemId: itemId,
        initialItem: preview,
        initialPosterUrl: initialPosterUrl,
        seriesId: seriesId,
      ),
      loading: () {
        final server = ref.watch(activeServerProvider);
        if (server?.type == MediaServerType.ugreen &&
            server!.userId.isNotEmpty &&
            preview?.type == MediaType.season) {
          return _DetailBody(
            client: ref.watch(mediaServerClientProvider(server)),
            userId: server.userId,
            itemId: itemId,
            initialItem: preview,
            initialPosterUrl: initialPosterUrl,
            seriesId: seriesId,
          );
        }
        if (server != null && preview != null) {
          return _DetailScaffold(
            title: preview.name,
            showLibrary: preview.type == MediaType.season,
            hasArtwork: true,
            slivers: [
              SliverToBoxAdapter(
                child: _Hero(
                  client: ref.watch(mediaServerClientProvider(server)),
                  item: preview,
                  posterUrl: initialPosterUrl,
                  pending: true,
                ),
              ),
              const SliverToBoxAdapter(child: LoadingNotice()),
            ],
          );
        }
        return const _DetailScaffold(
          slivers: [SliverToBoxAdapter(child: LoadingNotice())],
        );
      },
      error: (error, _) => _DetailScaffold(
        title: preview?.name,
        showLibrary: preview?.type == MediaType.season,
        slivers: [
          SliverToBoxAdapter(
            child: ErrorNotice(
              error,
              onRetry: () => ref.invalidate(libraryViewsProvider),
            ),
          ),
        ],
      ),
    );
    if (WindowPosterBackgroundScope.hasHost(context)) return content;
    final background = watchDetailPosterBackground(ref, (
      itemId: itemId,
      initialItem: initialItem,
      initialPosterUrl: initialPosterUrl,
    ));
    return WindowPosterBackgroundScope(
      active: background != null,
      child: Stack(
        fit: StackFit.expand,
        children: [
          PosterWindowBackground(background: background),
          content,
        ],
      ),
    );
  }
}

class _DetailBody extends ConsumerWidget {
  const _DetailBody({
    required this.client,
    required this.userId,
    required this.itemId,
    this.initialItem,
    this.initialPosterUrl,
    this.seriesId,
  });

  final MediaServerClient client;
  final String userId;
  final String itemId;
  final MediaItem? initialItem;
  final String? initialPosterUrl;
  final String? seriesId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final query = (userId: userId, itemId: itemId);
    final preview = initialItem;
    // Green Theater seasons are generated from the episode list. Reuse the
    // season card metadata so entering a season fetches episodes only once.
    final item =
        _canReuseSeason(client, preview) &&
            preview != null &&
            preview.id == itemId &&
            (preview.seriesId ?? seriesId) != null
        ? AsyncData(preview)
        : ref.watch(libraryItemProvider(query));
    return item.when(
      data: (value) {
        final parentSeriesId = value.seriesId ?? preview?.seriesId ?? seriesId;
        // A series with exactly one season skips season selection and lists
        // that season's episodes directly, reusing the season list request.
        final singleSeason = value.isSeries
            ? switch (ref
                  .watch(
                    seriesSeasonsProvider((userId: userId, seriesId: value.id)),
                  )
                  .value) {
                [final only] => only,
                _ => null,
              }
            : null;
        final reusePosterUrl =
            initialPosterUrl != null &&
            (value.poster ?? preview?.poster)?.cacheKey ==
                preview?.poster?.cacheKey;
        return _DetailScaffold(
          title: detailItemTitle(context, value),
          showLibrary: value.type == MediaType.season,
          hasArtwork: true,
          slivers: [
            SliverToBoxAdapter(
              child: _Hero(
                client: client,
                item: value,
                posterUrl: reusePosterUrl ? initialPosterUrl : null,
                fallbackItem: preview,
                userId: userId,
                seriesId: parentSeriesId,
                seasonId: singleSeason?.id,
              ),
            ),
            if (value.isSeries)
              if (singleSeason != null)
                _Episodes(
                  userId: userId,
                  seriesId: value.id,
                  seasonId: singleSeason.id,
                )
              else
                _Seasons(userId: userId, series: value),
            if (value.type == MediaType.season)
              if (parentSeriesId != null)
                _Episodes(
                  userId: userId,
                  seriesId: parentSeriesId,
                  seasonId: value.id,
                )
              else
                SliverToBoxAdapter(
                  child: ErrorNotice(
                    const AppException(FailureKind.invalidData),
                    onRetry: () => ref.invalidate(libraryItemProvider(query)),
                  ),
                ),
            // Season selection stays focused on seasons; cast and studios
            // belong to the episode views.
            if (!value.isSeries ||
                singleSeason != null ||
                isMobileLayout(context))
              SliverToBoxAdapter(child: _Credits(item: value)),
          ],
        );
      },
      loading: () => _DetailScaffold(
        title: preview?.name,
        showLibrary: preview?.type == MediaType.season,
        hasArtwork: preview != null,
        slivers: [
          if (preview != null)
            SliverToBoxAdapter(
              child: _Hero(
                client: client,
                item: preview,
                posterUrl: initialPosterUrl,
                userId: userId,
                seriesId: preview.seriesId ?? seriesId,
                pending: true,
              ),
            ),
          const SliverToBoxAdapter(child: LoadingNotice()),
        ],
      ),
      error: (error, _) => _DetailScaffold(
        title: preview?.name,
        showLibrary: preview?.type == MediaType.season,
        hasArtwork: preview != null,
        slivers: [
          if (preview != null)
            SliverToBoxAdapter(
              child: _Hero(
                client: client,
                item: preview,
                posterUrl: initialPosterUrl,
                userId: userId,
                seriesId: preview.seriesId ?? seriesId,
              ),
            ),
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.only(top: preview == null ? 0 : 24),
              child: ErrorNotice(
                error,
                onRetry: () => ref.invalidate(libraryItemProvider(query)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Keeps navigation reachable in every state. A host shell can overlay it
/// on the artwork; standalone detail routes retain their pinned back bar.
class _DetailScaffold extends StatelessWidget {
  const _DetailScaffold({
    required this.slivers,
    this.title,
    this.showLibrary = false,
    this.hasArtwork = false,
  });

  final List<Widget> slivers;
  final bool hasArtwork;
  final String? title;
  final bool showLibrary;

  @override
  Widget build(BuildContext context) {
    final inset = ImmersiveScope.insetOf(context);
    final shellHasHeader = WindowPosterBackgroundScope.hasShell(context);
    return PageScrollView(
      scrollbars: false,
      header: shellHasHeader
          ? null
          : _BackBar(title: title, showLibrary: showLibrary),
      flushTop: inset != null,
      maxWidth: inset == null ? 1440 : double.infinity,
      animate: false,
      transparent: true,
      slivers: [
        if (inset != null && !hasArtwork)
          SliverToBoxAdapter(
            child: SizedBox(
              height: inset + 24,
              child: _DetailEmptyChromeScrim(inset),
            ),
          ),
        ...slivers,
      ],
    );
  }
}

/// Frosted outline button style used by detail navigation and filter actions
/// when an ambient poster background is active.
FButtonStyleDelta detailOutlineButtonStyle(BuildContext context) {
  if (!WindowPosterBackgroundScope.isActive(context)) {
    return const .context();
  }
  final theme = context.theme;
  final colors = theme.colors;
  final dark = colors.brightness == Brightness.dark;
  final fill = colors.card.withValues(alpha: dark ? 0.56 : 0.64);
  final hoverFill = colors.card.withValues(alpha: dark ? 0.72 : 0.80);
  final borderColor = dark
      ? colors.border
      : colors.foreground.withValues(alpha: 0.09);
  return .delta(
    decoration: .delta([
      .base(
        .shapeDelta(
          color: fill,
          shape: RoundedSuperellipseBorder(
            side: BorderSide(
              color: borderColor,
              width: theme.style.borderWidth,
            ),
            borderRadius: theme.style.borderRadius.md,
          ),
        ),
      ),
      .exact({.hovered, .pressed, .selected}, .shapeDelta(color: hoverFill)),
    ]),
  );
}

/// The detail title displayed in the shell's top bar.
class DetailHeaderTitle extends ConsumerWidget {
  const DetailHeaderTitle({required this.spec, super.key});

  final DetailBackgroundSpec spec;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final library = ref.watch(libraryViewsProvider).value;
    final preview = spec.initialItem;
    final item = library == null
        ? null
        : _canReuseSeason(library.client, preview) && preview?.id == spec.itemId
        ? preview
        : ref
              .watch(
                libraryItemProvider((
                  userId: library.userId,
                  itemId: spec.itemId,
                )),
              )
              .value;
    final value = item ?? spec.initialItem;
    return Row(
      children: [
        Expanded(
          // Let the desktop drag region receive gestures over the title text.
          child: IgnorePointer(
            child: _DetailTitle(
              value == null ? '' : detailItemTitle(context, value),
            ),
          ),
        ),
        if (value?.type == MediaType.season) ...[
          const SizedBox(width: 8),
          const _BackToLibraryButton(),
        ],
      ],
    );
  }
}

class _DetailTitle extends StatelessWidget {
  const _DetailTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) => Text(
    title,
    key: const ValueKey('detail-title'),
    maxLines: 1,
    overflow: TextOverflow.ellipsis,
    style: context.theme.typography.body.lg,
  );
}

class _BackBar extends StatelessWidget {
  const _BackBar({this.title, this.showLibrary = false});

  final String? title;
  final bool showLibrary;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Row(
      children: [
        FButton.icon(
          key: const ValueKey('detail-back'),
          variant: .ghost,
          size: .sm,
          semanticsLabel: l.back,
          onPress: () => popDetailRoute(context),
          child: const Icon(FLucideIcons.arrowLeft),
        ),
        if (title != null) ...[
          const SizedBox(width: 12),
          Expanded(child: _DetailTitle(title!)),
        ],
        if (showLibrary) ...[
          const SizedBox(width: 12),
          const _BackToLibraryButton(),
        ],
      ],
    );
  }
}

class _BackToLibraryButton extends StatelessWidget {
  const _BackToLibraryButton();

  @override
  Widget build(BuildContext context) => FTooltip(
    tipBuilder: (context, controller) => Text(context.l10n.backToLibrary),
    child: FButton.icon(
      key: const ValueKey('detail-back-to-library'),
      variant: .ghost,
      size: .sm,
      semanticsLabel: context.l10n.backToLibrary,
      onPress: () => context.go('/library'),
      child: const Icon(FLucideIcons.film),
    ),
  );
}

/// Pops the detail route, falling back to the library when the page was opened
/// directly, e.g. from a deep link.
void popDetailRoute(BuildContext context) {
  final router = GoRouter.of(context);
  if (router.canPop()) {
    router.pop();
  } else {
    router.go('/library');
  }
}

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

/// Primary series and season action: plays the episode to watch next.
///
/// Seasons resolve the episode from their already-loaded episode list. Series
/// load the full episode list only when pressed, so opening a series does not
/// fetch every episode up front.
class _PlayButton extends ConsumerStatefulWidget {
  const _PlayButton({
    required this.userId,
    required this.seriesId,
    required this.seasonId,
  });

  final String? userId;
  final String? seriesId;
  final String? seasonId;

  @override
  ConsumerState<_PlayButton> createState() => _PlayButtonState();
}

class _PlayButtonState extends ConsumerState<_PlayButton> {
  bool _busy = false;
  Object? _error;

  EpisodesQuery? get _query {
    final userId = widget.userId;
    final seriesId = widget.seriesId;
    if (userId == null || seriesId == null) return null;
    return (userId: userId, seriesId: seriesId, seasonId: widget.seasonId);
  }

  Future<void> _playSeries(EpisodesQuery query) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final episodes = await ref.read(seriesEpisodesProvider(query).future);
      if (!mounted) return;
      final next = resolveNextEpisode(episodes);
      if (next == null) {
        setState(() => _error = const AppException(FailureKind.invalidData));
        return;
      }
      context.push(playerLocation(next.episode.id));
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _button(String label, VoidCallback? onPress) => FButton(
    key: const ValueKey('detail-play'),
    builder: responsiveButtonContent,
    size: .lg,
    onPress: onPress,
    prefix: _busy
        ? const SizedBox(width: 18, height: 18, child: FCircularProgress())
        : const Icon(FLucideIcons.play),
    child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
  );

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final query = _query;
    if (query == null) return _button(l.playPlayback, null);
    if (query.seasonId == null) {
      final button = _button(
        l.playPlayback,
        _busy ? null : () => _playSeries(query),
      );
      final error = _error;
      if (error == null) return button;
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          button,
          const SizedBox(height: 8),
          Semantics(liveRegion: true, child: ErrorNotice(error)),
        ],
      );
    }
    return ref
        .watch(seriesEpisodesProvider(query))
        .when(
          data: (episodes) {
            final next = resolveNextEpisode(episodes);
            if (next == null) return const SizedBox.shrink();
            final number = next.episode.indexNumber;
            final label = number == null
                ? l.playPlayback
                : next.resume
                ? l.resumeEpisodeNumber(number)
                : l.playEpisodeNumber(number);
            return _button(
              label,
              () => context.push(playerLocation(next.episode.id)),
            );
          },
          loading: () => _button(l.playPlayback, null),
          error: (_, _) => const SizedBox.shrink(),
        );
  }
}

class _Credits extends StatelessWidget {
  const _Credits({required this.item});

  final MediaItem item;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final sections = <List<Widget>>[
      if (item.people.isNotEmpty)
        [
          _SectionTitle(l.cast),
          const SizedBox(height: 12),
          _CastRow(people: item.people),
        ],
      if (item.studios.isNotEmpty)
        [
          _SectionTitle(l.studios),
          const SizedBox(height: 8),
          Text(
            item.studios.join(' · '),
            style: theme.typography.body.sm.copyWith(
              color: theme.colors.mutedForeground,
            ),
          ),
        ],
      if (item.externalLinks.isNotEmpty)
        [
          _SectionTitle(l.externalLinks),
          const SizedBox(height: 12),
          Wrap(
            key: const ValueKey('detail-external-links'),
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final link in item.externalLinks)
                _ExternalLinkTag(link: link),
            ],
          ),
        ],
    ];
    if (sections.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const ValueKey('detail-about'),
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (index, section) in sections.indexed) ...[
            if (index > 0) const SizedBox(height: 24),
            ...section,
          ],
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: context.theme.typography.body.lg.copyWith(
      fontWeight: FontWeight.w600,
    ),
  );
}

/// A horizontally scrolling list of cast and crew.
class _CastRow extends ConsumerWidget {
  const _CastRow({required this.people});

  final List<MediaPerson> people;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final showAvatars = ref.watch(
      settingsProvider.select((settings) => settings.showCastAvatars),
    );
    final width = isMobileLayout(context) ? 84.0 : 104.0;
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context)
          .copyWith(dragDevices: PointerDeviceKind.values.toSet()),
      child: SingleChildScrollView(
        key: const ValueKey('detail-cast'),
        scrollDirection: Axis.horizontal,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (index, person) in people.take(24).indexed) ...[
              if (index > 0) SizedBox(width: showAvatars ? 14 : 8),
              if (showAvatars)
                SizedBox(
                  width: width,
                  child: _PersonCard(person: person),
                )
              else
                _PersonTag(person: person),
            ],
          ],
        ),
      ),
    );
  }
}

class _PersonTag extends StatelessWidget {
  const _PersonTag({required this.person});

  final MediaPerson person;

  @override
  Widget build(BuildContext context) {
    final role = person.role.isNotEmpty ? person.role : person.type;
    return FBadge(
      variant: .secondary,
      child: Text.rich(
        TextSpan(
          text: person.name,
          children: [
            if (role.isNotEmpty)
              TextSpan(
                text: ' · $role',
                style: TextStyle(color: context.theme.colors.mutedForeground),
              ),
          ],
        ),
        maxLines: 1,
        softWrap: false,
      ),
    );
  }
}

class _PersonCard extends StatelessWidget {
  const _PersonCard({required this.person});

  final MediaPerson person;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final colors = theme.colors;
    final image = person.image;
    final role = person.role.isNotEmpty ? person.role : person.type;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AspectRatio(
          aspectRatio: 1,
          child: ClipRRect(
            borderRadius: theme.style.borderRadius.lg,
            child: MediaImage(
              url: image?.url(width: 240),
              headers: image?.headers ?? const {},
              icon: FLucideIcons.user,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          person.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: theme.typography.body.sm,
        ),
        if (role.isNotEmpty)
          Text(
            role,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: theme.typography.body.xs.copyWith(
              color: colors.mutedForeground,
            ),
          ),
      ],
    );
  }
}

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

class _DetailPlayedButton extends ConsumerStatefulWidget {
  const _DetailPlayedButton({
    required this.client,
    required this.userId,
    required this.item,
    required this.displayName,
    this.seriesId,
    this.seasonId,
  });

  final MediaServerClient client;
  final String userId;
  final MediaItem item;
  final String displayName;
  final String? seriesId;
  final String? seasonId;

  @override
  ConsumerState<_DetailPlayedButton> createState() =>
      _DetailPlayedButtonState();
}

class _DetailPlayedButtonState extends ConsumerState<_DetailPlayedButton> {
  bool _busy = false;
  bool _confirming = false;
  bool? _playedOverride;

  bool get _isContainer =>
      widget.item.isSeries || widget.item.type == MediaType.season;

  @override
  void didUpdateWidget(covariant _DetailPlayedButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.client != widget.client ||
        oldWidget.userId != widget.userId ||
        oldWidget.item.id != widget.item.id ||
        oldWidget.item.played != widget.item.played) {
      _playedOverride = null;
    }
  }

  bool _resolvePlayed(List<MediaItem>? episodes) {
    if (_playedOverride != null) return _playedOverride!;
    if (_isContainer && episodes != null && episodes.isNotEmpty) {
      return episodes.every((e) => e.played);
    }
    return widget.item.played;
  }

  Future<void> _toggle(bool currentlyPlayed) async {
    if (_busy || _confirming) return;
    final client = widget.client;
    final userId = widget.userId;
    final item = widget.item;
    final target = !currentlyPlayed;
    if (_isContainer) {
      setState(() => _confirming = true);
      bool? confirmed;
      try {
        final l = context.l10n;
        confirmed = await showPlayedConfirmDialog(
          context,
          title: target ? l.markAsPlayed : l.markAsUnplayed,
          message: target
              ? l.markAsPlayedConfirm(widget.displayName)
              : l.markAsUnplayedConfirm(widget.displayName),
          confirmLabel: target ? l.markAsPlayed : l.markAsUnplayed,
        );
      } finally {
        if (mounted) setState(() => _confirming = false);
      }
      if (confirmed != true ||
          !mounted ||
          widget.client != client ||
          widget.userId != userId ||
          widget.item.id != item.id) {
        return;
      }
    }
    setState(() => _busy = true);
    try {
      var episodeIds = const <String>[];
      if (_isContainer && widget.seriesId != null) {
        try {
          final query = (
            userId: userId,
            seriesId: widget.seriesId!,
            seasonId: widget.seasonId,
          );
          final episodes = await ref.read(seriesEpisodesProvider(query).future);
          episodeIds = [for (final ep in episodes) ep.id];
        } catch (_) {
          // Best-effort: still update the container item itself.
        }
      }
      final remote = client.server.type.supportsRemotePlayed;
      await setMediaItemsPlayed(
        ref: ref,
        client: client,
        userId: userId,
        itemIds: remote ? [item.id] : [item.id, ...episodeIds],
        played: target,
        clearLocalIds: remote ? episodeIds : const [],
      );
      if (mounted &&
          widget.client == client &&
          widget.userId == userId &&
          widget.item.id == item.id) {
        setState(() => _playedOverride = target);
      }
    } catch (error) {
      if (mounted) {
        showAppToast(
          context,
          failureMessage(context, error),
          type: AppToastType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final query =
        _isContainer && widget.seriesId != null && widget.seasonId != null
        ? (
            userId: widget.userId,
            seriesId: widget.seriesId!,
            seasonId: widget.seasonId,
          )
        : null;
    if (query != null) {
      ref.listen(seriesEpisodesProvider(query), (_, _) {
        if (_playedOverride != null && mounted) {
          setState(() => _playedOverride = null);
        }
      });
    }
    final episodes = query == null
        ? null
        : ref.watch(seriesEpisodesProvider(query)).value;
    final played = _resolvePlayed(episodes);
    final label = played ? l.markAsUnplayed : l.markAsPlayed;
    return FTooltip(
      tipBuilder: (context, controller) => Text(_busy ? l.saving : label),
      child: FButton.icon(
        key: const ValueKey('detail-played-status'),
        variant: .outline,
        style: detailOutlineButtonStyle(context),
        size: .lg,
        semanticsLabel: label,
        onPress: _busy || _confirming ? null : () => _toggle(played),
        child: _busy
            ? const SizedBox(width: 16, height: 16, child: FCircularProgress())
            : Icon(
                played ? FLucideIcons.checkCheck : FLucideIcons.check,
                color: played ? context.theme.colors.primary : null,
              ),
      ),
    );
  }
}

class _MovieDownloadButton extends ConsumerWidget {
  const _MovieDownloadButton({
    required this.server,
    required this.userId,
    required this.item,
  });

  final ServerProfile server;
  final String userId;
  final MediaItem item;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final record = ref.watch(
      downloadManagerProvider.select(
        (s) => s.findByItemId(
          item.id,
          serverId: server.id,
          userId: userId,
        ),
      ),
    );
    final status = record?.status;
    final icon = switch (status) {
      DownloadStatus.completed => const Icon(FLucideIcons.circleCheck),
      DownloadStatus.downloading ||
      DownloadStatus.preparing ||
      DownloadStatus.queued => const SizedBox(
        width: 16,
        height: 16,
        child: FCircularProgress(),
      ),
      DownloadStatus.failed => const Icon(FLucideIcons.circleAlert),
      _ => const Icon(FLucideIcons.download),
    };
    return FButton.icon(
      key: const ValueKey('detail-movie-download'),
      variant: .outline,
      style: detailOutlineButtonStyle(context),
      size: .lg,
      semanticsLabel: status == DownloadStatus.completed
          ? l.downloadCached
          : l.downloadAction,
      onPress: () {
        if (record == null || status == DownloadStatus.failed) {
          showDownloadConfigSheet(
            context: context,
            server: server,
            userId: userId,
            title: item.name,
            items: [item],
          );
        } else if (status == DownloadStatus.completed) {
          context.go('/downloads');
        } else if (status != null && status.isActive) {
          ref.read(downloadManagerProvider.notifier).pauseTask(record.id);
        } else {
          ref.read(downloadManagerProvider.notifier).resumeTask(record.id);
        }
      },
      child: icon,
    );
  }
}

class _SeriesDownloadButton extends ConsumerStatefulWidget {
  const _SeriesDownloadButton({
    required this.server,
    required this.userId,
    required this.seriesId,
    required this.seasonId,
    required this.title,
  });

  final ServerProfile server;
  final String userId;
  final String? seriesId;
  final String? seasonId;
  final String title;

  @override
  ConsumerState<_SeriesDownloadButton> createState() =>
      _SeriesDownloadButtonState();
}

class _SeriesDownloadButtonState extends ConsumerState<_SeriesDownloadButton> {
  bool _loading = false;

  Future<void> _openSheet() async {
    final seriesId = widget.seriesId;
    if (_loading || seriesId == null) return;
    setState(() => _loading = true);
    try {
      final query = (
        userId: widget.userId,
        seriesId: seriesId,
        seasonId: widget.seasonId,
      );
      final episodes = await ref.read(seriesEpisodesProvider(query).future);
      if (!mounted || episodes.isEmpty) return;
      await showDownloadConfigSheet(
        context: context,
        server: widget.server,
        userId: widget.userId,
        title: widget.title,
        items: episodes,
        seriesId: seriesId,
        seasonId: widget.seasonId,
      );
    } catch (_) {
      // Ignore transient load error; episodes section displays error state.
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return FButton.icon(
      key: const ValueKey('detail-series-download'),
      variant: .outline,
      style: detailOutlineButtonStyle(context),
      size: .lg,
      semanticsLabel: context.l10n.downloadSeason,
      onPress: _loading ? null : _openSheet,
      child: _loading
          ? const SizedBox(width: 16, height: 16, child: FCircularProgress())
          : const Icon(FLucideIcons.download),
    );
  }
}

class _ExternalLinkTag extends StatelessWidget {
  const _ExternalLinkTag({required this.link});

  final MediaExternalLink link;

  @override
  Widget build(BuildContext context) {
    final (assetPath, label) = switch (link.source) {
      MediaExternalLinkSource.tmdb => (
        'assets/icons/metadata/tmdb.png',
        'TMDB',
      ),
      MediaExternalLinkSource.bangumi => (
        'assets/icons/metadata/bangumi.png',
        'Bangumi',
      ),
    };
    return Semantics(
      link: true,
      label: label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          key: ValueKey('detail-external-link-${link.source.name}'),
          behavior: HitTestBehavior.opaque,
          onTap: () => openDocumentation(context, link.url),
          child: FBadge(
            variant: .secondary,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: Image.asset(
                    assetPath,
                    width: 14,
                    height: 14,
                    fit: BoxFit.cover,
                    filterQuality: FilterQuality.medium,
                  ),
                ),
                Text(label, maxLines: 1, softWrap: false),
                Icon(
                  FLucideIcons.externalLink,
                  size: 12,
                  color: context.theme.colors.mutedForeground,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _WebDavMetadataMatchButton extends ConsumerWidget {
  const _WebDavMetadataMatchButton({
    required this.server,
    required this.item,
    required this.displayName,
    this.seriesId,
  });

  final ServerProfile server;
  final MediaItem item;
  final String? seriesId;
  final String displayName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final targetId = item.type == MediaType.season
        ? (seriesId ?? item.seriesId ?? item.id)
        : item.id;
    final codec = WebDavPathCodec();
    final path = codec.decode(targetId);
    if (path == null || path == '/') return const SizedBox.shrink();
    final isDir = codec.isFolderId(targetId);
    final mediaKind =
        item.type == MediaType.series || item.type == MediaType.season
        ? MetadataMediaKind.series
        : MetadataMediaKind.movie;

    return FButton.icon(
      key: const ValueKey('detail-webdav-metadata-match'),
      variant: .outline,
      style: detailOutlineButtonStyle(context),
      size: .lg,
      semanticsLabel: l.metadataMatchAction,
      onPress: () async {
        final seasonNumber = item.type == MediaType.season
            ? item.indexNumber
            : null;
        if (kIsWeb || server.isGatewayHostedLocal) {
          final gateway = kIsWeb
              ? ref.read(gatewayMetadataClientProvider)
              : switch (ref.read(nativeSyncGatewayApiProvider)) {
                  final api? => GatewayMetadataClient(api),
                  null => null,
                };
          if (gateway == null) return;
          final targetServerId = server.isGatewayHostedLocal
              ? server.gatewayServerId
              : server.id;
          await showMetadataMatchDialog(
            context,
            serverId: server.id,
            normalizedPath: path,
            isDirectory: isDir,
            mediaKind: mediaKind,
            displayName: displayName,
            seasonNumber: seasonNumber,
            searchOverride: (query, {required kind, provider}) => gateway.search(
              targetServerId,
              query,
              kind: kind,
              provider: provider,
            ),
            applyOverride: (cand) => gateway.setManualBinding(
              targetServerId,
              path,
              cand,
              seasonNumber: seasonNumber,
            ),
            clearOverride: () => gateway.clearBinding(targetServerId, path),
          );
          return;
        }
        await showMetadataMatchDialog(
          context,
          serverId: server.id,
          normalizedPath: path,
          isDirectory: isDir,
          mediaKind: mediaKind,
          displayName: displayName,
          seasonNumber: seasonNumber,
        );
      },
      child: const _MetadataMatchIcon(),
    );
  }
}

/// Custom vector "metadata match / identify" glyph drawn on a 24×24 Lucide grid:
/// a rounded metadata card with two title lines and an inset magnifying glass at
/// the bottom-right corner.
class _MetadataMatchIcon extends StatelessWidget {
  const _MetadataMatchIcon();

  @override
  Widget build(BuildContext context) {
    final iconTheme = IconTheme.of(context);
    final size = iconTheme.size ?? 20;
    final color = iconTheme.color ?? context.theme.colors.foreground;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _MetadataMatchIconPainter(color)),
    );
  }
}

class _MetadataMatchIconPainter extends CustomPainter {
  const _MetadataMatchIconPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / 24;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.save();
    canvas.scale(scale, scale);

    // Rounded metadata card frame, open at the bottom-right for the search lens.
    final card = Path()
      ..moveTo(10.5, 20)
      ..lineTo(5.2, 20)
      ..quadraticBezierTo(3, 20, 3, 17.8)
      ..lineTo(3, 5.2)
      ..quadraticBezierTo(3, 3, 5.2, 3)
      ..lineTo(16.8, 3)
      ..quadraticBezierTo(19, 3, 19, 5.2)
      ..lineTo(19, 10);
    canvas.drawPath(card, paint);

    // Two metadata title / info lines inside the card.
    canvas.drawLine(const Offset(7, 8), const Offset(14.5, 8), paint);
    canvas.drawLine(const Offset(7, 12), const Offset(11, 12), paint);

    // Magnifying glass (search / fix match) at bottom-right.
    canvas.drawCircle(const Offset(16.5, 16.5), 3.5, paint);
    canvas.drawLine(const Offset(19.0, 19.0), const Offset(21.2, 21.2), paint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(_MetadataMatchIconPainter oldDelegate) =>
      oldDelegate.color != color;
}

class _DetailCastButton extends ConsumerStatefulWidget {
  const _DetailCastButton({
    required this.userId,
    required this.item,
    this.seriesId,
    this.seasonId,
  });

  final String userId;
  final MediaItem item;
  final String? seriesId;
  final String? seasonId;

  @override
  ConsumerState<_DetailCastButton> createState() => _DetailCastButtonState();
}

class _DetailCastButtonState extends ConsumerState<_DetailCastButton> {
  bool _loading = false;

  Future<void> _onPress() async {
    if (_loading) return;
    if (widget.item.type == MediaType.movie) {
      await showCastDevicePicker(context, itemId: widget.item.id);
      return;
    }
    final resolvedSeriesId = widget.seriesId;
    if (resolvedSeriesId == null) return;
    setState(() => _loading = true);
    try {
      final episodes = await ref.read(
        seriesEpisodesProvider((
          userId: widget.userId,
          seriesId: resolvedSeriesId,
          seasonId: widget.seasonId,
        )).future,
      );
      if (!mounted || episodes.isEmpty) return;
      final next = resolveNextEpisode(episodes);
      if (next == null) return;
      await showCastDevicePicker(
        context,
        itemId: next.episode.id,
        episodesHint: episodes,
      );
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final isCasting = ref.watch(
      castControllerProvider.select((s) => s.isCasting),
    );
    return FButton.icon(
      key: const ValueKey('detail-dlna-cast'),
      variant: .outline,
      size: .lg,
      semanticsLabel: l.castAction,
      onPress: _loading ? null : _onPress,
      child: _loading
          ? const SizedBox(
              width: 18,
              height: 18,
              child: FCircularProgress(),
            )
          : Icon(
              FLucideIcons.cast,
              color: isCasting ? context.theme.colors.primary : null,
            ),
    );
  }
}
