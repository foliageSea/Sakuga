import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sakuga/app/app.dart';
import 'package:sakuga/app/router.dart';
import 'package:sakuga/app/shell.dart';
import 'package:sakuga/app/theme.dart';
import 'package:sakuga/core/logging/log_export_service.dart';
import 'package:sakuga/core/runtime_environment.dart';
import 'package:sakuga/core/settings/settings.dart';
import 'package:sakuga/core/window/desktop_window.dart';
import 'package:sakuga/data/media_server/server_repository.dart';
import 'package:sakuga/features/settings/server_config_files.dart';
import 'package:sakuga/features/settings/settings_page.dart';

import 'fakes.dart';

class TestViewSize {
  const TestViewSize(this.width, this.height);
  final double width;
  final double height;
}

Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 200));
  }
}

ProviderContainer appContainer({
  FakeWindow? window,
  MemorySettings? settingsRepository,
  ServerRepository? serverRepository,
  LogExportService? logExporter,
  ServerConfigFiles? serverConfigFiles,
  RuntimeEnvironment? environment,
  AppSettings settings = const AppSettings(language: 'en'),
}) => ProviderContainer(
  overrides: [
    if (environment != null)
      runtimeEnvironmentProvider.overrideWithValue(environment),
    initialSettingsProvider.overrideWithValue(settings),
    settingsRepositoryProvider.overrideWithValue(
      settingsRepository ?? MemorySettings(),
    ),
    desktopWindowProvider.overrideWithValue(window ?? FakeWindow()),
    serverRepositoryProvider.overrideWithValue(
      serverRepository ?? MemoryServerRepository(),
    ),
    logExportServiceProvider.overrideWithValue(
      logExporter ?? FakeLogExporter(),
    ),
    if (serverConfigFiles != null)
      serverConfigFilesProvider.overrideWithValue(serverConfigFiles),
    packageInfoProvider.overrideWith(
      (ref) async => PackageInfo(
        appName: 'Sakuga',
        packageName: 'sakuga',
        version: '0.1.0',
        buildNumber: '1',
      ),
    ),
  ],
);

void main() {
  testWidgets('app boots to home and navigates all branches', (tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(bottom: 34);
    addTearDown(tester.view.resetPadding);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final container = appContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const SakugaApp()),
    );
    await settle(tester);
    expect(tester.takeException(), isNull);

    final bar = find.byType(GlassTabBar);
    final router = container.read(routerProvider);
    expect(tester.getRect(bar).bottom, 900 - 34);
    expect(tester.widget<GlassTabBar>(bar).tabs.map((tab) => tab.label), [
      'Home',
      'Library',
      'Settings',
    ]);
    expect(tester.widget<GlassTabBar>(bar).selectedIndex, 0);
    expect(find.text('Search'), findsNothing);

    for (final (label, path, index) in [
      ('Library', '/library', 1),
      ('Settings', '/settings', 2),
      ('Home', '/home', 0),
    ]) {
      await tester.tap(
        find.descendant(of: bar, matching: find.text(label)).first,
      );
      await settle(tester);
      expect(router.routeInformationProvider.value.uri.path, path);
      expect(tester.widget<GlassTabBar>(bar).selectedIndex, index);
      expect(tester.takeException(), isNull, reason: path);
    }

    final settings = container.read(settingsProvider.notifier);
    final homeIcon = find.descendant(
      of: bar,
      matching: find.byIcon(FLucideIcons.house),
    );
    final homeLabel = find.descendant(of: bar, matching: find.text('Home'));
    for (final (mode, brightness, color) in [
      (ThemeMode.light, Brightness.light, AppThemeColor.neutral),
      (ThemeMode.light, Brightness.light, AppThemeColor.violet),
      (ThemeMode.dark, Brightness.dark, AppThemeColor.violet),
    ]) {
      await settings.update(
        (s) => s.copyWith(themeMode: mode, themeColor: color),
      );
      await settle(tester);
      final primary = color.primary(brightness);
      expect(GlassTheme.brightnessOf(tester.element(bar)), brightness);
      // The glass indicator can render separate selected and unselected layers.
      expect(
        tester.elementList(homeIcon).map((e) => IconTheme.of(e).color),
        contains(primary),
      );
      expect(
        tester.widgetList<Text>(homeLabel).map((text) => text.style?.color),
        contains(primary),
      );
    }
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('desktop sidebar stays compact without a title-bar toggle', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final window = FakeWindow(available: true);
    addTearDown(window.dispose);
    final container = appContainer(window: window);
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const SakugaApp()),
    );
    await settle(tester);
    expect(find.byType(GlassTabBar), findsNothing);
    final sidebar = find.byType(FSidebar);
    final logo = find.byKey(const ValueKey('sidebar-logo'));
    final titleBar = find.byType(DesktopTitleBar);
    final sidebarRect = tester.getRect(sidebar);
    final titleBarRect = tester.getRect(titleBar);
    expect(sidebarRect, const Rect.fromLTWH(0, 0, 76, 900));
    expect(titleBarRect.top, sidebarRect.top);
    expect(titleBarRect.left, sidebarRect.right);
    expect(titleBarRect.right, 1280);
    expect(tester.getRect(logo).top - sidebarRect.top, 16);
    expect(find.byType(FSidebarItem), findsNWidgets(3));
    expect(container.read(settingsProvider).compactSidebar, isTrue);
    expect(tester.takeException(), isNull);

    expect(find.byKey(const ValueKey('toggle-compact-sidebar')), findsNothing);
    final dragRegion = find.byKey(const ValueKey('window-drag-region'));
    expect(
      find.descendant(of: dragRegion, matching: find.text('Sakuga')),
      findsNothing,
    );
    await tester.drag(dragRegion, const Offset(80, 0));
    expect(window.drags, 1);
    final point = tester.getCenter(dragRegion);
    await tester.tapAt(point);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tapAt(point);
    await settle(tester);
    expect(window.maximized, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('narrow desktop uses one draggable bar and hides language', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(480, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final window = FakeWindow(available: true);
    addTearDown(window.dispose);
    final container = appContainer(window: window);
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const SakugaApp()),
    );
    container.read(routerProvider).go('/settings');
    await settle(tester);

    final bar = find.byType(DesktopTitleBar);
    final title = find.descendant(of: bar, matching: find.text('Settings'));
    final minimize = find.descendant(
      of: bar,
      matching: find.byIcon(FLucideIcons.minus),
    );
    final language = find.byKey(const ValueKey('language-menu'));
    expect(bar, findsOneWidget);
    expect(
      tester.getRect(bar),
      const Rect.fromLTWH(0, 0, 480, DesktopTitleBar.height),
    );
    expect(tester.getCenter(title).dy, tester.getCenter(minimize).dy);
    expect(language, findsNothing);
    await tester.dragFrom(tester.getCenter(title), const Offset(45, 0));
    expect(window.drags, 1);
    await tester.tap(minimize);
    expect(window.minimizes, 1);

    tester.view.physicalSize = const Size(900, 800);
    await settle(tester);
    expect(language, findsOneWidget);
    expect(find.byType(FSidebar), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  testWidgets('sidebar logo follows the effective app theme', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    final dispatcher = tester.binding.platformDispatcher;
    dispatcher.platformBrightnessTestValue = Brightness.light;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(dispatcher.clearPlatformBrightnessTestValue);
    final container = appContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const SakugaApp()),
    );
    final logo = find.byKey(const ValueKey('sidebar-logo'));
    const lightLogo = AssetImage('assets/icons/sakuga.png');
    const darkLogo = AssetImage('assets/icons/sakuga-dark.png');
    final settings = container.read(settingsProvider.notifier);

    await settle(tester);
    expect(tester.widget<Image>(logo).image, lightLogo);

    dispatcher.platformBrightnessTestValue = Brightness.dark;
    await settle(tester);
    expect(tester.widget<Image>(logo).image, darkLogo);

    await settings.update((s) => s.copyWith(themeMode: ThemeMode.light));
    await settle(tester);
    expect(tester.widget<Image>(logo).image, lightLogo);

    dispatcher.platformBrightnessTestValue = Brightness.light;
    await settings.update((s) => s.copyWith(themeMode: ThemeMode.dark));
    await settle(tester);
    expect(tester.widget<Image>(logo).image, darkLogo);

    await settings.update((s) => s.copyWith(themeMode: ThemeMode.system));
    await settle(tester);
    expect(tester.widget<Image>(logo).image, lightLogo);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });
}
