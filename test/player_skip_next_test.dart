import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:sakuga/app/theme.dart';
import 'package:sakuga/core/database/sakuga_database_io.dart';
import 'package:sakuga/core/settings/settings.dart';
import 'package:sakuga/data/media_server/media_models.dart';
import 'package:sakuga/data/media_server/server_profile.dart';
import 'package:sakuga/features/player/controls/player_skip_next_controller.dart';
import 'package:sakuga/features/player/controls/player_skip_next_overlay.dart';
import 'package:sakuga/features/player/sqlite_skip_rule_repository.dart';
import 'package:sakuga/features/sync/sync_local_store_io.dart';
import 'package:sakuga/l10n/generated/app_localizations.dart';

MediaItem _episode(String id, int index, {int season = 1}) => MediaItem(
  id: id,
  name: 'Episode $index',
  type: MediaType.episode,
  seriesId: 'series-1',
  seriesName: 'Test Anime',
  parentIndexNumber: season,
  indexNumber: index,
);

void main() {
  group('resolveNextUpEpisode', () {
    test('skips specials when advancing from a regular episode', () {
      final list = [
        _episode('e1', 1, season: 1),
        _episode('sp1', 1, season: 0),
        _episode('e2', 2, season: 1),
      ];
      expect(resolveNextUpEpisode(list, 'e1')?.id, 'e2');
      expect(resolveNextUpEpisode(list, 'e2'), isNull);
    });

    test('advances across regular seasons', () {
      final list = [
        _episode('s1e12', 12, season: 1),
        _episode('s2e1', 1, season: 2),
      ];
      expect(resolveNextUpEpisode(list, 's1e12')?.id, 's2e1');
    });
  });

  group('PlayerSkipNextController', () {
    test('prompt mode shows skip intro button and seeks on skip', () async {
      Duration? seekedTo;
      final controller = PlayerSkipNextController(
        onSeek: (target) async => seekedTo = target,
        onPlayNext: (_) async {},
      );
      addTearDown(controller.dispose);

      controller.resetForMedia(
        itemId: 'e1',
        isEpisode: true,
        segments: const [
          MediaSegment(
            type: MediaSegmentType.intro,
            start: Duration(seconds: 10),
            end: Duration(seconds: 100),
          ),
        ],
        knownDuration: const Duration(minutes: 24),
      );

      controller.onProgress(
        position: const Duration(seconds: 20),
        duration: const Duration(minutes: 24),
        playing: true,
        completed: false,
      );
      expect(controller.state.activeSkipSegment?.type, MediaSegmentType.intro);

      await controller.skipActiveSegment();
      expect(seekedTo, const Duration(seconds: 100));
      expect(controller.state.activeSkipSegment, isNull);
    });

    test('auto mode skips intro, shows undo, and suppresses after undo', () async {
      final seeks = <Duration>[];
      final controller = PlayerSkipNextController(
        onSeek: (target) async => seeks.add(target),
        onPlayNext: (_) async {},
      );
      addTearDown(controller.dispose);

      controller.updatePreferences(
        skipIntro: SkipSegmentBehavior.auto,
        skipOutro: SkipSegmentBehavior.prompt,
        autoPlayNext: true,
      );
      controller.resetForMedia(
        itemId: 'e1',
        isEpisode: true,
        segments: const [
          MediaSegment(
            type: MediaSegmentType.intro,
            start: Duration(seconds: 10),
            end: Duration(seconds: 100),
          ),
        ],
        knownDuration: const Duration(minutes: 24),
      );

      controller.onProgress(
        position: const Duration(seconds: 12),
        duration: const Duration(minutes: 24),
        playing: true,
        completed: false,
      );
      expect(seeks, [const Duration(seconds: 100)]);
      expect(controller.state.undoNotice?.previousPosition, const Duration(seconds: 12));

      await controller.undoAutoSkip();
      expect(seeks.last, const Duration(seconds: 12));
      expect(controller.state.undoNotice, isNull);

      // Re-entering the intro now shows manual button instead of auto-skipping again.
      controller.onProgress(
        position: const Duration(seconds: 15),
        duration: const Duration(minutes: 24),
        playing: true,
        completed: false,
      );
      expect(seeks, hasLength(2));
      expect(controller.state.activeSkipSegment?.type, MediaSegmentType.intro);
    });

    test('outro triggers Next Up countdown and cancel suppresses for this episode', () async {
      MediaItem? playedNext;
      final nextEp = _episode('e2', 2);
      final controller = PlayerSkipNextController(
        onSeek: (_) async {},
        onPlayNext: (ep) async => playedNext = ep,
        countdownDuration: const Duration(milliseconds: 250),
      );
      addTearDown(controller.dispose);

      controller.resetForMedia(
        itemId: 'e1',
        isEpisode: true,
        segments: const [
          MediaSegment(
            type: MediaSegmentType.outro,
            start: Duration(minutes: 22),
            end: Duration(minutes: 24),
          ),
        ],
        nextEpisode: nextEp,
        knownDuration: const Duration(minutes: 24),
      );

      controller.onProgress(
        position: const Duration(minutes: 22, seconds: 5),
        duration: const Duration(minutes: 24),
        playing: true,
        completed: false,
      );
      expect(controller.state.showNextUp, isTrue);
      expect(controller.state.nextUpEpisode?.id, 'e2');

      controller.cancelNextUp();
      expect(controller.state.showNextUp, isFalse);

      // Subsequent progress updates do not re-open Next Up for this episode.
      controller.onProgress(
        position: const Duration(minutes: 22, seconds: 10),
        duration: const Duration(minutes: 24),
        playing: true,
        completed: false,
      );
      expect(controller.state.showNextUp, isFalse);
      expect(playedNext, isNull);
    });

    testWidgets('pausing freezes Next Up until playback resumes', (tester) async {
      var plays = 0;
      final controller = PlayerSkipNextController(
        onSeek: (_) async {},
        onPlayNext: (_) async => plays++,
        countdownDuration: const Duration(seconds: 1),
      );
      addTearDown(controller.dispose);
      controller.resetForMedia(
        itemId: 'e1',
        isEpisode: true,
        nextEpisode: _episode('e2', 2),
      );

      void progress(bool playing) => controller.onProgress(
        position: const Duration(minutes: 23, seconds: 55),
        duration: const Duration(minutes: 24),
        playing: playing,
        completed: false,
      );

      progress(true);
      await tester.pump(const Duration(milliseconds: 400));
      progress(false);
      await tester.pump(const Duration(seconds: 2));
      expect(plays, 0);
      expect(controller.state.nextUpRemainingMs, 600);
      progress(true);
      await tester.pump(const Duration(milliseconds: 600));
      expect(plays, 1);
    });

    test('auto-skips outro within the episode when autoplay is off', () {
      final seeks = <Duration>[];
      final controller = PlayerSkipNextController(
        onSeek: (target) async => seeks.add(target),
        onPlayNext: (_) async => fail('Autoplay is disabled'),
      );
      addTearDown(controller.dispose);
      controller.updatePreferences(
        skipIntro: SkipSegmentBehavior.prompt,
        skipOutro: SkipSegmentBehavior.auto,
        autoPlayNext: false,
      );
      controller.resetForMedia(
        itemId: 'e1',
        isEpisode: true,
        nextEpisode: _episode('e2', 2),
        segments: const [
          MediaSegment(
            type: MediaSegmentType.outro,
            start: Duration(minutes: 22),
            end: Duration(minutes: 23),
          ),
        ],
      );
      controller.onProgress(
        position: const Duration(minutes: 22, seconds: 5),
        duration: const Duration(minutes: 24),
        playing: true,
        completed: false,
      );
      expect(seeks, [const Duration(minutes: 23)]);
      expect(controller.state.showNextUp, isFalse);
      expect(controller.state.undoNotice, isNotNull);
    });

    test('suppresses immediate Next Up when resuming at 99% of an episode', () {
      final controller = PlayerSkipNextController(
        onSeek: (_) async {},
        onPlayNext: (_) async {},
      );
      addTearDown(controller.dispose);

      controller.resetForMedia(
        itemId: 'e1',
        isEpisode: true,
        nextEpisode: _episode('e2', 2),
        initialResumePosition: const Duration(minutes: 23, seconds: 55),
        knownDuration: const Duration(minutes: 24),
      );

      controller.onProgress(
        position: const Duration(minutes: 23, seconds: 55),
        duration: const Duration(minutes: 24),
        playing: true,
        completed: false,
      );
      expect(controller.state.showNextUp, isFalse);
    });
  });

  group('PlayerSkipNextOverlay widget', () {
    testWidgets('renders bottom-right skip pill and Next Up card', (
      tester,
    ) async {
      Duration? seeked;
      MediaItem? nextPlayed;
      final controller = PlayerSkipNextController(
        onSeek: (target) async => seeked = target,
        onPlayNext: (ep) async => nextPlayed = ep,
      );
      addTearDown(controller.dispose);

      controller.resetForMedia(
        itemId: 'e1',
        isEpisode: true,
        segments: const [
          MediaSegment(
            type: MediaSegmentType.intro,
            start: Duration(seconds: 5),
            end: Duration(seconds: 90),
          ),
          MediaSegment(
            type: MediaSegmentType.outro,
            start: Duration(minutes: 22),
            end: Duration(minutes: 24),
          ),
        ],
        nextEpisode: _episode('e2', 2),
        knownDuration: const Duration(minutes: 24),
      );
      controller.onProgress(
        position: const Duration(seconds: 10),
        duration: const Duration(minutes: 24),
        playing: true,
        completed: false,
      );

      await tester.pumpWidget(
        WidgetsApp(
          color: const Color(0xFF000000),
          locale: const Locale('zh'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          builder: (context, _) => FTheme(
            data: createAppTheme(
              const AppSettings(),
              brightness: Brightness.dark,
              touch: false,
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                PlayerSkipNextOverlay(
                  controller: controller,
                  style: PlayerControlStyle.classic,
                  controlsVisible: true,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('player-skip-segment-button')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('player-skip-segment-button')));
      await tester.pumpAndSettle();
      expect(seeked, const Duration(seconds: 90));

      controller.onProgress(
        position: const Duration(minutes: 22, seconds: 5),
        duration: const Duration(minutes: 24),
        playing: true,
        completed: false,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(const ValueKey('player-next-up-card')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('player-next-up-play')));
      await tester.pumpAndSettle();
      expect(nextPlayed?.id, 'e2');
    });
  });

  group('SqliteSkipRuleRepository & SyncLocalStore', () {
    test('persists L3 skip rules in SQLite v3 and tracks sync dirty flags', () async {
      final db = SakugaDatabase.openInMemory();
      addTearDown(db.close);

      final repo = SqliteSkipRuleRepository(() async => db);
      addTearDown(repo.dispose);

      final server = const ServerProfile(
        id: 'srv-1',
        name: 'Home Jellyfin',
        type: MediaServerType.jellyfin,
        baseUrl: 'http://192.168.1.10:8096',
        username: 'alice',
        userId: 'u1',
      );

      final saved = await repo.save(
        serverId: server.id,
        seriesId: 'series-100',
        introSeconds: 88,
        outroSeconds: 92,
      );
      expect(saved?.introSeconds, 88);
      expect(saved?.outroSeconds, 92);

      final loaded = await repo.load(
        serverId: server.id,
        seriesId: 'series-100',
      );
      expect(loaded?.introSeconds, 88);
      expect(loaded?.outroSeconds, 92);

      final syncStore = SqliteSyncLocalStore(() async => db);
      final dirty = await syncStore.collectSkipRules([server], includeAll: false);
      expect(dirty, hasLength(1));
      expect(dirty.single.seriesId, 'series-100');
      expect(dirty.single.deleted, isFalse);

      await syncStore.markSkipRulesClean(dirty, [server]);
      expect(
        await syncStore.collectSkipRules([server], includeAll: false),
        isEmpty,
      );

      await repo.delete(serverId: server.id, seriesId: 'series-100');
      expect(
        await repo.load(serverId: server.id, seriesId: 'series-100'),
        isNull,
      );
      final tombstones = await syncStore.collectSkipRules(
        [server],
        includeAll: false,
      );
      expect(tombstones, hasLength(1));
      expect(tombstones.single.deleted, isTrue);
    });
  });
}
