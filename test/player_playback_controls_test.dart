import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sakuga/app/theme.dart';
import 'package:sakuga/core/settings/settings.dart';
import 'package:sakuga/data/media_server/media_models.dart';
import 'package:sakuga/data/media_server/server_profile.dart';
import 'package:sakuga/features/library/library_providers.dart';
import 'package:sakuga/features/player/controls/player_controls.dart';
import 'package:sakuga/features/player/controls/player_controls_controller.dart';
import 'package:sakuga/features/player/controls/player_display_mode.dart';
import 'package:sakuga/features/player/controls/player_playback_speed.dart';
import 'package:sakuga/l10n/generated/app_localizations.dart';

import 'fakes.dart';

class _FakeController extends PlayerControlsController {
  @override
  bool playing = true;
  @override
  bool get buffering => false;
  @override
  double? get downloadBytesPerSecond => null;
  @override
  Duration position = const Duration(seconds: 30);
  @override
  Duration get duration => const Duration(minutes: 2);
  @override
  Duration get buffer => const Duration(minutes: 1);
  @override
  double volume = 80;
  @override
  double rate = 1.0;

  @override
  Future<void> playOrPause() async {
    playing = !playing;
    notifyListeners();
  }

  @override
  Future<void> seek(Duration value) async {
    position = value;
    notifyListeners();
  }

  @override
  Future<void> setVolume(double value) async {
    volume = value;
    notifyListeners();
  }

  @override
  Future<void> setRate(double value) async {
    rate = value;
    notifyListeners();
  }
}

void main() {
  test('formatPlaybackRate trims trailing zeros cleanly', () {
    expect(formatPlaybackRate(0.5), '0.5×');
    expect(formatPlaybackRate(0.75), '0.75×');
    expect(formatPlaybackRate(1.0), '1×');
    expect(formatPlaybackRate(1.25), '1.25×');
    expect(formatPlaybackRate(1.5), '1.5×');
    expect(formatPlaybackRate(1.75), '1.75×');
    expect(formatPlaybackRate(2.0), '2×');
    expect(formatPlaybackRate(3.0), '3×');
  });

  test('stepPlaybackSpeed steps through presets and clamps at bounds', () {
    expect(stepPlaybackSpeed(1.0, faster: true), 1.25);
    expect(stepPlaybackSpeed(1.0, faster: false), 0.75);
    expect(stepPlaybackSpeed(3.0, faster: true), 3.0);
    expect(stepPlaybackSpeed(0.5, faster: false), 0.5);
    expect(stepPlaybackSpeed(1.1, faster: true), 1.25);
    expect(stepPlaybackSpeed(1.1, faster: false), 1.0);
  });

  test('PlayerVideoDisplayMode maps BoxFit, aspectRatio, CSS and viewportSize', () {
    expect(PlayerVideoDisplayMode.fit.boxFit, BoxFit.contain);
    expect(PlayerVideoDisplayMode.fit.aspectRatio, isNull);
    expect(PlayerVideoDisplayMode.fit.cssObjectFit, 'contain');

    expect(PlayerVideoDisplayMode.cover.boxFit, BoxFit.cover);
    expect(PlayerVideoDisplayMode.cover.aspectRatio, isNull);
    expect(PlayerVideoDisplayMode.cover.cssObjectFit, 'cover');

    expect(PlayerVideoDisplayMode.stretch.boxFit, BoxFit.fill);
    expect(PlayerVideoDisplayMode.stretch.aspectRatio, isNull);
    expect(PlayerVideoDisplayMode.stretch.cssObjectFit, 'fill');

    expect(PlayerVideoDisplayMode.ratio16x9.boxFit, BoxFit.contain);
    expect(PlayerVideoDisplayMode.ratio16x9.aspectRatio, closeTo(16 / 9, 1e-6));
    expect(PlayerVideoDisplayMode.ratio16x9.cssObjectFit, 'fill');

    expect(PlayerVideoDisplayMode.ratio4x3.aspectRatio, closeTo(4 / 3, 1e-6));
    expect(PlayerVideoDisplayMode.ratio21x9.aspectRatio, closeTo(21 / 9, 1e-6));

    // Viewport calculation for 16:9 inside a 1000x1000 square -> 1000x562.5
    final box16x9 = PlayerVideoDisplayMode.ratio16x9.viewportSize(
      const Size(1000, 1000),
    );
    expect(box16x9.width, closeTo(1000, 0.01));
    expect(box16x9.height, closeTo(562.5, 0.01));

    // Viewport calculation for 4:3 inside 1920x1080 -> 1440x1080
    final box4x3 = PlayerVideoDisplayMode.ratio4x3.viewportSize(
      const Size(1920, 1080),
    );
    expect(box4x3.width, closeTo(1440, 0.01));
    expect(box4x3.height, closeTo(1080, 0.01));

    // Cycling wraps back to fit
    var current = PlayerVideoDisplayMode.fit;
    for (var i = 0; i < PlayerVideoDisplayMode.values.length; i++) {
      current = current.next;
    }
    expect(current, PlayerVideoDisplayMode.fit);
  });

  test('AppSettings serializes and restores longPressSpeed', () {
    for (final speed in longPressSpeedPresets) {
      final json = AppSettings(longPressSpeed: speed).toJson();
      final restored = AppSettings.fromJson(json);
      expect(restored.longPressSpeed, speed);
    }
    final fallback = AppSettings.fromJson(const {'longPressSpeed': 5});
    expect(fallback.longPressSpeed, 2);
  });

  testWidgets(
    'PlayerControls speed menu, display mode menu, and keyboard shortcuts work',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = _FakeController();
      final itemId = ValueNotifier<String?>('item-1');
      final switching = ValueNotifier(false);
      addTearDown(controller.dispose);
      addTearDown(itemId.dispose);
      addTearDown(switching.dispose);

      final displayMode = ValueNotifier(PlayerVideoDisplayMode.fit);
      addTearDown(displayMode.dispose);

      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(MemorySettings()),
          libraryViewsProvider.overrideWith(
            (ref) async => LibraryData(
              client: FakeMediaServerClient(
                server: const ServerProfile(
                  id: 'server',
                  name: 'Server',
                  baseUrl: 'https://media.example',
                  apiKey: '',
                ),
              ),
              userId: 'user',
              views: const [],
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final theme = createAppTheme(
        const AppSettings(),
        brightness: Brightness.dark,
        touch: false,
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...FLocalizations.localizationsDelegates,
            ],
            builder: (context, child) => FTheme(
              data: theme,
              child: FToaster(child: child!),
            ),
            home: ValueListenableBuilder<PlayerVideoDisplayMode>(
              valueListenable: displayMode,
              builder: (context, mode, _) => PlayerControls(
                controller: controller,
                onToggleFullscreen: () async {},
                onExitFullscreen: () async {},
                fullscreen: false,
                header: const Text('Title'),
                itemId: itemId,
                switching: switching,
                onSelectEpisode: (_) async {},
                displayMode: mode,
                onDisplayModeChanged: (next) => displayMode.value = next,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Speed menu selects 1.5x
      expect(find.byKey(const ValueKey('player-speed-menu')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('player-speed-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('player-speed-1.5')));
      await tester.pumpAndSettle();
      expect(controller.rate, 1.5);
      expect(find.text('1.5×'), findsOneWidget);

      // Keyboard shortcuts: ] increases, [ decreases, \ resets to 1x
      await tester.sendKeyEvent(LogicalKeyboardKey.bracketRight);
      await tester.pumpAndSettle();
      expect(controller.rate, 1.75);

      await tester.sendKeyEvent(LogicalKeyboardKey.bracketLeft);
      await tester.pumpAndSettle();
      expect(controller.rate, 1.5);

      await tester.sendKeyEvent(LogicalKeyboardKey.backslash);
      await tester.pumpAndSettle();
      expect(controller.rate, 1.0);

      // Display mode menu selects cover and 16:9
      expect(
        find.byKey(const ValueKey('player-display-mode-menu')),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const ValueKey('player-display-mode-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('player-display-mode-cover')));
      await tester.pumpAndSettle();
      expect(displayMode.value, PlayerVideoDisplayMode.cover);

      // Keyboard shortcut A cycles display mode (cover -> stretch)
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.pumpAndSettle();
      expect(displayMode.value, PlayerVideoDisplayMode.stretch);

      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'mobile speed menu exposes 2x/3x long-press speed setting and persists it',
    (tester) async {
      final controller = _FakeController();
      final itemId = ValueNotifier<String?>('item-1');
      final switching = ValueNotifier(false);
      addTearDown(controller.dispose);
      addTearDown(itemId.dispose);
      addTearDown(switching.dispose);

      final repository = MemorySettings();
      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(repository),
          libraryViewsProvider.overrideWith(
            (ref) async => LibraryData(
              client: FakeMediaServerClient(
                server: const ServerProfile(
                  id: 'server',
                  name: 'Server',
                  baseUrl: 'https://media.example',
                  apiKey: '',
                ),
              ),
              userId: 'user',
              views: const [],
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      final theme = createAppTheme(
        const AppSettings(),
        brightness: Brightness.dark,
        touch: true,
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...FLocalizations.localizationsDelegates,
            ],
            builder: (context, child) => FTheme(
              data: theme,
              child: FToaster(child: child!),
            ),
            home: PlayerControls(
              controller: controller,
              onToggleFullscreen: () async {},
              onExitFullscreen: () async {},
              fullscreen: false,
              header: const Text('Title'),
              itemId: itemId,
              switching: switching,
              onSelectEpisode: (_) async {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('player-speed-menu')));
      await tester.pumpAndSettle();
      final option3x = find.byKey(const ValueKey('player-long-press-speed-3'));
      expect(option3x, findsOneWidget);
      await tester.ensureVisible(option3x);
      await tester.pumpAndSettle();
      await tester.tap(option3x);
      await tester.pumpAndSettle();
      expect(container.read(settingsProvider).longPressSpeed, 3.0);

      await tester.pumpWidget(const SizedBox.shrink());
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'narrow portrait collapses secondary controls into more menu without scrolling',
    (tester) async {
      tester.view.devicePixelRatio = 3;
      tester.view.physicalSize = const Size(360 * 3, 800 * 3);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final controller = _FakeController();
      final itemId = ValueNotifier<String?>('item-1');
      final switching = ValueNotifier(false);
      addTearDown(controller.dispose);
      addTearDown(itemId.dispose);
      addTearDown(switching.dispose);

      var displayMode = PlayerVideoDisplayMode.fit;
      var screenshots = 0;

      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(MemorySettings()),
          initialSettingsProvider.overrideWithValue(const AppSettings()),
        ],
      );
      addTearDown(container.dispose);
      final theme = createAppTheme(
        const AppSettings(),
        brightness: Brightness.dark,
        touch: true,
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('zh'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...FLocalizations.localizationsDelegates,
            ],
            builder: (context, child) => FTheme(
              data: theme,
              child: FToaster(child: child!),
            ),
            home: StatefulBuilder(
              builder: (context, setState) => PlayerControls(
                controller: controller,
                onToggleFullscreen: () async {},
                onExitFullscreen: () async {},
                fullscreen: false,
                header: const Text('Title'),
                itemId: itemId,
                switching: switching,
                onSelectEpisode: (_) async {},
                onScreenshot: () async => screenshots++,
                chapters: const [
                  MediaChapter(name: 'OP', startPosition: Duration.zero),
                  MediaChapter(
                    name: 'Part A',
                    startPosition: Duration(minutes: 2),
                  ),
                ],
                displayMode: displayMode,
                onDisplayModeChanged: (mode) =>
                    setState(() => displayMode = mode),
                trackActions: [
                  PlayerControlButton(
                    label: 'Audio',
                    icon: FLucideIcons.audioLines,
                    onPress: () {},
                  ),
                  PlayerControlButton(
                    label: 'Subtitles',
                    icon: FLucideIcons.captions,
                    onPress: () {},
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Secondary buttons are collapsed into the more menu on narrow viewports.
      expect(find.byKey(const ValueKey('player-chapters')), findsNothing);
      expect(
        find.byKey(const ValueKey('player-display-mode-menu')),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('player-screenshot')), findsNothing);
      expect(find.byKey(const ValueKey('player-more-menu')), findsOneWidget);
      expect(find.byKey(const ValueKey('player-speed-menu')), findsOneWidget);
      expect(find.byKey(const ValueKey('player-fullscreen')), findsOneWidget);

      // Right-hand scrollable area has zero horizontal overflow on 360dp portrait.
      final scrollable = tester.state<ScrollableState>(
        find.descendant(
          of: find.byType(SingleChildScrollView),
          matching: find.byType(Scrollable),
        ),
      );
      expect(scrollable.position.maxScrollExtent, 0);

      // Opening the more menu exposes chapters, display mode, and screenshot.
      await tester.tap(find.byKey(const ValueKey('player-more-menu')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('player-more-chapters')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('player-more-display-mode')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('player-screenshot')), findsOneWidget);

      // Trigger display mode dialog from the more menu.
      await tester.tap(find.byKey(const ValueKey('player-more-display-mode')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('player-display-mode-cover')));
      await tester.pumpAndSettle();
      expect(displayMode, PlayerVideoDisplayMode.cover);

      // Trigger screenshot from the more menu.
      await tester.tap(find.byKey(const ValueKey('player-more-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('player-screenshot')));
      await tester.pumpAndSettle();
      expect(screenshots, 1);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'open popover menu pauses control auto-hide and resumes after closing',
    (tester) async {
      final controller = _FakeController();
      final itemId = ValueNotifier<String?>('item-1');
      final switching = ValueNotifier(false);
      addTearDown(controller.dispose);
      addTearDown(itemId.dispose);
      addTearDown(switching.dispose);

      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(MemorySettings()),
          initialSettingsProvider.overrideWithValue(const AppSettings()),
        ],
      );
      addTearDown(container.dispose);
      final theme = createAppTheme(
        const AppSettings(),
        brightness: Brightness.dark,
        touch: true,
      );

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            locale: const Locale('zh'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...FLocalizations.localizationsDelegates,
            ],
            builder: (context, child) => FTheme(
              data: theme,
              child: FToaster(child: child!),
            ),
            home: PlayerControls(
              controller: controller,
              onToggleFullscreen: () async {},
              onExitFullscreen: () async {},
              fullscreen: false,
              header: const Text('Title'),
              itemId: itemId,
              switching: switching,
              onSelectEpisode: (_) async {},
            ),
          ),
        ),
      );
      await tester.pump();

      // Open the speed popover menu.
      await tester.tap(find.byKey(const ValueKey('player-speed-menu')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('player-speed-2.0')), findsOneWidget);

      // Wait well past the 3-second auto-hide timeout: controls stay visible.
      await tester.pump(const Duration(seconds: 6));
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        tester
            .widget<AnimatedOpacity>(find.byType(AnimatedOpacity).first)
            .opacity,
        1.0,
      );
      expect(find.byKey(const ValueKey('player-speed-2.0')), findsOneWidget);

      // Selecting an option closes the popover and resumes auto-hide.
      await tester.tap(find.byKey(const ValueKey('player-speed-2.0')));
      await tester.pumpAndSettle();
      expect(controller.rate, 2.0);

      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        tester
            .widget<AnimatedOpacity>(find.byType(AnimatedOpacity).first)
            .opacity,
        0.0,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 5));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
