import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sakuga/app/app.dart';
import 'package:sakuga/app/router.dart';
import 'package:sakuga/core/settings/settings.dart';
import 'package:sakuga/features/update/app_version.dart';
import 'package:sakuga/features/update/update_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'widget_test.dart' show appContainer, settle;

class _FakeReleaseFetcher implements ReleaseFetcher {
  _FakeReleaseFetcher(this.handler);

  final Future<ReleaseFetchResult> Function({
    required String currentVersion,
    String? etag,
  })
  handler;

  int callCount = 0;
  String? lastEtag;

  @override
  Future<ReleaseFetchResult> fetchLatest({
    required String currentVersion,
    String? etag,
  }) {
    callCount++;
    lastEtag = etag;
    return handler(currentVersion: currentVersion, etag: etag);
  }
}

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  group('AppVersion', () {
    test('parses and compares SemVer strings including v-prefix and build', () {
      final v050 = AppVersion.tryParse('0.5.0+15')!;
      final v051 = AppVersion.tryParse('v0.5.1')!;
      final v0100 = AppVersion.tryParse('V0.10.0')!;
      final rc1 = AppVersion.tryParse('1.0.0-rc.1')!;
      final rc2 = AppVersion.tryParse('1.0.0-rc.2')!;
      final beta10 = AppVersion.tryParse('1.0.0-beta.10')!;
      final beta2 = AppVersion.tryParse('1.0.0-beta.2')!;
      final stable1 = AppVersion.tryParse('1.0.0')!;

      expect(v051 > v050, isTrue);
      expect(v0100 > v051, isTrue);
      expect(stable1 > rc2, isTrue);
      expect(rc2 > rc1, isTrue);
      expect(beta10 > beta2, isTrue);
      expect(AppVersion.tryParse('not-a-version'), isNull);
    });
  });

  group('ReleaseInfo.fromAtomFeed', () {
    test(
      'parses Atom feed, skips prereleases/foreign urls, picks highest SemVer, and converts HTML notes',
      () {
        const atomXml = '''
<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns="http://www.w3.org/2005/Atom">
  <title>Release notes from Sakuga</title>
  <entry>
    <id>tag:github.com,2008:Repository/1/v0.6.0-beta.1</id>
    <updated>2026-12-31T00:00:00Z</updated>
    <link rel="alternate" type="text/html" href="https://github.com/foliageSea/Sakuga/releases/tag/v0.6.0-beta.1"/>
    <title>Sakuga v0.6.0-beta.1</title>
    <content type="html">&lt;p&gt;Beta&lt;/p&gt;</content>
  </entry>
  <entry>
    <id>tag:github.com,2008:Repository/1/v0.9.0</id>
    <updated>2026-12-31T00:00:00Z</updated>
    <link rel="alternate" type="text/html" href="https://evil.example/releases/tag/v0.9.0"/>
    <title>Evil</title>
    <content type="html">&lt;p&gt;Untrusted&lt;/p&gt;</content>
  </entry>
  <entry>
    <id>tag:github.com,2008:Repository/1/v0.4.9</id>
    <updated>2026-12-30T01:00:00Z</updated>
    <link rel="alternate" type="text/html" href="https://github.com/foliageSea/Sakuga/releases/tag/v0.4.9"/>
    <title>Sakuga v0.4.9</title>
    <content type="html">&lt;p&gt;Older hotfix&lt;/p&gt;</content>
  </entry>
  <entry>
    <id>tag:github.com,2008:Repository/1/v0.5.1</id>
    <updated>2026-12-30T00:00:00Z</updated>
    <link rel="alternate" type="text/html" href="https://github.com/foliageSea/Sakuga/releases/tag/v0.5.1"/>
    <title>Sakuga v0.5.1</title>
    <content type="html">&lt;h2&gt;Highlights&lt;/h2&gt;
&lt;ul&gt;
&lt;li&gt;&lt;strong&gt;Intro skip&lt;/strong&gt; with &lt;code&gt;libmpv&lt;/code&gt; &amp;amp; sync&lt;/li&gt;
&lt;li&gt;See &lt;a href="https://github.com/foliageSea/Sakuga"&gt;repo&lt;/a&gt;&lt;/li&gt;
&lt;/ul&gt;
&lt;pre&gt;&lt;code&gt;&amp;lt;tag&amp;gt;ok&amp;lt;/tag&amp;gt;&lt;/code&gt;&lt;/pre&gt;</content>
  </entry>
</feed>
''';
        final release = ReleaseInfo.fromAtomFeed(atomXml);
        expect(release, isNotNull);
        expect(release!.version, '0.5.1');
        expect(release.tagName, 'v0.5.1');
        expect(release.name, 'Sakuga v0.5.1');
        expect(
          release.htmlUrl,
          'https://github.com/foliageSea/Sakuga/releases/tag/v0.5.1',
        );
        expect(release.publishedAt, DateTime.utc(2026, 12, 30));
        expect(release.body, contains('## Highlights'));
        expect(release.body, contains('- **Intro skip** with `libmpv` & sync'));
        expect(
          release.body,
          contains('- See [repo](https://github.com/foliageSea/Sakuga)'),
        );
        expect(release.body, contains('```\n<tag>ok</tag>\n```'));
      },
    );

    test('throws FormatException on malformed XML', () {
      expect(
        () => ReleaseInfo.fromAtomFeed('<feed><entry></feed>'),
        throwsFormatException,
      );
    });
  });

  group('GithubReleaseFetcher', () {
    test('fetches Atom feed with ETag and handles 304 Not Modified', () async {
      String? receivedIfNoneMatch;
      final client = MockClient((request) async {
        expect(request.url.toString(), githubReleasesAtomUrl);
        receivedIfNoneMatch = request.headers['If-None-Match'];
        if (receivedIfNoneMatch == 'W/"abc"') {
          return http.Response('', 304);
        }
        return http.Response(
          '''
<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns="http://www.w3.org/2005/Atom">
  <entry>
    <id>tag:github.com,2008:Repository/1/v0.5.1</id>
    <updated>2026-12-30T00:00:00Z</updated>
    <link rel="alternate" type="text/html" href="https://github.com/foliageSea/Sakuga/releases/tag/v0.5.1"/>
    <title>Sakuga v0.5.1</title>
    <content type="html">&lt;p&gt;Notes&lt;/p&gt;</content>
  </entry>
</feed>
''',
          200,
          headers: {'etag': 'W/"abc"'},
        );
      });

      final fetcher = GithubReleaseFetcher(client: client);
      final first = await fetcher.fetchLatest(currentVersion: '0.5.0');
      expect(first.notModified, isFalse);
      expect(first.etag, 'W/"abc"');
      expect(first.release?.version, '0.5.1');

      final second = await fetcher.fetchLatest(
        currentVersion: '0.5.0',
        etag: first.etag,
      );
      expect(receivedIfNoneMatch, 'W/"abc"');
      expect(second.notModified, isTrue);
      expect(second.etag, 'W/"abc"');
    });
  });

  group('UpdateController', () {
    test('caches release for 24h, supports ETag 304, and dismiss clears unread badge', () async {
      final release = ReleaseInfo(
        tagName: 'v0.5.1',
        version: '0.5.1',
        name: 'v0.5.1',
        body: '### Added\n- Feature A',
        htmlUrl: 'https://github.com/foliageSea/Sakuga/releases/tag/v0.5.1',
        publishedAt: DateTime.utc(2026, 12, 30),
      );
      final fetcher = _FakeReleaseFetcher(({
        required String currentVersion,
        String? etag,
      }) async {
        if (etag == '"etag-1"') {
          return const ReleaseFetchResult(etag: '"etag-1"', notModified: true);
        }
        return ReleaseFetchResult(release: release, etag: '"etag-1"');
      });

      final container = ProviderContainer(
        overrides: [
          preferencesProvider.overrideWithValue(SharedPreferencesAsync()),
          currentAppVersionProvider.overrideWith((_) async => '0.5.0'),
          releaseFetcherProvider.overrideWithValue(fetcher),
        ],
      );
      addTearDown(container.dispose);

      final t0 = DateTime.utc(2026, 12, 30, 8, 0);
      final first = await container
          .read(updateControllerProvider.notifier)
          .checkIfNeeded(now: t0);
      expect(fetcher.callCount, 1);
      expect(first.status, UpdateCheckStatus.available);
      expect(first.hasUnreadUpdate, isTrue);
      expect(container.read(hasUnreadAppUpdateProvider), isTrue);

      // Second silent check within 24h hits local cache without network call.
      final second = await container
          .read(updateControllerProvider.notifier)
          .checkIfNeeded(now: t0.add(const Duration(hours: 6)));
      expect(fetcher.callCount, 1);
      expect(second.status, UpdateCheckStatus.available);

      // Manual check bypasses cooldown and sends cached ETag -> 304 reuses release.
      final manual = await container
          .read(updateControllerProvider.notifier)
          .checkNow(now: t0.add(const Duration(hours: 6)));
      expect(fetcher.callCount, 2);
      expect(fetcher.lastEtag, '"etag-1"');
      expect(manual.status, UpdateCheckStatus.available);
      expect(manual.release?.version, '0.5.1');

      // Dismissing clears the unread badge but keeps available status in About.
      await container
          .read(updateControllerProvider.notifier)
          .dismissRelease('0.5.1');
      expect(container.read(hasUnreadAppUpdateProvider), isFalse);
      expect(container.read(updateControllerProvider).isAvailable, isTrue);
    });

    test('silent check swallows errors while manual check reports error', () async {
      final fetcher = _FakeReleaseFetcher(({
        required String currentVersion,
        String? etag,
      }) async => throw Exception('offline'));

      final container = ProviderContainer(
        overrides: [
          preferencesProvider.overrideWithValue(SharedPreferencesAsync()),
          currentAppVersionProvider.overrideWith((_) async => '0.5.0'),
          releaseFetcherProvider.overrideWithValue(fetcher),
        ],
      );
      addTearDown(container.dispose);

      final silentState = await container
          .read(updateControllerProvider.notifier)
          .checkIfNeeded();
      expect(silentState.status, UpdateCheckStatus.idle);

      final manualState = await container
          .read(updateControllerProvider.notifier)
          .checkNow();
      expect(manualState.status, UpdateCheckStatus.error);
    });
  });

  group('About update check toast', () {
    Future<void> openAboutAndTapCheck(
      WidgetTester tester,
      ReleaseFetcher fetcher,
    ) async {
      tester.view.physicalSize = const Size(1200, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final base = appContainer();
      addTearDown(base.dispose);
      final container = ProviderContainer(
        parent: base,
        overrides: [
          preferencesProvider.overrideWithValue(SharedPreferencesAsync()),
          currentAppVersionProvider.overrideWith((_) async => '0.5.0'),
          releaseFetcherProvider.overrideWithValue(fetcher),
          updateControllerProvider.overrideWith(UpdateController.new),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const SakugaApp(),
        ),
      );
      container.read(routerProvider).go('/settings');
      await settle(tester);

      final about = find.text('About Sakuga');
      await tester.ensureVisible(about);
      await tester.tap(about);
      await settle(tester);

      final checkRow = find.byKey(const ValueKey('check-for-updates'));
      await tester.ensureVisible(checkRow);
      await tester.tap(checkRow);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
    }

    testWidgets('shows up-to-date toast when already on latest version', (
      tester,
    ) async {
      final fetcher = _FakeReleaseFetcher(
        ({required String currentVersion, String? etag}) async =>
            const ReleaseFetchResult(
              release: ReleaseInfo(
                tagName: 'v0.5.0',
                version: '0.5.0',
                name: 'v0.5.0',
                body: '',
                htmlUrl:
                    'https://github.com/foliageSea/Sakuga/releases/tag/v0.5.0',
              ),
            ),
      );

      await openAboutAndTapCheck(tester, fetcher);

      final toast = find.byKey(const ValueKey('update-check-toast'));
      expect(toast, findsOneWidget);
      expect(tester.widget<Text>(toast).data, "You're up to date");
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
    });

    testWidgets('shows error toast when update check fails', (tester) async {
      final fetcher = _FakeReleaseFetcher(
        ({required String currentVersion, String? etag}) async =>
            throw Exception('offline'),
      );

      await openAboutAndTapCheck(tester, fetcher);

      final toast = find.byKey(const ValueKey('update-check-toast'));
      expect(toast, findsOneWidget);
      expect(
        tester.widget<Text>(toast).data,
        'Failed to check for updates. Tap to retry',
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await settle(tester);
    });
  });
}
