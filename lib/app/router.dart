import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:forui/forui.dart';

import '../data/gateway/gateway_auth.dart';
import '../features/cast/cast_device_sheet.dart';
import '../features/cast/cast_remote_page.dart';
import '../features/detail/detail_page.dart';
import '../features/downloads/download_platform.dart';
import '../features/downloads/downloads_page.dart';
import '../features/home/home_page.dart';
import '../features/library/library_page.dart';
import '../features/player/player_entry.dart';
import '../features/settings/gateway_login_page.dart';
import '../features/settings/settings_page.dart';
import '../shared/localization.dart';
import '../shared/responsive_button.dart';
import 'branch_transition.dart';
import 'shell.dart';

final rootNavigatorKey = GlobalKey<NavigatorState>();

const _devStartRoute = String.fromEnvironment('DEV_START_ROUTE');

final routerProvider = Provider<GoRouter>((ref) {
  final authRefresh = kIsWeb ? ValueNotifier<int>(0) : null;
  if (authRefresh != null) {
    ref.listen(gatewayAuthProvider, (_, _) => authRefresh.value++);
    ref.onDispose(authRefresh.dispose);
  }
  final router = GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: _devStartRoute.isEmpty ? '/home' : _devStartRoute,
    refreshListenable: authRefresh,
    redirect: !kIsWeb
        ? null
        : (_, state) =>
              gatewayAuthRedirect(ref.read(gatewayAuthProvider), state),
    routes: [
      if (kIsWeb)
        GoRoute(path: '/login', builder: (_, _) => const GatewayLoginPage()),
      StatefulShellRoute(
        navigatorContainerBuilder: animatedBranchContainer,
        builder: (context, state, shell) => AppShell(
          shell: shell,
          backLocation:
              state.fullPath == '/downloads/series/:seriesId' ||
                  state.fullPath == '/downloads/item/:itemId'
              ? '/downloads'
              : null,
          immersiveRoutePath: _offlineDetailImmersiveRoute(state),
          isHomeRoute: state.fullPath == '/home',
          isLibraryRootRoute: state.fullPath == '/library',
          isDownloadsRootRoute: state.fullPath == '/downloads',
          detailBackgroundSpec: _detailBackgroundSpec(state),
        ),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(path: '/home', builder: (_, _) => const HomePage()),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/library',
                pageBuilder: (_, state) =>
                    _buildBranchRootTransitionPage(state, const LibraryPage()),
                routes: [
                  GoRoute(
                    path: ':itemId',
                    pageBuilder: (_, state) => buildDetailTransitionPage(state),
                  ),
                ],
              ),
            ],
          ),
          if (isOfflineDownloadsSupported)
            StatefulShellBranch(
              routes: [
                GoRoute(
                  path: '/downloads',
                  pageBuilder: (_, state) => _buildBranchRootTransitionPage(
                    state,
                    const DownloadsPage(),
                  ),
                  routes: [
                    GoRoute(
                      path: 'series/:seriesId',
                      pageBuilder: (_, state) => _buildNestedFadeTransitionPage(
                        state,
                        OfflineSeriesDetailPage(
                          seriesId: Uri.decodeComponent(
                            state.pathParameters['seriesId'] ?? '',
                          ),
                        ),
                      ),
                    ),
                    GoRoute(
                      path: 'item/:itemId',
                      pageBuilder: (_, state) => _buildNestedFadeTransitionPage(
                        state,
                        OfflineMovieDetailPage(
                          itemId: Uri.decodeComponent(
                            state.pathParameters['itemId'] ?? '',
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/settings',
                builder: (_, _) => const SettingsPage(),
              ),
            ],
          ),
        ],
      ),
      // A single route: the player must not stack a second player page under
      // the one that carries the item, so the item travels as a query.
      GoRoute(
        path: '/player',
        builder: (_, state) {
          final posMs = int.tryParse(state.uri.queryParameters['pos'] ?? '');
          return PlayerPage(
            itemId: state.uri.queryParameters['item'],
            initialStartPosition: posMs != null && posMs > 0
                ? Duration(milliseconds: posMs)
                : null,
          );
        },
      ),
      GoRoute(
        path: castRoutePath,
        pageBuilder: (_, state) => _buildCastTransitionPage(state),
      ),
    ],
    errorBuilder: (context, _) => FScaffold(
      child: Center(
        child: FButton(
          builder: responsiveButtonContent,
          onPress: () => context.go('/home'),
          child: Text('${context.l10n.notFound} · ${context.l10n.goHome}'),
        ),
      ),
    ),
  );
  ref.onDispose(router.dispose);
  return router;
});

CustomTransitionPage<void> _buildBranchRootTransitionPage(
  GoRouterState state,
  Widget child,
) => CustomTransitionPage<void>(
  key: state.pageKey,
  transitionsBuilder: (context, animation, secondaryAnimation, child) =>
      FadeTransition(
        opacity: ReverseAnimation(
          CurvedAnimation(
            parent: secondaryAnimation,
            curve: Curves.easeOutCubic,
            reverseCurve: Curves.easeInCubic,
          ),
        ),
        child: child,
      ),
  child: child,
);

CustomTransitionPage<void> _buildNestedFadeTransitionPage(
  GoRouterState state,
  Widget child,
) => CustomTransitionPage<void>(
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
  child: child,
);

CustomTransitionPage<void> _buildCastTransitionPage(GoRouterState state) =>
    CustomTransitionPage<void>(
      key: state.pageKey,
      transitionDuration: const Duration(milliseconds: 340),
      reverseTransitionDuration: const Duration(milliseconds: 280),
      transitionsBuilder: (context, animation, secondaryAnimation, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, 0.12),
              end: Offset.zero,
            ).animate(curved),
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved),
              child: child,
            ),
          ),
        );
      },
      child: const CastRemotePage(),
    );

String? _offlineDetailImmersiveRoute(GoRouterState state) {
  if (state.fullPath == '/downloads/series/:seriesId') {
    final seriesId = state.pathParameters['seriesId'];
    if (seriesId != null && seriesId.isNotEmpty) {
      return '/downloads/series/$seriesId';
    }
  } else if (state.fullPath == '/downloads/item/:itemId') {
    final itemId = state.pathParameters['itemId'];
    if (itemId != null && itemId.isNotEmpty) {
      return '/downloads/item/$itemId';
    }
  }
  return null;
}

DetailBackgroundSpec? _detailBackgroundSpec(GoRouterState state) {
  if (state.fullPath != '/library/:itemId') return null;
  final itemId = state.pathParameters['itemId'];
  if (itemId == null || itemId.isEmpty) return null;
  final extra = state.extra is DetailRouteExtra
      ? state.extra as DetailRouteExtra
      : null;
  return (
    itemId: itemId,
    initialItem: extra?.item,
    initialPosterUrl: extra?.posterUrl,
  );
}
