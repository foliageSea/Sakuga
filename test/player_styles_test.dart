import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sakuga/app/theme.dart';
import 'package:sakuga/core/settings/settings.dart';
import 'package:sakuga/data/media_server/media_models.dart';
import 'package:sakuga/data/media_server/server_profile.dart';
import 'package:sakuga/features/detail/detail_providers.dart';
import 'package:sakuga/features/library/library_providers.dart';
import 'package:sakuga/features/player/controls/player_controls.dart';
import 'package:sakuga/features/player/controls/player_controls_controller.dart';
import 'package:sakuga/features/player/controls/player_style.dart';
import 'package:sakuga/features/settings/player_style_choices.dart';
import 'package:sakuga/l10n/generated/app_localizations.dart';

import 'fakes.dart';

void main() {
  test('AppSettings serializes and restores all PlayerControlStyle values', () {
    for (final style in PlayerControlStyle.values) {
      final json = AppSettings(playerControlStyle: style).toJson();
      final restored = AppSettings.fromJson(json);
      expect(restored.playerControlStyle, style);
    }

    final fallback = AppSettings.fromJson(const {
      'playerControlStyle': 'unknown-style',
    });
    expect(fallback.playerControlStyle, PlayerControlStyle.classic);
  });

  for (final style in PlayerControlStyle.values) {
    for (final width in [390.0, 1280.0]) {
      testWidgets(
        'PlayerControls renders ${style.name} cleanly at width $width',
        (tester) async {
          tester.view.devicePixelRatio = 1;
          tester.view.physicalSize = Size(width, 800);
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);

          final controller = _FakeControlsController();
          final currentId = ValueNotifier<String?>('ep1');
          final switching = ValueNotifier(false);
          addTearDown(controller.dispose);
          addTearDown(currentId.dispose);
          addTearDown(switching.dispose);

          final container = ProviderContainer(
            overrides: [
              settingsRepositoryProvider.overrideWithValue(MemorySettings()),
              initialSettingsProvider.overrideWithValue(
                AppSettings(playerControlStyle: style),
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
                (ref, query) async => const MediaItem(
                  id: 'ep1',
                  name: 'Episode 1',
                  type: MediaType.episode,
                  parentIndexNumber: 1,
                  indexNumber: 1,
                  seriesId: 'series',
                ),
              ),
              seriesEpisodesProvider.overrideWith(
                (ref, query) async => const [
                  MediaItem(
                    id: 'ep1',
                    name: 'Episode 1',
                    type: MediaType.episode,
                    parentIndexNumber: 1,
                    indexNumber: 1,
                    seriesId: 'series',
                  ),
                  MediaItem(
                    id: 'ep2',
                    name: 'Episode 2',
                    type: MediaType.episode,
                    parentIndexNumber: 1,
                    indexNumber: 2,
                    seriesId: 'series',
                  ),
                ],
              ),
            ],
          );
          addTearDown(container.dispose);

          final theme = createAppTheme(
            const AppSettings(themeColor: AppThemeColor.rose),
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
                  onToggleFullscreen: () async {},
                  onExitFullscreen: () async {},
                  fullscreen: false,
                  header: PlayerHeaderBar(
                    leading: const SizedBox.square(dimension: 24),
                    title: const Text('Episode 1'),
                    actions: const [SizedBox.square(dimension: 24)],
                  ),
                  itemId: currentId,
                  switching: switching,
                  onSelectEpisode: (_) async {},
                  onScreenshot: () async {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(
            find.byKey(ValueKey('player-style-${style.name}')),
            findsOneWidget,
          );
          expect(find.byKey(const ValueKey('player-seek')), findsOneWidget);
          expect(
            find.byKey(const ValueKey('player-play-pause')),
            findsOneWidget,
          );
          expect(
            find.byKey(const ValueKey('player-fullscreen')),
            findsOneWidget,
          );
          final splitTop =
              style == PlayerControlStyle.floatingGlass ||
              style == PlayerControlStyle.splitIsland;
          expect(
            find.byKey(const ValueKey('player-header-left-island')),
            splitTop ? findsOneWidget : findsNothing,
          );
          expect(
            find.byKey(const ValueKey('player-header-right-island')),
            splitTop ? findsOneWidget : findsNothing,
          );
          if (splitTop) {
            final rightRect = tester.getRect(
              find.byKey(const ValueKey('player-header-right-island')),
            );
            expect(rightRect.right, closeTo(width - 12, 0.5));
          }
          if (style == PlayerControlStyle.cinema) {
            expect(
              find.byKey(const ValueKey('player-seek-backward')),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey('player-seek-forward')),
              findsOneWidget,
            );
            expect(
              find.byKey(const ValueKey('player-more-menu')),
              findsOneWidget,
            );
          }
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  testWidgets('PlayerStyleChoices notifies when selecting a style', (
    tester,
  ) async {
    PlayerControlStyle? picked;
    final theme = createAppTheme(
      const AppSettings(),
      brightness: Brightness.dark,
      touch: false,
    );

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: const [
          AppLocalizations.delegate,
          ...FLocalizations.localizationsDelegates,
        ],
        builder: (context, child) => FTheme(data: theme, child: child!),
        home: Center(
          child: PlayerStyleChoices(
            selected: PlayerControlStyle.classic,
            onChange: (value) => picked = value,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(
      find.byKey(const ValueKey('player-style-choice-floatingGlass')),
    );
    await tester.pumpAndSettle();
    expect(picked, PlayerControlStyle.floatingGlass);
  });

  for (final style in const [
    PlayerControlStyle.floatingGlass,
    PlayerControlStyle.splitIsland,
  ]) {
    testWidgets(
      '${style.name} keeps islands separated on narrow touch screens with crowded controls',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(360, 720);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final controller = _FakeControlsController();
        final currentId = ValueNotifier<String?>('ep1');
        final switching = ValueNotifier(false);
        addTearDown(controller.dispose);
        addTearDown(currentId.dispose);
        addTearDown(switching.dispose);

        final container = ProviderContainer(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(MemorySettings()),
            initialSettingsProvider.overrideWithValue(
              AppSettings(playerControlStyle: style),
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
              (ref, query) async => const MediaItem(
                id: 'ep1',
                name: 'Episode 1',
                type: MediaType.episode,
                parentIndexNumber: 1,
                indexNumber: 1,
                seriesId: 'series',
              ),
            ),
            seriesEpisodesProvider.overrideWith(
              (ref, query) async => const [
                MediaItem(
                  id: 'ep1',
                  name: 'Episode 1',
                  type: MediaType.episode,
                  parentIndexNumber: 1,
                  indexNumber: 1,
                  seriesId: 'series',
                ),
                MediaItem(
                  id: 'ep2',
                  name: 'Episode 2',
                  type: MediaType.episode,
                  parentIndexNumber: 1,
                  indexNumber: 2,
                  seriesId: 'series',
                ),
              ],
            ),
          ],
        );
        addTearDown(container.dispose);

        final theme = createAppTheme(
          const AppSettings(themeColor: AppThemeColor.rose),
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
                header: PlayerHeaderBar(
                  leading: PlayerControlButton(
                    style: style,
                    label: 'Back',
                    icon: FLucideIcons.arrowLeft,
                    onPress: () {},
                  ),
                  title: const Text(
                    '非常长的番剧标题测试文本',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  actions: [
                    const SizedBox(width: 110, height: 32),
                    const SizedBox(width: 64, height: 32),
                    PlayerControlButton(
                      style: style,
                      label: 'Subtitle style',
                      icon: FLucideIcons.slidersHorizontal,
                      onPress: () {},
                    ),
                    PlayerControlButton(
                      style: style,
                      label: 'Shortcuts',
                      icon: FLucideIcons.keyboard,
                      onPress: () {},
                    ),
                  ],
                ),
                trackActions: [
                  PlayerControlButton(
                    style: style,
                    label: 'Audio',
                    icon: FLucideIcons.audioLines,
                    onPress: () {},
                  ),
                  PlayerControlButton(
                    style: style,
                    label: 'Subtitles',
                    icon: FLucideIcons.captions,
                    onPress: () {},
                  ),
                ],
                itemId: currentId,
                switching: switching,
                onSelectEpisode: (_) async {},
                onScreenshot: () async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final headerLeft = tester.getRect(
          find.byKey(const ValueKey('player-header-left-island')),
        );
        final headerRight = tester.getRect(
          find.byKey(const ValueKey('player-header-right-island')),
        );
        expect(headerRight.left - headerLeft.right, greaterThanOrEqualTo(11.5));

        if (style == PlayerControlStyle.splitIsland) {
          final bottomLeft = tester.getRect(
            find.byKey(const ValueKey('player-bottom-left-island')),
          );
          final bottomRight = tester.getRect(
            find.byKey(const ValueKey('player-bottom-right-island')),
          );
          expect(
            bottomRight.left - bottomLeft.right,
            greaterThanOrEqualTo(11.5),
          );
        }

        expect(tester.takeException(), isNull);
      },
    );
  }
}

class _FakeControlsController extends ChangeNotifier
    implements PlayerControlsController {
  @override
  bool playing = false;

  @override
  bool buffering = false;

  @override
  bool seeking = false;

  @override
  Duration position = const Duration(seconds: 30);

  @override
  Duration duration = const Duration(seconds: 120);

  @override
  Duration buffer = const Duration(seconds: 60);

  @override
  double volume = 80;

  @override
  double rate = 1;

  @override
  double? downloadBytesPerSecond;

  @override
  Future<void> playOrPause() async {
    playing = !playing;
    notifyListeners();
  }

  @override
  Future<void> seek(Duration target) async {
    position = target;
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
