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
import '../features/update/update_service.dart';
import '../shared/language_options.dart';
import '../shared/immersive.dart';
import '../shared/localization.dart';
import '../shared/poster_background.dart';
import '../shared/widgets.dart';
import 'theme.dart';

part 'shell_chrome.dart';
part 'shell_title_bar.dart';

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
    if (isAppUpdateCheckSupported) {
      ref.read(updateControllerProvider.notifier).scheduleStartupCheck();
    }
    final hasUnreadUpdate = ref.watch(hasUnreadAppUpdateProvider);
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
    final settingsBranchIndex = labels.length - 1;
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
                            : i == settingsBranchIndex && hasUnreadUpdate
                            ? _TabDotBadgeIcon(
                                icon: icons[i],
                                color: colors.destructive,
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
                                                          : i ==
                                                                    settingsBranchIndex &&
                                                                hasUnreadUpdate
                                                          ? _TabDotBadgeIcon(
                                                              icon: icons[i],
                                                              color: colors
                                                                  .destructive,
                                                              semanticLabel:
                                                                  labels[i],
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
                                                : i == settingsBranchIndex &&
                                                      hasUnreadUpdate
                                                ? _TabDotBadgeIcon(
                                                    icon: icons[i],
                                                    color: colors.destructive,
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
