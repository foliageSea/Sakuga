import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';
import 'package:sakuga/app/app.dart';
import 'package:sakuga/app/router.dart';
import 'package:sakuga/core/settings/settings.dart';
import 'package:sakuga/shared/widgets.dart' show Surface;
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';
import 'widget_test.dart' show appContainer, settle;

const _showDiagnosticsTabs = bool.fromEnvironment('SHOW_DIAGNOSTICS_TABS');

const _themeModeLabels = {
  ThemeMode.system: 'System',
  ThemeMode.light: 'Light',
  ThemeMode.dark: 'Dark',
};

const _themeColorLabels = {
  AppThemeColor.neutral: 'Neutral',
  AppThemeColor.blue: 'Blue',
  AppThemeColor.green: 'Green',
  AppThemeColor.violet: 'Violet',
  AppThemeColor.orange: 'Orange',
  AppThemeColor.rose: 'Rose',
};

Finder _themeModeOption(ThemeMode mode) =>
    find.byKey(ValueKey('theme-mode-${mode.name}'));

Finder _themeColorOption(AppThemeColor color) =>
    find.byKey(ValueKey('theme-color-${color.name}'));

Future<void> _openAppearance(
  WidgetTester tester,
  ProviderContainer container,
  double width,
) async {
  tester.view.physicalSize = Size(width, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(container: container, child: const SakugaApp()),
  );
  container.read(routerProvider).go('/settings');
  await settle(tester);
  final appearance = find.text('Appearance');
  await tester.ensureVisible(appearance);
  await tester.tap(appearance);
  await settle(tester);
}

void _expectSingleSelection<T>(Map<T, String> labels, T selected) {
  for (final MapEntry(key: value, value: label) in labels.entries) {
    final node = find.semantics.byLabel(label);
    expect(node, findsOne);
    expect(
      node,
      isSemantics(
        label: label,
        hasSelectedState: true,
        isSelected: value == selected,
        isInMutuallyExclusiveGroup: true,
        hasTapAction: true,
      ),
      reason: '$label should expose its role in the single-selection group',
    );
  }
}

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

      Rect cardRect(String controlKey) => tester.getRect(
        find
            .ancestor(
              of: find.byKey(ValueKey(controlKey)),
              matching: find.byType(Surface),
            )
            .first,
      );
      final languageCard = cardRect('language-select');
      final avatarsCard = cardRect('show-cast-avatars');
      final playbackCard = cardRect('playback-buffer-select');
      expect(languageCard.bottom, lessThan(avatarsCard.top));
      expect(avatarsCard.left, languageCard.left);
      expect(avatarsCard.width, languageCard.width);
      expect(avatarsCard.overlaps(playbackCard), isFalse);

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

  testWidgets('Appearance choices expose and save single selection', (
    tester,
  ) async {
    final repository = MemorySettings();
    final container = appContainer(settingsRepository: repository);
    await _openAppearance(tester, container, 1280);

    var mode = ThemeMode.system;
    var color = AppThemeColor.neutral;
    void expectSelections() {
      _expectSingleSelection(_themeModeLabels, mode);
      _expectSingleSelection(_themeColorLabels, color);
    }

    Future<void> expectSavedSelections() async {
      final saved = await repository.load();
      expect(saved.themeMode, mode);
      expect(saved.themeColor, color);
    }

    expectSelections();
    for (final (nextMode, nextColor) in [
      (ThemeMode.light, AppThemeColor.blue),
      (ThemeMode.dark, AppThemeColor.rose),
      (ThemeMode.system, AppThemeColor.neutral),
    ]) {
      await tester.tap(_themeModeOption(nextMode));
      await settle(tester);
      mode = nextMode;
      expectSelections();
      await expectSavedSelections();

      await tester.tap(_themeColorOption(nextColor));
      await settle(tester);
      color = nextColor;
      expectSelections();
      await expectSavedSelections();
    }
  });

  for (final (width, columns) in [(1280.0, 6), (390.0, 3)]) {
    testWidgets(
      'Appearance at width $width lays out $columns swatches per row',
      (tester) async {
        await _openAppearance(tester, appContainer(), width);
        _expectSingleSelection(_themeColorLabels, AppThemeColor.neutral);

        final segments = [
          for (final mode in _themeModeLabels.keys)
            tester.getRect(_themeModeOption(mode).hitTestable()),
        ];
        for (var i = 1; i < segments.length; i++) {
          final previous = segments[i - 1];
          final current = segments[i];
          expect(current.center.dy, closeTo(previous.center.dy, 1));
          expect(current.width, closeTo(previous.width, 1));
          expect(current.left - previous.right, inInclusiveRange(-1, 6));
        }

        final swatches = _themeColorLabels.entries.map((entry) {
          final option = _themeColorOption(entry.key).hitTestable();
          expect(
            find.descendant(of: option, matching: find.text(entry.value)),
            findsOneWidget,
          );
          return tester.getRect(option);
        }).toList();
        for (var i = 0; i < swatches.length; i++) {
          final column = i % columns;
          final current = swatches[i];
          final rowStart = swatches[i - column];
          expect(current.center.dy, closeTo(rowStart.center.dy, 1));
          if (column > 0) {
            expect(
              current.left,
              greaterThanOrEqualTo(swatches[i - 1].right - 1),
            );
          }
          if (i >= columns) {
            final above = swatches[i - columns];
            expect(current.center.dx, closeTo(above.center.dx, 1));
            expect(current.top, greaterThanOrEqualTo(above.bottom - 1));
          }
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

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

  testWidgets(
    'wide non-desktop layout disables horizontal swipe between settings tabs',
    (tester) async {
      tester.view.physicalSize = const Size(900, 700);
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

      expect(controller.page, closeTo(0, 0.001));
      await tester.drag(
        pages,
        Offset(-width * 0.7, 0),
        kind: PointerDeviceKind.touch,
      );
      await settle(tester);
      expect(controller.page, closeTo(0, 0.001));

      await tester.tap(find.text('General'));
      await settle(tester);
      expect(controller.page, closeTo(1, 0.001));

      await tester.pumpWidget(const SizedBox());
      await settle(tester);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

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
    for (final key in ['github-repository', 'font-notice']) {
      final action = find.byKey(ValueKey(key));
      await tester.ensureVisible(action);
      await settle(tester);
      expect(action.hitTestable(), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  }, variant: TargetPlatformVariant({TargetPlatform.macOS}));

  test('poster hover effect defaults to glow and round-trips JSON', () {
    expect(AppSettings.fromJson({}).posterHoverEffect, PosterHoverEffect.glow);
    expect(
      AppSettings.fromJson({'posterHoverEffect': 'unknown'}).posterHoverEffect,
      PosterHoverEffect.glow,
    );
    for (final effect in PosterHoverEffect.values) {
      final json = AppSettings(posterHoverEffect: effect).toJson();
      expect(AppSettings.fromJson(json).posterHoverEffect, effect);
    }
  });

  testWidgets('Appearance tab switches poster hover effect and shows preview', (
    tester,
  ) async {
    final container = appContainer();
    await _openAppearance(tester, container, 1100);

    expect(
      container.read(settingsProvider).posterHoverEffect,
      PosterHoverEffect.glow,
    );
    expect(find.byKey(const ValueKey('poster-hover-preview')), findsOneWidget);

    final liftButton = find.byKey(const ValueKey('poster-hover-effect-lift'));
    await tester.ensureVisible(liftButton);
    await tester.tap(liftButton);
    await settle(tester);

    expect(
      container.read(settingsProvider).posterHoverEffect,
      PosterHoverEffect.lift,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });

  for (final (width, scale, sideBySide) in [
    (1173.0, 1.0, true),
    (390.0, 1.0, false),
    (1173.0, 2.0, false),
  ]) {
    testWidgets('Appearance groups settings into cards at width $width, scale $scale', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await _openAppearance(tester, appContainer(), width);

      Rect cardRect(String controlKey) => tester.getRect(
        find
            .ancestor(
              of: find.byKey(ValueKey(controlKey)),
              matching: find.byType(Surface),
            )
            .first,
      );
      final themeCard = cardRect('theme-mode-system');
      final radiusCard = cardRect('radius-scale-1.0');
      final fontCard = cardRect('font-size-preview');
      final playerStyleCard = cardRect('player-style-choice-classic');

      expect(themeCard.bottom, lessThan(radiusCard.top));
      expect(radiusCard.bottom, lessThan(fontCard.top));
      expect(radiusCard.left, closeTo(themeCard.left, 1));
      expect(radiusCard.width, closeTo(themeCard.width, 1));
      expect(themeCard.overlaps(playerStyleCard), isFalse);
      if (sideBySide) {
        expect(playerStyleCard.top, closeTo(themeCard.top, 1));
        expect(playerStyleCard.left, greaterThan(themeCard.right));
      } else {
        expect(playerStyleCard.left, closeTo(themeCard.left, 1));
        expect(playerStyleCard.top, greaterThan(themeCard.bottom));
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('mobile settings scroll viewport extends under bottom navigation bar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    final container = appContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const SakugaApp()),
    );
    container.read(routerProvider).go('/settings');
    await settle(tester);

    final pages = find.descendant(
      of: find.byKey(const ValueKey('settings-tabs')),
      matching: find.byType(PageView),
    );
    expect(tester.getBottomLeft(pages).dy, closeTo(844, 0.5));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
  });
}
