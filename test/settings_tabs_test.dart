import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:sakuga/app/app.dart';
import 'package:sakuga/app/router.dart';
import 'package:sakuga/core/settings/settings.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';
import 'widget_test.dart' show appContainer, settle;

const _showDiagnosticsTabs = bool.fromEnvironment('SHOW_DIAGNOSTICS_TABS');

void main() {
  test(
    'cast avatar preference defaults off for legacy and invalid settings',
    () {
      expect(AppSettings.fromJson({}).showCastAvatars, isFalse);
      expect(
        AppSettings.fromJson({'showCastAvatars': 'true'}).showCastAvatars,
        isFalse,
      );
    },
  );

  for (final (width, scale, sideBySide) in [
    (1173.0, 1.0, true),
    (320.0, 1.0, false),
    (1173.0, 2.0, false),
  ]) {
    testWidgets('General groups settings at width $width, scale $scale', (
      tester,
    ) async {
      tester.view.physicalSize = Size(width, 740);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final container = appContainer();
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const SakugaApp(),
        ),
      );
      container.read(routerProvider).go('/settings');
      await settle(tester);
      final general = find.text('General');
      await tester.ensureVisible(general);
      await tester.tap(general);
      await settle(tester);

      final language = tester.getRect(
        find.byKey(const ValueKey('language-select')),
      );
      final avatars = tester.getRect(
        find.byKey(const ValueKey('show-cast-avatars')),
      );
      final buffer = tester.getRect(
        find.byKey(const ValueKey('playback-buffer-select')),
      );
      final shortcuts = tester.getRect(find.text('Playback shortcuts'));
      expect(language.bottom, lessThan(avatars.top));
      expect(buffer.bottom, lessThan(shortcuts.top));
      expect(avatars.width, lessThan(45));
      final plus = find.descendant(
        of: find.byKey(const ValueKey('seek-forward-seconds')),
        matching: find.byIcon(FLucideIcons.plus),
      );
      final increment = find.ancestor(of: plus, matching: find.byType(FButton));
      expect(tester.getSize(increment).width, 34);
      if (sideBySide) {
        expect(buffer.top, closeTo(language.top, 1));
        expect(buffer.left, greaterThan(language.right));
      } else {
        expect(buffer.left, closeTo(language.left, 1));
        expect(buffer.top, greaterThan(avatars.bottom));
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('General saves the cast avatars switch in both states', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final repository = MemorySettings();
    final container = appContainer(settingsRepository: repository);
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const SakugaApp()),
    );
    container.read(routerProvider).go('/settings');
    await settle(tester);
    final toggle = find.byKey(const ValueKey('show-cast-avatars'));
    await tester.tap(find.text('Appearance'));
    await settle(tester);
    expect(toggle.hitTestable(), findsNothing);

    await tester.tap(find.text('General'));
    await settle(tester);
    await tester.ensureVisible(toggle);
    expect(tester.widget<FSwitch>(toggle).value, isFalse);
    for (final enabled in [true, false]) {
      await tester.tap(
        enabled ? toggle : find.text('Show cast and crew avatars'),
      );
      await settle(tester);
      expect(tester.widget<FSwitch>(toggle).value, enabled);
      final saved = await repository.load();
      expect(AppSettings.fromJson(saved.toJson()).showCastAvatars, enabled);
    }
  });

  for (final platform in [
    TargetPlatform.macOS,
    TargetPlatform.windows,
    TargetPlatform.linux,
  ]) {
    for (final device in [
      PointerDeviceKind.mouse,
      PointerDeviceKind.trackpad,
    ]) {
      testWidgets(
        'desktop settings tabs use clicks, not $device swipes, on $platform',
        (tester) async {
          tester.view.physicalSize = const Size(1200, 500);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetDevicePixelRatio);
          addTearDown(tester.view.resetPhysicalSize);
          final container = appContainer();
          addTearDown(container.dispose);
          await tester.pumpWidget(
            UncontrolledProviderScope(
              container: container,
              child: const SakugaApp(),
            ),
          );
          container.read(routerProvider).go('/settings');
          await settle(tester);

          final pages = find.descendant(
            of: find.byKey(const ValueKey('settings-tabs')),
            matching: find.byType(PageView),
          );
          final controller = tester.widget<PageView>(pages).controller!;
          final width = tester.getSize(pages).width;
          Future<void> swipe(double direction) async {
            final offset = Offset(direction * width * 0.7, 0);
            if (device == PointerDeviceKind.trackpad) {
              await tester.trackpadFling(pages, offset, 1000);
            } else {
              await tester.drag(pages, offset, kind: device);
            }
            await settle(tester);
          }

          expect(
            find.byKey(const ValueKey('add-server')).hitTestable(),
            findsOneWidget,
          );
          await tester.tap(find.text('General'));
          await settle(tester);
          expect(controller.page, closeTo(1, 0.001));
          await swipe(1);
          expect(controller.page, closeTo(1, 0.001));
          await swipe(-1);
          expect(controller.page, closeTo(1, 0.001));
          await tester.tap(find.text('Appearance'));
          await settle(tester);
          expect(controller.page, closeTo(2, 0.001));
          expect(
            find.byKey(const ValueKey('theme-color-blue')).hitTestable(),
            findsOneWidget,
          );

          final vertical = find
              .descendant(
                of: pages,
                matching: find.byWidgetPredicate(
                  (widget) =>
                      widget is Scrollable &&
                      widget.axisDirection == AxisDirection.down,
                ),
              )
              .hitTestable();
          final position = tester
              .state<ScrollableState>(vertical.first)
              .position;
          expect(position.maxScrollExtent, greaterThan(0));
          await tester.sendEventToBinding(
            PointerScrollEvent(
              position: tester.getCenter(pages),
              scrollDelta: const Offset(0, 150),
            ),
          );
          await settle(tester);
          expect(position.pixels, greaterThan(0));
          expect(controller.page, closeTo(2, 0.001));

          await tester.tap(find.text('General'));
          await settle(tester);
          expect(controller.page, closeTo(1, 0.001));
          expect(
            find.byKey(const ValueKey('language-select')).hitTestable(),
            findsOneWidget,
          );

          expect(
            find.text('Logs'),
            _showDiagnosticsTabs ? findsOneWidget : findsNothing,
          );
          expect(
            find.text('Runtime environment'),
            _showDiagnosticsTabs ? findsOneWidget : findsNothing,
          );
          await tester.ensureVisible(find.text('About Sakuga'));
          await tester.tap(find.text('About Sakuga'));
          await settle(tester);
          final lastTab = _showDiagnosticsTabs ? 5 : 3;
          expect(controller.page, closeTo(lastTab, 0.001));
          await swipe(-1);
          expect(controller.page, closeTo(lastTab, 0.001));
          await swipe(1);
          expect(controller.page, closeTo(lastTab, 0.001));
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox());
          await settle(tester);
        },
        variant: TargetPlatformVariant({platform}),
      );
    }
  }

  testWidgets('overflowing settings tab labels support mouse dragging', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final container = appContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const SakugaApp()),
    );
    container.read(routerProvider).go('/settings');
    await settle(tester);

    final labels = find.descendant(
      of: find.byType(TabBar),
      matching: find.byType(Scrollable),
    );
    final position = tester.state<ScrollableState>(labels).position;
    expect(position.maxScrollExtent, greaterThan(0));
    await tester.drag(
      labels,
      Offset(-position.maxScrollExtent - 50, 0),
      kind: PointerDeviceKind.mouse,
    );
    await settle(tester);
    expect(position.pixels, greaterThan(0));
    expect(find.text('About Sakuga').hitTestable(), findsOneWidget);
    await tester.tap(find.text('About Sakuga'));
    await settle(tester);
    expect(
      find.byKey(const ValueKey('font-notice')).hitTestable(),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  }, variant: TargetPlatformVariant({TargetPlatform.macOS}));
}
