import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sakuga/app/theme.dart';
import 'package:sakuga/core/settings/settings.dart';
import 'package:sakuga/core/window/desktop_window.dart';
import 'package:sakuga/data/media_server/media_models.dart';
import 'package:sakuga/data/media_server/server_profile.dart';
import 'package:sakuga/features/detail/detail_providers.dart';
import 'package:sakuga/features/library/library_providers.dart';
import 'package:sakuga/features/player/controls/player_controls.dart';
import 'package:sakuga/features/player/controls/player_controls_controller.dart';
import 'package:sakuga/features/player/controls/player_super_resolution_effect.dart';
import 'package:sakuga/features/player/controls/player_episode_drawer.dart';
import 'package:sakuga/features/player/controls/player_seek_bar.dart';
import 'package:sakuga/features/player/controls/player_window_drag_region.dart';
import 'package:sakuga/l10n/generated/app_localizations.dart';

import 'fakes.dart';

MediaItem episode(String id, int season, int number) => MediaItem(
  id: id,
  name: id,
  type: MediaType.episode,
  parentIndexNumber: season,
  indexNumber: number,
  seriesId: 'series',
);

void main() {
  test('next episode follows server order across gaps and seasons', () {
    final episodes = [
      episode('first', 1, 1),
      episode('third', 1, 3),
      episode('next-season', 2, 1),
    ];

    expect(nextPlayerEpisode(episodes, 'first')?.id, 'third');
    expect(nextPlayerEpisode(episodes, 'third')?.id, 'next-season');
    expect(nextPlayerEpisode(episodes, 'next-season'), isNull);
    expect(nextPlayerEpisode(episodes, 'missing'), isNull);
    expect(nextPlayerEpisode(episodes, null), isNull);
    expect(nextPlayerEpisode([], 'first'), isNull);
  });

  for (final width in [390.0, 1280.0]) {
    testWidgets('Forui controls play, seek, mute and resize at width $width', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = Size(width, 800);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final controller = _ControlsController();
      final currentId = ValueNotifier<String?>('first');
      final switching = ValueNotifier(false);
      addTearDown(controller.dispose);
      addTearDown(currentId.dispose);
      addTearDown(switching.dispose);
      var fullscreen = false;
      var screenshots = 0;
      final repository = MemorySettings();
      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(repository),
          initialSettingsProvider.overrideWithValue(
            const AppSettings(seekBackwardSeconds: 7, seekForwardSeconds: 13),
          ),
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
          libraryItemProvider.overrideWith(
            (ref, query) async => episode(query.itemId, 1, 1),
          ),
          seriesEpisodesProvider.overrideWith(
            (ref, query) async => [
              episode('first', 1, 1),
              episode('second', 1, 2),
            ],
          ),
        ],
      );
      addTearDown(container.dispose);
      final theme = createAppTheme(
        const AppSettings(themeColor: AppThemeColor.orange),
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
            home: PlayerControls(
              controller: controller,
              onToggleFullscreen: () async => fullscreen = !fullscreen,
              onExitFullscreen: () async => fullscreen = false,
              fullscreen: false,
              header: const Text('Episode'),
              itemId: currentId,
              switching: switching,
              onSelectEpisode: (_) async {},
              onScreenshot: () async => screenshots++,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('player-next-episode')), findsOneWidget);
      expect(
        find.byKey(const ValueKey('player-episodes-menu')),
        findsOneWidget,
      );
      expect(
        find.byType(FSlider),
        width >= 560 ? findsOneWidget : findsNothing,
      );
      expect(tester.takeException(), isNull);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(controller.position.inSeconds, 23);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(controller.position.inSeconds, 36);
      await container
          .read(settingsProvider.notifier)
          .update((settings) => settings.copyWith(seekForwardSeconds: 20));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(controller.position.inSeconds, 56);
      await controller.seek(const Duration(seconds: 119));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(controller.position, controller.duration);
      await controller.seek(const Duration(seconds: 2));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(controller.position, Duration.zero);
      await controller.seek(const Duration(seconds: 30));
      await tester.pumpAndSettle();

      final seek = find.byKey(const ValueKey('player-seek'));
      final preview = find.byKey(const ValueKey('player-seek-preview'));
      final bounds = tester.getRect(seek);
      expect(bounds.height, greaterThanOrEqualTo(44));
      Offset at(double fraction, {double? y}) => Offset(
        bounds.left + 6 + (bounds.width - 12) * fraction,
        y ?? bounds.center.dy,
      );
      double trackValue() => tester.widget<PlayerSeekBar>(seek).value;
      // The buffer starts at the left edge for empty, partial, and full tracks.
      for (final seconds in [0, 30, 90, 120, 150]) {
        controller.buffer = Duration(seconds: seconds);
        controller.updateBuffering(false);
        await tester.pump();
        final buffered = tester.getRect(
          find.byKey(const ValueKey('player-buffer')),
        );
        final fraction = (seconds / controller.duration.inSeconds).clamp(0, 1);
        final thumb = tester.getRect(
          find.byKey(const ValueKey('player-seek-thumb')),
        );
        expect(buffered.left, closeTo(bounds.left + 6, 0.01));
        expect(buffered.center.dy, closeTo(thumb.center.dy, 0.01));
        expect(bounds.bottom - buffered.bottom, closeTo(8, 0.01));
        expect(buffered.width, closeTo((bounds.width - 12) * fraction, 0.01));
      }
      controller.seekRequests.clear();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset(bounds.left, bounds.top - 4));
      await mouse.moveTo(at(0.75));
      await tester.pump();
      expect(
        find.descendant(of: preview, matching: find.text('1:30')),
        findsOneWidget,
      );
      expect(trackValue(), 0.25);
      expect(controller.seekRequests, isEmpty);
      await mouse.moveTo(Offset(bounds.left, bounds.top - 4));
      await tester.pump();
      expect(preview, findsNothing);
      await mouse.removePointer();

      final drag = await tester.startGesture(at(0.25, y: bounds.top + 2));
      await drag.moveTo(at(0.75, y: bounds.top - 50));
      controller.reportPosition(const Duration(seconds: 32));
      await tester.pump();
      expect(trackValue(), 0.75);
      expect(find.text('1:30 / 2:00'), findsOneWidget);
      expect(controller.seekRequests, isEmpty);
      await drag.up();
      await tester.pumpAndSettle();
      expect(controller.seekRequests, [const Duration(seconds: 90)]);
      expect(controller.position, const Duration(seconds: 90));
      expect(controller.playing, isFalse);

      final canceled = await tester.startGesture(at(0.5));
      await canceled.moveTo(Offset(bounds.left - 15, bounds.top - 40));
      await tester.pump();
      expect(trackValue(), 0);
      expect(tester.getRect(preview).left, greaterThanOrEqualTo(bounds.left));
      await canceled.cancel();
      await tester.pump();
      expect(trackValue(), 0.75);
      expect(preview, findsNothing);
      expect(controller.seekRequests, hasLength(1));

      final toEnd = await tester.startGesture(at(0.5));
      await toEnd.moveTo(Offset(bounds.right + 15, bounds.top - 40));
      await tester.pump();
      expect(trackValue(), 1);
      expect(tester.getRect(preview).right, lessThanOrEqualTo(bounds.right));
      await toEnd.up();
      await tester.pump();
      expect(controller.seekRequests.last, controller.duration);
      expect(controller.seekRequests, hasLength(2));

      // Command completion and playback confirmation can happen separately.
      controller.seekRequests.clear();
      controller.playing = true;
      final first = Completer<void>();
      final second = Completer<void>();
      final dispatches = [first, second];
      controller.dispatch = (_) => dispatches.removeAt(0).future;
      await tester.tapAt(at(0.25));
      await tester.pump();
      expect(trackValue(), 0.25);
      await tester.tapAt(at(0.5));
      await tester.pump();
      expect(controller.seekRequests, [
        const Duration(seconds: 30),
        const Duration(seconds: 60),
      ]);
      second.complete();
      await tester.pump();
      controller.reportPosition(const Duration(seconds: 30));
      first.complete();
      await tester.pump();
      expect(trackValue(), 0.5);
      controller.seeking = true;
      controller.reportPosition(const Duration(seconds: 60));
      controller.reportPosition(const Duration(seconds: 59));
      await tester.pump();
      expect(trackValue(), 0.5);
      controller.seeking = false;
      controller.reportPosition(const Duration(milliseconds: 60100));
      await tester.pump();
      expect(trackValue(), closeTo(60.1 / 120, 0.0001));
      expect(controller.playing, isTrue);

      final beforeSwitch = await tester.startGesture(at(0.25));
      await tester.pump(const Duration(seconds: 4));
      expect(preview, findsOneWidget);
      expect(
        find.byKey(const ValueKey('player-play-pause')).hitTestable(),
        findsOneWidget,
      );
      expect(trackValue(), 0.25);
      switching.value = true;
      await tester.pump();
      expect(tester.widget<PlayerSeekBar>(seek).enabled, isFalse);
      currentId.value = 'second';
      switching.value = false;
      await tester.pump();
      await beforeSwitch.up();
      await tester.pump();
      expect(controller.seekRequests, hasLength(2));
      expect(trackValue(), closeTo(60.1 / 120, 0.0001));

      final previousMedia = Completer<void>();
      controller.dispatch = (_) => previousMedia.future;
      await tester.tapAt(at(0.25));
      await tester.pump();
      expect(trackValue(), 0.25);
      switching.value = true;
      controller.reportPosition(const Duration(seconds: 12));
      currentId.value = 'first';
      switching.value = false;
      await tester.pump();
      previousMedia.completeError(StateError('stale seek'));
      await tester.pump();
      expect(trackValue(), 0.1);
      expect(find.textContaining('stale seek'), findsNothing);

      controller.dispatch = (_) async {};
      await tester.tapAt(at(0.75));
      await tester.pump();
      expect(trackValue(), 0.75);
      await tester.pump(const Duration(seconds: 5));
      expect(trackValue(), 0.1);
      controller.dispatch = null;
      controller.playing = false;
      controller.reportPosition(const Duration(seconds: 30));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('player-mute')));
      await tester.pumpAndSettle();
      expect(controller.volume, 0);
      await tester.tap(find.byKey(const ValueKey('player-mute')));
      await tester.pumpAndSettle();
      expect(controller.volume, 80);
      await tester.tap(find.byKey(const ValueKey('player-fullscreen')));
      await tester.pumpAndSettle();
      expect(fullscreen, isTrue);

      await tester.tap(find.byKey(const ValueKey('player-play-pause')));
      await tester.pumpAndSettle();
      expect(controller.playing, isTrue);
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        tester
            .widget<AnimatedOpacity>(find.byType(AnimatedOpacity).first)
            .opacity,
        0,
      );
      // S works while controls are hidden and does not reveal them.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.keyS);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.keyS);
      await tester.pump();
      expect(screenshots, 1);
      expect(
        tester
            .widget<AnimatedOpacity>(find.byType(AnimatedOpacity).first)
            .opacity,
        0,
      );
      // Buffering remains visible even after the control bar auto-hides.
      controller.updateBuffering(true);
      await tester.pump();
      expect(find.byType(FCircularProgress), findsOneWidget);
      expect(find.byKey(const ValueKey('player-download-speed')), findsNothing);
      controller.updateBuffering(true, speed: 1536);
      await tester.pump();
      expect(find.text('1.5 KB/s'), findsOneWidget);
      controller.updateBuffering(true, speed: 2.5 * 1024 * 1024);
      await tester.pump();
      expect(find.text('2.5 MB/s'), findsOneWidget);
      controller.updateBuffering(true, speed: 0);
      await tester.pump();
      expect(find.text('0 B/s'), findsOneWidget);
      controller.updateBuffering(true);
      await tester.pump();
      expect(find.byType(FCircularProgress), findsOneWidget);
      expect(find.byKey(const ValueKey('player-download-speed')), findsNothing);
      controller.updateBuffering(false, speed: 1536);
      await tester.pump();
      expect(find.byType(FCircularProgress), findsNothing);
      expect(find.byKey(const ValueKey('player-download-speed')), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(controller.playing, isFalse);
      expect(
        tester
            .widget<AnimatedOpacity>(find.byType(AnimatedOpacity).first)
            .opacity,
        1,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets(
    'retained buttons appear after metadata loads and follow episode changes',
    (tester) async {
      final library = Completer<LibraryData>();
      final item = Completer<MediaItem>();
      final episodes = Completer<List<MediaItem>>();
      final currentId = ValueNotifier<String?>('first');
      final switching = ValueNotifier(false);
      final selected = <String>[];
      final values = [episode('first', 1, 1), episode('second', 1, 2)];
      final container = ProviderContainer(
        overrides: [
          libraryViewsProvider.overrideWith((ref) => library.future),
          libraryItemProvider.overrideWith((ref, query) => item.future),
          seriesEpisodesProvider.overrideWith((ref, query) => episodes.future),
        ],
      );
      addTearDown(container.dispose);
      addTearDown(currentId.dispose);
      addTearDown(switching.dispose);
      // These instances stay in the bar, as they do when media_kit retains the
      // theme's original button widgets after an asynchronous metadata load.
      final bar = Row(
        children: [
          PlayerEpisodeButton(
            itemId: currentId,
            switching: switching,
            onSelectEpisode: (value) async => selected.add(value.id),
          ),
          PlayerEpisodeButton(
            itemId: currentId,
            switching: switching,
            menu: true,
            onSelectEpisode: (value) async => selected.add(value.id),
          ),
        ],
      );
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
            builder: (context, child) => FTheme(data: theme, child: child!),
            home: Scaffold(
              body: Align(alignment: Alignment.bottomCenter, child: bar),
            ),
          ),
        ),
      );
      const nextKey = ValueKey('player-next-episode');
      const menuKey = ValueKey('player-episodes-menu');
      expect(find.byKey(nextKey), findsNothing);
      library.complete(
        LibraryData(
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
      );
      await tester.pumpAndSettle();
      item.complete(values.first);
      await tester.pumpAndSettle();
      expect(find.byKey(menuKey), findsOneWidget);
      expect(find.byKey(nextKey), findsOneWidget);
      expect(
        tester.widget<PlayerControlButton>(find.byKey(nextKey)).onPress,
        isNull,
      );

      episodes.complete(values);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(nextKey));
      expect(selected, ['second']);
      await tester.tap(find.byKey(menuKey));
      await tester.pumpAndSettle();
      expect(find.text('first'), findsOneWidget);
      expect(find.text('S01E01'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('player-episode-second')));
      await tester.pumpAndSettle();
      expect(selected, ['second', 'second']);

      switching.value = true;
      await tester.pumpAndSettle();
      expect(
        tester.widget<PlayerControlButton>(find.byKey(nextKey)).onPress,
        isNull,
      );
      expect(
        tester.widget<PlayerControlButton>(find.byKey(menuKey)).onPress,
        isNull,
      );
      switching.value = false;
      currentId.value = 'second';
      await tester.pumpAndSettle();
      expect(find.byKey(menuKey), findsOneWidget);
      expect(
        tester.widget<PlayerControlButton>(find.byKey(nextKey)).onPress,
        isNull,
      );
      expect(
        tester.widget<PlayerControlButton>(find.byKey(menuKey)).onPress,
        isNotNull,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'episode drawer locates current item after loading and on every opening',
    (tester) async {
      final loading = Completer<List<MediaItem>>();
      final currentId = ValueNotifier<String?>('episode-90');
      final switching = ValueNotifier(false);
      final values = List.generate(120, (i) => episode('episode-$i', 1, i + 1));
      final selected = <String>[];
      addTearDown(currentId.dispose);
      addTearDown(switching.dispose);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            seriesEpisodesProvider.overrideWith((ref, query) => loading.future),
          ],
          child: MaterialApp(
            locale: const Locale('en'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              ...FLocalizations.localizationsDelegates,
            ],
            builder: (context, child) => FTheme(
              data: createAppTheme(
                const AppSettings(),
                brightness: Brightness.dark,
                touch: true,
              ),
              child: child!,
            ),
            home: Builder(
              builder: (context) => Center(
                child: FButton(
                  onPress: () => showPlayerEpisodeDrawer(
                    context,
                    userId: 'user',
                    seriesId: 'series',
                    itemId: currentId,
                    switching: switching,
                    onSelect: (item) async => selected.add(item.id),
                  ),
                  child: const Text('Open'),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(FCircularProgress), findsOneWidget);
      loading.complete(values);
      await tester.pumpAndSettle();
      final list = find.byKey(const ValueKey('player-episodes-list'));
      var current = find.byKey(const ValueKey('player-episode-episode-90'));
      expect(current.hitTestable(), findsOneWidget);
      expect(
        (tester.getCenter(current).dy - tester.getCenter(list).dy).abs(),
        lessThan(40),
      );
      await tester.tap(find.byKey(const ValueKey('player-episode-episode-91')));
      await tester.pumpAndSettle();
      expect(selected, ['episode-91']);
      expect(
        find.byKey(const ValueKey('player-episodes-drawer')),
        findsNothing,
      );

      currentId.value = 'episode-119';
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      current = find.byKey(const ValueKey('player-episode-episode-119'));
      expect(current.hitTestable(), findsOneWidget);
      await tester.tap(current);
      await tester.pumpAndSettle();
      expect(selected, ['episode-91']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'player title moves the desktop window without taking video gestures',
    (tester) async {
      final window = _PlayerTestWindow();
      final controller = _ControlsController()..playing = true;
      final itemId = ValueNotifier<String?>(null);
      final switching = ValueNotifier(false);
      final fullscreen = ValueNotifier(false);
      final title = ValueNotifier<String?>('Episode title');
      addTearDown(window.dispose);
      addTearDown(controller.dispose);
      addTearDown(itemId.dispose);
      addTearDown(switching.dispose);
      addTearDown(fullscreen.dispose);
      addTearDown(title.dispose);
      final container = ProviderContainer(
        overrides: [
          desktopWindowProvider.overrideWithValue(window),
          libraryViewsProvider.overrideWith(
            (ref) async => LibraryData(
              client: FakeMediaServerClient(
                server: const ServerProfile(
                  id: 'desktop-test',
                  name: 'Desktop test',
                  baseUrl: 'https://media.example',
                ),
              ),
              userId: 'user',
              views: const [],
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      var videoFullscreenToggles = 0;
      var menuPresses = 0;
      const dragKey = ValueKey('test-player-drag');
      const menuKey = ValueKey('test-player-menu');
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
              data: createAppTheme(
                const AppSettings(),
                brightness: Brightness.dark,
                touch: false,
              ),
              child: FToaster(child: child!),
            ),
            home: ValueListenableBuilder(
              valueListenable: fullscreen,
              builder: (context, fullscreen, _) => PlayerControls(
                controller: controller,
                onToggleFullscreen: () async => videoFullscreenToggles++,
                onExitFullscreen: () async {},
                fullscreen: fullscreen,
                header: Row(
                  children: [
                    Expanded(
                      child: PlayerWindowDragRegion(
                        fullscreen: fullscreen,
                        child: ValueListenableBuilder(
                          valueListenable: title,
                          builder: (context, title, _) => SizedBox(
                            key: dragKey,
                            height: 36,
                            child: title == null ? null : Text(title),
                          ),
                        ),
                      ),
                    ),
                    FButton(
                      key: menuKey,
                      onPress: () => menuPresses++,
                      child: const Text('Menu'),
                    ),
                  ],
                ),
                itemId: itemId,
                switching: switching,
                onSelectEpisode: (_) async {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final dragRegion = find.byKey(dragKey);
      final center = tester.getCenter(dragRegion);
      final titlePoint = tester.getCenter(find.text('Episode title'));
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: const Offset(400, 200));
      addTearDown(mouse.removePointer);

      Future<void> doubleClick(Offset point) async {
        await mouse.moveTo(point);
        await tester.pumpAndSettle();
        await tester.tapAt(point, kind: PointerDeviceKind.mouse);
        await tester.pump(const Duration(milliseconds: 60));
        await tester.tapAt(point, kind: PointerDeviceKind.mouse);
        await tester.pumpAndSettle();
      }

      Future<void> drag(Offset point) async {
        await mouse.moveTo(point);
        await tester.pumpAndSettle();
        await mouse.down(point);
        await mouse.moveBy(const Offset(40, 0));
        await mouse.up();
        await tester.pumpAndSettle();
      }

      await drag(center);
      expect(window.drags, 1);
      await doubleClick(titlePoint);
      expect(window.maximized, isTrue);
      await doubleClick(center);
      expect(window.maximized, isFalse);
      expect(videoFullscreenToggles, 0);
      await tester.tap(find.byKey(menuKey), kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(menuPresses, 1);

      title.value = null;
      await tester.pumpAndSettle();
      await drag(center);
      expect(window.drags, 2);
      fullscreen.value = true;
      await tester.pumpAndSettle();
      await drag(center);
      expect(window.drags, 2);
      await doubleClick(center);
      expect(window.maximized, isFalse);

      fullscreen.value = false;
      window.setFullscreen(true);
      await tester.pumpAndSettle();
      await drag(center);
      expect(window.drags, 2);
      await doubleClick(center);
      expect(window.maximized, isFalse);
      window.setFullscreen(false);
      await tester.pumpAndSettle();

      await mouse.moveTo(const Offset(400, 200));
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(dragRegion.hitTestable(), findsNothing);
      final previousVideoToggles = videoFullscreenToggles;
      await doubleClick(const Offset(400, 200));
      expect(videoFullscreenToggles, previousVideoToggles + 1);
      expect(window.maximized, isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets(
    'topLeftOverlay stays visible in top-left when controls hide and shifts below header when shown',
    (tester) async {
      final controller = _ControlsController()..playing = true;
      final currentId = ValueNotifier<String?>(null);
      final switching = ValueNotifier(false);
      addTearDown(currentId.dispose);
      addTearDown(switching.dispose);
      final container = ProviderContainer(
        overrides: [
          settingsRepositoryProvider.overrideWithValue(MemorySettings()),
          initialSettingsProvider.overrideWithValue(const AppSettings()),
          libraryViewsProvider.overrideWith(
            (ref) async => LibraryData(
              client: FakeMediaServerClient(
                server: const ServerProfile(
                  id: 'overlay-test',
                  name: 'Overlay test',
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
      final theme = createAppTheme(
        const AppSettings(),
        brightness: Brightness.dark,
        touch: false,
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
              header: const SizedBox(
                key: ValueKey('test-header'),
                height: 32,
                child: Text('Episode'),
              ),
              itemId: currentId,
              switching: switching,
              onSelectEpisode: (_) async {},
              topLeftOverlay: const SizedBox(
                key: ValueKey('test-gpu-hud'),
                width: 64,
                height: 24,
                child: Text('GPU 50%'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Initially controls are visible; HUD sits below the header at (12, 56).
      final hudFinder = find.byKey(const ValueKey('test-gpu-hud'));
      expect(hudFinder, findsOneWidget);
      expect(tester.getTopLeft(hudFinder), const Offset(12, 56));

      // Auto-hide after 3 seconds of playback: controls fade out to opacity 0,
      // while the HUD remains visible and glides into the top-left corner (12, 12).
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      final opacity = tester.widget<AnimatedOpacity>(
        find.ancestor(
          of: find.byKey(const ValueKey('test-header')),
          matching: find.byType(AnimatedOpacity),
        ),
      );
      expect(opacity.opacity, 0);
      expect(hudFinder, findsOneWidget);
      expect(tester.getTopLeft(hudFinder), const Offset(12, 12));

      // Tapping right on the HUD passes through IgnorePointer to reveal controls.
      await tester.tapAt(const Offset(24, 20));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<AnimatedOpacity>(
              find.ancestor(
                of: find.byKey(const ValueKey('test-header')),
                matching: find.byType(AnimatedOpacity),
              ),
            )
            .opacity,
        1,
      );
      expect(tester.getTopLeft(hudFinder), const Offset(12, 56));

      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    },
  );

  testWidgets(
    'superResolutionEffect keeps playing when topLeftOverlay appears and disappears',
    (tester) async {
      final controller = _ControlsController()..playing = true;
      final currentId = ValueNotifier<String?>('ep1');
      final switching = ValueNotifier(false);
      final effect = ValueNotifier<SuperResolutionTransitionEvent?>(null);
      addTearDown(controller.dispose);
      addTearDown(currentId.dispose);
      addTearDown(switching.dispose);
      addTearDown(effect.dispose);

      final container = ProviderContainer();

      final theme = createAppTheme(
        const AppSettings(),
        brightness: Brightness.dark,
        touch: false,
      );

      var showGpu = false;
      late StateSetter updateHost;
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
              builder: (context, setState) {
                updateHost = setState;
                return PlayerControls(
                  controller: controller,
                  onToggleFullscreen: () async {},
                  onExitFullscreen: () async {},
                  fullscreen: false,
                  header: const SizedBox(height: 32, child: Text('Episode')),
                  itemId: currentId,
                  switching: switching,
                  onSelectEpisode: (_) async {},
                  topLeftOverlay: showGpu
                      ? const SizedBox(
                          key: ValueKey('test-gpu-hud'),
                          width: 64,
                          height: 24,
                          child: Text('GPU 50%'),
                        )
                      : null,
                  superResolutionEffect: effect,
                );
              },
            ),
          ),
        ),
      );
      await tester.pump();

      // Enable (off -> on): topLeftOverlay appears in the same frame as the
      // enable event; the overlay must NOT be remounted or drop the animation.
      updateHost(() => showGpu = true);
      effect.value = const SuperResolutionTransitionEvent(
        id: 1,
        kind: SuperResolutionTransitionKind.enabled,
        title: '超分已开启',
        subtitle: 'Anime4K · 效率',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        find.byKey(const ValueKey('super-resolution-effect-overlay')),
        findsOneWidget,
      );
      expect(find.text('超分已开启'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('super-resolution-effect-overlay')),
        findsNothing,
      );

      // Switch (on -> on): topLeftOverlay stays mounted.
      effect.value = const SuperResolutionTransitionEvent(
        id: 2,
        kind: SuperResolutionTransitionKind.switched,
        title: '超分已切换',
        subtitle: 'Anime4K · 质量',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('超分已切换'), findsOneWidget);
      await tester.pumpAndSettle();

      // Disable (on -> off): topLeftOverlay disappears in the same frame as
      // the disable event; the disable animation must still play.
      updateHost(() => showGpu = false);
      effect.value = const SuperResolutionTransitionEvent(
        id: 3,
        kind: SuperResolutionTransitionKind.disabled,
        title: '超分已关闭',
        subtitle: '已恢复原始画质',
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        find.byKey(const ValueKey('super-resolution-effect-overlay')),
        findsOneWidget,
      );
      expect(find.text('超分已关闭'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('super-resolution-effect-overlay')),
        findsNothing,
      );

      await tester.pumpWidget(const SizedBox.shrink());
      container.dispose();
    },
  );
}

class _PlayerTestWindow extends FakeWindow {
  _PlayerTestWindow() : super(available: true);

  void setFullscreen(bool value) {
    fullScreen = value;
    notifyListeners();
  }
}

class _ControlsController extends PlayerControlsController {
  final seekRequests = <Duration>[];
  Future<void> Function(Duration)? dispatch;

  @override
  bool seeking = false;
  @override
  bool playing = false;
  @override
  bool buffering = false;
  @override
  double? downloadBytesPerSecond;

  void updateBuffering(bool value, {double? speed}) {
    buffering = value;
    downloadBytesPerSecond = speed;
    notifyListeners();
  }

  @override
  Duration position = const Duration(seconds: 30);
  @override
  Duration duration = const Duration(minutes: 2);
  @override
  Duration buffer = const Duration(seconds: 90);
  @override
  double volume = 80;
  @override
  double rate = 1;

  @override
  Future<void> playOrPause() async {
    playing = !playing;
    notifyListeners();
  }

  @override
  Future<void> seek(Duration value) async {
    seekRequests.add(value);
    if (dispatch case final send?) {
      await send(value);
    } else {
      reportPosition(value);
    }
  }

  void reportPosition(Duration value) {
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
