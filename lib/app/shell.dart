import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:forui/forui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../core/settings/settings.dart';
import '../core/window/desktop_window.dart';
import '../data/media_server/media_server_factory.dart';
import '../features/cast/cast_controller.dart';
import '../features/cast/cast_platform.dart';
import '../features/cast/mini_cast_bar.dart';
import '../features/detail/detail_page.dart';
import '../features/downloads/download_manager.dart';
import '../features/downloads/download_platform.dart';
import '../features/downloads/downloads_page.dart';
import '../features/downloads/offline_progress_sync.dart';
import '../features/home/home_providers.dart';
import '../features/library/library_providers.dart';
import '../features/library/library_server_picker.dart';
import '../features/settings/gateway_login_page.dart';
import '../shared/language_options.dart';
import '../shared/immersive.dart';
import '../shared/localization.dart';
import '../shared/poster_background.dart';
import '../shared/widgets.dart';
import 'theme.dart';

const _compactSidebarWidth = 76.0;

class AppShell extends ConsumerWidget {
  const AppShell({
    required this.shell,
    this.backLocation,
    this.immersiveRoutePath,
    this.isHomeRoute = false,
    this.isLibraryRootRoute = false,
    this.isDownloadsRootRoute = false,
    this.detailBackgroundSpec,
    super.key,
  });
  final StatefulNavigationShell shell;
  final String? backLocation;
  final String? immersiveRoutePath;
  final bool isHomeRoute;
  final bool isLibraryRootRoute;
  final bool isDownloadsRootRoute;
  final DetailBackgroundSpec? detailBackgroundSpec;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final window = ref.watch(desktopWindowProvider);
    final settings = ref.watch(settingsProvider);
    final posterBackground = detailBackgroundSpec != null
        ? watchDetailPosterBackground(ref, detailBackgroundSpec)
        : immersiveRoutePath != null
        ? watchOfflineDetailPosterBackground(ref, immersiveRoutePath) ??
              watchHomePosterBackground(ref)
        : isHomeRoute || isLibraryRootRoute || isDownloadsRootRoute
        ? watchHomePosterBackground(ref)
        : null;
    final activeServer =
        isLibraryRootRoute || isHomeRoute || detailBackgroundSpec != null
        ? ref.watch(activeServerProvider)
        : null;
    final serverConfigured =
        activeServer != null &&
        ref.watch(mediaServerClientProvider(activeServer)).isConfigured;
    final canRefreshHome = isHomeRoute && serverConfigured;
    final detailSpec = detailBackgroundSpec;
    final immersiveRoute = detailSpec != null
        ? '/library/${detailSpec.itemId}'
        : immersiveRoutePath ??
              (isHomeRoute && posterBackground != null ? '/home' : null);
    final overArtworkTheme = ref.watch(appThemesProvider).dark;
    final l = context.l10n;
    final showDownloads = isOfflineDownloadsSupported;
    final activeDownloadCount = showDownloads
        ? ref.watch(activeDownloadCountProvider)
        : 0;
    if (showDownloads) {
      // Keep offline progress sync alive while the shell is mounted.
      ref.watch(offlineProgressSyncProvider);
    }
    final isOffline =
        showDownloads &&
        ref.watch(downloadNetworkTypeProvider) == DownloadNetworkType.none;
    final showMiniCastBar =
        isDlnaCastSupported &&
        ref.watch(castControllerProvider.select((s) => s.isCasting));
    final labels = [
      l.home,
      l.library,
      if (showDownloads) l.downloads,
      l.settings,
    ];
    final icons = [
      FLucideIcons.house,
      FLucideIcons.film,
      if (showDownloads) FLucideIcons.download,
      FLucideIcons.settings2,
    ];
    final downloadsBranchIndex = showDownloads ? 2 : -1;
    return ListenableBuilder(
      listenable: window,
      builder: (context, _) => LayoutBuilder(
        builder: (context, constraints) {
          final mobile = constraints.maxWidth < mobileBreakpoint;
          // Keep the library/downloads navigator origin fixed across detail
          // transitions so Hero poster flights never jump by the header height.
          final mobileLibrary =
              mobile &&
              ((backLocation == null &&
                      (isLibraryRootRoute ||
                          isDownloadsRootRoute ||
                          detailBackgroundSpec != null)) ||
                  immersiveRoutePath != null);
          final compact =
              constraints.maxWidth < 1024 || settings.compactSidebar;
          final sidebarWidth = mobile
              ? 0.0
              : (compact ? _compactSidebarWidth : 200.0);
          final theme = context.theme;
          final colors = theme.colors;
          final dark = colors.brightness == Brightness.dark;
          final bottomNavigation = mobile
              ? GlassTabBar.bottom(
                  selectedIndex: shell.currentIndex,
                  onTabSelected: shell.goBranch,
                  horizontalPadding: 16,
                  verticalPadding: 10,
                  iconSize: 23,
                  selectedIconColor: colors.primary,
                  selectedLabelColor: colors.primary,
                  tabs: [
                    for (var i = 0; i < labels.length; i++)
                      GlassTab(
                        icon:
                            i == downloadsBranchIndex && activeDownloadCount > 0
                            ? _TabBadgeIcon(
                                icon: icons[i],
                                count: activeDownloadCount,
                                color: colors.primary,
                                foreground: colors.primaryForeground,
                              )
                            : Icon(icons[i]),
                        label: labels[i],
                      ),
                  ],
                )
              : null;
          final dividerColor = dark
              ? colors.border
              : colors.foreground.withValues(alpha: 0.09);
          final sidebarActiveFill = colors.foreground.withValues(
            alpha: dark ? 0.115 : 0.045,
          );
          final showTitleBar = window.available && !window.fullScreen;
          final macControlsInSidebar = showTitleBar && window.macOS && !mobile;
          final logoAtWindowTop = showTitleBar && !macControlsInSidebar;
          // The custom title bar remains on desktop below the mobile breakpoint.
          final immersiveDesktop =
              showTitleBar && !mobile && immersiveRoute != null;
          final immersiveMobile =
              immersiveRoute != null &&
              mobile &&
              (backLocation == null || immersiveRoutePath != null);
          final overlayHeader =
              immersiveMobile || (immersiveRoute != null && !showTitleBar);
          final titleBarInset = immersiveDesktop ? DesktopTitleBar.height : 0.0;
          final refreshHomeButton = FButton.icon(
            key: const ValueKey('home-refresh'),
            variant: .ghost,
            size: .sm,
            semanticsLabel: l.refresh,
            onPress: () => refreshHome(ref),
            child: const Icon(FLucideIcons.refreshCw),
          );
          final detailHeading = detailSpec == null
              ? null
              : Builder(
                  builder: (context) => Row(
                    children: [
                      FButton.icon(
                        key: const ValueKey('detail-back'),
                        variant: .ghost,
                        size: .sm,
                        semanticsLabel: l.back,
                        onPress: () => popDetailRoute(context),
                        child: const Icon(FLucideIcons.arrowLeft),
                      ),
                      SizedBox(width: mobile && showTitleBar ? 4 : 12),
                      Expanded(child: DetailHeaderTitle(spec: detailSpec)),
                    ],
                  ),
                );
          void popBackLocation() {
            if (context.canPop()) {
              context.pop();
            } else {
              context.go(backLocation!);
            }
          }

          FHeaderAction nestedBackButton() => FHeaderAction.back(
            key: const ValueKey('appbar-back'),
            semanticsLabel: l.back,
            semanticsTooltip: l.back,
            onPress: popBackLocation,
          );
          Widget titleBarBackButton() => FButton.icon(
            key: const ValueKey('appbar-back'),
            variant: .ghost,
            size: .sm,
            semanticsLabel: l.back,
            onPress: popBackLocation,
            child: const Icon(FLucideIcons.arrowLeft),
          );
          Widget? refreshAction(bool library) => library
              ? serverConfigured
                    ? FButton.icon(
                        key: const ValueKey('library-refresh'),
                        variant: .ghost,
                        size: .sm,
                        semanticsLabel: l.refresh,
                        onPress: () => ref.invalidate(libraryViewsProvider),
                        child: const Icon(FLucideIcons.refreshCw),
                      )
                    : null
              : canRefreshHome
              ? refreshHomeButton
              : null;
          DesktopTitleBar windowHeader({
            Widget? libraryToolbar,
            bool library = false,
          }) {
            final title = _HeaderTitle(
              library ? l.library : labels[shell.currentIndex],
            );
            final leading = !library && detailHeading != null
                ? detailHeading
                : !library && backLocation != null && immersiveDesktop
                ? Row(
                    children: [
                      titleBarBackButton(),
                      const SizedBox(width: 12),
                      Expanded(
                        child: IgnorePointer(
                          child: Builder(
                            builder: (context) => DefaultTextStyle(
                              style: context.theme.typography.body.lg.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                              child: title,
                            ),
                          ),
                        ),
                      ),
                    ],
                  )
                : mobile
                ? Row(
                    children: [
                      if (backLocation != null) ...[
                        titleBarBackButton(),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: IgnorePointer(
                          child: Builder(
                            builder: (context) => DefaultTextStyle(
                              style: context.theme.typography.body.lg.copyWith(
                                fontWeight: FontWeight.w600,
                              ),
                              child: title,
                            ),
                          ),
                        ),
                      ),
                    ],
                  )
                : null;
            return DesktopTitleBar(
              key: mobile && (library || detailHeading == null)
                  ? const ValueKey('mobile-header')
                  : null,
              showMacWindowControls: !macControlsInSidebar,
              leading: leading == null
                  ? null
                  : Padding(
                      padding: EdgeInsetsDirectional.only(
                        start: mobile
                            ? (window.macOS
                                  ? 0
                                  : leading == detailHeading ||
                                        backLocation != null
                                  ? 8
                                  : pagePadding(context))
                            : 32,
                        end: 8,
                      ),
                      child: leading,
                    ),
              libraryServerMaxWidth: mobile ? 100 : 180,
              pageActions: [
                ?libraryToolbar,
                if (mobile || immersiveDesktop) ?refreshAction(library),
              ],
              controller: window,
              libraryServerAction: isHomeRoute && !library
                  ? const LibraryServerAction(compact: true)
                  : null,
              language: settings.language,
              onLanguageChanged: mobile
                  ? null
                  : (language) => _update(
                      context,
                      ref,
                      (value) => value.copyWith(language: language),
                    ),
              onToggleTheme: () => _update(
                context,
                ref,
                (value) => value.copyWith(
                  themeMode: dark ? ThemeMode.light : ThemeMode.dark,
                ),
              ),
            );
          }

          final wideTitleBar = showTitleBar && !mobile ? windowHeader() : null;
          Widget pageHeader({Widget? libraryToolbar, bool library = false}) {
            if (mobile && showTitleBar) {
              return windowHeader(
                libraryToolbar: libraryToolbar,
                library: library,
              );
            }
            return Builder(
              builder: (headerContext) {
                final pad = pagePadding(headerContext);
                return FHeader(
                  key: ValueKey(
                    mobile
                        ? 'mobile-header'
                        : isHomeRoute
                        ? 'desktop-home-header'
                        : 'desktop-detail-header',
                  ),
                  style: .delta(
                    padding: .value(EdgeInsets.fromLTRB(pad, 8, pad, 10)),
                  ),
                  title: library
                      ? _HeaderTitle(l.library)
                      : detailHeading ??
                            _HeaderTitle(labels[shell.currentIndex]),
                  suffixes: [
                    if (isHomeRoute && !library)
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 160),
                        child: const LibraryServerAction(compact: true),
                      ),
                    if (libraryToolbar != null) ...[
                      libraryToolbar,
                      const SizedBox(width: 8),
                    ],
                    ?refreshAction(library),
                    if (kIsWeb && isHomeRoute && !library)
                      const GatewaySignOutButton(),
                  ],
                );
              },
            );
          }

          final safeTop = !window.available && !immersiveMobile && !mobileLibrary;
          final viewPadding = MediaQuery.paddingOf(context);
          final chromeOffset = Offset(
            sidebarWidth + viewPadding.left,
            safeTop ? viewPadding.top : 0.0,
          );
          return WindowPosterBackgroundScope(
            active: posterBackground != null,
            shellHosted: true,
            background: posterBackground,
            windowSize: constraints.biggest,
            chromeOffset: chromeOffset,
            sidebarBlurSigma: 64,
            child: Stack(
              fit: StackFit.expand,
              children: [
                PosterWindowBackground(
                  background: posterBackground,
                  blurSigma: 20,
                  sidebarBlurSigma: 64,
                  sidebarWidth: sidebarWidth,
                ),
                SafeArea(
                  top: safeTop,
                  child: Row(
                    children: [
                      AnimatedSize(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        alignment: Alignment.topLeft,
                        child: SizedBox(
                          width: sidebarWidth,
                          child: mobile
                              ? null
                              : FSidebar(
                                  style: .delta(
                                    headerPadding: .value(EdgeInsets.zero),
                                    decoration: .boxDelta(
                                      color: null,
                                      border: const Border(),
                                    ),
                                    groupStyle: .delta(
                                      itemStyle: .delta(
                                        backgroundColor: FVariants(
                                          const Color(0x00000000),
                                          variants: {
                                            [.selected, .hovered, .pressed]:
                                                sidebarActiveFill,
                                            [.disabled]: const Color(
                                              0x00000000,
                                            ),
                                          },
                                        ),
                                      ),
                                    ),
                                    constraints: BoxConstraints.tightFor(
                                      width: sidebarWidth,
                                    ),
                                  ),
                                  header: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      if (macControlsInSidebar)
                                        SizedBox(
                                          height: DesktopTitleBar.height,
                                          child: Align(
                                            alignment: Alignment.centerLeft,
                                            child: SizedBox(
                                              width: _compactSidebarWidth,
                                              child: Center(
                                                child: _MacWindowControls(
                                                  controller: window,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      Padding(
                                        padding: EdgeInsets.fromLTRB(
                                          compact ? 16 : 24,
                                          logoAtWindowTop ? 16 : 28,
                                          compact ? 16 : 24,
                                          logoAtWindowTop ? 16 : 24,
                                        ),
                                        child: Align(
                                          alignment: compact
                                              ? Alignment.center
                                              : Alignment.centerLeft,
                                          child: Image.asset(
                                            dark
                                                ? 'assets/icons/sakuga-dark.png'
                                                : 'assets/icons/sakuga.png',
                                            key: const ValueKey('sidebar-logo'),
                                            width: 32,
                                            height: 32,
                                            semanticLabel: l.appTitle,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  children: [
                                    FSidebarGroup(
                                      children: [
                                        for (var i = 0; i < labels.length; i++)
                                          FSidebarItem(
                                            icon: compact
                                                ? Expanded(
                                                    child: Center(
                                                      child:
                                                          i ==
                                                                  downloadsBranchIndex &&
                                                              activeDownloadCount >
                                                                  0
                                                          ? _TabBadgeIcon(
                                                              icon: icons[i],
                                                              count:
                                                                  activeDownloadCount,
                                                              color: colors
                                                                  .primary,
                                                              foreground: colors
                                                                  .primaryForeground,
                                                            )
                                                          : Icon(
                                                              icons[i],
                                                              semanticLabel:
                                                                  labels[i],
                                                            ),
                                                    ),
                                                  )
                                                : i == downloadsBranchIndex &&
                                                      activeDownloadCount > 0
                                                ? _TabBadgeIcon(
                                                    icon: icons[i],
                                                    count: activeDownloadCount,
                                                    color: colors.primary,
                                                    foreground: colors
                                                        .primaryForeground,
                                                  )
                                                : Icon(icons[i]),
                                            label: compact
                                                ? null
                                                : Text(labels[i]),
                                            selected: shell.currentIndex == i,
                                            onPress: () => shell.goBranch(i),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                        ),
                      ),
                      Expanded(
                        child: ClipRect(
                          child: DecoratedBox(
                            position: DecorationPosition.foreground,
                            decoration: mobile
                                ? const BoxDecoration()
                                : BoxDecoration(
                                    border: Border(
                                      left: BorderSide(
                                        color: dividerColor,
                                        width: theme.style.borderWidth,
                                      ),
                                    ),
                                  ),
                            child: Stack(
                              children: [
                                Positioned.fill(
                                  top: wideTitleBar != null && !immersiveDesktop
                                      ? DesktopTitleBar.height
                                      : 0,
                                  child: FScaffold(
                                    scaffoldStyle: .delta(
                                      backgroundColor: const Color(0x00000000),
                                      sidebarBackgroundColor: const Color(
                                        0x00000000,
                                      ),
                                    ),
                                    childPad: false,
                                    header:
                                        backLocation != null &&
                                            !overlayHeader &&
                                            !immersiveDesktop
                                        ? mobile && showTitleBar
                                              ? pageHeader()
                                              : FHeader.nested(
                                                  title: Text(
                                                    labels[shell.currentIndex],
                                                  ),
                                                  titleAlignment:
                                                      AlignmentDirectional
                                                          .centerStart,
                                                  prefixes: [
                                                    nestedBackButton(),
                                                  ],
                                                )
                                        : mobile &&
                                              !overlayHeader &&
                                              !isLibraryRootRoute &&
                                              !isDownloadsRootRoute
                                        ? pageHeader()
                                        : null,
                                    child: _BottomNavigationOverlay(
                                      bar: bottomNavigation,
                                      miniCastBar: showMiniCastBar
                                          ? const MiniCastBar()
                                          : null,
                                      child: _immersiveContent(
                                        ref,
                                        route: immersiveDesktop || overlayHeader
                                            ? immersiveRoute
                                            : null,
                                        titleBarInset: titleBarInset,
                                        keepImmersiveLayout: mobileLibrary,
                                        header: overlayHeader
                                            ? ImmersiveChrome(
                                                route: immersiveRoute,
                                                overArtworkTheme:
                                                    overArtworkTheme,
                                                // FHeader already applies the top safe area.
                                                child:
                                                    backLocation != null &&
                                                        !showTitleBar
                                                    ? FHeader.nested(
                                                        title: Text(
                                                          labels[shell
                                                              .currentIndex],
                                                        ),
                                                        titleAlignment:
                                                            AlignmentDirectional
                                                                .centerStart,
                                                        prefixes: [
                                                          nestedBackButton(),
                                                        ],
                                                      )
                                                    : pageHeader(),
                                              )
                                            : null,
                                        child: LibraryHeaderScope(
                                          mobileHeaderBuilder:
                                              mobile && backLocation == null
                                              ? (toolbar) => pageHeader(
                                                  libraryToolbar: toolbar,
                                                  library: isLibraryRootRoute,
                                                )
                                              : null,
                                          child: Stack(
                                            fit: StackFit.expand,
                                            children: [
                                              shell,
                                              if (isOffline &&
                                                  downloadsBranchIndex >= 0 &&
                                                  shell.currentIndex !=
                                                      downloadsBranchIndex)
                                                Positioned(
                                                  top: overlayHeader ? 56 : 8,
                                                  left: 16,
                                                  right: 16,
                                                  child: _OfflineStatusBanner(
                                                    onGoDownloads: () =>
                                                        shell.goBranch(
                                                          downloadsBranchIndex,
                                                        ),
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                if (wideTitleBar != null)
                                  Positioned(
                                    top: 0,
                                    left: 0,
                                    right: 0,
                                    child: immersiveDesktop
                                        ? ImmersiveChrome(
                                            route: immersiveRoute,
                                            overArtworkTheme: overArtworkTheme,
                                            child: wideTitleBar,
                                          )
                                        : wideTitleBar,
                                  ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _BottomNavigationOverlay extends StatelessWidget {
  const _BottomNavigationOverlay({
    required this.bar,
    required this.child,
    this.miniCastBar,
  });

  final GlassTabBar? bar;
  final Widget? miniCastBar;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final visibleBar = keyboardOpen ? null : bar;
    final visibleCast = keyboardOpen ? null : miniCastBar;
    final navHeight = visibleBar?.preferredSize.height ?? 0;
    final castInset = visibleCast == null
        ? 0.0
        : (visibleBar != null
              ? MiniCastBar.reservedHeight
              : MiniCastBar.reservedHeight + 8);
    return Stack(
      fit: StackFit.expand,
      children: [
        PageBottomOverlay(
          inset: navHeight + castInset,
          child: child,
        ),
        if (visibleCast != null)
          Positioned(
            bottom: visibleBar != null ? navHeight + 8 : 16,
            left: 12,
            right: 12,
            child: Align(
              alignment: Alignment.bottomCenter,
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: visibleBar != null ? 440 : 560,
                ),
                child: visibleCast,
              ),
            ),
          ),
        if (visibleBar != null)
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: Align(
              alignment: Alignment.bottomCenter,
              heightFactor: 1,
              child: SizedBox(
                width: 440,
                child: GlassTheme(
                  data: GlassThemeData(
                    brightness: context.theme.colors.brightness,
                  ),
                  child: visibleBar,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Wraps the routed pages so artwork can extend under the
/// window chrome, and tracks whether it has scrolled away from under it.
Widget _immersiveContent(
  WidgetRef ref, {
  required String? route,
  required double titleBarInset,
  required bool keepImmersiveLayout,
  required Widget? header,
  required Widget child,
}) {
  final tracked = NotificationListener<ScrollUpdateNotification>(
    onNotification: (notification) {
      if (route != null &&
          notification.depth == 0 &&
          notification.metrics.axis == Axis.vertical) {
        ref
            .read(immersiveScrolledProvider(route).notifier)
            .set(notification.metrics.pixels > 4);
      }
      return false;
    },
    child: child,
  );
  // Keep the routed subtree in the same position even when chrome changes;
  // replacing it mid-transition would interrupt a poster Hero flight.
  return _OverlaidHeader(
    active: route != null || keepImmersiveLayout,
    header: header,
    top: titleBarInset,
    child: tracked,
  );
}

/// Lays the page header over the artwork and reserves the combined height
/// of the header and any custom window title bar.
class _OverlaidHeader extends StatefulWidget {
  const _OverlaidHeader({
    required this.active,
    required this.header,
    required this.top,
    required this.child,
  });

  final bool active;
  final Widget? header;
  final double top;
  final Widget child;

  @override
  State<_OverlaidHeader> createState() => _OverlaidHeaderState();
}

class _OverlaidHeaderState extends State<_OverlaidHeader> {
  final _headerKey = GlobalKey();
  double _height = 0;

  @override
  void initState() {
    super.initState();
    _scheduleMeasure();
  }

  @override
  void didUpdateWidget(covariant _OverlaidHeader oldWidget) {
    super.didUpdateWidget(oldWidget);
    _scheduleMeasure();
  }

  void _scheduleMeasure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final height = _headerKey.currentContext?.size?.height;
      if (height != null && height != _height) {
        setState(() => _height = height);
      }
    });
  }

  @override
  Widget build(BuildContext context) => Stack(
    children: [
      Positioned.fill(
        child: ImmersiveScope(
          active: widget.active,
          topInset: widget.top + (widget.header == null ? 0 : _height),
          child: widget.child,
        ),
      ),
      if (widget.header case final header?)
        Positioned(
          top: widget.top,
          left: 0,
          right: 0,
          child: NotificationListener<SizeChangedLayoutNotification>(
            onNotification: (_) {
              _scheduleMeasure();
              return true;
            },
            child: SizeChangedLayoutNotifier(
              child: KeyedSubtree(key: _headerKey, child: header),
            ),
          ),
        ),
    ],
  );
}

Future<void> _update(
  BuildContext context,
  WidgetRef ref,
  AppSettings Function(AppSettings) transform,
) async {
  try {
    await ref.read(settingsProvider.notifier).update(transform);
  } catch (error) {
    if (context.mounted) notifyUser(context, failureMessage(context, error));
  }
}

/// Fades the mobile header title between the branch labels, matching the
/// transition of the page below it instead of swapping the text abruptly.
class _HeaderTitle extends StatelessWidget {
  const _HeaderTitle(this.label);
  final String label;
  @override
  Widget build(BuildContext context) => AnimatedSwitcher(
    duration: const Duration(milliseconds: 180),
    // The header stretches the title to the full width of an Expanded. The
    // default switcher layout centres its children, which would centre the
    // title, so keep the incoming and outgoing labels start aligned.
    layoutBuilder: (current, previous) => Stack(
      alignment: AlignmentDirectional.centerStart,
      children: [...previous, ?current],
    ),
    child: Text(
      label,
      key: ValueKey(label),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
  );
}

class DesktopTitleBar extends StatelessWidget {
  const DesktopTitleBar({
    required this.controller,
    this.language = 'system',
    this.onLanguageChanged,
    this.onToggleTheme,
    this.libraryServerAction,
    this.libraryServerMaxWidth = 180,
    this.leading,
    this.pageActions = const [],
    this.showMacWindowControls = true,
    super.key,
  });

  static const height = 48.0;

  final DesktopWindowController controller;
  final bool showMacWindowControls;
  final Widget? leading;

  final List<Widget> pageActions;
  final String language;
  final Future<void> Function(String language)? onLanguageChanged;
  final Future<void> Function()? onToggleTheme;
  final Widget? libraryServerAction;
  final double libraryServerMaxWidth;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return SizedBox(
      height: height,
      child: Row(
        children: [
          if (controller.macOS && showMacWindowControls) ...[
            const SizedBox(width: 12),
            _MacWindowControls(controller: controller),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  key: const ValueKey('window-drag-region'),
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (_) => controller.drag(),
                  onDoubleTap: controller.toggleMaximize,
                ),
                // Page actions take precedence over window gestures.
                ?leading,
              ],
            ),
          ),
          for (final action in pageActions)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: action,
            ),
          if (libraryServerAction case final action?)
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: libraryServerMaxWidth),
              child: action,
            ),
          if (onLanguageChanged != null)
            _LanguageMenu(
              key: const ValueKey('language-menu'),
              label: l.language,
              language: language,
              onChanged: onLanguageChanged!,
            ),
          if (onToggleTheme != null)
            _TitleAction(
              key: const ValueKey('toggle-theme'),
              label: l.theme,
              icon: context.theme.colors.brightness == Brightness.dark
                  ? FLucideIcons.sun
                  : FLucideIcons.moon,
              callback: onToggleTheme!,
            ),
          if (!controller.macOS) ...[
            _WindowButton(l.minimize, FLucideIcons.minus, controller.minimize),
            _WindowButton(
              controller.maximized ? l.restore : l.maximize,
              controller.maximized ? FLucideIcons.copy : FLucideIcons.square,
              controller.toggleMaximize,
            ),
            _WindowButton(l.close, FLucideIcons.x, controller.close),
          ],
        ],
      ),
    );
  }
}

class _TitleAction extends StatelessWidget {
  const _TitleAction({
    required this.label,
    required this.icon,
    required this.callback,
    super.key,
  });
  final String label;
  final IconData icon;
  final Future<void> Function() callback;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: FButton.icon(
      variant: .ghost,
      size: .xs,
      semanticsLabel: label,
      onPress: callback,
      child: Icon(icon, size: 16),
    ),
  );
}

class _LanguageMenu extends StatelessWidget {
  const _LanguageMenu({
    required this.label,
    required this.language,
    required this.onChanged,
    super.key,
  });
  final String label;
  final String language;
  final Future<void> Function(String language) onChanged;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: FPopoverMenu(
      menuAnchor: Alignment.topRight,
      childAnchor: Alignment.bottomRight,
      menuBuilder: (context, controller, _) => [
        FItemGroup(
          children: [
            for (final (value, text) in languageOptions(context))
              FItem(
                key: ValueKey('language-option-$value'),
                title: Text(text),
                selected: language == value,
                suffix: language == value
                    ? const Icon(FLucideIcons.check, size: 16)
                    : null,
                onPress: () {
                  controller.hide();
                  onChanged(value);
                },
              ),
          ],
        ),
      ],
      builder: (context, controller, _) => FButton.icon(
        variant: .ghost,
        size: .xs,
        semanticsLabel: label,
        onPress: controller.toggle,
        child: const Icon(FLucideIcons.languages, size: 16),
      ),
    ),
  );
}

class _WindowButton extends StatelessWidget {
  const _WindowButton(this.label, this.icon, this.callback);
  final String label;
  final IconData icon;
  final Future<void> Function() callback;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(4),
    child: FButton.icon(
      variant: .ghost,
      semanticsLabel: label,
      onPress: () async {
        try {
          await callback();
        } catch (e) {
          if (context.mounted) notifyUser(context, failureMessage(context, e));
        }
      },
      child: Icon(icon, size: 16),
    ),
  );
}

class _MacWindowControls extends StatefulWidget {
  const _MacWindowControls({required this.controller});
  final DesktopWindowController controller;

  @override
  State<_MacWindowControls> createState() => _MacWindowControlsState();
}

class _MacWindowControlsState extends State<_MacWindowControls> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final controller = widget.controller;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _MacWindowButton(
            key: const ValueKey('mac-close'),
            label: l.close,
            color: const Color(0xffff5f57),
            callback: controller.close,
            glyph: _MacWindowGlyph.close,
            hovered: _hovered,
          ),
          _MacWindowButton(
            key: const ValueKey('mac-minimize'),
            label: l.minimize,
            color: const Color(0xffffbd2e),
            callback: controller.minimize,
            glyph: _MacWindowGlyph.minimize,
            hovered: _hovered,
          ),
          _MacWindowButton(
            key: const ValueKey('mac-maximize'),
            label: controller.maximized ? l.restore : l.maximize,
            color: const Color(0xff28c840),
            callback: controller.toggleMaximize,
            glyph: _MacWindowGlyph.maximize,
            hovered: _hovered,
            maximized: controller.maximized,
          ),
        ],
      ),
    );
  }
}

enum _MacWindowGlyph { close, minimize, maximize }

class _MacWindowGlyphPainter extends CustomPainter {
  const _MacWindowGlyphPainter(this.glyph, this.maximized);
  final _MacWindowGlyph glyph;
  final bool maximized;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 12, size.height / 12);
    final paint = Paint()
      ..color = const Color(0x99000000)
      ..strokeWidth = 1.15
      ..strokeCap = StrokeCap.round;
    switch (glyph) {
      case _MacWindowGlyph.close:
        canvas.drawLine(const Offset(3.8, 3.8), const Offset(8.2, 8.2), paint);
        canvas.drawLine(const Offset(8.2, 3.8), const Offset(3.8, 8.2), paint);
      case _MacWindowGlyph.minimize:
        canvas.drawLine(const Offset(3, 6), const Offset(9, 6), paint);
      case _MacWindowGlyph.maximize:
        final path = Path();
        if (maximized) {
          path.moveTo(5, 5);
          path.lineTo(1.5, 5);
          path.lineTo(5, 1.5);
          path.close();
          path.moveTo(7, 7);
          path.lineTo(10.5, 7);
          path.lineTo(7, 10.5);
        } else {
          path.moveTo(3, 3);
          path.lineTo(7, 3);
          path.lineTo(3, 7);
          path.close();
          path.moveTo(9, 9);
          path.lineTo(5, 9);
          path.lineTo(9, 5);
        }
        path.close();
        canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_MacWindowGlyphPainter oldDelegate) =>
      glyph != oldDelegate.glyph || maximized != oldDelegate.maximized;
}

class _MacWindowButton extends StatelessWidget {
  const _MacWindowButton({
    required this.label,
    required this.color,
    required this.callback,
    required this.glyph,
    required this.hovered,
    this.maximized = false,
    super.key,
  });
  final String label;
  final Color color;
  final _MacWindowGlyph glyph;
  final bool hovered;
  final bool maximized;
  final Future<void> Function() callback;
  @override
  Widget build(BuildContext context) {
    void invoke() {
      callback().catchError((error) {
        if (context.mounted) {
          notifyUser(context, failureMessage(context, error));
        }
      });
    }

    return Semantics(
      button: true,
      label: label,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.basic,
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              invoke();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: invoke,
          child: SizedBox(
            width: 20,
            height: 24,
            child: Center(
              child: DecoratedBox(
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                child: SizedBox(
                  width: 12,
                  height: 12,
                  child: hovered
                      ? CustomPaint(
                          key: ValueKey('mac-glyph-${glyph.name}'),
                          painter: _MacWindowGlyphPainter(glyph, maximized),
                        )
                      : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TabBadgeIcon extends StatelessWidget {
  const _TabBadgeIcon({
    required this.icon,
    required this.count,
    required this.color,
    required this.foreground,
  });

  final IconData icon;
  final int count;
  final Color color;
  final Color foreground;

  @override
  Widget build(BuildContext context) => Stack(
    clipBehavior: Clip.none,
    children: [
      Icon(icon),
      Positioned(
        top: -4,
        right: -8,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
          constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.center,
          child: Text(
            count > 99 ? '99+' : '$count',
            style: TextStyle(
              color: foreground,
              fontSize: 9,
              fontWeight: FontWeight.w700,
              height: 1.1,
            ),
          ),
        ),
      ),
    ],
  );
}

class _OfflineStatusBanner extends StatelessWidget {
  const _OfflineStatusBanner({required this.onGoDownloads});

  final VoidCallback onGoDownloads;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    return Container(
      key: const ValueKey('offline-status-banner'),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colors.card.withValues(alpha: 0.94),
        borderRadius: theme.style.borderRadius.md,
        border: Border.all(color: colors.border),
      ),
      child: Row(
        children: [
          Icon(FLucideIcons.wifiOff, size: 15, color: colors.mutedForeground),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              l.downloadOfflineBanner,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.typography.body.xs,
            ),
          ),
          const SizedBox(width: 8),
          FButton(
            size: .sm,
            variant: .outline,
            mainAxisSize: MainAxisSize.min,
            onPress: onGoDownloads,
            child: Text(l.downloadGoToDownloads),
          ),
        ],
      ),
    );
  }
}
