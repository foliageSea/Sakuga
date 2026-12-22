import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sakuga/data/media_server/media_models.dart';
import 'package:sakuga/data/media_server/media_server_client.dart';
import 'package:sakuga/data/media_server/media_server_factory.dart';
import 'package:sakuga/data/media_server/playback_models.dart';
import 'package:sakuga/data/media_server/server_profile.dart';
import 'package:sakuga/data/media_server/server_repository.dart';
import 'package:sakuga/features/library/library_page.dart';
import 'package:sakuga/features/settings/directory_library_widgets.dart';
import 'package:sakuga/l10n/generated/app_localizations.dart';
import 'package:sakuga_media/data/directory_media/directory_media_client.dart';
import 'package:sakuga_media/data/webdav/webdav_nfo.dart';
import 'package:sakuga_media/data/webdav/webdav_protocol.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'fakes.dart';

class _InMemoryDirectoryClient extends DirectoryMediaClient {
  _InMemoryDirectoryClient({required super.server, required this.tree});

  final Map<String, List<WebDavEntry>> tree;

  @override
  String get defaultLabel => 'WebDAV';

  @override
  void requireReady() {}

  @override
  Future<List<MediaUser>> users() async => const [
    MediaUser(id: 'webdav', name: 'WebDAV'),
  ];

  @override
  Future<List<WebDavEntry>> listDirectory(String relativePath) async {
    final normalized = WebDavPathCodec.normalizeRelativePath(relativePath);
    return tree[normalized] ?? const [];
  }

  @override
  Future<WebDavNfoMetadata?> fetchNfo(WebDavEntry entry) async => null;

  @override
  MediaImageResource? imageResourceFor(WebDavEntry? entry) => null;

  @override
  Future<PlaybackSource> playbackSource(
    String userId,
    String itemId, {
    Duration? startPosition,
    int? maxStreamingBitrate,
    int? maxVideoHeight,
  }) => throw UnimplementedError();

  @override
  Future<void> stopTranscoding(PlaybackSession session) async {}
}

class _TreeFactory extends MediaServerFactory {
  _TreeFactory(this.tree);
  final Map<String, List<WebDavEntry>> tree;

  @override
  MediaServerClient createClient(ServerProfile server) =>
      _InMemoryDirectoryClient(server: server, tree: tree);
}

WebDavEntry _dir(String path, String name) => WebDavEntry(
  relativePath: path,
  name: name,
  isDirectory: true,
  uri: Uri.parse('http://nas.local$path/'),
);

WebDavEntry _video(String path, String name) => WebDavEntry(
  relativePath: path,
  name: name,
  isDirectory: false,
  uri: Uri.parse('http://nas.local$path'),
  size: 1024,
);

Widget _wrapApp(Widget child, {List<dynamic> overrides = const []}) {
  return ProviderScope(
    overrides: overrides.cast(),
    child: MaterialApp(
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...FLocalizations.localizationsDelegates,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      builder: (context, inner) => FTheme(
        data: FTheme.neutral.light.touch,
        child: FToaster(child: FTooltipGroup(child: inner!)),
      ),
      home: Scaffold(body: child),
    ),
  );
}

void main() {
  testWidgets(
    'DirectoryLibrariesSection supports renaming and removing categories',
    (tester) async {
      var current = const <DirectoryLibrary>[
        DirectoryLibrary(path: '/Anime', name: 'Anime'),
        DirectoryLibrary(path: '/Movies'),
      ];

      await tester.pumpWidget(
        _wrapApp(
          StatefulBuilder(
            builder: (context, setState) => Padding(
              padding: const EdgeInsets.all(16),
              child: DirectoryLibrariesSection(
                libraries: current,
                onChanged: (updated) => setState(() => current = updated),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Rename first item.
      await tester.tap(find.byKey(const ValueKey('dir-lib-rename-0')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('dir-lib-rename-input')),
        '番剧',
      );
      await tester.tap(find.byKey(const ValueKey('dir-lib-rename-confirm')));
      await tester.pumpAndSettle();

      expect(current[0].name, '番剧');
      expect(find.text('番剧'), findsOneWidget);

      // Remove second item.
      await tester.tap(find.byKey(const ValueKey('dir-lib-remove-1')));
      await tester.pumpAndSettle();

      expect(current.length, 1);
      expect(current.single.path, '/Anime');
    },
  );

  testWidgets(
    'showDirectoryPickerDialog browses nested folders and returns cross-level selection',
    (tester) async {
      List<DirectoryLibrary>? picked;

      await tester.pumpWidget(
        _wrapApp(
          Builder(
            builder: (context) => FButton(
              onPress: () async {
                picked = await showDirectoryPickerDialog(
                  context,
                  initialSelection: const [],
                  listDirectory: (path) async => switch (path) {
                    '/' => const [
                      (name: 'Anime', path: '/Anime'),
                      (name: 'Media', path: '/Media'),
                    ],
                    '/Media' => const [
                      (name: 'Movies', path: '/Media/Movies'),
                    ],
                    _ => const [],
                  },
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Select /Anime at root.
      await tester.tap(find.byKey(const ValueKey('dir-picker-check-/Anime')));
      await tester.pumpAndSettle();

      // Enter /Media and select /Media/Movies.
      await tester.tap(find.byKey(const ValueKey('dir-picker-enter-/Media')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.byKey(const ValueKey('dir-picker-check-/Media/Movies')),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('dir-picker-confirm')));
      await tester.pumpAndSettle();

      expect(picked, const [
        DirectoryLibrary(path: '/Anime'),
        DirectoryLibrary(path: '/Media/Movies'),
      ]);
    },
  );

  testWidgets(
    'LibraryPage displays directory library tabs, resets folder stack on switch, and supports quick manage',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      SharedPreferencesAsyncPlatform.instance =
          InMemorySharedPreferencesAsync.empty();

      final tree = <String, List<WebDavEntry>>{
        '/': [
          _dir('/Anime', 'Anime'),
          _dir('/Movies', 'Movies'),
          _dir('/Docs', 'Docs'),
        ],
        '/Anime': [_dir('/Anime/2026', '2026')],
        '/Anime/2026': [
          _dir('/Anime/2026/Spring', 'Spring'),
          _video('/Anime/2026/Frieren.mkv', 'Frieren.mkv'),
        ],
        '/Anime/2026/Spring': [_video('/Anime/2026/Spring/Ep01.mkv', 'Ep01.mkv')],
        '/Movies': [_video('/Movies/Interstellar.mp4', 'Interstellar.mp4')],
        '/Docs': [_video('/Docs/Clip.mp4', 'Clip.mp4')],
      };

      const server = ServerProfile(
        id: 'dav-1',
        name: 'My DAV',
        baseUrl: 'http://nas.local/dav',
        type: MediaServerType.webdav,
        userId: 'webdav',
        directoryLibraries: [
          DirectoryLibrary(path: '/Anime', name: '番剧'),
          DirectoryLibrary(path: '/Movies', name: '电影'),
        ],
      );

      final repo = MemoryServerRepository()..items = [server];

      await tester.pumpWidget(
        _wrapApp(
          const LibraryPage(),
          overrides: [
            serverRepositoryProvider.overrideWithValue(repo),
            mediaServerFactoryProvider.overrideWithValue(_TreeFactory(tree)),
          ],
        ),
      );
      await tester.pumpAndSettle();

      // View switcher is visible with both custom category tabs; breadcrumbs hidden at root.
      expect(find.byKey(const ValueKey('library-view-switcher')), findsOneWidget);
      expect(find.byKey(const ValueKey('webdav-breadcrumbs')), findsNothing);
      expect(find.text('番剧'), findsOneWidget);
      expect(find.text('电影'), findsOneWidget);

      // Drill into /Anime/2026 -> breadcrumbs appear with category name as root.
      await tester.tap(find.text('2026'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('webdav-breadcrumbs')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('webdav-crumb-root')),
          matching: find.text('番剧'),
        ),
        findsOneWidget,
      );
      expect(find.text('Frieren'), findsOneWidget);

      // Switch to 电影 tab -> clears folder stack, hides breadcrumbs, and shows Interstellar.
      await tester.tap(find.text('电影'));
      await tester.pumpAndSettle();
      expect(find.text('Interstellar'), findsOneWidget);
      expect(find.byKey(const ValueKey('webdav-breadcrumbs')), findsNothing);
      expect(find.byKey(const ValueKey('webdav-up')), findsNothing);

      // Open quick manage dialog from LibraryPage and remove first category so only 1 remains.
      await tester.tap(
        find.byKey(const ValueKey('library-manage-directories')),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('dir-lib-remove-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('manage-dirs-save')));
      await tester.pumpAndSettle();

      // With only 1 directory selected, view switcher and root breadcrumbs are hidden.
      expect(find.byKey(const ValueKey('library-view-switcher')), findsNothing);
      expect(find.byKey(const ValueKey('webdav-breadcrumbs')), findsNothing);
      expect(repo.items.single.directoryLibraries, const [
        DirectoryLibrary(path: '/Movies', name: '电影'),
      ]);
    },
  );
}
