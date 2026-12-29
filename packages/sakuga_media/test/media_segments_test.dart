import 'package:sakuga_media/data/media_server/media_models.dart';
import 'package:sakuga_media/data/sync/sync_models.dart';
import 'package:sakuga_media/gateway_codec.dart';
import 'package:test/test.dart';

void main() {
  group('inferSegmentsFromChapters', () {
    test('extracts Emby MarkerType IntroStart/IntroEnd/CreditsStart as L1', () {
      final chapters = const [
        MediaChapter(
          startPosition: Duration(seconds: 60),
          name: 'Intro',
          markerType: 'IntroStart',
        ),
        MediaChapter(
          startPosition: Duration(seconds: 150),
          name: 'Main',
          markerType: 'IntroEnd',
        ),
        MediaChapter(
          startPosition: Duration(minutes: 22),
          name: 'Credits',
          markerType: 'CreditsStart',
        ),
      ];

      final segments = inferSegmentsFromChapters(
        chapters,
        totalDuration: const Duration(minutes: 24),
      );
      expect(segments, hasLength(2));
      expect(segments[0].type, MediaSegmentType.intro);
      expect(segments[0].source, MediaSegmentSource.server);
      expect(segments[0].start, const Duration(seconds: 60));
      expect(segments[0].end, const Duration(seconds: 150));
      expect(segments[1].type, MediaSegmentType.outro);
      expect(segments[1].source, MediaSegmentSource.server);
      expect(segments[1].start, const Duration(minutes: 22));
      expect(segments[1].end, const Duration(minutes: 24));
    });

    test('infers L2 intro/outro/preview from multilingual MKV chapter titles', () {
      final chapters = const [
        MediaChapter(startPosition: Duration.zero, name: 'Prologue'),
        MediaChapter(startPosition: Duration(seconds: 75), name: '02. OP'),
        MediaChapter(startPosition: Duration(seconds: 165), name: 'Part A'),
        MediaChapter(startPosition: Duration(minutes: 21), name: '【片尾曲】'),
        MediaChapter(
          startPosition: Duration(minutes: 22, seconds: 30),
          name: '次回予告',
        ),
      ];

      final segments = inferSegmentsFromChapters(
        chapters,
        totalDuration: const Duration(minutes: 23),
      );
      expect(
        segments.map((s) => (s.type, s.source, s.start, s.end)).toList(),
        const [
          (
            MediaSegmentType.intro,
            MediaSegmentSource.chapter,
            Duration(seconds: 75),
            Duration(seconds: 165),
          ),
          (
            MediaSegmentType.outro,
            MediaSegmentSource.chapter,
            Duration(minutes: 21),
            Duration(minutes: 22, seconds: 30),
          ),
          (
            MediaSegmentType.preview,
            MediaSegmentSource.chapter,
            Duration(minutes: 22, seconds: 30),
            Duration(minutes: 23),
          ),
        ],
      );
    });

    test('ignores implausible chapter durations or wrong half of video', () {
      final chapters = const [
        MediaChapter(startPosition: Duration.zero, name: 'OP'),
        MediaChapter(startPosition: Duration(seconds: 5), name: 'Too Short'),
        MediaChapter(startPosition: Duration(minutes: 3), name: 'ED'),
        MediaChapter(startPosition: Duration(minutes: 4, seconds: 30), name: 'Part A'),
      ];

      final segments = inferSegmentsFromChapters(
        chapters,
        totalDuration: const Duration(minutes: 24),
      );
      expect(segments, isEmpty);
    });
  });

  group('resolveMediaSegments priority', () {
    test('merges L1 > L2 > L3 independently per segment type', () {
      const serverIntro = MediaSegment(
        type: MediaSegmentType.intro,
        start: Duration(seconds: 40),
        end: Duration(seconds: 130),
        source: MediaSegmentSource.server,
      );
      const chapters = [
        MediaChapter(startPosition: Duration(seconds: 10), name: 'Opening'),
        MediaChapter(startPosition: Duration(seconds: 100), name: 'Part A'),
        MediaChapter(startPosition: Duration(minutes: 22), name: 'Ending'),
      ];
      const manualRule = SeriesSkipRule(
        serverId: 's1',
        seriesId: 'series-1',
        introSeconds: 90,
        outroSeconds: 85,
        updatedAtMs: 1000,
      );

      final resolved = resolveMediaSegments(
        serverSegments: const [serverIntro],
        chapters: chapters,
        manualRule: manualRule,
        totalDuration: const Duration(minutes: 23, seconds: 30),
      );
      expect(resolved, hasLength(2));
      // Intro comes from L1 server, NOT chapter or manual.
      expect(resolved[0], serverIntro);
      // Outro comes from L2 chapter, NOT manual.
      expect(resolved[1].type, MediaSegmentType.outro);
      expect(resolved[1].source, MediaSegmentSource.chapter);
      expect(resolved[1].start, const Duration(minutes: 22));
    });

    test('falls back to L3 manual rule when neither server nor chapters exist', () {
      const manualRule = SeriesSkipRule(
        serverId: 's1',
        seriesId: 'series-1',
        introSeconds: 85,
        outroSeconds: 90,
        updatedAtMs: 1000,
      );
      final resolved = resolveMediaSegments(
        manualRule: manualRule,
        totalDuration: const Duration(minutes: 24),
      );
      expect(resolved, hasLength(2));
      expect(resolved[0].type, MediaSegmentType.intro);
      expect(resolved[0].source, MediaSegmentSource.manual);
      expect(resolved[0].start, Duration.zero);
      expect(resolved[0].end, const Duration(seconds: 85));
      expect(resolved[1].type, MediaSegmentType.outro);
      expect(resolved[1].source, MediaSegmentSource.manual);
      expect(resolved[1].start, const Duration(minutes: 22, seconds: 30));
      expect(resolved[1].end, const Duration(minutes: 24));
    });
  });

  group('GatewayCodec & SyncSkipRuleRecord', () {
    test('round-trips MediaSegment through GatewayCodec', () {
      const seg = MediaSegment(
        type: MediaSegmentType.intro,
        start: Duration(seconds: 12),
        end: Duration(seconds: 102),
        source: MediaSegmentSource.server,
      );
      final decoded = GatewayCodec.decodeSegment(GatewayCodec.encodeSegment(seg));
      expect(decoded, seg);
    });

    test('round-trips SyncSkipRuleRecord and stays backward-compatible', () {
      const record = SyncSkipRuleRecord(
        serverSyncKey: 'jellyfin|account|http%3A%2F%2F10.0.0.2%3A8096|alice',
        seriesId: 'series-42',
        updatedAtMs: 1735000000000,
        introSeconds: 90,
        outroSeconds: 85,
      );
      final req = SyncExchangeRequest(
        sinceVersion: 3,
        syncServers: true,
        syncCredentials: false,
        syncProgress: true,
        syncMetadataBindings: true,
        skipRules: const [record],
      );
      final decodedReq = SyncExchangeRequest.fromJson(req.toJson());
      expect(decodedReq.skipRules, hasLength(1));
      expect(decodedReq.skipRules.single.seriesId, 'series-42');
      expect(decodedReq.skipRules.single.introSeconds, 90);
      expect(decodedReq.skipRules.single.outroSeconds, 85);

      // Legacy request JSON without skipRules key decodes cleanly.
      final legacyJson = req.toJson()..remove('skipRules');
      expect(SyncExchangeRequest.fromJson(legacyJson).skipRules, isEmpty);
    });
  });
}
