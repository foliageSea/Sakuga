import 'dart:async';

import 'package:dio/dio.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sakuga/core/app_exception.dart';
import 'package:sakuga/data/emby/emby_auth.dart';
import 'package:sakuga/data/media_server/media_models.dart';
import 'package:sakuga/data/media_server/media_server_client.dart';
import 'package:sakuga/data/media_server/media_server_factory.dart';
import 'package:sakuga/data/media_server/server_profile.dart';
import 'package:sakuga/data/media_server/server_repository.dart';
import 'package:sakuga/features/settings/servers_section.dart';
import 'package:sakuga/l10n/generated/app_localizations.dart';

import 'fakes.dart';

const _saved = ServerProfile(
  id: 'saved',
  name: 'Home',
  baseUrl: 'http://media.example',
  type: MediaServerType.emby,
  accessToken: 'old-token',
  userId: 'alice-id',
  username: 'alice',
  deviceId: 'device',
  remoteServerId: 'remote',
);

class _Auth extends Fake implements EmbyAuthService {
  int calls = 0;
  String? lastPassword;
  String? lastUsername;
  String? lastUrl;
  String? lastDevice;
  Object? error;
  Completer<EmbyAuthResult>? pending;

  @override
  Future<EmbyAuthResult> authenticate({
    required String baseUrl,
    required String username,
    required String password,
    required String deviceId,
  }) async {
    calls++;
    lastPassword = password;
    lastUsername = username;
    lastUrl = baseUrl;
    lastDevice = deviceId;
    if (error != null) throw error!;
    return pending?.future ?? result(username);
  }

  EmbyAuthResult result([String username = 'alice']) => EmbyAuthResult(
    accessToken: 'new-token',
    userId: '$username-id',
    username: username,
    remoteServerId: 'remote',
  );
}

class _Session extends Fake implements MediaServerClient {
  int calls = 0;
  Object? error;
  @override
  Future<List<MediaUser>> users() async {
    calls++;
    if (error != null) throw error!;
    return const [MediaUser(id: 'alice-id', name: 'alice')];
  }
}

class _Factory extends MediaServerFactory {
  _Factory(this.session);
  final _Session session;
  @override
  MediaServerClient createClient(ServerProfile server) => session;
}

Future<void> _pump(
  WidgetTester tester,
  MemoryServerRepository repository,
  _Auth auth, {
  _Session? session,
  String locale = 'en',
}) async {
  tester.view.physicalSize = const Size(1100, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        serverRepositoryProvider.overrideWithValue(repository),
        embyAuthProvider.overrideWithValue(auth),
        embyDeviceIdProvider.overrideWith((ref) async => 'device'),
        mediaServerFactoryProvider.overrideWithValue(
          _Factory(session ?? _Session()),
        ),
      ],
      child: MaterialApp(
        locale: Locale(locale),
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
}

Finder _key(String key) => find.byKey(ValueKey(key));
Future<void> _tap(WidgetTester tester, String key) async {
  await tester.ensureVisible(_key(key));
  await tester.tap(_key(key));
  await tester.pumpAndSettle();
}

Future<void> _enter(WidgetTester tester, String key, String value) async {
  await tester.enterText(
    find.descendant(of: _key(key), matching: find.byType(EditableText)),
    value,
  );
  await tester.pump();
}

Future<void> _add(WidgetTester tester) async {
  await _tap(tester, 'add-server');
  expect(_key('server-password'), findsOneWidget);
  await _tap(tester, 'server-type');
  await tester.tap(find.text('Emby').last);
  await tester.pumpAndSettle();
  expect(_key('server-api-key'), findsNothing);
  expect(_key('server-auth-method'), findsNothing);
  await _enter(tester, 'server-name', 'Home');
  await _enter(tester, 'server-url', 'media.example');
  await _enter(tester, 'server-username', 'alice');
  await _enter(tester, 'server-password', ' password ');
}

Future<void> _edit(WidgetTester tester, String id) =>
    _tap(tester, 'edit-server-row-$id');

void main() {
  for (final width in [320.0, 1100.0]) {
    testWidgets('server dialogs place Test at the top right at width $width', (
      tester,
    ) async {
      final repo = MemoryServerRepository()..items = [_saved];
      await _pump(tester, repo, _Auth());
      tester.view.physicalSize = Size(width, 800);
      await tester.pumpAndSettle();

      for (final (entry, title) in [
        ('add-server', 'Add server'),
        ('edit-server-row-${_saved.id}', 'Edit server'),
      ]) {
        await _tap(tester, entry);
        final titleRect = tester.getRect(find.text(title).last);
        final testRect = tester.getRect(_key('server-test'));
        final typeRect = tester.getRect(_key('server-type'));
        expect(_key('server-test').hitTestable(), findsOneWidget);
        expect(testRect.left, greaterThan(titleRect.right));
        expect(testRect.right, closeTo(typeRect.right, 0.01));
        expect(testRect.bottom, lessThan(typeRect.top));

        final formHeight =
            tester.getRect(_key('server-save')).bottom -
            tester.getRect(_key('server-type')).top;
        await tester.tap(_key('server-test'));
        await tester.pumpAndSettle();
        final feedback = _key(
          entry == 'add-server' ? 'server-test-error' : 'server-test-result',
        );
        final toast = find.byType(FToast);
        expect(find.descendant(of: toast, matching: feedback), findsOneWidget);
        final failed = entry == 'add-server';
        expect(
          tester.widget<FToast>(toast).variant,
          failed ? FToastVariant.destructive : FToastVariant.primary,
        );
        final icon = find.descendant(
          of: toast,
          matching: find.byIcon(
            failed ? FLucideIcons.circleAlert : FLucideIcons.circleCheck,
          ),
        );
        final iconContext = tester.element(icon);
        expect(
          IconTheme.of(iconContext).color,
          failed
              ? FTheme.of(iconContext).colors.destructive
              : const Color(0xff15803d),
        );
        expect(
          tester.getRect(_key('server-save')).bottom -
              tester.getRect(_key('server-type')).top,
          closeTo(formHeight, 0.01),
        );

        if (entry == 'add-server') {
          await tester.pump(const Duration(seconds: 6));
        } else {
          await _enter(tester, 'server-url', 'changed.example');
        }
        await tester.pumpAndSettle();
        expect(feedback, findsNothing);

        final cancel = find.text('Cancel');
        await tester.ensureVisible(cancel);
        await tester.tap(cancel);
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'server editor dialogs keep header and footer fixed while body scrolls',
    (tester) async {
      final repo = MemoryServerRepository()..items = [_saved];
      await _pump(tester, repo, _Auth());
      tester.view.physicalSize = const Size(500, 420);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpAndSettle();

      for (final (entry, title) in [
        ('add-server', 'Add server'),
        ('edit-server-row-${_saved.id}', 'Edit server'),
      ]) {
        await _tap(tester, entry);
        final titleBefore = tester.getRect(find.text(title).last);
        final testBefore = tester.getRect(_key('server-test'));
        final saveBefore = tester.getRect(_key('server-save'));
        final typeBefore = tester.getRect(_key('server-type'));

        await tester.drag(_key('server-editor-scroll'), const Offset(0, -160));
        await tester.pumpAndSettle();

        expect(tester.getRect(find.text(title).last), titleBefore);
        expect(tester.getRect(_key('server-test')), testBefore);
        expect(tester.getRect(_key('server-save')), saveBefore);
        expect(
          tester.getRect(_key('server-type')).top,
          lessThan(typeBefore.top),
        );

        await tester.tap(find.text('Cancel'));
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('settings list shows the saved server brand icon', (
    tester,
  ) async {
    final repo = MemoryServerRepository()..items = [_saved];
    await _pump(tester, repo, _Auth());
    final image = find.descendant(
      of: _key(_saved.id),
      matching: find.byType(Image),
    );
    expect(image, findsOneWidget);
    final asset = tester.widget<Image>(image).image as AssetImage;
    expect(asset.assetName, 'assets/icons/servers/emby.png');
  });

  testWidgets('server type opens a branded modal without losing edits', (
    tester,
  ) async {
    final repo = MemoryServerRepository()..items = [_saved];
    await _pump(tester, repo, _Auth());
    await _edit(tester, repo.items.single.id);
    await _enter(tester, 'server-name', 'Renamed');
    await _enter(tester, 'server-password', 'draft password');

    final picker = _key('server-type-dialog');
    await _tap(tester, 'server-type');
    expect(picker, findsOneWidget);
    final rows = find.descendant(of: picker, matching: find.byType(FButton));
    expect(rows, findsNWidgets(5));
    for (final type in MediaServerType.values) {
      final row = _key('pick-server-type-${type.name}');
      expect(row, findsOneWidget);
      expect(
        tester.widget<FButton>(row).selected,
        type == MediaServerType.emby,
      );
      final asset =
          tester
                  .widget<Image>(
                    find.descendant(of: row, matching: find.byType(Image)),
                  )
                  .image
              as AssetImage;
      final name = type == MediaServerType.fnmovie ? 'fnos' : type.name;
      expect(asset.assetName, 'assets/icons/servers/$name.png');
    }

    TextEditingController field(String key) => tester
        .widget<EditableText>(
          find.descendant(of: _key(key), matching: find.byType(EditableText)),
        )
        .controller;

    await _tap(tester, 'cancel-server-type');
    expect(picker, findsNothing);
    expect(field('server-name').text, 'Renamed');
    expect(field('server-password').text, 'draft password');

    await _tap(tester, 'server-type');
    await _tap(tester, 'pick-server-type-emby');
    expect(picker, findsNothing);
    expect(field('server-password').text, 'draft password');

    await _tap(tester, 'server-type');
    await _tap(tester, 'pick-server-type-ugreen');
    expect(picker, findsNothing);
    expect(_key('ugreen-fingerprint'), findsOneWidget);
    expect(field('server-name').text, 'Renamed');
    expect(field('server-url').text, 'media.example');
    expect(field('server-username').text, isEmpty);
    expect(field('server-password').text, isEmpty);
    expect(repo.items.single.type, MediaServerType.emby);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Emby Save authenticates before persisting an account', (
    tester,
  ) async {
    final repo = MemoryServerRepository();
    final auth = _Auth();
    await _pump(tester, repo, auth);
    await _add(tester);
    await _tap(tester, 'server-save');
    expect(auth.calls, 1);
    expect(auth.lastPassword, ' password ');
    expect(auth.lastUrl, 'http://media.example');
    expect(auth.lastDevice, 'device');
    expect(repo.items.single.accessToken, 'new-token');
    expect(repo.items.single.userId, 'alice-id');
    expect(repo.items.single.apiKey, isEmpty);
    expect(repo.items.single.username, 'alice');
    expect(find.text('Emby · alice'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Test authenticates without saving and Save reuses its result', (
    tester,
  ) async {
    final repo = MemoryServerRepository();
    final auth = _Auth();
    await _pump(tester, repo, auth);
    await _add(tester);
    await _tap(tester, 'server-test');
    expect(auth.calls, 1);
    expect(repo.items, isEmpty);
    expect(_key('server-test-result'), findsOneWidget);
    await _tap(tester, 'server-save');
    expect(auth.calls, 1);
    expect(repo.items.single.accessToken, 'new-token');
  });

  testWidgets('failed credentials cannot save and show relogin guidance', (
    tester,
  ) async {
    final repo = MemoryServerRepository();
    final auth = _Auth()..error = const AppException(FailureKind.auth);
    await _pump(tester, repo, auth);
    await _add(tester);
    await _tap(tester, 'server-save');
    expect(repo.items, isEmpty);
    expect(find.textContaining('Enter your password and save'), findsOneWidget);
    expect(_key('server-password'), findsOneWidget);
  });

  testWidgets('name-only edit preserves the session and identity', (
    tester,
  ) async {
    final repo = MemoryServerRepository()..items = [_saved];
    final auth = _Auth();
    await _pump(tester, repo, auth);
    await _edit(tester, repo.items.single.id);
    await _enter(tester, 'server-name', 'Renamed');
    await _tap(tester, 'server-save');
    final saved = repo.items.single;
    expect(auth.calls, 0);
    expect(saved.id, _saved.id);
    expect(saved.name, 'Renamed');
    expect(saved.accessToken, _saved.accessToken);
    expect(saved.deviceId, _saved.deviceId);
    expect(saved.remoteServerId, _saved.remoteServerId);
  });

  for (final field in ['server-url', 'server-username']) {
    testWidgets(
      'changing $field reauthenticates and replaces the old identity',
      (tester) async {
        final repo = MemoryServerRepository()..items = [_saved];
        final auth = _Auth();
        await _pump(tester, repo, auth);
        await _edit(tester, repo.items.single.id);
        await _enter(
          tester,
          field,
          field == 'server-url' ? 'other.example' : 'bob',
        );
        await _enter(tester, 'server-password', 'secret');
        await _tap(tester, 'server-save');
        expect(auth.calls, 1);
        expect(repo.items, hasLength(1));
        expect(repo.items.single.id, isNot(_saved.id));
        expect(repo.items.single.accessToken, 'new-token');
      },
    );
  }

  testWidgets(
    'entering a password refreshes the session with the same identity',
    (tester) async {
      final repo = MemoryServerRepository()..items = [_saved];
      final auth = _Auth();
      await _pump(tester, repo, auth);
      await _edit(tester, repo.items.single.id);
      await _enter(tester, 'server-password', 'secret');
      await _tap(tester, 'server-save');
      expect(auth.calls, 1);
      expect(repo.items.single.id, _saved.id);
      expect(repo.items.single.accessToken, 'new-token');
    },
  );

  testWidgets('existing Test validates the user session and allows relogin', (
    tester,
  ) async {
    final repo = MemoryServerRepository()..items = [_saved];
    final auth = _Auth();
    final request = RequestOptions(path: '/emby/Users/alice-id');
    final session = _Session()
      ..error = DioException(
        requestOptions: request,
        response: Response(requestOptions: request, statusCode: 401),
        type: DioExceptionType.badResponse,
      );
    await _pump(tester, repo, auth, session: session);
    await _edit(tester, repo.items.single.id);
    await _tap(tester, 'server-test');
    expect(session.calls, 1);
    expect(auth.calls, 0);
    expect(find.textContaining('session expired'), findsOneWidget);
    expect(repo.items.single.accessToken, 'old-token');
    // A revoked passwordless account must authenticate even with an empty field.
    await _tap(tester, 'server-save');
    expect(auth.calls, 1);
    expect(auth.lastPassword, '');
    expect(repo.items.single.accessToken, 'new-token');
  });

  testWidgets('pending login prevents duplicates and ignores edited inputs', (
    tester,
  ) async {
    final repo = MemoryServerRepository();
    final pending = Completer<EmbyAuthResult>();
    final auth = _Auth()..pending = pending;
    await _pump(tester, repo, auth);
    await _add(tester);
    await _tap(tester, 'server-test');
    await _tap(tester, 'server-test');
    await _tap(tester, 'server-save');
    expect(auth.calls, 1);
    await _enter(tester, 'server-username', 'bob');
    pending.complete(auth.result());
    await tester.pumpAndSettle();
    expect(_key('server-test-result'), findsNothing);
    expect(repo.items, isEmpty);
    auth.pending = null;
    await _tap(tester, 'server-save');
    expect(auth.calls, 2);
    expect(repo.items.single.username, 'bob');
    expect(tester.takeException(), isNull);
  });

  testWidgets('dismissed editor ignores a pending authentication response', (
    tester,
  ) async {
    final repo = MemoryServerRepository();
    final pending = Completer<EmbyAuthResult>();
    final auth = _Auth()..pending = pending;
    await _pump(tester, repo, auth);
    await _add(tester);
    await _tap(tester, 'server-test');
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    pending.complete(auth.result());
    await tester.pumpAndSettle();
    expect(repo.items, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets('back during Save ignores authentication before route disposal', (
    tester,
  ) async {
    final repo = MemoryServerRepository();
    final pending = Completer<EmbyAuthResult>();
    final auth = _Auth()..pending = pending;
    await _pump(tester, repo, auth);
    await _add(tester);
    await _tap(tester, 'server-save');
    final context = tester.element(_key('server-password'));
    Navigator.of(context).pop();
    pending.complete(auth.result());
    await tester.pumpAndSettle();
    expect(repo.items, isEmpty);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'storage failure leaves editor open and retains login for retry',
    (tester) async {
      final repo = MemoryServerRepository()..fail = true;
      final auth = _Auth();
      await _pump(tester, repo, auth);
      await _add(tester);
      await _tap(tester, 'server-save');
      expect(repo.items, isEmpty);
      expect(_key('server-save'), findsOneWidget);
      repo.fail = false;
      await _tap(tester, 'server-save');
      expect(auth.calls, 1);
      expect(repo.items.single.accessToken, 'new-token');
    },
  );

  testWidgets('Jellyfin API key mode can be explicitly selected', (
    tester,
  ) async {
    final repo = MemoryServerRepository();
    final auth = _Auth();
    await _pump(tester, repo, auth);
    await _tap(tester, 'add-server');
    await _tap(tester, 'server-auth-method');
    await tester.tap(find.text('API key').last);
    await tester.pumpAndSettle();
    expect(_key('server-api-key'), findsOneWidget);
    expect(_key('server-password'), findsNothing);
    await _enter(tester, 'server-name', 'Jellyfin Home');
    await _enter(tester, 'server-url', 'jellyfin.example');
    await _enter(tester, 'server-api-key', 'jellyfin-key');
    await _tap(tester, 'server-save');
    expect(auth.calls, 0);
    expect(repo.items.single.type, MediaServerType.jellyfin);
    expect(repo.items.single.apiKey, 'jellyfin-key');
    expect(repo.items.single.accessToken, isEmpty);
  });

  testWidgets('Emby credentials are localized in Chinese', (tester) async {
    final repo = MemoryServerRepository()..items = [_saved];
    await _pump(tester, repo, _Auth(), locale: 'zh');
    await _edit(tester, repo.items.single.id);
    expect(find.text('编辑服务器'), findsOneWidget);
    expect(find.text('服务器类型'), findsOneWidget);
    expect(find.text('用户名'), findsOneWidget);
    expect(find.text('密码'), findsOneWidget);
  });
}
