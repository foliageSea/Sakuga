import 'package:sakuga_media/data/cast/cast_playback.dart';
import 'package:sakuga_media/data/cast/cast_tracks.dart';
import 'package:sakuga_media/data/dlna/dlna_models.dart';
import 'package:sakuga_media/data/media_server/media_models.dart';
import 'package:sakuga_media/data/media_server/playback_models.dart';
import 'package:test/test.dart';

void main() {
  final start = DateTime.utc(2026);
  const native = CastPlaybackPolicy.native;
  const gateway = CastPlaybackPolicy.gateway;
  const playing = DlnaTransportState.playing;
  const stopped = DlnaTransportState.stopped;
  const none = CastPollAction.none;
  const total = Duration(seconds: 1000);

  CastPollAction poll(
    CastPlaybackMonitor monitor,
    int seconds,
    DlnaTransportState state, {
    int position = 990,
    bool seeking = false,
  }) => monitor.observe(
    now: start.add(Duration(seconds: seconds)),
    state: state,
    position: Duration(seconds: position),
    duration: total,
    seeking: seeking,
  );

  for (final policy in CastPlaybackPolicy.values) {
    group(policy.name, () {
      test('transcode adds the seek offset and preserves full runtime', () {
        final result = policy.timeline(
          info: const DlnaPositionInfo(
            position: Duration(seconds: 7),
            duration: Duration(seconds: 20),
          ),
          state: playing,
          position: Duration.zero,
          duration: total,
          transcodeOffset: const Duration(seconds: 600),
        );
        expect(result.position, const Duration(seconds: 607));
        expect(result.duration, total);
      });

      test('empty STOPPED response preserves the last playback sample', () {
        final result = policy.timeline(
          info: const DlnaPositionInfo(
            position: Duration.zero,
            duration: Duration.zero,
          ),
          state: stopped,
          position: total,
          duration: total,
          transcodeOffset: null,
        );
        expect(result, (position: total, duration: total));
      });

      test('end takes precedence over a scheduled progress write', () {
        final monitor = CastPlaybackMonitor(policy, start);
        expect(poll(monitor, 1, stopped), none);
        expect(poll(monitor, 2, playing), none);
        expect(poll(monitor, 20, stopped), CastPollAction.completed);
      });

      test('progress saves follow the configured interval', () {
        final monitor = CastPlaybackMonitor(policy, start);
        final interval = policy == native ? 15 : 10;
        expect(poll(monitor, interval - 1, playing), none);
        expect(poll(monitor, interval, playing), CastPollAction.saveProgress);
        expect(poll(monitor, interval + 1, playing), none);
      });
    });
  }

  test('native separates watched threshold from automatic advance', () {
    expect(native.isWatched(const Duration(seconds: 900), total), isTrue);
    expect(native.isComplete(const Duration(seconds: 939), total), isFalse);
    expect(native.isComplete(const Duration(seconds: 940), total), isTrue);
    expect(native.isComplete(total, Duration.zero), isFalse);
    final monitor = CastPlaybackMonitor(native, start);
    poll(monitor, 1, playing);
    expect(poll(monitor, 2, stopped, seeking: true), none);
    expect(poll(monitor, 3, stopped, position: 100), none);
    expect(
      poll(monitor, 4, DlnaTransportState.noMedia, position: 100),
      CastPollAction.stopped,
    );
  });

  test('native errors must be consecutive, gateway keeps polling', () {
    final monitor = CastPlaybackMonitor(native, start);
    for (var i = 0; i < 3; i++) {
      expect(monitor.recordFailure(), isFalse);
    }
    poll(monitor, 1, playing);
    final web = CastPlaybackMonitor(gateway, start);
    for (var i = 1; i <= 4; i++) {
      expect(monitor.recordFailure(), i == 4);
      expect(web.recordFailure(), isFalse);
    }
  });

  test('gateway waits through startup and checks the final 15 seconds', () {
    final monitor = CastPlaybackMonitor(gateway, start);
    poll(monitor, 1, playing);
    expect(poll(monitor, 5, stopped), none);
    expect(poll(monitor, 6, stopped, position: 984), CastPollAction.stopped);
    expect(gateway.isComplete(const Duration(seconds: 985), total), isTrue);
  });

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
