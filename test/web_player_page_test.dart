@TestOn('browser')
library;

import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sakuga/app/theme.dart';
import 'package:sakuga/core/settings/settings.dart';
import 'package:sakuga/data/gateway/gateway_api.dart';
import 'package:sakuga/data/gateway/gateway_client.dart';
import 'package:sakuga/data/media_server/media_models.dart';
import 'package:sakuga/data/media_server/playback_models.dart';
import 'package:sakuga/data/media_server/server_profile.dart';
import 'package:sakuga/features/library/library_providers.dart';
import 'package:sakuga/features/player/controls/player_controls.dart';
import 'package:sakuga/features/player/controls/player_slider.dart';
import 'package:sakuga/features/player/subtitles/player_subtitles.dart';
import 'package:sakuga/features/player/web/web_player_page.dart';
import 'package:sakuga/features/player/web/web_screenshot_preview.dart';
import 'package:sakuga/features/player/web/web_super_resolution.dart';
import 'package:sakuga/features/player/web/web_video_controller.dart';
import 'package:sakuga/l10n/generated/app_localizations.dart';

import 'package:web/web.dart' as web;

import 'fakes.dart';

const _server = ServerProfile(
  id: 'server',
  name: 'Server',
  baseUrl: 'https://nas.invalid',
  userId: 'user',
);
const _audio = ValueKey('web-audio-menu');
const _subtitles = ValueKey('web-subtitles-menu');

class _Video extends WebVideoController {
  final loaded = <String>[];
  SubtitleSource? subtitle;
  final subtitleStyles = <WebSubtitleStyle>[];
  WebUpscalerBackend detectedBackend = WebUpscalerBackend.none;
  WebUpscalerBackend? nextActiveBackend;
  final superResolutionModes = <WebSuperResolutionMode>[];
  @override
  Future<WebUpscalerBackend> detectSuperResolutionBackend() async =>
      detectedBackend;

  @override
  Future<WebUpscalerBackend> setSuperResolution(
    WebSuperResolutionMode mode,
  ) async {
    superResolutionModes.add(mode);
    if (mode == WebSuperResolutionMode.off) return WebUpscalerBackend.none;
    return nextActiveBackend ?? detectedBackend;
  }

  @override
  void setSubtitleStyle(WebSubtitleStyle style) {
    super.setSubtitleStyle(style);
    subtitleStyles.add(style);
  }

  Duration currentTime = Duration.zero;
  bool isPlaying = false;

  void reportPlaying(bool value) {
    isPlaying = value;
    notifyListeners();
  }

  void fail(int code) {
    errorCode = code;
    notifyListeners();
  }

  @override
  bool get hasTimeline => loaded.isNotEmpty;
  @override
  bool get hasPlayableTimeline => hasTimeline;
  @override
  Duration get position => currentTime;
  @override
  bool get playing => isPlaying;
  @override
  bool get playRequested => isPlaying;
  @override
  void load(PlaybackSource source, {required bool hls}) {
    final id = (source.session as GatewayPlaybackSession).id;
    loaded.add(id);
    currentTime = source.startPosition;
    errorCode = id == 'broken' ? 2 : null;
  }

  @override
  void unload() {
    super.unload();
    subtitle = null;
    isPlaying = false;
  }

  @override
  Future<void> play() async => isPlaying = true;
  @override
  Future<void> pause() async => isPlaying = false;
  @override
  Future<bool> selectSubtitle(SubtitleSource? source, String label) async {
    subtitle = source;
    usingAssSubtitle.value =
        source != null && WebVideoController.isAssSubtitleSource(source);
    return true;
  }
}

typedef _Request = ({
  String item,
  Duration? position,
  String? source,
  int? audio,
  int? height,
});

class _Gateway extends GatewayMediaServerClient {
  _Gateway(GatewayApi api) : super(api, _server);
  final requests = <_Request>[];
  final removed = <String>[];
  final next = <Future<PlaybackSource>>[];
  @override
  Future<MediaItem> item(String userId, String itemId) async =>
      MediaItem(id: itemId, name: itemId, type: MediaType.movie);
  @override
  Future<PlaybackSource> openPlayback(
    String userId,
    String itemId, {
    Duration? startPosition,
    int? maxStreamingBitrate,
    int? maxVideoHeight,
    bool forceTranscode = false,
    String? mediaSourceId,
    int? audioStreamIndex,
  }) {
    requests.add((
      item: itemId,
      position: startPosition,
      source: mediaSourceId,
      audio: audioStreamIndex,
      height: maxVideoHeight,
    ));
    return next.removeAt(0);
  }

  @override
  Future<void> stopTranscoding(PlaybackSession session) async {
    removed.add((session as GatewayPlaybackSession).id);
  }
}

PlaybackSource _source(
  String id, {
  int? audio,
  Duration start = Duration.zero,
  Duration offset = Duration.zero,
  bool reorder = false,
  String? firstSubtitleLanguage,
  String? secondSubtitleLanguage,
}) {
  final first = SubtitleSource(
    url: '/media/$id/1.vtt',
    title: 'Same title',
    language: firstSubtitleLanguage,
    index: 1,
  );
  final second = SubtitleSource(
    url: '/media/$id/2.vtt',
    title: 'Same title',
    language: secondSubtitleLanguage,
    index: 2,
  );
  return PlaybackSource(
    url: '/media/$id/video',
    headers: const {},
    session: GatewayPlaybackSession(
      id: id,
      format: audio == null ? 'file' : 'hls',
      serverId: _server.id,
    ),
    startPosition: start,
    positionOffset: offset,
    initialPosition: start + offset,
    mediaSourceId: 'source',
    audioTracks: const [
      PlaybackAudioTrack(index: 1, title: 'First audio'),
      PlaybackAudioTrack(index: 2, title: 'Second audio'),
    ],
    activeAudioStreamIndex: audio,
    subtitles: reorder ? [second, first] : [first, second],
  );
}

Future<void> _tap(WidgetTester tester, Key key) async {
  await tester.tap(find.byKey(key));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

void main() {
  late _Gateway gateway;
  late _Video video;
  late ProviderContainer container;
  late MemorySettings settings;
  setUp(() {
    final api = GatewayApi(
      client: MockClient((_) async => throw StateError('Unexpected request')),
      origin: Uri.parse('https://sakuga.invalid'),
    );
    addTearDown(api.close);
    gateway = _Gateway(api);
    video = _Video();
    settings = MemorySettings()
      ..value = const AppSettings(subtitleFontSize: 41);
    container = ProviderContainer(
      overrides: [
        settingsRepositoryProvider.overrideWithValue(settings),
        initialSettingsProvider.overrideWithValue(settings.value),
        activeServerProvider.overrideWithValue(_server),
        libraryViewsProvider.overrideWith(
          (_) async =>
              LibraryData(client: gateway, userId: 'user', views: const []),
        ),
      ],
    );
    addTearDown(container.dispose);
  });

  Widget app([String item = 'movie']) => UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...FLocalizations.localizationsDelegates,
      ],
      builder: (_, child) => FTheme(
        data: createAppTheme(
          const AppSettings(),
          brightness: Brightness.dark,
          touch: false,
        ),
        child: FToaster(child: child!),
      ),
      home: PlayerPage(itemId: item, createController: () => video),
    ),
  );

  testWidgets('touch keeps controls open until the next tap while playing', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 800);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    gateway.next.add(Future.value(_source('initial')));
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    video.reportPlaying(true);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();

    final surface = find.byKey(const ValueKey('player-control-surface'));
    final playButton = find.byKey(const ValueKey('player-play-pause'));
    expect(playButton.hitTestable(), findsNothing);

    await tester.tap(surface, kind: PointerDeviceKind.touch);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(playButton.hitTestable(), findsOneWidget);
    // Playback updates and the desktop inactivity timeout must not close it.
    video.reportPlaying(true);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(playButton.hitTestable(), findsOneWidget);

    await tester.tap(surface, kind: PointerDeviceKind.touch);
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(playButton.hitTestable(), findsNothing);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    final center = tester.getCenter(surface);
    await mouse.addPointer(location: center);
    await mouse.moveTo(center + const Offset(10, 0));
    await tester.pumpAndSettle();
    expect(playButton.hitTestable(), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(playButton.hitTestable(), findsNothing);
    await mouse.removePointer();
  });

  testWidgets('a terminal media error shows a compact retry and resumes', (
    tester,
  ) async {
    gateway.next.add(Future.value(_source('initial', audio: 2)));
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    const position = Duration(seconds: 3);
    video.currentTime = position;
    await video.play();
    const retryKey = ValueKey('web-player-retry');
    final retry = find.byKey(retryKey);
    expect(retry, findsNothing);

    video.fail(2);
    await tester.pumpAndSettle();
    expect(video.playing, isFalse);
    expect(tester.getSize(retry).width, lessThan(200));

    gateway.next.add(Future.value(_source('retry', audio: 2, start: position)));
    await _tap(tester, retryKey);
    await tester.pumpAndSettle();
    expect(gateway.requests.last.position, position);
    expect(video.playing, isTrue);
    expect(retry, findsNothing);
  });

  testWidgets('shows a copy button and handles S when playback is ready', (
    tester,
  ) async {
    final source = Completer<PlaybackSource>();
    gateway.next.add(source.future);
    await tester.pumpWidget(app());
    final screenshot = find.byKey(const ValueKey('player-screenshot'));
    expect(screenshot, findsNothing);
    source.complete(_source('initial'));
    await tester.pumpAndSettle();
    expect(screenshot, findsOneWidget);

    // The fake player has no decoded frame; the S binding must surface failure.
    await tester.sendKeyEvent(LogicalKeyboardKey.keyS);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(
      find.text('Could not copy the screenshot. Please try again.'),
      findsOneWidget,
    );
  });

  testWidgets('screenshot preview provides an image and a PNG download', (
    tester,
  ) async {
    gateway.next.add(Future.value(_source('initial')));
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    final context = tester.element(find.byType(PlayerPage));
    final png = web.Blob(
      [
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLbtAAAAABJRU5ErkJggg==',
        ).toJS,
      ].toJS,
      web.BlobPropertyBag(type: 'image/png'),
    );
    unawaited(showWebScreenshotPreview(context, png));
    await tester.pumpAndSettle();
    expect(find.text('Screenshot preview'), findsOneWidget);
    final view = find.byKey(const ValueKey('web-screenshot-preview-image'));
    expect(view, findsOneWidget);
    expect(tester.getSize(view).height, greaterThan(0));

    String? download;
    String? href;
    final listener = ((web.Event event) {
      final target = event.target as web.HTMLElement?;
      if (target?.tagName != 'A') return;
      final link = target as web.HTMLAnchorElement;
      download = link.download;
      href = link.href;
      event.preventDefault();
    }).toJS;
    web.document.addEventListener('click', listener);
    try {
      await tester.tap(find.text('Download PNG'));
      await tester.pump();
      expect(download, 'sakuga-screenshot.png');
      expect(href, startsWith('blob:'));
    } finally {
      web.document.removeEventListener('click', listener);
    }
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(view, findsNothing);
  });

  testWidgets('Web captions use the shared rounded box and default placement', (
    tester,
  ) async {
    gateway.next.add(Future.value(_source('initial')));
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    video.subtitleText.value = 'First line\nSecond line';
    await tester.pump();
    final caption = find.byType(SubtitleCaption);
    expect(
      tester.widget<SubtitlePlacement>(find.byType(SubtitlePlacement)).position,
      0.9,
    );
    final box = tester.widget<DecoratedBox>(
      find.descendant(of: caption, matching: find.byType(DecoratedBox)).first,
    );
    expect(
      (box.decoration as BoxDecoration).borderRadius,
      BorderRadius.circular(8),
    );
    expect(find.text('First line\nSecond line'), findsOneWidget);
    await container
        .read(settingsProvider.notifier)
        .update((value) => value.copyWith(subtitleVerticalPosition: 0.2));
    await tester.pump();
    expect(
      tester.widget<SubtitlePlacement>(find.byType(SubtitlePlacement)).position,
      0.2,
    );
    video.subtitleText.value = '';
    await tester.pump();
    expect(caption, findsNothing);
  });

  testWidgets('Web subtitle dialog applies and saves all four settings', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);
    gateway.next.add(Future.value(_source('initial')));
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(video.subtitleStyles.single.fontSize, 41);

    await _tap(tester, _subtitles);
    await _tap(tester, const ValueKey('subtitle-style'));
    expect(find.text('Subtitle style'), findsOneWidget);
    for (final (name, value) in [
      ('font-size', 2 / 3),
      ('background-opacity', 0.25),
      ('vertical-position', 0.2),
      ('shadow-strength', 0.0),
    ]) {
      final slider = tester.widget<PlayerSlider>(
        find.byKey(ValueKey('subtitle-$name')),
      );
      slider.onChange(value);
      slider.onEnd!(value);
      await tester.pumpAndSettle();
    }
    expect(video.subtitleStyles.last, (
      fontSize: 48.0,
      backgroundOpacity: 0.25,
      verticalPosition: 0.2,
      shadowStrength: 0.0,
    ));
    final saved = await settings.load();
    expect(saved.subtitleFontSize, 48);
    expect(saved.subtitleBackgroundOpacity, 0.25);
    expect(saved.subtitleVerticalPosition, 0.2);
    expect(saved.subtitleShadowStrength, 0);
    expect(video.loaded, ['initial']);
  });

  testWidgets('subtitle Auto prefers simplified Chinese and respects Off', (
    tester,
  ) async {
    PlaybackSource withChinese(String id, {int? audio, bool reorder = false}) =>
        _source(
          id,
          audio: audio,
          reorder: reorder,
          firstSubtitleLanguage: 'zh-Hant',
          secondSubtitleLanguage: 'zh-Hans',
        );
    gateway.next.add(Future.value(withChinese('initial')));
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(video.subtitle?.index, 2);

    gateway.next.add(
      Future.value(withChinese('switched', audio: 2, reorder: true)),
    );
    await _tap(tester, _audio);
    await _tap(tester, const ValueKey('web-audio-2'));
    expect(video.subtitle?.url, '/media/switched/2.vtt');
    await _tap(tester, _subtitles);
    await _tap(tester, const ValueKey('web-subtitle-off'));
    expect(video.subtitle, isNull);

    gateway.next.add(Future.value(withChinese('audio-auto')));
    await _tap(tester, _audio);
    await _tap(tester, const ValueKey('web-audio-auto'));
    expect(video.subtitle, isNull);
    await _tap(tester, _subtitles);
    await _tap(tester, const ValueKey('web-subtitle-auto'));
    expect(video.subtitle?.url, '/media/audio-auto/2.vtt');
  });

  testWidgets('subtitle Auto prefers ASS within simplified Chinese and hides style menu for ASS', (
    tester,
  ) async {
    final source = PlaybackSource(
      url: '/media/ass-pref/video',
      headers: const {},
      session: GatewayPlaybackSession(
        id: 'ass-pref',
        format: 'file',
        serverId: _server.id,
      ),
      mediaSourceId: 'source',
      subtitles: const [
        SubtitleSource(
          url: '/media/ass-pref/1.vtt',
          title: '简体中文 SRT',
          language: 'zh-Hans',
          index: 1,
          codec: 'srt',
        ),
        SubtitleSource(
          url: '/media/ass-pref/2.ass',
          title: '简体中文 ASS',
          language: 'zh-Hans',
          index: 2,
          codec: 'ass',
        ),
      ],
    );
    gateway.next.add(Future.value(source));
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(video.subtitle?.index, 2);
    expect(video.usingAssSubtitle.value, isTrue);

    await _tap(tester, _subtitles);
    expect(find.byKey(const ValueKey('subtitle-style')), findsNothing);
    await _tap(tester, const ValueKey('web-subtitle-1'));
    expect(video.subtitle?.index, 1);
    expect(video.usingAssSubtitle.value, isFalse);

    await _tap(tester, _subtitles);
    expect(find.byKey(const ValueKey('subtitle-style')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets(
    'switch preserves paused state, same-source subtitle and position; Auto omits audio',
    (tester) async {
      gateway.next.add(
        Future.value(_source('initial', offset: const Duration(seconds: 7))),
      );
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      await _tap(tester, _subtitles);
      await _tap(tester, const ValueKey('web-subtitle-2'));
      expect(video.subtitle?.index, 2);
      video.currentTime = const Duration(seconds: 5);

      final negotiation = Completer<PlaybackSource>();
      gateway.next.add(negotiation.future);
      await _tap(tester, _audio);
      await _tap(tester, const ValueKey('web-audio-2'));
      expect(gateway.requests.last, (
        item: 'movie',
        position: const Duration(seconds: 12),
        source: 'source',
        audio: 2,
        height: null,
      ));
      expect(video.loaded, ['initial']);
      expect(
        tester.widget<PlayerControlButton>(find.byKey(_audio)).onPress,
        isNull,
      );
      expect(gateway.removed, isEmpty);
      negotiation.complete(
        _source(
          'switch',
          audio: 2,
          start: const Duration(seconds: 12),
          reorder: true,
        ),
      );
      await tester.pumpAndSettle();
      expect(video.loaded, ['initial', 'switch']);
      expect(video.subtitle?.url, '/media/switch/2.vtt');
      expect(video.playing, isFalse);
      expect(gateway.removed, ['initial']);

      gateway.next.add(
        Future.value(
          _source('quality', audio: 2, start: const Duration(seconds: 12)),
        ),
      );
      await _tap(tester, const ValueKey('quality-menu'));
      await _tap(tester, const ValueKey('quality-720'));
      expect(gateway.requests.last.audio, 2);
      expect(gateway.requests.last.height, 720);
      expect(gateway.requests.last.position, const Duration(seconds: 12));

      gateway.next.add(Future.value(_source('auto')));
      await _tap(tester, _audio);
      expect(
        tester
            .widget<FItem>(find.byKey(const ValueKey('web-audio-2')))
            .selected,
        isTrue,
      );
      await _tap(tester, const ValueKey('web-audio-auto'));
      expect(gateway.requests.last.audio, isNull);
      expect(gateway.requests.last.source, 'source');
      expect(gateway.requests.last.height, 720);
      expect(video.playing, isFalse);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );

  testWidgets(
    'failed new source rolls back once; late candidate after item change is retired',
    (tester) async {
      gateway.next.add(Future.value(_source('initial')));
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      video.currentTime = const Duration(seconds: 11);
      await video.play();
      gateway.next.addAll([
        Future.value(_source('broken', audio: 2)),
        Future.value(_source('rollback')),
      ]);
      await _tap(tester, _audio);
      await _tap(tester, const ValueKey('web-audio-2'));
      await tester.pumpAndSettle();
      expect(gateway.requests.map((r) => r.audio), [null, 2, null]);
      expect(gateway.requests.last.position, const Duration(seconds: 11));
      expect(video.loaded, ['initial', 'broken', 'rollback']);
      expect(video.playing, isTrue);
      expect(gateway.removed, ['initial', 'broken']);

      final late = Completer<PlaybackSource>();
      gateway.next.addAll([late.future, Future.value(_source('new-item'))]);
      await _tap(tester, _audio);
      await _tap(tester, const ValueKey('web-audio-2'));
      await tester.pumpWidget(app('other'));
      await tester.pump();
      expect(gateway.requests.last.item, 'movie');
      late.complete(_source('stale', audio: 2));
      await tester.pumpAndSettle();
      expect(gateway.requests.last.item, 'other');
      expect(gateway.requests.last.audio, isNull);
      expect(gateway.requests.last.source, isNull);
      expect(video.loaded, ['initial', 'broken', 'rollback', 'new-item']);
      expect(gateway.removed, contains('stale'));
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );

  testWidgets(
    'shows WebGPU and WebGL2 super resolution menus and handles fallback and loss',
    (tester) async {
      gateway.next.add(Future.value(_source('initial')));
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('web-super-resolution-menu')),
        findsNothing,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pump();

      video = _Video()..detectedBackend = WebUpscalerBackend.webgpu;
      gateway.next.add(Future.value(_source('webgpu')));
      await tester.pumpWidget(app());
      await tester.pumpAndSettle();
      const srMenu = ValueKey('web-super-resolution-menu');
      expect(find.byKey(srMenu), findsOneWidget);

      const effectOverlay = ValueKey('super-resolution-effect-overlay');
      const effectBadge = ValueKey('super-resolution-effect-badge');
      Finder badgeText(String text) =>
          find.descendant(of: find.byKey(effectBadge), matching: find.text(text));

      await _tap(tester, srMenu);
      await tester.tap(
        find.byKey(const ValueKey('web-super-resolution-efficiency')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(video.superResolutionModes, [WebSuperResolutionMode.efficiency]);
      expect(find.byKey(effectOverlay), findsOneWidget);
      expect(badgeText('Super resolution enabled'), findsOneWidget);
      expect(badgeText('Anime4K · Efficiency'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.byKey(effectOverlay), findsNothing);
      expect(find.text('Anime4K · Eff'), findsOneWidget);

      // Switching from Efficiency to Quality plays the switched overlay.
      await _tap(tester, srMenu);
      await tester.tap(
        find.byKey(const ValueKey('web-super-resolution-quality')),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(badgeText('Super resolution switched'), findsOneWidget);
      expect(badgeText('Anime4K · Quality'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('Anime4K · HQ'), findsOneWidget);

      // Turning super resolution off triggers the disable overlay.
      await _tap(tester, srMenu);
      await tester.tap(find.byKey(const ValueKey('web-super-resolution-off')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(badgeText('Super resolution off'), findsOneWidget);
      expect(badgeText('Original quality restored'), findsOneWidget);
      await tester.pumpAndSettle();
      expect(find.text('Anime4K · HQ'), findsNothing);

      // Re-enable and verify unexpected GPU context loss does not play the
      // normal disable transition overlay.
      await _tap(tester, srMenu);
      await _tap(tester, const ValueKey('web-super-resolution-quality'));
      await tester.pumpAndSettle();
      expect(find.text('Anime4K · HQ'), findsOneWidget);

      video.onSuperResolutionLost?.call();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
      expect(find.byKey(effectOverlay), findsNothing);
      await tester.pumpAndSettle();
      expect(find.text('Anime4K · HQ'), findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    },
  );
}
