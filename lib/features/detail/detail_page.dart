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

part 'detail_actions.dart';
part 'detail_credits.dart';
part 'detail_episodes.dart';
part 'detail_hero.dart';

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

