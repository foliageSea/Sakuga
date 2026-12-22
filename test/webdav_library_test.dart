import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sakuga/data/media_server/media_models.dart';
import 'package:sakuga/data/media_server/media_server_client.dart';
import 'package:sakuga/data/media_server/media_server_factory.dart';
import 'package:sakuga/data/media_server/server_profile.dart';
import 'package:sakuga/data/media_server/server_repository.dart';
import 'package:sakuga/data/webdav/webdav_protocol.dart';
import 'package:sakuga/features/library/library_page.dart';
import 'package:sakuga/l10n/generated/app_localizations.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'fakes.dart';

class _DirectoryFakeClient extends FakeMediaServerClient {
  _DirectoryFakeClient(ServerProfile server) : super(server: server);

  @override
  Future<List<MediaUser>> users() async => const [
    MediaUser(id: 'webdav', name: 'WebDAV'),
  ];

  @override
  Future<List<MediaLibrary>> views(String userId) async => const [
    MediaLibrary(id: webDavRootId, name: 'My WebDAV'),
  ];

  @override
  Future<MediaItemsPage> items(
    String userId,
    String parentId, {
    int startIndex = 0,
    int limit = 60,
    Set<MediaType> types = const {},
    MediaSort sort = MediaSort.name,
    String? genre,
    bool? isPlayed,
    int? year,
    bool descending = false,
  }) async {
    if (parentId == webDavRootId) {
      return const MediaItemsPage(
        items: [
          MediaItem(id: 'd:QW5pbWU', name: 'Anime', type: MediaType.folder),
        ],
        totalRecordCount: 1,
      );
    }
    if (parentId == 'd:QW5pbWU') {
      return const MediaItemsPage(
        items: [
          MediaItem(
            id: 'f:QW5pbWUvRXAwMS5ta3Y',
            name: 'Episode 1',
            type: MediaType.episode,
            seriesName: 'Frieren',
            parentIndexNumber: 1,
            indexNumber: 1,
          ),
        ],
        totalRecordCount: 1,
      );
    }
    return const MediaItemsPage(items: [], totalRecordCount: 0);
  }
}

class _FixedFactory extends MediaServerFactory {
  _FixedFactory(this.client);
  final MediaServerClient client;

  @override
  MediaServerClient createClient(ServerProfile server) => client;
}

void main() {
  testWidgets('LibraryPage navigates WebDAV folders with breadcrumbs and Up button', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const server = ServerProfile(
      id: 'dav-1',
      name: 'My WebDAV',
      baseUrl: 'http://nas.local:5244/dav',
      type: MediaServerType.webdav,
      userId: 'webdav',
    );
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    final repo = MemoryServerRepository()..items = [server];
    final client = _DirectoryFakeClient(server);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          serverRepositoryProvider.overrideWithValue(repo),
          mediaServerFactoryProvider.overrideWithValue(_FixedFactory(client)),
        ],
        child: MaterialApp(
          localizationsDelegates: const [
            AppLocalizations.delegate,
            ...FLocalizations.localizationsDelegates,
          ],
          supportedLocales: AppLocalizations.supportedLocales,
          builder: (context, child) => FTheme(
            data: FTheme.neutral.light.touch,
            child: FToaster(child: FTooltipGroup(child: child!)),
          ),
          home: const Scaffold(body: LibraryPage()),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('webdav-breadcrumbs')), findsNothing);
    expect(find.byKey(const ValueKey('webdav-directory-list')), findsOneWidget);
    expect(find.byKey(const ValueKey('webdav-up')), findsNothing);
    expect(find.text('Anime'), findsOneWidget);

    // Enter subfolder: media items render in the poster grid, not folder list.
    await tester.tap(find.text('Anime'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('webdav-breadcrumbs')), findsOneWidget);
    expect(find.byType(FBreadcrumb), findsOneWidget);
    expect(find.byKey(const ValueKey('webdav-up')), findsOneWidget);
    expect(find.byKey(const ValueKey('webdav-crumb-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('webdav-directory-list')), findsNothing);
    expect(find.text('Episode 1'), findsOneWidget);

    // Navigate back up to root via the Up button.
    await tester.tap(find.byKey(const ValueKey('webdav-up')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('webdav-up')), findsNothing);
    expect(find.text('Anime'), findsOneWidget);

    // Enter subfolder again and navigate back via the FBreadcrumb root item.
    await tester.tap(find.text('Anime'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('webdav-crumb-0')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('webdav-crumb-root')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('webdav-breadcrumbs')), findsNothing);
    expect(find.byKey(const ValueKey('webdav-up')), findsNothing);
    expect(find.text('Anime'), findsOneWidget);
  });
}
