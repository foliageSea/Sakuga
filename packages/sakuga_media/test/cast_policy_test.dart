import 'package:sakuga_media/data/cast/cast_playback.dart';
import 'package:sakuga_media/data/cast/cast_tracks.dart';
import 'package:sakuga_media/data/dlna/dlna_models.dart';
import 'package:sakuga_media/data/media_server/media_models.dart';
import 'package:sakuga_media/data/media_server/playback_models.dart';
import 'package:test/test.dart';

void main() {
  final start = DateTime.utc(2026);
  const native = CastPlaybackPolicy.native;
  const playing = DlnaTransportState.playing;
  const stopped = DlnaTransportState.stopped;
  const none = CastPollAction.none;
  const total = Duration(seconds: 1000);

  final uri = Uri.parse('http://192.168.0.2/video');
  DateTime at(int s) => start.add(Duration(seconds: s));
  Duration sec(int s) => Duration(seconds: s);
  CastSession open({int resume = 0, bool transcoding = false}) =>
      CastSession(sec(resume), start)
        ..connecting(uri, CastRoute.original, start)
        ..pushed(start, sec(resume), transcoding: transcoding);
  CastPollAction poll(
    CastSession session,
    int t,
    int pos, {
    DlnaTransportState state = playing,
    String? track,
    bool recent = false,
    int offset = 0,
    CastPlaybackPolicy policy = native,
  }) => session.sample(
    now: at(t),
    state: state,
    info: DlnaPositionInfo(
      position: sec(pos),
      duration: total,
      trackUri: track,
    ),
    duration: total,
    offset: sec(offset),
    saveInterval: policy.saveInterval,
    recentRequest: recent,
  );

  test('PLAYING without actual playback waits and times out', () {
    final s = open();
    expect(poll(s, 1, 0), none);
    expect(s.phase, CastSessionPhase.buffering);
    expect(poll(s, 8, 0), CastPollAction.fallback);
    final hls = open(transcoding: true);
    expect(poll(hls, 14, 0), none);
    expect(
      poll(hls, 16, 0, state: DlnaTransportState.transitioning, recent: true),
      none,
    );
    expect(poll(hls, 25, 0, state: stopped), CastPollAction.fallback);
  });

  for (final policy in CastPlaybackPolicy.values) {
    test('progress interval and confirmed completion on ${policy.name}', () {
      final s = open();
      expect(poll(s, 1, 0, state: stopped, policy: policy), none);
      expect(poll(s, 2, 984, policy: policy), none);
      expect(
        poll(s, policy.saveInterval.inSeconds, 985, policy: policy),
        CastPollAction.saveProgress,
      );
      expect(poll(s, 16, 0, state: stopped, policy: policy), none);
      expect(
        poll(s, 31, 0, state: stopped, policy: policy),
        CastPollAction.completed,
      );
      expect(s.confirmed, sec(985));
      expect(s.canPoll, isFalse);
    });
  }
  test('watch threshold does not advance an episode after a manual stop', () {
    expect(native.isWatched(sec(940), total), isTrue);
    final s = open();
    poll(s, 1, 940);
    poll(s, 2, 984);
    poll(s, 3, 0, state: stopped);
    expect(poll(s, 4, 0, state: stopped), CastPollAction.stopped);
    expect(CastSession.nearEnd(sec(2), sec(10)), isFalse);
    expect(CastSession.nearEnd(sec(999), Duration.zero), isFalse);
  });

  test('seek begins only when ready, ignores stale samples and confirms the latest target', () {
    final s = open(resume: 600);
    expect(poll(s, 1, 0, state: DlnaTransportState.transitioning), none);
    expect(poll(s, 2, 0), CastPollAction.seek);
    expect(poll(s, 3, 1), none);
    expect(s.display, sec(600));
    expect(poll(s, 4, 2), CastPollAction.seek);
    poll(s, 5, 601);
    expect(s.confirmed, sec(601));
    s.seek(sec(300), at(6));
    s.seek(sec(200), at(7));
    poll(s, 8, 300);
    expect(s.display, sec(200));
    expect(s.confirmed, sec(601));
    poll(s, 9, 201);
    expect(s.confirmed, sec(201));
    expect(s.requested, isNull);
    s.seek(sec(800), at(10));
    poll(s, 19, 203);
    expect(s.display, sec(201));
    expect(s.failure, CastFailure.seek);
  });
  test('transcoded seek uses the stream offset exactly once', () {
    final s = open(resume: 200);
    s.pushed(at(0), sec(600), transcoding: true);
    expect(
      poll(s, 0, 0, state: DlnaTransportState.transitioning, offset: 600),
      none,
    );
    expect(s.confirmed, sec(200));
    expect(s.display, sec(600));
    expect(poll(s, 1, 7, offset: 600), none);
    expect(s.display, sec(607));
    expect(s.requested, isNull);
  });

  CastSession offline() {
    final s = open();
    poll(s, 1, 400);
    s.disconnected(at(2));
    s.disconnected(at(3));
    expect(s.disconnected(at(4)), CastPollAction.rediscover);
    expect(s.phase, CastSessionPhase.reconnecting);
    expect(s.due(at(4)), isFalse);
    return s;
  }

  test('reconnect matches URI and honors receiver pause', () {
    final s = offline();
    poll(s, 5, 430, state: DlnaTransportState.paused, track: uri.toString());
    expect(s.confirmed, sec(430));
    expect(s.phase, CastSessionPhase.paused);
    expect(s.disconnected(at(6)), none);
  });
  test('reconnect never takes over unverified or unrelated playback', () {
    for (final track in [null, 'NOT_IMPLEMENTED', 'http://192.168.0.2/other']) {
      final s = offline();
      expect(poll(s, 5, 900, track: track), CastPollAction.failed);
      expect(s.confirmed, sec(400));
      expect(s.detached, isTrue);
    }
  });
  test('recovery stops at the 60 second deadline, even during backoff', () {
    final s = offline();
    expect(s.expired(at(61)), isFalse);
    expect(s.disconnected(at(62)), CastPollAction.failed);
    expect(s.failure, CastFailure.network);
    expect(s.canPoll, isFalse);
  });
  test('fallback respects settings, time and retry budget', () {
    final s = open();
    expect(s.fallback(at(8), allowTranscode: true), CastRoute.relay);
    expect(s.fallback(at(16), allowTranscode: true), CastRoute.compatible);
    expect(s.fallback(at(17), allowTranscode: true), isNull);
    final relay = open()..route = CastRoute.relay;
    expect(relay.fallback(at(1), allowTranscode: false), isNull);
    expect(relay.fallback(at(2), allowTranscode: true), CastRoute.remux);
    expect(relay.fallback(at(3), allowTranscode: true), CastRoute.compatible);
    expect(open().fallback(at(30), allowTranscode: true), isNull);
  });
  test(
    'rejected transport commands advance to the next distinct route',
    () async {
      final s = CastSession(Duration.zero, DateTime.now());
      final sent = <CastRoute>[];
      await s.push(
        initial: CastRoute.original,
        allowTranscode: true,
        stale: () => false,
        send: (route) async {
          sent.add(route);
          s.connecting(uri, route, DateTime.now());
          if (route != CastRoute.compatible)
            throw const DlnaException('unsupported');
        },
      );
      expect(sent, [CastRoute.original, CastRoute.relay, CastRoute.compatible]);
    },
  );

  test(
    'stalled initial clock triggers fallback but a paused receiver does not',
    () {
      final s = open();
      poll(s, 1, 1);
      expect(poll(s, 9, 1), CastPollAction.fallback);
      final paused = open();
      poll(paused, 1, 1);
      expect(
        poll(paused, 15, 1, state: DlnaTransportState.paused),
        CastPollAction.saveProgress,
      );
      expect(poll(paused, 16, 1), none);
      final compatible = open()..route = CastRoute.compatible;
      expect(
        compatible.fallback(at(15), allowTranscode: true),
        CastRoute.lowBitrate,
      );
      expect(compatible.fallback(at(16), allowTranscode: true), isNull);
    },
  );

  test('episode navigation respects boundaries and missing items', () {
    const episodes = [
      MediaItem(id: 'a', name: 'A', type: MediaType.episode),
      MediaItem(id: 'b', name: 'B', type: MediaType.episode),
    ];
    expect(episodes.adjacentEpisode('a'), episodes.last);
    expect(episodes.adjacentEpisode('b', previous: true), episodes.first);
    expect(episodes.adjacentEpisode('b'), isNull);
    expect(episodes.adjacentEpisode('a', previous: true), isNull);
    expect(episodes.adjacentEpisode('missing'), isNull);
  });

  test('track selection distinguishes stream IDs from subtitle positions', () {
    const tracks = [PlaybackAudioTrack(index: 5)];
    expect(defaultCastAudioIndex(tracks, 7), 7);
    expect(defaultCastAudioIndex(tracks, null), 5);
    expect(defaultCastAudioIndex([], null), isNull);
    const primary = SubtitleSource(url: 'zh.srt', index: 8);
    const other = SubtitleSource(url: 'en.srt');
    final subs = mergeCastSubtitles(
      [primary],
      [const SubtitleSource(url: '', index: 8), other],
    );
    expect(subs, [primary, other]);
    expect(selectedCastSubtitle(subs, 0), primary);
    expect(selectedCastSubtitle(subs, 8), isNull);
    expect(selectedCastSubtitle(subs, -1), isNull);
    expect(selectedCastSubtitle(subs, null), isNull);
  });

  test('local processing respects upstream audio and subtitle handling', () {
    CastTranscodeMode mode(
      bool web, {
      bool browser = false,
      int audio = 1,
      SubtitleSource? sub,
    }) => castTranscodeMode(
      gateway: web,
      mediaBrowser: browser,
      selectedAudio: audio,
      defaultAudio: 1,
      subtitle: sub,
      subtitles: [if (sub != null) sub],
    );
    for (final web in [false, true]) {
      expect(mode(web), CastTranscodeMode.direct);
      expect(mode(web, audio: 2), CastTranscodeMode.remux);
      expect(
        mode(web, sub: const SubtitleSource(url: '', embedded: true)),
        CastTranscodeMode.burnSubtitle,
      );
      expect(
        mode(
          web,
          sub: const SubtitleSource(url: 'zh.ass?token=x', embedded: false),
        ),
        CastTranscodeMode.burnSubtitle,
      );
    }
    expect(mode(true, browser: true, audio: 2), CastTranscodeMode.direct);
    expect(mode(false, browser: true, audio: 2), CastTranscodeMode.remux);
  });
}
