@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

import 'package:sakuga/core/settings/settings.dart';
import 'package:sakuga/data/media_server/playback_models.dart';
import 'package:sakuga/features/player/playback_progress_repository.dart';
import 'package:sakuga/features/player/web_video_controller.dart';

class _FakePlaybackSession implements PlaybackSession {}

Future<void> _waitUntil(bool Function() ready) async {
  final elapsed = Stopwatch()..start();
  while (!ready()) {
    if (elapsed.elapsed > const Duration(seconds: 5)) {
      throw TimeoutException('Media state did not settle');
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

String _silentWave() {
  const sampleRate = 8000;
  const frameCount = sampleRate * 8;
  final bytes = Uint8List(44 + frameCount);
  final view = ByteData.sublistView(bytes);
  void text(int offset, String value) =>
      bytes.setRange(offset, offset + value.length, ascii.encode(value));
  void u16(int offset, int value) =>
      view.setUint16(offset, value, Endian.little);
  void u32(int offset, int value) =>
      view.setUint32(offset, value, Endian.little);
  text(0, 'RIFF');
  u32(4, bytes.length - 8);
  text(8, 'WAVEfmt ');
  u32(16, 16); // fmt header size
  u16(20, 1); // PCM
  u16(22, 1); // mono
  u32(24, sampleRate);
  u32(28, sampleRate); // bytes per second
  u16(32, 1); // bytes per frame
  u16(34, 8); // bits per sample
  text(36, 'data');
  u32(40, frameCount);
  bytes.fillRange(44, bytes.length, 128); // signed midpoint for unsigned PCM
  return 'data:audio/wav;base64,${base64.encode(bytes)}';
}

void main() {
  test('the Web engine creates an inline video element for Flutter', () async {
    final controller = WebVideoController();
    addTearDown(controller.dispose);
    final container = web.HTMLDivElement();
    controller.attach(container);
    expect(container.firstChild, controller.video);
    expect(controller.video.playsInline, isTrue);
    expect(controller.video.controls, isFalse);
    expect(controller.playing, isFalse);
    expect(controller.duration, Duration.zero);

    await controller.setRate(1.5);
    await controller.setVolume(45);
    expect(controller.rate, 1.5);
    expect(controller.volume, closeTo(45, 0.01));
    await controller.setVolume(0);
    expect(controller.video.muted, isTrue);
    expect(controller.volume, 0);
  });

  test(
    'a real browser media element plays, resumes, seeks, and pauses',
    () async {
      final controller = WebVideoController();
      addTearDown(controller.dispose);
      final container = web.HTMLDivElement();
      web.document.body!.appendChild(container);
      addTearDown(() => container.remove());
      controller.attach(container);
      await controller.setVolume(
        0,
      ); // Muted playback is allowed without a gesture.
      controller.load(
        PlaybackSource(
          url: '/media/fixture.wav',
          headers: const {},
          session: _FakePlaybackSession(),
          startPosition: const Duration(seconds: 2),
        ),
        hls: false,
      );
      // Swap in a local fixture on the DOM alone; production load() still
      // confines source addresses to the gateway's /media path.
      controller.video.src = _silentWave();
      await _waitUntil(() => controller.hasTimeline);
      expect(controller.playing, isFalse);
      expect(controller.playRequested, isFalse);
      await controller.playOrPause();
      expect(controller.playRequested, isTrue);
      await _waitUntil(() => controller.hasPlayed && controller.hasTimeline);
      expect(controller.playing, isTrue);
      expect(controller.duration, const Duration(seconds: 8));
      expect(
        controller.position,
        greaterThanOrEqualTo(const Duration(seconds: 2)),
      );
      await controller.playOrPause();
      expect(controller.playing, isFalse);
      expect(controller.playRequested, isFalse);
      await controller.seek(const Duration(seconds: 5));
      await _waitUntil(() => !controller.video.seeking);
      expect(controller.position, const Duration(seconds: 5));
    },
  );

  test('subtitles use a single same-origin WebVTT DOM track', () {
    final controller = WebVideoController();
    addTearDown(controller.dispose);
    controller.selectSubtitle(
      const SubtitleSource(url: '/media/a/sub.vtt', language: 'en'),
      'External',
    );
    final track =
        controller.video.querySelector('track') as web.HTMLTrackElement;
    expect(track.getAttribute('src'), '/media/a/sub.vtt');
    expect(track.getAttribute('label'), 'External');
    expect(track.getAttribute('srclang'), 'en');
    expect(track.track.mode, 'showing');
    controller.selectSubtitle(
      const SubtitleSource(url: '/media/b/sub.vtt', language: 'ja'),
      'External',
    );
    expect(controller.video.querySelectorAll('track').length, 1);
    controller.selectSubtitle(null, 'External');
    expect(controller.video.querySelector('track'), isNull);
  });

  test('Web media and subtitles reject URLs off the scoped origin', () {
    final controller = WebVideoController();
    addTearDown(controller.dispose);
    for (final url in [
      'https://example.invalid/media/a/main.mp4',
      '//example.invalid/media/a/main.mp4',
      '/not-media/main.mp4',
    ]) {
      final source = PlaybackSource(
        url: url,
        headers: const {},
        session: _FakePlaybackSession(),
      );
      expect(() => controller.load(source, hls: false), throwsFormatException);
      expect(controller.video.getAttribute('src'), isNull);
      expect(
        () => controller.selectSubtitle(SubtitleSource(url: url), 'External'),
        throwsFormatException,
      );
      expect(controller.video.querySelector('track'), isNull);
    }
  });

  test('gateway progress does not consult browser storage', () async {
    final scope = ProviderContainer(
      overrides: [
        preferencesProvider.overrideWith((_) => throw StateError('blocked')),
      ],
    );
    addTearDown(scope.dispose);
    final repo = scope.read(playbackProgressRepositoryProvider);
    await repo.save(
      serverId: 's',
      userId: 'u',
      itemId: 'i',
      positionTicks: 400,
    );
    expect(await repo.load(serverId: 's', userId: 'u', itemId: 'i'), isNull);
    expect(await repo.loadAll(serverId: 's', userId: 'u'), isEmpty);
    expect(await repo.loadAllEntries(serverId: 's', userId: 'u'), isEmpty);
    await repo.clearIfMatches(
      serverId: 's',
      userId: 'u',
      itemId: 'i',
      positionTicks: 400,
    );
  });
}
