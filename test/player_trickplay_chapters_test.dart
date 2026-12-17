import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/gestures.dart';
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
import 'package:sakuga/features/player/controls/player_seek_bar.dart';
import 'package:sakuga/l10n/generated/app_localizations.dart';
import 'package:sakuga_media/data/media_browser/media_browser_mapper.dart';
import 'package:sakuga_media/gateway_codec.dart';

import 'fakes.dart';

// Valid 1x1 PNG bytes for deterministic MemoryImage decoding in widget tests.
final Uint8List _testPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
);

final Uint8List _corruptImageBytes = Uint8List.fromList([0, 1, 2, 3, 4]);

MediaTrickplayInfo _sampleTrickplay({int tileCount = 3}) => MediaTrickplayInfo(
  width: 320,
  height: 180,
  tileWidth: 5,
  tileHeight: 5,
  thumbnailCount: tileCount * 25,
  interval: const Duration(seconds: 10),
  tiles: [
    for (var i = 0; i < tileCount; i++)
      MediaImageResource(
        urlTemplate: 'https://media.example/Videos/item1/Trickplay/320/$i.jpg',
        cacheKey: 'https://media.example/Videos/item1/Trickplay/320/$i.jpg',
      ),
  ],
);

const _sampleChapters = [
  MediaChapter(startPosition: Duration.zero, name: 'Prologue'),
  MediaChapter(startPosition: Duration(minutes: 2), name: 'Opening'),
  MediaChapter(startPosition: Duration(minutes: 6), name: 'Climax Battle'),
  MediaChapter(startPosition: Duration(minutes: 9), name: ''),
];

void main() {
  group('MediaTrickplayInfo & chapter helpers', () {
    test('frameAt maps position to exact tile, row, and column', () {
      final info = _sampleTrickplay(tileCount: 2);
      // 0s -> index 0 -> tile 0, col 0, row 0
      final f0 = info.frameAt(Duration.zero)!;
      expect(f0.tileIndex, 0);
      expect(f0.col, 0);
      expect(f0.row, 0);

      // 75s -> index 7 -> tile 0, row 1, col 2 (5 cols/row)
      final f7 = info.frameAt(const Duration(seconds: 75))!;
      expect(f7.tileIndex, 0);
      expect(f7.row, 1);
      expect(f7.col, 2);

      // 260s -> index 26 -> tile 1 (25 per tile), offset 1 -> row 0, col 1
      final f26 = info.frameAt(const Duration(seconds: 260))!;
      expect(f26.tileIndex, 1);
      expect(f26.row, 0);
      expect(f26.col, 1);

      // Beyond duration clamps to last thumbnail (index 49 -> tile 1, row 4, col 4)
      final fLast = info.frameAt(const Duration(hours: 2))!;
      expect(fLast.tileIndex, 1);
      expect(fLast.row, 4);
      expect(fLast.col, 4);

      expect(info.adjacentTiles(0).map((t) => t.url()), [
        'https://media.example/Videos/item1/Trickplay/320/1.jpg',
      ]);
      expect(info.adjacentTiles(1).map((t) => t.url()), [
        'https://media.example/Videos/item1/Trickplay/320/0.jpg',
      ]);
    });

    test('chapterAt resolves active chapter across boundaries', () {
      expect(chapterAt(_sampleChapters, Duration.zero)?.name, 'Prologue');
      expect(
        chapterAt(_sampleChapters, const Duration(minutes: 1, seconds: 59))?.name,
        'Prologue',
      );
      expect(
        chapterAt(_sampleChapters, const Duration(minutes: 2))?.name,
        'Opening',
      );
      expect(
        chapterAt(_sampleChapters, const Duration(minutes: 7, seconds: 30))?.name,
        'Climax Battle',
      );
      expect(chapterAt(const [], const Duration(minutes: 1)), isNull);
    });
  });

  group('MediaBrowserMapper & GatewayCodec', () {
    test('parses Jellyfin Chapters and nested Trickplay selecting width near 320', () {
      const mapper = MediaBrowserMapper(
        baseUrl: 'https://jellyfin.example',
        headers: {'Authorization': 'Token'},
      );
      final item = mapper.item({
        'Id': 'ep-42',
        'Name': 'Episode 42',
        'Type': 'Episode',
        'RunTimeTicks': 14400000000, // 24 min
        'Chapters': [
          {
            'StartPositionTicks': 900000000, // 1:30
            'Name': 'OP',
            'ImageTag': 'tag-op',
          },
          {
            'StartPositionTicks': 0,
            'Name': 'Cold Open',
          },
          {
            'StartPositionTicks': -10,
            'Name': 'Invalid',
          },
        ],
        'Trickplay': {
          'source-abc': {
            '160': {
              'Width': 160,
              'Height': 90,
              'TileWidth': 10,
              'TileHeight': 10,
              'ThumbnailCount': 144,
              'Interval': 10000,
            },
            '320': {
              'Width': 320,
              'Height': 180,
              'TileWidth': 10,
              'TileHeight': 10,
              'ThumbnailCount': 144,
              'Interval': 10000,
            },
            '640': {
              'Width': 640,
              'Height': 360,
              'TileWidth': 10,
              'TileHeight': 10,
              'ThumbnailCount': 144,
              'Interval': 10000,
            },
          },
        },
      });

      expect(item.chapters, hasLength(2));
      expect(item.chapters[0].name, 'Cold Open');
      expect(item.chapters[0].startPosition, Duration.zero);
      expect(item.chapters[1].name, 'OP');
      expect(item.chapters[1].startPosition, const Duration(seconds: 90));
      expect(
        item.chapters[1].image?.url(width: 320),
        'https://jellyfin.example/Items/ep-42/Images/Chapter/0?maxWidth=320&tag=tag-op',
      );

      final trickplay = item.trickplay!;
      expect(trickplay.width, 320);
      expect(trickplay.height, 180);
      expect(trickplay.tileWidth, 10);
      expect(trickplay.tileHeight, 10);
      expect(trickplay.thumbnailCount, 144);
      expect(trickplay.interval, const Duration(seconds: 10));
      expect(trickplay.tiles, hasLength(2));
      expect(
        trickplay.tiles[0].url(),
        'https://jellyfin.example/Videos/ep-42/Trickplay/320/0.jpg?mediaSourceId=source-abc',
      );
      expect(
        trickplay.tiles[1].url(),
        'https://jellyfin.example/Videos/ep-42/Trickplay/320/1.jpg?mediaSourceId=source-abc',
      );
      expect(trickplay.tiles[0].headers, {'Authorization': 'Token'});

      // withPlaybackPosition preserves chapters and trickplay.
      final updated = item.withPlaybackPosition(const Duration(minutes: 5));
      expect(updated.chapters, hasLength(2));
      expect(updated.trickplay, same(item.trickplay));
    });

    test('GatewayCodec round-trips chapters and trickplay with /media/ paths', () {
      final original = MediaItem(
        id: 'ep-1',
        name: 'Ep 1',
        type: MediaType.episode,
        chapters: _sampleChapters,
        trickplay: _sampleTrickplay(tileCount: 2),
      );

      var counter = 0;
      final encoded = GatewayCodec.encodeItem(
        original,
        artworkUrl: (_) => '/media/img-${counter++}',
      );
      final decoded = GatewayCodec.decodeItem(encoded);

      expect(decoded.chapters, hasLength(_sampleChapters.length));
      expect(decoded.chapters[2].name, 'Climax Battle');
      expect(decoded.chapters[2].startPosition, const Duration(minutes: 6));

      final tp = decoded.trickplay!;
      expect(tp.width, 320);
      expect(tp.height, 180);
      expect(tp.tileWidth, 5);
      expect(tp.tileHeight, 5);
      expect(tp.thumbnailCount, 50);
      expect(tp.interval, const Duration(seconds: 10));
      expect(tp.tiles, hasLength(2));
      expect(tp.tiles[0].url(), startsWith('/media/'));
      expect(tp.tiles[1].url(), startsWith('/media/'));
    });
  });

  group('PlayerSeekBar & PlayerControls Trickplay/Chapters UI', () {
    testWidgets(
      'seek bar renders chapter markers, active segment, Trickplay thumbnail, and prefetches adjacent tiles',
      (tester) async {
        final requestedUrls = <String>[];
        final trickplay = _sampleTrickplay(tileCount: 3);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: FTheme(
              data: createAppTheme(
                const AppSettings(),
                brightness: Brightness.dark,
                touch: false,
              ),
              child: Center(
                child: SizedBox(
                  width: 500,
                  child: PlayerSeekBar(
                    value: 0.25,
                    bufferedValue: 0.5,
                    enabled: true,
                    duration: const Duration(minutes: 10),
                    chapters: _sampleChapters,
                    trickplay: trickplay,
                    trickplayImageBuilder: (tile) {
                      requestedUrls.add(tile.url());
                      return MemoryImage(_testPngBytes);
                    },
                    semanticsLabel: 'Position',
                    formatValue: (v) =>
                        formatPlayerTime(Duration(milliseconds: (600000 * v).round())),
                    onStart: (_) {},
                    onUpdate: (_) {},
                    onCommit: (_) {},
                    onCancel: () {},
                  ),
                ),
              ),
            ),
          ),
        );

        // Chapters at 2m, 6m, 9m produce 3 notches (0m is skipped).
        expect(find.byKey(const ValueKey('player-chapter-marker-0')), findsOneWidget);
        expect(find.byKey(const ValueKey('player-chapter-marker-1')), findsOneWidget);
        expect(find.byKey(const ValueKey('player-chapter-marker-2')), findsOneWidget);
        expect(find.byKey(const ValueKey('player-chapter-marker-3')), findsNothing);

        // Hover over ~65% (6:30 -> "Climax Battle", tile 1 -> prefetches tiles 0 & 2).
        final barRect = tester.getRect(find.byType(PlayerSeekBar));
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(
          Offset(barRect.left + barRect.width * 0.65, barRect.center.dy),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(find.byKey(const ValueKey('player-seek-preview')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('player-trickplay-thumbnail')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('player-chapter-active-segment')),
          findsOneWidget,
        );
        expect(find.text('Climax Battle'), findsOneWidget);

        // Active tile (1) plus adjacent tiles (0, 2) were requested.
        expect(
          requestedUrls.toSet(),
          containsAll([
            'https://media.example/Videos/item1/Trickplay/320/0.jpg',
            'https://media.example/Videos/item1/Trickplay/320/1.jpg',
            'https://media.example/Videos/item1/Trickplay/320/2.jpg',
          ]),
        );
      },
    );

    testWidgets(
      'seek preview degrades gracefully to text-only bubble when Trickplay tile fails',
      (tester) async {
        final trickplay = _sampleTrickplay(tileCount: 1);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: FTheme(
              data: createAppTheme(
                const AppSettings(),
                brightness: Brightness.dark,
                touch: false,
              ),
              child: Center(
                child: SizedBox(
                  width: 500,
                  child: PlayerSeekBar(
                    value: 0.1,
                    bufferedValue: 0.3,
                    enabled: true,
                    duration: const Duration(minutes: 10),
                    chapters: _sampleChapters,
                    trickplay: trickplay,
                    trickplayImageBuilder: (_) =>
                        MemoryImage(_corruptImageBytes),
                    semanticsLabel: 'Position',
                    formatValue: (v) =>
                        formatPlayerTime(Duration(milliseconds: (600000 * v).round())),
                    onStart: (_) {},
                    onUpdate: (_) {},
                    onCommit: (_) {},
                    onCancel: () {},
                  ),
                ),
              ),
            ),
          ),
        );

        final barRect = tester.getRect(find.byType(PlayerSeekBar));
        final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
        await mouse.addPointer(location: Offset.zero);
        addTearDown(mouse.removePointer);
        await mouse.moveTo(
          Offset(barRect.left + barRect.width * 0.25, barRect.center.dy),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        // Thumbnail falls back to clean chapter + timestamp bubble.
        expect(find.byKey(const ValueKey('player-seek-preview')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('player-trickplay-thumbnail')),
          findsNothing,
        );
        expect(find.text('Opening'), findsOneWidget);
      },
    );

    testWidgets(
      'PlayerControls chapter menu jumps to selected chapter and hides when empty',
      (tester) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final controller = _FakeControlsController();
        final itemId = ValueNotifier<String?>('ep-1');
        final switching = ValueNotifier(false);
        addTearDown(controller.dispose);
        addTearDown(itemId.dispose);
        addTearDown(switching.dispose);

        final container = ProviderContainer(
          overrides: [
            settingsRepositoryProvider.overrideWithValue(MemorySettings()),
            initialSettingsProvider.overrideWithValue(const AppSettings()),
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
                userId: 'u1',
                views: const [],
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              locale: const Locale('en'),
              home: FTheme(
                data: createAppTheme(
                const AppSettings(),
                brightness: Brightness.dark,
                touch: false,
              ),
                child: PlayerControls(
                  controller: controller,
                  onToggleFullscreen: () async {},
                  onExitFullscreen: () async {},
                  fullscreen: false,
                  header: const SizedBox.shrink(),
                  itemId: itemId,
                  switching: switching,
                  onSelectEpisode: (_) async {},
                  chapters: _sampleChapters,
                  trickplay: _sampleTrickplay(tileCount: 2),
                  trickplayImageBuilder: (_) => MemoryImage(_testPngBytes),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        // Chapters button is visible and opens the chapter list.
        final chaptersButton = find.byKey(const ValueKey('player-chapters'));
        expect(chaptersButton, findsOneWidget);

        await tester.tap(chaptersButton);
        await tester.pumpAndSettle();

        expect(find.text('Prologue'), findsOneWidget);
        expect(find.text('Opening'), findsOneWidget);
        expect(find.text('Climax Battle'), findsOneWidget);
        expect(find.text('Chapter 4'), findsOneWidget);

        // Tap "Climax Battle" -> seeks to 06:00.
        await tester.tap(find.byKey(const ValueKey('player-chapter-item-2')));
        await tester.pumpAndSettle();

        expect(controller.lastSeek, const Duration(minutes: 6));

        // Rebuild without chapters -> button hides cleanly.
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              localizationsDelegates: const [
                ...AppLocalizations.localizationsDelegates,
                ...FLocalizations.localizationsDelegates,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              locale: const Locale('en'),
              home: FTheme(
                data: createAppTheme(
                  const AppSettings(),
                  brightness: Brightness.dark,
                  touch: false,
                ),
                child: PlayerControls(
                  controller: controller,
                  onToggleFullscreen: () async {},
                  onExitFullscreen: () async {},
                  fullscreen: false,
                  header: const SizedBox.shrink(),
                  itemId: itemId,
                  switching: switching,
                  onSelectEpisode: (_) async {},
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(find.byKey(const ValueKey('player-chapters')), findsNothing);
      },
    );

    for (final style in PlayerControlStyle.values) {
      testWidgets('chapters and Trickplay render cleanly in ${style.name}', (
        tester,
      ) async {
        tester.view.devicePixelRatio = 1;
        tester.view.physicalSize = const Size(1280, 800);
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final controller = _FakeControlsController();
        final itemId = ValueNotifier<String?>('ep-1');
        final switching = ValueNotifier(false);
        addTearDown(controller.dispose);
        addTearDown(itemId.dispose);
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
                userId: 'u1',
                views: const [],
              ),
            ),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: MaterialApp(
              localizationsDelegates: const [
                ...AppLocalizations.localizationsDelegates,
                ...FLocalizations.localizationsDelegates,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              locale: const Locale('zh'),
              home: FTheme(
                data: createAppTheme(
                const AppSettings(),
                brightness: Brightness.dark,
                touch: false,
              ),
                child: PlayerControls(
                  controller: controller,
                  onToggleFullscreen: () async {},
                  onExitFullscreen: () async {},
                  fullscreen: false,
                  header: const SizedBox.shrink(),
                  itemId: itemId,
                  switching: switching,
                  onSelectEpisode: (_) async {},
                  chapters: _sampleChapters,
                  trickplay: _sampleTrickplay(tileCount: 2),
                  trickplayImageBuilder: (_) => MemoryImage(_testPngBytes),
                ),
              ),
            ),
          ),
        );
        await tester.pump();

        expect(find.byKey(const ValueKey('player-chapters')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('player-chapter-marker-0')),
          findsOneWidget,
        );
      });
    }
  });
}

class _FakeControlsController extends PlayerControlsController {
  @override
  bool playing = true;
  @override
  bool buffering = false;
  @override
  double? downloadBytesPerSecond;
  @override
  Duration position = const Duration(minutes: 2, seconds: 30);
  @override
  Duration duration = const Duration(minutes: 10);
  @override
  Duration buffer = const Duration(minutes: 4);
  @override
  double volume = 100;
  @override
  double rate = 1;

  Duration? lastSeek;

  @override
  Future<void> playOrPause() async {
    playing = !playing;
    notifyListeners();
  }

  @override
  Future<void> seek(Duration value) async {
    lastSeek = value;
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
