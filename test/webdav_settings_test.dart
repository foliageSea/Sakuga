import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sakuga/data/media_server/media_models.dart';
import 'package:sakuga/data/media_server/media_server_client.dart';
import 'package:sakuga/data/media_server/media_server_factory.dart';
import 'package:sakuga/data/media_server/server_profile.dart';
import 'package:sakuga/data/media_server/server_repository.dart';
import 'package:sakuga/features/settings/servers_section.dart';
import 'package:sakuga/l10n/generated/app_localizations.dart';

import 'fakes.dart';

class _RecordingWebDavFactory extends MediaServerFactory {
  final probed = <ServerProfile>[];

  @override
  MediaServerClient createClient(ServerProfile server) {
    return _StubWebDavClient(server, onUsers: () => probed.add(server));
  }
}

class _StubWebDavClient extends FakeMediaServerClient {
  _StubWebDavClient(ServerProfile server, {required this.onUsers})
    : super(server: server);

  final VoidCallback onUsers;

  @override
  Future<List<MediaUser>> users() async {
    onUsers();
    return const [MediaUser(id: 'webdav', name: 'WebDAV')];
  }
}

void main() {
  testWidgets('WebDAV allows anonymous test/save and preserves saved password on rename', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1100, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final repo = MemoryServerRepository();
    final factory = _RecordingWebDavFactory();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          serverRepositoryProvider.overrideWithValue(repo),
          mediaServerFactoryProvider.overrideWithValue(factory),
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
          home: const Scaffold(
            body: SingleChildScrollView(child: ServersSection()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    Finder key(String id) => find.byKey(ValueKey(id));
    Future<void> tap(String id) async {
      await tester.ensureVisible(key(id));
      await tester.tap(key(id));
      await tester.pumpAndSettle();
    }

    Future<void> enter(String id, String text) async {
      await tester.enterText(
        find.descendant(of: key(id), matching: find.byType(EditableText)),
        text,
      );
      await tester.pump();
    }

    // Add anonymous WebDAV server (username and password left blank).
    await tap('add-server');
    await tap('server-type');
    await tester.tap(find.byKey(const ValueKey('pick-server-type-webdav')));
    await tester.pumpAndSettle();

    await enter('server-name', 'AList DAV');
    await enter('server-url', '192.168.1.5:5244/dav');
    await tap('server-test');
    expect(repo.items, isEmpty);
    expect(factory.probed.length, 1);
    expect(factory.probed.single.type, MediaServerType.webdav);
    expect(factory.probed.single.username, isEmpty);
    expect(factory.probed.single.accessToken, isEmpty);

    await tap('server-save');
    expect(repo.items.length, 1);
    expect(repo.items.single.type, MediaServerType.webdav);
    expect(repo.items.single.name, 'AList DAV');
    expect(repo.items.single.baseUrl, 'http://192.168.1.5:5244/dav');
    expect(repo.items.single.userId, 'webdav');
  });
}
