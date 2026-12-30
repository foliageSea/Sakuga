import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:go_router/go_router.dart';
import 'package:sakuga/app/theme.dart';
import 'package:sakuga/core/settings/settings.dart';
import 'package:sakuga/data/media_server/media_models.dart';
import 'package:sakuga/data/media_server/playback_models.dart';
import 'package:sakuga/data/media_server/server_profile.dart';
import 'package:sakuga/features/cast/cast_controller.dart';
import 'package:sakuga/features/cast/cast_device_sheet.dart';
import 'package:sakuga/features/cast/cast_platform.dart';
import 'package:sakuga/features/cast/cast_remote_page.dart';
import 'package:sakuga/features/cast/lan_cast_proxy.dart';
import 'package:sakuga/features/cast/mini_cast_bar.dart';
import 'package:sakuga/features/downloads/offline_poster_image.dart';
import 'package:sakuga/l10n/generated/app_localizations.dart';
import 'package:sakuga/shared/poster_background.dart';
import 'package:sakuga_media/data/cast/cast_diagnostics.dart';
import 'package:sakuga_media/data/dlna/dlna_models.dart';

class _FakeTransportGateway implements DlnaTransportGateway {
  final List<String> log = [];
  DlnaTransportState transportState = DlnaTransportState.playing;
  Duration position = const Duration(minutes: 9, seconds: 15);
  Duration duration = const Duration(minutes: 24, seconds: 20);
  int volume = 42;
  bool muted = false;
  bool failPoll = false;

  @override
  Future<void> setAvTransportUri(
    DlnaDevice device,
    Uri mediaUri, {
    DlnaMetadata? metadata,
  }) async {
    log.add('setUri:$mediaUri|sub=${metadata?.subtitleUrl ?? ''}');
  }

  @override
  Future<void> play(DlnaDevice device) async {
    transportState = DlnaTransportState.playing;
    log.add('play');
  }

  @override
  Future<void> pause(DlnaDevice device) async {
    transportState = DlnaTransportState.paused;
    log.add('pause');
  }

  @override
  Future<void> stop(DlnaDevice device) async {
    transportState = DlnaTransportState.stopped;
    log.add('stop');
  }

  @override
  Future<void> seek(DlnaDevice device, Duration pos) async {
    position = pos;
    log.add('seek:${pos.inSeconds}');
  }

  @override
  Future<DlnaPositionInfo> getPositionInfo(DlnaDevice device) async {
    if (failPoll) throw const SocketException('Receiver disconnected');
    return DlnaPositionInfo(position: position, duration: duration);
  }

  @override
  Future<DlnaTransportState> getTransportInfo(DlnaDevice device) async {
    if (failPoll) throw const SocketException('Receiver disconnected');
    return transportState;
  }

  @override
  Future<int> getVolume(DlnaDevice device) async => volume;

  @override
  Future<void> setVolume(DlnaDevice device, int v) async {
    volume = v;
    log.add('vol:$v');
  }

  @override
  Future<bool> getMute(DlnaDevice device) async => muted;

  @override
  Future<void> setMute(DlnaDevice device, bool m) async {
    muted = m;
    log.add('mute:$m');
  }

  @override
  void close() {}
}

class _SeededCastController extends CastController {
  _SeededCastController(this._initialState);

  final CastState _initialState;

  void updateDiagnostics(CastDiagnostics diagnostics) {
    state = state.copyWith(
      session: state.session?.copyWith(diagnostics: diagnostics),
    );
  }

  @override
  CastState build() {
    super.build();
    return _initialState;
  }

  @override
  Future<void> selectAudioTrack(int streamIndex) async {
    state = state.copyWith(
      session: state.session?.copyWith(selectedAudioIndex: streamIndex),
    );
  }

  @override
  Future<void> selectSubtitle(int? subtitleIndex) async {
    state = state.copyWith(
      session: state.session?.copyWith(selectedSubtitleIndex: subtitleIndex),
    );
  }
}

void main() {
  group('LAN cast routing and proxy', () {
    test('shouldRelayForDlna distinguishes direct HTTP LAN vs relay cases', () {
      expect(
        shouldRelayForDlna(
          sourceUri: Uri.parse('http://192.168.1.22:8096/Videos/1/stream?api_key=abc'),
          headers: const {},
        ),
        isFalse,
      );
      expect(
        shouldRelayForDlna(
          sourceUri: Uri.parse('https://192.168.1.22:8920/Videos/1/stream'),
          headers: const {},
        ),
        isTrue,
      );
      expect(
        shouldRelayForDlna(
          sourceUri: Uri.parse('http://127.0.0.1:43210/tok/media.mkv'),
          headers: const {},
        ),
        isTrue,
      );
      expect(
        shouldRelayForDlna(
          sourceUri: Uri.parse('http://192.168.1.22:8096/Videos/1/stream'),
          headers: const {'X-Emby-Token': 'secret'},
        ),
        isTrue,
      );
      expect(
        shouldRelayForDlna(
          sourceUri: Uri.parse('file:///tmp/video.mkv'),
          headers: const {},
          localFilePath: '/tmp/video.mkv',
        ),
        isTrue,
      );
    });

    test('applyJellyfinEmbyAudioTrack appends AudioStreamIndex for non-default tracks', () {
      final base = Uri.parse(
        'http://192.168.1.22:8096/Videos/item1/stream?static=true&mediaSourceId=ms1&api_key=k',
      );
      expect(
        applyJellyfinEmbyAudioTrack(
          base,
          selectedAudioIndex: 1,
          defaultAudioIndex: 1,
        ),
        base,
      );
      final switched = applyJellyfinEmbyAudioTrack(
        base,
        selectedAudioIndex: 2,
        defaultAudioIndex: 1,
      );
      expect(switched.queryParameters['static'], 'false');
      expect(switched.queryParameters['VideoCodec'], 'copy');
      expect(switched.queryParameters['AudioStreamIndex'], '2');
      expect(switched.queryParameters['api_key'], 'k');
    });

    test('normalizeDlnaSubtitleUrl converts Jellyfin/Emby ASS URLs to SRT', () {
      const assUrl =
          'http://192.168.1.22:8096/Videos/item1/ms1/Subtitles/3/0/Stream.ass?api_key=k';
      expect(
        normalizeDlnaSubtitleUrl(assUrl, serverType: MediaServerType.jellyfin),
        'http://192.168.1.22:8096/Videos/item1/ms1/Subtitles/3/0/Stream.srt?api_key=k',
      );
      expect(
        normalizeDlnaSubtitleUrl(assUrl, serverType: MediaServerType.emby),
        'http://192.168.1.22:8096/Videos/item1/ms1/Subtitles/3/0/Stream.srt?api_key=k',
      );
      expect(
        normalizeDlnaSubtitleUrl(assUrl, serverType: MediaServerType.webdav),
        assUrl,
      );
    });

    test('LanCastProxy serves local file with Range 206 and DLNA headers', () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);

      final dir = await Directory.systemTemp.createTemp('sakuga_cast_test_');
      addTearDown(() => dir.delete(recursive: true));
      final mediaFile = File('${dir.path}/sample_3D_SBS.mkv');
      await mediaFile.writeAsBytes(List.generate(100, (i) => i));
      final subFile = File('${dir.path}/sample.srt');
      await subFile.writeAsString('1\n00:00:01,000 --> 00:00:02,000\nHello\n');

      final proxy = await LanCastProxy.start(
        bindAddress: '127.0.0.1',
        upstreamHeaders: const {},
        filenameHint: 'sample_3D_SBS.mkv',
        mimeType: 'video/x-matroska',
        localMediaFile: mediaFile,
        localSubtitleFile: subFile,
      );
      addTearDown(proxy.close);

      expect(proxy.mediaUri!.path, endsWith('sample_3D_SBS.mkv'));
      expect(proxy.subtitleUri!.path, endsWith('subtitle.srt'));

      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      final rangeReq = await client.getUrl(proxy.mediaUri!);
      rangeReq.headers.set(HttpHeaders.rangeHeader, 'bytes=10-19');
      final rangeResp = await rangeReq.close();
      expect(rangeResp.statusCode, HttpStatus.partialContent);
      expect(
        rangeResp.headers.value(HttpHeaders.contentRangeHeader),
        'bytes 10-19/100',
      );
      expect(rangeResp.headers.value('transferMode.dlna.org'), 'Streaming');
      expect(
        rangeResp.headers.value('CaptionInfo.sec'),
        proxy.subtitleUri.toString(),
      );
      final bytes = await rangeResp.fold<List<int>>(
        [],
        (acc, chunk) => acc..addAll(chunk),
      );
      expect(bytes, List.generate(10, (i) => i + 10));

      final subReq = await client.getUrl(proxy.subtitleUri!);
      final subResp = await subReq.close();
      expect(subResp.statusCode, HttpStatus.ok);
      final subBody = await subResp.transform(const SystemEncoding().decoder).join();
      expect(subBody, contains('Hello'));
    });

    test('LanCastProxy proxies HLS master/variant playlists and segments with auth headers', () async {
      final previousOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previousOverrides);

      final receivedPaths = <String>[];
      final receivedTokens = <String?>[];
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => upstream.close(force: true));

      upstream.listen((req) async {
        receivedPaths.add(req.uri.toString());
        receivedTokens.add(req.headers.value('X-Emby-Token'));
        final res = req.response;
        if (req.uri.path == '/videos/ep1/master.m3u8') {
          res.headers.set(
            HttpHeaders.contentTypeHeader,
            'application/vnd.apple.mpegurl',
          );
          res.write(
            '#EXTM3U\n'
            '#EXT-X-STREAM-INF:BANDWIDTH=8000000\n'
            'main.m3u8?SubtitleStreamIndex=3&SubtitleMethod=Encode\n',
          );
        } else if (req.uri.path == '/videos/ep1/main.m3u8') {
          res.headers.set(
            HttpHeaders.contentTypeHeader,
            'application/vnd.apple.mpegurl',
          );
          res.write(
            '#EXTM3U\n'
            '#EXTINF:3.0,\n'
            '/videos/ep1/hls1/main/0.ts?PlaySessionId=ps1\n',
          );
        } else if (req.uri.path == '/videos/ep1/hls1/main/0.ts') {
          res.headers.set(HttpHeaders.contentTypeHeader, 'video/mp2t');
          res.add([0x47, 0x40, 0x00, 0x10]);
        } else {
          res.statusCode = HttpStatus.notFound;
        }
        await res.close();
      });

      final masterUpstream = Uri.parse(
        'http://127.0.0.1:${upstream.port}/videos/ep1/master.m3u8?PlaySessionId=ps1',
      );
      final proxy = await LanCastProxy.start(
        bindAddress: '127.0.0.1',
        upstreamHeaders: const {'X-Emby-Token': 'secret-tok'},
        filenameHint: 'master.m3u8',
        mimeType: 'application/vnd.apple.mpegurl',
        upstreamMediaUri: masterUpstream,
      );
      addTearDown(proxy.close);

      expect(proxy.mediaUri!.path, endsWith('/master.m3u8'));
      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      final masterResp = await (await client.getUrl(proxy.mediaUri!)).close();
      expect(masterResp.statusCode, HttpStatus.ok);
      final masterBody =
          await masterResp.transform(const SystemEncoding().decoder).join();
      expect(masterBody, contains('main.m3u8?SubtitleStreamIndex=3'));

      final variantUri = proxy.mediaUri!.resolve(
        'main.m3u8?SubtitleStreamIndex=3&SubtitleMethod=Encode',
      );
      final variantResp = await (await client.getUrl(variantUri)).close();
      expect(variantResp.statusCode, HttpStatus.ok);
      final variantBody =
          await variantResp.transform(const SystemEncoding().decoder).join();
      final segLine = variantBody
          .split('\n')
          .firstWhere((l) => l.contains('0.ts'));
      expect(segLine, contains('/__root__/videos/ep1/hls1/main/0.ts'));

      final segUri = proxy.mediaUri!.resolve(segLine.trim());
      final segResp = await (await client.getUrl(segUri)).close();
      expect(segResp.statusCode, HttpStatus.ok);
      final segBytes = await segResp.fold<List<int>>(
        [],
        (acc, chunk) => acc..addAll(chunk),
      );
      expect(segBytes, [0x47, 0x40, 0x00, 0x10]);
      expect(receivedTokens, everyElement('secret-tok'));
      expect(receivedPaths, hasLength(3));
    });
  });

  group('CastRemotePage & MiniCastBar widgets', () {
    final device = DlnaDevice(
      udn: 'uuid:sony-xr',
      friendlyName: '客厅索尼电视 · Bravia XR',
      location: Uri.parse('http://192.168.1.108:8080/desc.xml'),
      avTransportControlUrl: Uri.parse('http://192.168.1.108:8080/avt'),
      renderingControlUrl: Uri.parse('http://192.168.1.108:8080/rc'),
    );

    const ep7 = MediaItem(
      id: 'ep-7',
      name: '如同童话一般',
      seriesName: '葬送的芙莉莲',
      type: MediaType.episode,
      parentIndexNumber: 1,
      indexNumber: 7,
      runtime: Duration(minutes: 24, seconds: 15),
    );
    const ep8 = MediaItem(
      id: 'ep-8',
      name: '葬送的芙莉莲',
      seriesName: '葬送的芙莉莲',
      type: MediaType.episode,
      parentIndexNumber: 1,
      indexNumber: 8,
      runtime: Duration(minutes: 24, seconds: 20),
    );

    CastState buildSeededState() => CastState(
      devices: [device],
      session: CastSessionState(
        device: device,
        item: ep8,
        serverId: 'srv-1',
        serverName: '家庭 Jellyfin',
        serverType: MediaServerType.jellyfin,
        episodes: const [ep7, ep8],
        audioTracks: const [
          PlaybackAudioTrack(index: 1, title: '日语 FLAC 2.0', language: 'jpn'),
          PlaybackAudioTrack(index: 2, title: '国语配音 AAC', language: 'zho'),
        ],
        defaultAudioIndex: 1,
        selectedAudioIndex: 1,
        subtitles: const [
          SubtitleSource(
            url: 'http://192.168.1.22:8096/sub/zh.srt',
            title: '简体中文',
            language: 'chi',
          ),
          SubtitleSource(
            url: 'http://192.168.1.22:8096/sub/bilingual.ass',
            title: '简日双语',
            language: 'chi',
          ),
        ],
        selectedSubtitleIndex: 0,
        routeMode: LanCastRouteMode.direct,
        transportState: DlnaTransportState.playing,
        position: const Duration(minutes: 9, seconds: 15),
        duration: const Duration(minutes: 24, seconds: 20),
        volume: 42,
        muted: false,
        volumeSupported: true,
      ),
    );

    testWidgets('failed cast offers retry and compatibility', (tester) async {
      final gateway = _FakeTransportGateway();
      final theme = createAppTheme(
        const AppSettings(),
        brightness: Brightness.dark,
        touch: true,
      );
      final router = GoRouter(
        initialLocation: '/cast',
        routes: [
          GoRoute(path: '/cast', builder: (_, _) => const CastRemotePage()),
          GoRoute(path: '/library', builder: (_, _) => const SizedBox()),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            dlnaTransportGatewayProvider.overrideWithValue(gateway),
            castPlatformBridgeProvider.overrideWithValue(
              const NoopCastPlatformBridge(),
            ),
            castControllerProvider.overrideWith(
              () => _SeededCastController(
                buildSeededState().copyWith(
                  session: buildSeededState().session!.copyWith(
                    phase: CastSessionPhase.failed,
                    failure: CastFailure.network,
                  ),
                ),
              ),
            ),
          ],
          child: WidgetsApp.router(
            color: theme.colors.background,
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            routerConfig: router,
            builder: (context, child) => FTheme(
              data: theme,
              child: FToaster(child: child!),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('设备连接已断开'), findsOneWidget);
      expect(find.byKey(const ValueKey('cast-retry')), findsOneWidget);
      expect(find.byKey(const ValueKey('cast-compatible')), findsOneWidget);
      expect(gateway.log, isEmpty);
    });

    testWidgets('CastRemotePage renders controls and supports audio/subtitle dialogs', (
      tester,
    ) async {
      final seeded = _SeededCastController(buildSeededState());
      final gateway = _FakeTransportGateway();
      final theme = createAppTheme(
        const AppSettings(),
        brightness: Brightness.dark,
        touch: true,
      );
      final router = GoRouter(
        initialLocation: '/cast',
        routes: [
          GoRoute(path: '/cast', builder: (_, _) => const CastRemotePage()),
          GoRoute(path: '/library', builder: (_, _) => const SizedBox()),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            dlnaTransportGatewayProvider.overrideWithValue(gateway),
            castPlatformBridgeProvider.overrideWithValue(
              const NoopCastPlatformBridge(),
            ),
            castControllerProvider.overrideWith(
              () => seeded,
            ),
          ],
          child: WidgetsApp.router(
            color: theme.colors.background,
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            routerConfig: router,
            builder: (context, child) => FTheme(
              data: theme,
              child: FToaster(child: child!),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('客厅索尼电视 · Bravia XR'), findsOneWidget);
      expect(find.text('葬送的芙莉莲'), findsOneWidget);
      expect(find.byKey(const ValueKey('cast-play-pause')), findsOneWidget);
      expect(find.byKey(const ValueKey('cast-audio-button')), findsOneWidget);
      expect(find.byKey(const ValueKey('cast-subtitle-button')), findsOneWidget);
      expect(find.byKey(const ValueKey('cast-episodes-row')), findsOneWidget);
      expect(find.byKey(const ValueKey('cast-episode-card-ep-7')), findsOneWidget);
      expect(find.byKey(const ValueKey('cast-episode-card-ep-8')), findsOneWidget);
      expect(find.byKey(const ValueKey('cast-episode-active-ep-8')), findsOneWidget);
      expect(find.byKey(const ValueKey('cast-episodes-prev')), findsOneWidget);
      expect(find.byKey(const ValueKey('cast-episodes-next')), findsOneWidget);
      expect(find.byKey(const ValueKey('cast-switch-local')), findsOneWidget);
      expect(find.byKey(const ValueKey('cast-stop')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('cast-diagnostics-button')));
      await tester.pumpAndSettle();
      expect(find.text('播放信息与诊断'), findsOneWidget);
      expect(find.text('输出码率'), findsNothing);
      seeded.updateDiagnostics(
        const CastDiagnostics(
          video: 'hevc',
          outputVideo: 'h264',
          audio: 'dts',
          outputAudio: 'aac',
          resolution: '1920 × 1080',
          outputResolution: '1280 × 720',
          speed: 2.4,
          outputBitrate: 4000000,
          encoder: 'libx264',
          subtitleMode: 'burn',
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('HEVC → H.264'), findsOneWidget);
      expect(find.text('DTS → AAC'), findsOneWidget);
      expect(find.text('4.00 Mbps'), findsOneWidget);
      expect(find.text('2.40×'), findsOneWidget);
      expect(find.textContaining('烧录'), findsOneWidget);
      await tester.binding.setSurfaceSize(const Size(360, 560));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpAndSettle();
      await tester.drag(
        find.byKey(const ValueKey('cast-diagnostics-content')),
        const Offset(0, -330),
      );
      await tester.pumpAndSettle();
      expect(find.text('关闭').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.binding.setSurfaceSize(null);
      await tester.pumpAndSettle();
      seeded.updateDiagnostics(const CastDiagnostics());
      await tester.pumpAndSettle();
      expect(find.text('输出码率'), findsNothing);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();

      // Toggle Play -> Pause
      await tester.tap(find.byKey(const ValueKey('cast-play-pause')));
      await tester.pumpAndSettle();
      expect(gateway.log, contains('pause'));

      // Toggle Mute
      await tester.tap(find.byKey(const ValueKey('cast-mute-toggle')));
      await tester.pumpAndSettle();
      expect(gateway.log, contains('mute:true'));

      // Open Audio Track dialog and select second track
      await tester.tap(find.byKey(const ValueKey('cast-audio-button')));
      await tester.pumpAndSettle();
      expect(find.text('国语配音 AAC'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('cast-audio-2')));
      await tester.pumpAndSettle();
      expect(find.text('国语配音 AAC'), findsOneWidget);

      // Open Subtitle dialog and turn subtitles off
      await tester.tap(find.byKey(const ValueKey('cast-subtitle-button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('cast-subtitle-off')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('cast-subtitle-off')));
      await tester.pumpAndSettle();
      expect(find.text('关闭字幕'), findsOneWidget);

      // Keyboard shortcuts: Space toggles play/pause, ArrowRight seeks +15s, ArrowUp raises volume
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pumpAndSettle();
      expect(gateway.log, contains('play'));

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(gateway.log, contains('seek:570'));

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();
      expect(gateway.log, contains('vol:47'));
    });

    testWidgets('CastRemotePage renders local poster file and ambient background', (
      tester,
    ) async {
      final gateway = _FakeTransportGateway();
      final theme = createAppTheme(
        const AppSettings(),
        brightness: Brightness.dark,
        touch: true,
      );
      final seeded = buildSeededState();
      final offlineSeeded = CastState(
        devices: seeded.devices,
        session: seeded.session!.copyWith(
          posterFilePath: '/tmp/sakuga_test_poster.jpg',
          isOffline: true,
        ),
      );
      final router = GoRouter(
        initialLocation: '/cast',
        routes: [
          GoRoute(path: '/cast', builder: (_, _) => const CastRemotePage()),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            dlnaTransportGatewayProvider.overrideWithValue(gateway),
            castPlatformBridgeProvider.overrideWithValue(
              const NoopCastPlatformBridge(),
            ),
            castControllerProvider.overrideWith(
              () => _SeededCastController(offlineSeeded),
            ),
          ],
          child: WidgetsApp.router(
            color: theme.colors.background,
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            routerConfig: router,
            builder: (context, child) => FTheme(
              data: theme,
              child: FToaster(child: child!),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(OfflinePosterImage), findsOneWidget);
      final bg = tester.widget<PosterWindowBackground>(
        find.byType(PosterWindowBackground),
      );
      expect(bg.background?.filePath, '/tmp/sakuga_test_poster.jpg');
    });

    testWidgets('MiniCastBar displays active session and controls playback', (
      tester,
    ) async {
      final gateway = _FakeTransportGateway();
      final theme = createAppTheme(
        const AppSettings(),
        brightness: Brightness.dark,
        touch: true,
      );
      var pushedCast = false;
      final router = GoRouter(
        initialLocation: '/library',
        routes: [
          GoRoute(
            path: '/library',
            builder: (_, _) => const Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: EdgeInsets.all(12),
                child: MiniCastBar(),
              ),
            ),
          ),
          GoRoute(
            path: '/cast',
            builder: (_, _) {
              pushedCast = true;
              return const SizedBox(key: ValueKey('cast-route-reached'));
            },
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            dlnaTransportGatewayProvider.overrideWithValue(gateway),
            castPlatformBridgeProvider.overrideWithValue(
              const NoopCastPlatformBridge(),
            ),
            castControllerProvider.overrideWith(
              () => _SeededCastController(buildSeededState()),
            ),
          ],
          child: WidgetsApp.router(
            color: theme.colors.background,
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            routerConfig: router,
            builder: (context, child) => FTheme(
              data: theme,
              child: FToaster(child: child!),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('mini-cast-bar')), findsOneWidget);
      expect(find.text('葬送的芙莉莲'), findsOneWidget);
      expect(find.text('09:15'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('mini-cast-bar-play-pause')));
      await tester.pumpAndSettle();
      expect(gateway.log, contains('pause'));

      await tester.tap(find.byKey(const ValueKey('mini-cast-bar-expand')));
      await tester.pumpAndSettle();
      expect(pushedCast, isTrue);
      expect(find.byKey(const ValueKey('cast-route-reached')), findsOneWidget);
    });

    testWidgets('showCastDevicePicker works with semantics enabled', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      try {
        final gateway = _FakeTransportGateway();
        final theme = createAppTheme(
          const AppSettings(),
          brightness: Brightness.dark,
          touch: false,
        );
        final router = GoRouter(
          initialLocation: '/',
          routes: [
            GoRoute(
              path: '/',
              builder: (context, _) => Center(
                child: FButton(
                  key: const ValueKey('open-cast-picker'),
                  mainAxisSize: MainAxisSize.min,
                  onPress: () => showCastDevicePicker(context, itemId: 'ep-8'),
                  child: const Text('Open'),
                ),
              ),
            ),
          ],
        );
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              dlnaTransportGatewayProvider.overrideWithValue(gateway),
              castPlatformBridgeProvider.overrideWithValue(
                const NoopCastPlatformBridge(),
              ),
              dlnaDiscoveryProvider.overrideWithValue(
                ({
                  Duration timeout = const Duration(seconds: 3),
                  void Function(DlnaDevice device)? onDeviceFound,
                }) async => [device],
              ),
            ],
            child: WidgetsApp.router(
              color: theme.colors.background,
              locale: const Locale('zh'),
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              routerConfig: router,
              builder: (context, child) => FTheme(
                data: theme,
                child: FToaster(child: child!),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('open-cast-picker')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 100));
        await tester.pumpAndSettle();
        expect(find.text('客厅索尼电视 · Bravia XR'), findsOneWidget);
      } finally {
        semantics.dispose();
      }
    });

    test('CastController clears session when playback finishes without next episode', () async {
      final gateway = _FakeTransportGateway();
      final container = ProviderContainer(
        overrides: [
          dlnaTransportGatewayProvider.overrideWithValue(gateway),
          castPlatformBridgeProvider.overrideWithValue(
            const NoopCastPlatformBridge(),
          ),
          castControllerProvider.overrideWith(
            () => _SeededCastController(buildSeededState()),
          ),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(castControllerProvider.notifier);
      // First poll observes playing state.
      await ctrl.pollOnceForTest();
      expect(container.read(castControllerProvider).isCasting, isTrue);

      gateway.position = const Duration(minutes: 24, seconds: 10);
      await ctrl.pollOnceForTest();
      gateway.transportState = DlnaTransportState.stopped;
      await ctrl.pollOnceForTest();
      expect(container.read(castControllerProvider).session, isNotNull);
      await ctrl.pollOnceForTest();

      expect(container.read(castControllerProvider).session, isNull);
      expect(container.read(castControllerProvider).isCasting, isFalse);
      expect(gateway.log, isNot(contains('stop')));
    });

    test('CastController clears session when receiver stops/exits early', () async {
      final gateway = _FakeTransportGateway();
      final container = ProviderContainer(
        overrides: [
          dlnaTransportGatewayProvider.overrideWithValue(gateway),
          castPlatformBridgeProvider.overrideWithValue(
            const NoopCastPlatformBridge(),
          ),
          castControllerProvider.overrideWith(
            () => _SeededCastController(buildSeededState()),
          ),
        ],
      );
      addTearDown(container.dispose);

      final ctrl = container.read(castControllerProvider.notifier);
      await ctrl.pollOnceForTest();
      expect(container.read(castControllerProvider).isCasting, isTrue);

      // Receiver exits mid-playback (NO_MEDIA_PRESENT).
      gateway.transportState = DlnaTransportState.noMedia;
      await ctrl.pollOnceForTest();
      expect(container.read(castControllerProvider).isCasting, isTrue);

      await ctrl.pollOnceForTest();
      expect(container.read(castControllerProvider).session, isNull);
    });

    test(
      'CastController retains the session and backs off after poll failures',
      () async {
        final gateway = _FakeTransportGateway();
        final container = ProviderContainer(
          overrides: [
            dlnaTransportGatewayProvider.overrideWithValue(gateway),
            dlnaDiscoveryProvider.overrideWithValue(
              ({
                Duration timeout = const Duration(seconds: 3),
                void Function(DlnaDevice device)? onDeviceFound,
              }) async => [],
            ),
            castPlatformBridgeProvider.overrideWithValue(
              const NoopCastPlatformBridge(),
            ),
            castControllerProvider.overrideWith(
              () => _SeededCastController(buildSeededState()),
            ),
          ],
        );
        addTearDown(container.dispose);

        final ctrl = container.read(castControllerProvider.notifier);
        await ctrl.pollOnceForTest();
        gateway.failPoll = true;
        for (var i = 0; i < 3; i++) {
          await ctrl.pollOnceForTest();
          expect(container.read(castControllerProvider).isCasting, isTrue);
        }
        await ctrl.pollOnceForTest();
        final session = container.read(castControllerProvider).session!;
        expect(session.phase, CastSessionPhase.reconnecting);
        expect(session.position, gateway.position);
        await ctrl.stopCast();
        expect(gateway.log, isNot(contains('stop')));
      },
    );

    testWidgets('CastRemotePage auto-closes when remote session ends', (
      tester,
    ) async {
      final gateway = _FakeTransportGateway();
      final theme = createAppTheme(
        const AppSettings(),
        brightness: Brightness.dark,
        touch: true,
      );
      final router = GoRouter(
        initialLocation: '/library',
        routes: [
          GoRoute(
            path: '/library',
            builder: (_, _) => const SizedBox(key: ValueKey('library-home')),
          ),
          GoRoute(path: '/cast', builder: (_, _) => const CastRemotePage()),
        ],
      );
      final container = ProviderContainer(
        overrides: [
          dlnaTransportGatewayProvider.overrideWithValue(gateway),
          castPlatformBridgeProvider.overrideWithValue(
            const NoopCastPlatformBridge(),
          ),
          castControllerProvider.overrideWith(
            () => _SeededCastController(buildSeededState()),
          ),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: WidgetsApp.router(
            color: theme.colors.background,
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            routerConfig: router,
            builder: (context, child) => FTheme(
              data: theme,
              child: FToaster(child: child!),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      router.push('/cast');
      await tester.pumpAndSettle();
      expect(find.byType(CastRemotePage), findsOneWidget);

      final ctrl = container.read(castControllerProvider.notifier);
      await ctrl.pollOnceForTest();
      gateway.position = const Duration(minutes: 24, seconds: 10);
      await ctrl.pollOnceForTest();
      await ctrl.pollOnceForTest();
      gateway.transportState = DlnaTransportState.stopped;
      await ctrl.pollOnceForTest();
      await ctrl.pollOnceForTest();
      await tester.pumpAndSettle();

      expect(find.byType(CastRemotePage), findsNothing);
      expect(find.byKey(const ValueKey('library-home')), findsOneWidget);
    });

    test('pickDefaultCastSubtitleIndex selects Chinese tracks including embedded PGS and avoids false positives', () {
      expect(
        pickDefaultCastSubtitleIndex(const [
          SubtitleSource(url: '', title: 'English (Description)', language: 'eng', index: 2, codec: 'srt'),
          SubtitleSource(url: '', title: 'Dutch', language: 'nld', index: 3, codec: 'srt'),
          SubtitleSource(url: '', title: '简体中文', language: 'chi', index: 4, embedded: true, codec: 'pgssub'),
        ]),
        2,
      );
      expect(
        pickDefaultCastSubtitleIndex(const [
          SubtitleSource(url: '', title: '繁体中文', language: 'zh-Hant', index: 2, embedded: true, codec: 'pgssub'),
          SubtitleSource(url: 'http://nas/zh.srt', title: '简体中文', language: 'zh-Hans', index: 3, embedded: false, codec: 'srt'),
        ]),
        1,
      );
    });

    testWidgets('CastRemotePage subtitle dialog displays embedded PGS Chinese track with PGS label', (
      tester,
    ) async {
      final gateway = _FakeTransportGateway();
      final theme = createAppTheme(
        const AppSettings(),
        brightness: Brightness.dark,
        touch: true,
      );
      final seeded = buildSeededState();
      final pgsState = CastState(
        devices: seeded.devices,
        session: seeded.session!.copyWith(
          subtitles: const [
            SubtitleSource(
              url: '',
              title: '简体中文 (内封)',
              language: 'chi',
              index: 3,
              embedded: true,
              codec: 'pgssub',
            ),
          ],
          selectedSubtitleIndex: 0,
        ),
      );
      final router = GoRouter(
        initialLocation: '/cast',
        routes: [
          GoRoute(path: '/cast', builder: (_, _) => const CastRemotePage()),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            dlnaTransportGatewayProvider.overrideWithValue(gateway),
            castPlatformBridgeProvider.overrideWithValue(
              const NoopCastPlatformBridge(),
            ),
            castControllerProvider.overrideWith(
              () => _SeededCastController(pgsState),
            ),
          ],
          child: WidgetsApp.router(
            color: theme.colors.background,
            locale: const Locale('zh'),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            routerConfig: router,
            builder: (context, child) => FTheme(
              data: theme,
              child: FToaster(child: child!),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('cast-subtitle-button')));
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byKey(const ValueKey('cast-subtitle-0')),
          matching: find.text('简体中文 (内封)'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('cast-subtitle-0')),
          matching: find.text('PGS'),
        ),
        findsOneWidget,
      );
    });
  });
}
