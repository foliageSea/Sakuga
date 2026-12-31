@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

import 'package:sakuga/core/settings/settings.dart';
import 'package:sakuga/data/media_server/playback_models.dart';
import 'package:sakuga/features/player/controls/player_display_mode.dart';
import 'package:sakuga/features/player/playback_progress_repository.dart';
import 'package:sakuga/features/player/web/web_ass_renderer.dart';
import 'package:sakuga/features/player/web/web_video_controller.dart';

class _FakePlaybackSession implements PlaybackSession {}

class _FakeAssRenderer implements WebAssRenderer {
  _FakeAssRenderer(this.initialUrl);

  final String initialUrl;
  final List<String> trackUrls = [];
  final List<String> objectFits = [];
  final List<bool> visibilities = [];
  bool failNextTrack = false;
  bool destroyed = false;
  bool captured = false;

  @override
  Future<void> setTrackByUrl(String url) async {
    if (failNextTrack) {
      failNextTrack = false;
      throw StateError('failed to load ASS track');
    }
    trackUrls.add(url);
  }

  @override
  void setObjectFit(String fit) => objectFits.add(fit);

  @override
  void setVisible(bool visible) => visibilities.add(visible);

  @override
  void resize() {}

  @override
  bool captureFrame(
    web.CanvasRenderingContext2D context,
    double dx,
    double dy,
    double dw,
    double dh,
  ) {
    captured = true;
    return true;
  }

  @override
  void destroy() {
    destroyed = true;
  }
}

@JS('Function')
external JSFunction _jsFunction(String body);

@JS('Object.defineProperty')
external void _defineProperty(
  JSObject object,
  String name,
  JSObject descriptor,
);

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

  test('fatal HLS errors wait for buffered playback to stall', () {
    final controller = WebVideoController();
    final previousHls = globalContext['Hls'];
    addTearDown(() {
      controller.dispose();
      globalContext['Hls'] = previousHls;
    });
    final hls = _jsFunction('''
      this.loadSource = () => {};
      this.attachMedia = (video) => { video.testHls = this; };
      this.on = (_, listener) => { this.emitError = listener; };
      this.destroy = () => {};
    ''')..['isSupported'] = (() => true.toJS).toJS;
    globalContext['Hls'] = hls;
    controller.video['canPlayType'] = ((JSString _) => ''.toJS).toJS;
    var readyState = web.HTMLMediaElement.HAVE_FUTURE_DATA;
    var ended = false;
    _defineProperty(
      controller.video,
      'readyState',
      JSObject()..['get'] = (() => readyState.toJS).toJS,
    );
    _defineProperty(
      controller.video,
      'ended',
      JSObject()..['get'] = (() => ended.toJS).toJS,
    );
    final source = PlaybackSource(
      url: '/media/fixture/index.m3u8',
      headers: const {},
      session: _FakePlaybackSession(),
    );
    JSObject engine() => controller.video['testHls'] as JSObject;
    void fail(JSObject instance, {bool fatal = true}) {
      instance.callMethod<JSAny?>(
        'emitError'.toJS,
        'hlsError'.toJS,
        JSObject()..['fatal'] = fatal.toJS,
      );
    }

    controller.load(source, hls: true);
    fail(engine());
    expect(controller.errorCode, isNull);
    controller.video.dispatchEvent(web.Event('timeupdate'));
    expect(controller.errorCode, isNull);
    readyState = web.HTMLMediaElement.HAVE_CURRENT_DATA;
    controller.video.dispatchEvent(web.Event('waiting'));
    expect(controller.errorCode, 2);

    final retired = engine();
    controller.load(source, hls: true);
    fail(retired);
    fail(engine(), fatal: false);
    expect(controller.errorCode, isNull);
    fail(engine());
    expect(controller.errorCode, 2, reason: 'No future data on a new source');

    readyState = web.HTMLMediaElement.HAVE_FUTURE_DATA;
    controller.load(source, hls: true);
    fail(engine());
    ended = true;
    readyState = web.HTMLMediaElement.HAVE_CURRENT_DATA;
    controller.video.dispatchEvent(web.Event('ended'));
    expect(controller.errorCode, isNull);
  });

  test('WebVTT styling follows settings and newly selected tracks', () async {
    final controller = WebVideoController();
    final other = WebVideoController();
    addTearDown(controller.dispose);
    addTearDown(other.dispose);
    final host = web.HTMLDivElement();
    web.document.body!.appendChild(host);
    addTearDown(() => host.remove());
    controller.attach(host);
    const style = (
      fontSize: 48.0,
      backgroundOpacity: 0.25,
      verticalPosition: 0.2,
      shadowStrength: 0.0,
    );
    controller.setSubtitleStyle(style);
    void checkStylesheet() {
      final sheet = host.querySelector('style') as web.HTMLStyleElement;
      final rule = (sheet.sheet as web.CSSStyleSheet).cssRules.item(
        0,
      ) as web.CSSStyleRule;
      final videoSelector = rule.selectorText.split('::cue').first;
      expect(controller.video.matches(videoSelector), isTrue);
      expect(other.video.matches(videoSelector), isFalse);
      final declaration = rule.style as web.CSSStyleDeclaration;
      expect(declaration.fontSize, '48px');
      expect(declaration.backgroundColor, 'rgba(0, 0, 0, 0.25)');
      expect(declaration.textShadow, 'none');
    }

    checkStylesheet();

    Future<void> select(String url, {required bool authored}) async {
      final selecting = controller.selectSubtitle(SubtitleSource(url: url), '');
      final element = controller.video.querySelector(
        'track[src="$url"]',
      ) as web.HTMLTrackElement;
      final line = authored ? ' line:3' : '';
      final contents =
          'WEBVTT\n\n00:00:00.000 --> 00:00:02.000$line\n'
          'First &amp; second\n  Line two\n';
      final vtt = web.Blob(
        [contents.toJS].toJS,
        web.BlobPropertyBag(type: 'text/vtt'),
      );
      final blobUrl = web.URL.createObjectURL(vtt);
      addTearDown(() => web.URL.revokeObjectURL(blobUrl));
      element.src = blobUrl;
      expect(await selecting, isTrue);
      expect(element.track.mode, authored ? 'showing' : 'hidden');
    }

    controller.video.src = _silentWave();
    await _waitUntil(() => controller.video.readyState >= 2);
    await select('/media/a/sub.vtt', authored: false);
    controller.video.currentTime = 1;
    await _waitUntil(() => controller.subtitleText.value.isNotEmpty);
    expect(controller.subtitleText.value, 'First & second\nLine two');

    controller.video.dispatchEvent(web.Event('webkitbeginfullscreen'));
    expect(controller.subtitleText.value, isEmpty);
    final track =
        controller.video.querySelector('track') as web.HTMLTrackElement;
    expect(track.track.mode, 'showing');
    controller.video.dispatchEvent(web.Event('webkitendfullscreen'));
    expect(track.track.mode, 'hidden');
    await _waitUntil(() => controller.subtitleText.value.isNotEmpty);

    controller.video.currentTime = 3;
    await _waitUntil(() => controller.subtitleText.value.isEmpty);
    controller.video.currentTime = 1;
    await _waitUntil(() => controller.subtitleText.value.isNotEmpty);
    await select('/media/b/sub.vtt', authored: true);
    expect(controller.subtitleText.value, isEmpty);
    await select('/media/c/sub.vtt', authored: false);
    await _waitUntil(() => controller.subtitleText.value.isNotEmpty);
    controller.unload();
    expect(controller.subtitleText.value, isEmpty);
    checkStylesheet();
  });

  test(
    'subtitles confirm DOM load and retain the visible track on error',
    () async {
      final controller = WebVideoController();
      addTearDown(controller.dispose);
      final first = controller.selectSubtitle(
        const SubtitleSource(url: '/media/a/sub.vtt', language: 'en'),
        'External',
      );
      final track =
          controller.video.querySelector('track') as web.HTMLTrackElement;
      expect(track.getAttribute('src'), '/media/a/sub.vtt');
      expect(track.getAttribute('label'), 'External');
      expect(track.getAttribute('srclang'), 'en');
      expect(track.track.mode, 'hidden');
      track.track.addCue(web.VTTCue(0, 10, 'Authored')..line = 3.toJS);
      track.dispatchEvent(web.Event('load'));
      expect(await first, isTrue);
      expect(track.track.mode, 'showing');

      final broken = controller.selectSubtitle(
        const SubtitleSource(url: '/media/b/sub.vtt', language: 'ja'),
        'External',
      );
      final next = controller.video.querySelector(
        'track[srclang="ja"]',
      ) as web.HTMLTrackElement;
      expect(track.track.mode, 'showing');
      final rejected = expectLater(broken, throwsFormatException);
      next.dispatchEvent(web.Event('error'));
      await rejected;
      expect(controller.video.querySelectorAll('track').length, 1);
      expect(controller.video.querySelector('track'), track);
      expect(await controller.selectSubtitle(null, 'External'), isTrue);
      expect(controller.video.querySelector('track'), isNull);
    },
  );

  test(
    'a late track cannot replace a new selection or survive unload',
    () async {
      final controller = WebVideoController();
      addTearDown(controller.dispose);
      final first = controller.selectSubtitle(
        const SubtitleSource(url: '/media/a/sub.vtt'),
        'External',
      );
      final old = controller.video.querySelector('track')!;
      final second = controller.selectSubtitle(
        const SubtitleSource(url: '/media/b/sub.vtt'),
        'External',
      );
      final next = controller.video.querySelector('track')!;
      expect(await first, isFalse);
      old.dispatchEvent(web.Event('load'));
      next.dispatchEvent(web.Event('load'));
      expect(await second, isTrue);
      expect(next.getAttribute('src'), '/media/b/sub.vtt');

      final pending = controller.selectSubtitle(
        const SubtitleSource(url: '/media/c/sub.vtt'),
        'External',
      );
      final stale = controller.video.querySelector(
        'track[src="/media/c/sub.vtt"]',
      )!;
      controller.unload();
      stale.dispatchEvent(web.Event('load'));
      expect(await pending, isFalse);
      expect(controller.video.querySelector('track'), isNull);
    },
  );

  test('Web media and subtitles reject URLs off the scoped origin', () async {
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
      await expectLater(
        controller.selectSubtitle(SubtitleSource(url: url), 'External'),
        throwsFormatException,
      );
      expect(controller.video.querySelector('track'), isNull);
    }
  });

  test('ASS subtitles use JASSUB canvas, switch cleanly, and support screenshots', () async {
    final created = <_FakeAssRenderer>[];
    var failCreate = false;
    final controller = WebVideoController(
      assRendererFactory:
          (
            video,
            canvas,
            subUrl, {
            objectFit = 'contain',
            timeOffset = 0,
            onError,
          }) async {
            if (failCreate) {
              failCreate = false;
              throw StateError('worker init failed');
            }
            final fake = _FakeAssRenderer(subUrl);
            created.add(fake);
            return fake;
          },
    );
    addTearDown(controller.dispose);
    final host = web.HTMLDivElement();
    web.document.body!.appendChild(host);
    addTearDown(() => host.remove());
    controller.attach(host);

    // Load a VTT track first, then fail an ASS switch: VTT must stay active.
    final vttLoad = controller.selectSubtitle(
      const SubtitleSource(url: '/media/vtt/sub.vtt', codec: 'vtt'),
      'External',
    );
    final vttTrack =
        controller.video.querySelector('track') as web.HTMLTrackElement;
    vttTrack.dispatchEvent(web.Event('load'));
    expect(await vttLoad, isTrue);
    expect(controller.usingAssSubtitle.value, isFalse);

    failCreate = true;
    await expectLater(
      controller.selectSubtitle(
        const SubtitleSource(url: '/media/ass/broken.ass', codec: 'ass'),
        'External',
      ),
      throwsStateError,
    );
    expect(controller.usingAssSubtitle.value, isFalse);
    expect(controller.video.querySelector('track'), vttTrack);

    // Switch to ASS: VTT track is removed and ASS canvas is mounted.
    expect(
      await controller.selectSubtitle(
        const SubtitleSource(url: '/media/ass/zh.ass', codec: 'ass'),
        'External',
      ),
      isTrue,
    );
    expect(controller.usingAssSubtitle.value, isTrue);
    expect(controller.video.querySelector('track'), isNull);
    expect(created, hasLength(1));
    expect(created.single.initialUrl, '/media/ass/zh.ass');
    expect(created.single.visibilities.last, isTrue);
    expect(host.querySelectorAll('canvas').length, 1);

    // Switching to another ASS track reuses the same worker instance.
    expect(
      await controller.selectSubtitle(
        const SubtitleSource(url: '/media/ass/jp.ssa'),
        'External',
      ),
      isTrue,
    );
    expect(created, hasLength(1));
    expect(created.single.trackUrls, ['/media/ass/jp.ssa']);

    // A failed ASS->ASS track switch keeps the current ASS session alive.
    created.single.failNextTrack = true;
    await expectLater(
      controller.selectSubtitle(
        const SubtitleSource(url: '/media/ass/fail.ass', codec: 'ass'),
        'External',
      ),
      throwsStateError,
    );
    expect(controller.usingAssSubtitle.value, isTrue);
    expect(created.single.destroyed, isFalse);

    // Display mode propagates to ASS renderer.
    controller.setDisplayMode(PlayerVideoDisplayMode.cover);
    expect(created.single.objectFits.last, 'cover');

    // Screenshot helper delegates to active ASS renderer.
    final captureCanvas = web.HTMLCanvasElement()
      ..width = 16
      ..height = 16;
    final ctx = captureCanvas.getContext('2d') as web.CanvasRenderingContext2D;
    expect(controller.drawAssSubtitleFrame(ctx, 0, 0, 16, 16), isTrue);
    expect(created.single.captured, isTrue);

    // iOS native fullscreen hides the custom ASS canvas.
    controller.video.dispatchEvent(web.Event('webkitbeginfullscreen'));
    expect(created.single.visibilities.last, isFalse);
    expect(controller.drawAssSubtitleFrame(ctx, 0, 0, 16, 16), isFalse);
    controller.video.dispatchEvent(web.Event('webkitendfullscreen'));
    expect(created.single.visibilities.last, isTrue);

    // Clearing subtitles destroys the ASS renderer and removes its canvas.
    expect(await controller.selectSubtitle(null, 'External'), isTrue);
    expect(controller.usingAssSubtitle.value, isFalse);
    expect(created.single.destroyed, isTrue);
    expect(host.querySelectorAll('canvas').length, 0);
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
