import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sakuga/app/theme.dart';
import 'package:sakuga/core/settings/settings.dart';
import 'package:sakuga/data/media_server/media_server_client.dart';
import 'package:sakuga/data/media_server/server_profile.dart';
import 'package:sakuga/features/metadata/metadata_batch_scrape_controller.dart';
import 'package:sakuga/features/metadata/metadata_batch_scrape_dialog.dart';
import 'package:sakuga/l10n/generated/app_localizations.dart';
import 'package:sakuga_media/data/metadata/metadata_batch_scraper.dart';

import 'fakes.dart';

class _FakeBatchScrapeController extends MetadataBatchScrapeController {
  bool? lastForceRefresh;
  String? lastLibraryId;
  bool cancelledCalled = false;
  Completer<void>? gate;

  @override
  MetadataScrapeProgress? build() => null;

  @override
  Future<MetadataScrapeProgress?> start({
    required MediaServerClient client,
    required String userId,
    String? libraryId,
    bool forceRefresh = false,
  }) async {
    lastForceRefresh = forceRefresh;
    lastLibraryId = libraryId;
    state = MetadataScrapeProgress(
      serverId: client.server.id,
      running: true,
      completed: 1,
      total: 4,
      matched: 1,
      skipped: 0,
      currentItem: 'Dune: Part Two',
    );
    await gate?.future;
    if (cancelledCalled) return state;
    final done = MetadataScrapeProgress(
      serverId: client.server.id,
      running: false,
      completed: 4,
      total: 4,
      matched: 3,
      skipped: 1,
    );
    state = done;
    return done;
  }

  @override
  Future<void> cancel() async {
    cancelledCalled = true;
    final current = state;
    if (current != null) {
      state = MetadataScrapeProgress(
        serverId: current.serverId,
        running: false,
        completed: current.completed,
        total: current.total,
        matched: current.matched,
        skipped: current.skipped,
        cancelled: true,
      );
    }
  }
}

void main() {
  group('MetadataScrapeProgress', () {
    test('round-trips JSON payload with skipped and currentItem', () {
      const progress = MetadataScrapeProgress(
        serverId: 'srv-1',
        running: true,
        completed: 4,
        total: 10,
        matched: 3,
        skipped: 1,
        currentItem: 'Interstellar',
      );
      final encoded = progress.toJson();
      final decoded = MetadataScrapeProgress.fromJson(
        encoded,
        fallbackServerId: 'fallback',
      );
      expect(decoded.serverId, 'srv-1');
      expect(decoded.running, isTrue);
      expect(decoded.completed, 4);
      expect(decoded.total, 10);
      expect(decoded.matched, 3);
      expect(decoded.skipped, 1);
      expect(decoded.currentItem, 'Interstellar');
      expect(decoded.cancelled, isFalse);
      expect(decoded.error, isNull);
    });

    test('falls back to fallbackServerId when omitted', () {
      final decoded = MetadataScrapeProgress.fromJson(
        const {'running': false, 'cancelled': true, 'error': 'scan_failed'},
        fallbackServerId: 'srv-2',
      );
      expect(decoded.serverId, 'srv-2');
      expect(decoded.running, isFalse);
      expect(decoded.cancelled, isTrue);
      expect(decoded.error, 'scan_failed');
    });
  });

  group('showMetadataBatchScrapeDialog', () {
    testWidgets(
      'selects full rescrape mode, displays live progress, and finishes',
      (tester) async {
        final controller = _FakeBatchScrapeController()
          ..gate = Completer<void>();
        final client = FakeMediaServerClient(
          server: const ServerProfile(
            id: 'srv-dav',
            name: 'Home WebDAV',
            baseUrl: 'http://192.168.1.2:8080/dav',
            type: MediaServerType.webdav,
          ),
        );
        final theme = createAppTheme(
          const AppSettings(),
          brightness: Brightness.dark,
          touch: false,
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              metadataBatchScrapeProvider.overrideWith(() => controller),
            ],
            child: MaterialApp(
              locale: const Locale('en'),
              localizationsDelegates: const [
                AppLocalizations.delegate,
                ...FLocalizations.localizationsDelegates,
              ],
              supportedLocales: AppLocalizations.supportedLocales,
              theme: theme.toApproximateMaterialTheme(),
              builder: (context, child) =>
                  FTheme(data: theme, child: child!),
              home: Builder(
                builder: (context) => Center(
                  child: FButton(
                    key: const ValueKey('open-scrape-dialog'),
                    onPress: () => showMetadataBatchScrapeDialog(
                      context,
                      client: client,
                      userId: 'webdav',
                      libraryId: 'lib-movies',
                      scopeLabel: 'Movies',
                    ),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const ValueKey('open-scrape-dialog')));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('scrape-mode-missing')), findsOneWidget);
        expect(find.byKey(const ValueKey('scrape-mode-full')), findsOneWidget);
        expect(find.text('Movies'), findsOneWidget);

        // Switch to Full rescrape mode and start
        await tester.tap(find.byKey(const ValueKey('scrape-mode-full')));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('scrape-dialog-start')));
        await tester.pump();

        expect(controller.lastForceRefresh, isTrue);
        expect(controller.lastLibraryId, 'lib-movies');
        expect(find.byKey(const ValueKey('scrape-dialog-status')), findsOneWidget);
        expect(find.text('Scraping 1 / 4'), findsOneWidget);
        expect(find.text('25%'), findsOneWidget);
        expect(find.text('Processing: Dune: Part Two'), findsOneWidget);
        expect(find.byKey(const ValueKey('scrape-dialog-stop')), findsOneWidget);

        // Complete scraping and verify summary & "Scrape again"
        controller.gate!.complete();
        await tester.pumpAndSettle();

        expect(find.text('Scrape complete: 3 / 4 matched'), findsOneWidget);
        expect(find.text('Matched 3 · Skipped 1'), findsOneWidget);
        expect(find.byKey(const ValueKey('scrape-dialog-again')), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('scrape-dialog-again')));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('scrape-mode-missing')), findsOneWidget);
      },
    );
  });
}
