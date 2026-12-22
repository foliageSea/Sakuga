import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sakuga/data/media_server/media_models.dart';
import 'package:sakuga/data/media_server/media_server_client.dart';
import 'package:sakuga/data/media_server/media_server_factory.dart';
import 'package:sakuga/data/media_server/server_probe.dart';
import 'package:sakuga/data/media_server/server_profile.dart';
import 'package:sakuga/data/media_server/server_repository.dart';
import 'package:sakuga/data/openlist/openlist_auth.dart';
import 'package:sakuga/features/settings/servers_section.dart';
import 'package:sakuga/l10n/generated/app_localizations.dart';

import 'fakes.dart';

class _FakeOpenListAuth extends OpenListAuthService {
  final calls = <({String baseUrl, String username, String password})>[];

  @override
  Future<OpenListAuthResult> authenticate({
    required String baseUrl,
    String username = '',
    String password = '',
    String staticToken = '',
  }) async {
    calls.add((baseUrl: baseUrl, username: username, password: password));
    return OpenListAuthResult(
      accessToken: username.isEmpty ? '' : 'jwt-for-$username',
      userId: username.isEmpty ? 'openlist:2' : 'openlist:1',
      username: username,
      serverName: 'Test OpenList',
      version: 'v4.0.0',
      remoteServerId: 'openlist:$baseUrl',
    );
  }
}

class _FakeOpenListProbe implements ServerProbe {
  final calls = <({String rawUrl, String apiKey})>[];

  @override
  Future<ServerProbeResult> probe(String rawUrl, {String apiKey = ''}) async {
    calls.add((rawUrl: rawUrl, apiKey: apiKey));
    return ServerProbeResult(
      name: 'Test OpenList',
      version: 'v4.0.0',
      id: 'openlist:$rawUrl',
    );
  }
}

class _StubOpenListFactory extends MediaServerFactory {
  @override
  MediaServerClient createClient(ServerProfile server) =>
      _StubOpenListClient(server);
}

class _StubOpenListClient extends FakeMediaServerClient {
  _StubOpenListClient(ServerProfile server) : super(server: server);

  @override
  Future<List<MediaUser>> users() async => const [
    MediaUser(id: 'openlist:1', name: 'admin'),
  ];
}

void main() {
  testWidgets(
    'OpenList supports guest, account login, and static token with metadata scraping',
    (tester) async {
      tester.view.physicalSize = const Size(1100, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final repo = MemoryServerRepository();
      final auth = _FakeOpenListAuth();
      final probe = _FakeOpenListProbe();

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            serverRepositoryProvider.overrideWithValue(repo),
            mediaServerFactoryProvider.overrideWithValue(
              _StubOpenListFactory(),
            ),
            openListAuthProvider.overrideWithValue(auth),
            serverProbeProvider(MediaServerType.openlist).overrideWithValue(
              probe,
            ),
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

      // 1. Add guest OpenList server (username & password left blank) with metadata enabled.
      await tap('add-server');
      await tap('server-type');
      await tester.tap(find.byKey(const ValueKey('pick-server-type-openlist')));
      await tester.pumpAndSettle();

      await enter('server-name', 'Guest OpenList');
      await enter('server-url', '192.168.1.9:5244');
      await tap('webdav-metadata-switch');
      await tap('server-test');
      expect(auth.calls.length, 1);
      expect(auth.calls.single.username, isEmpty);
      expect(repo.items, isEmpty);

      await tap('server-save');
      expect(repo.items.length, 1);
      expect(repo.items.single.type, MediaServerType.openlist);
      expect(repo.items.single.usesAccount, isTrue);
      expect(repo.items.single.userId, 'openlist:2');
      expect(repo.items.single.webDavMetadataMode, WebDavMetadataMode.auto);

      // 2. Add static token OpenList server.
      await tap('add-server');
      await tap('server-type');
      await tester.tap(find.byKey(const ValueKey('pick-server-type-openlist')));
      await tester.pumpAndSettle();

      await tap('server-auth-method');
      await tester.tap(find.text('Static Token').last);
      await tester.pumpAndSettle();

      await enter('server-name', 'Token OpenList');
      await enter('server-url', '192.168.1.10:5244');
      await enter('server-api-key', 'alist-perm-token');
      await tap('server-test');
      expect(probe.calls.length, 1);
      expect(probe.calls.single.apiKey, 'alist-perm-token');

      await tap('server-save');
      expect(repo.items.length, 2);
      expect(repo.items.last.type, MediaServerType.openlist);
      expect(repo.items.last.usesAccount, isFalse);
      expect(repo.items.last.apiKey, 'alist-perm-token');
      expect(repo.items.last.accessToken, isEmpty);
    },
  );
}
