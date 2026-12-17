import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sakuga/app/theme.dart';
import 'package:sakuga/core/settings/settings.dart';
import 'package:sakuga/data/media_server/playback_models.dart';
import 'package:sakuga/features/player/controls/player_controls.dart';
import 'package:sakuga/features/player/controls/player_controls_interface.dart';
import 'package:sakuga/features/player/controls/player_stats.dart';
import 'package:sakuga/features/player/native/player_assets.dart';
import 'package:sakuga/features/player/native/player_native_stats.dart';
import 'package:sakuga/l10n/generated/app_localizations.dart';

Widget _wrap(Widget child) {
  final theme = createAppTheme(
    const AppSettings(),
    brightness: Brightness.dark,
    touch: false,
  );
  return ProviderScope(
    child: MaterialApp(
      locale: const Locale('zh'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        ...FLocalizations.localizationsDelegates,
      ],
      builder: (context, inner) => FTheme(
        data: theme,
        child: FToaster(child: FTooltipGroup(child: inner!)),
      ),
      home: Center(child: child),
    ),
  );
}

class _FakeControlsController extends PlayerControlsController {
  @override
  bool get playing => true;
  @override
  bool get buffering => false;
  @override
  double? get downloadBytesPerSecond => null;
  @override
  Duration get position => const Duration(seconds: 30);
  @override
  Duration get duration => const Duration(minutes: 24);
  @override
  Duration get buffer => const Duration(minutes: 1);
  @override
  double get volume => 100;
  @override
  double get rate => 1;
  @override
  Future<void> playOrPause() async {}
  @override
  Future<void> seek(Duration position) async {}
  @override
  Future<void> setVolume(double volume) async {}
  @override
  Future<void> setRate(double rate) async {}
}

void main() {
  group('parseMpvShaderChain', () {
    test('parses POSIX colon-separated paths', () {
      expect(
        parseMpvShaderChain(
          '/app/shaders/Anime4K_Clamp_Highlights.glsl:/app/shaders/Anime4K_Restore_CNN_M.glsl',
        ),
        ['Anime4K_Clamp_Highlights.glsl', 'Anime4K_Restore_CNN_M.glsl'],
      );
    });

    test('parses Windows semicolon-separated paths with drive letters', () {
      expect(
        parseMpvShaderChain(
          r'C:\Users\me\shaders\ArtCNN_C4F16.glsl;C:\Users\me\shaders\FSRCNNX_x2_8-0-4-1.glsl',
        ),
        ['ArtCNN_C4F16.glsl', 'FSRCNNX_x2_8-0-4-1.glsl'],
      );
    });

    test('parses single Windows path without splitting drive letter', () {
      expect(parseMpvShaderChain(r'C:\shaders\ArtCNN_C4F32.glsl'), [
        'ArtCNN_C4F32.glsl',
      ]);
    });

    test('parses JSON array and comma-separated formats', () {
      expect(
        parseMpvShaderChain('["/tmp/a.glsl","/tmp/b.glsl"]'),
        ['a.glsl', 'b.glsl'],
      );
      expect(
        parseMpvShaderChain('/tmp/a.glsl, /tmp/b.glsl'),
        ['a.glsl', 'b.glsl'],
      );
    });

    test('returns empty list for empty or null input', () {
      expect(parseMpvShaderChain(null), isEmpty);
      expect(parseMpvShaderChain(''), isEmpty);
      expect(parseMpvShaderChain('[]'), isEmpty);
    });
  });

  group('formatting helpers', () {
    test('formats bitrate, speed, and dropped frames', () {
      expect(formatStatsBitrate(12500000), '12.5 Mbps');
      expect(formatStatsBitrate(320000), '320 kbps');
      expect(formatStatsSpeed(5 * 1024 * 1024), '5.0 MB/s');
      expect(formatStatsSpeed(512 * 1024), '512 KB/s');
      expect(formatDroppedFrames(0, 0), '0 (0.0%)');
      expect(formatDroppedFrames(3, 1.25), '3 (1.3%)');
      expect(formatDroppedFrames(4, null), '4');
    });
  });

  group('NativePlayerStatsReader', () {
    test('collects mpv properties and calculates drop rate over time', () async {
      var now = DateTime(2026, 12, 17, 9, 0, 0);
      final props = <String, String>{
        'file-format': 'matroska,webm',
        'video-format': 'hevc',
        'video-params/w': '1920',
        'video-params/h': '1080',
        'osd-width': '2560',
        'osd-height': '1440',
        'estimated-vf-fps': '24.0',
        'video-bitrate': '8400000',
        'audio-codec-name': 'flac',
        'audio-params/channel-count': '2',
        'audio-bitrate': '1200000',
        'hwdec-current': 'videotoolbox',
        'current-vo': 'libmpv',
        'frame-drop-count': '0',
        'decoder-frame-drop-count': '0',
        'demuxer-cache-duration': '18.5',
        'cache-speed': '4194304',
        'glsl-shaders': '/cache/ArtCNN_C4F16.glsl',
      };

      final reader = NativePlayerStatsReader(
        getProperty: (name) async => props[name] ?? '',
        now: () => now,
      );

      final first = await reader.read(
        playMethod: PlayMethod.directPlay,
        superResolutionMode: SuperResolutionMode.artCnnEfficiency,
        playing: true,
        bufferAhead: const Duration(seconds: 10),
        shaderSummary: 'ArtCNN · 效率',
      );
      expect(first.playMethod, PlayMethod.directPlay);
      expect(first.streamFormat, 'MKV');
      expect(first.videoCodec, 'hevc');
      expect(first.videoWidth, 1920);
      expect(first.videoHeight, 1080);
      expect(first.outputWidth, 2560);
      expect(first.outputHeight, 1440);
      expect(first.hwdec, 'videotoolbox');
      expect(first.vo, 'libmpv');
      expect(first.droppedFrames, 0);
      expect(first.dropRatePercent, 0);
      expect(first.shaderChain, ['ArtCNN_C4F16.glsl']);
      expect(first.shaderSummary, 'ArtCNN · 效率');

      // Advance 10 seconds at 24 fps -> ~240 frames, 6 dropped -> 2.5%.
      now = now.add(const Duration(seconds: 10));
      props['frame-drop-count'] = '4';
      props['decoder-frame-drop-count'] = '2';

      final second = await reader.read(
        playMethod: PlayMethod.transcode,
        superResolutionMode: SuperResolutionMode.off,
        playing: true,
        bufferAhead: const Duration(seconds: 5),
      );
      expect(second.droppedFrames, 6);
      expect(second.dropRatePercent, closeTo(2.5, 0.05));
      expect(second.shaderSummary, isNull);
    });

    test('falls back cleanly when properties throw or are missing', () async {
      final reader = NativePlayerStatsReader(
        getProperty: (name) async => throw StateError('unavailable'),
      );
      final snapshot = await reader.read(
        playMethod: PlayMethod.directStream,
        superResolutionMode: SuperResolutionMode.fsrcnnxEfficiency,
        playing: false,
        bufferAhead: const Duration(seconds: 12),
        shaderSummary: 'FSRCNNX · 效率',
      );
      expect(snapshot.playMethod, PlayMethod.directStream);
      expect(snapshot.hwdec, 'no');
      expect(snapshot.cacheDurationSeconds, 12);
      expect(snapshot.shaderChain, ['FSRCNNX_x2_8-0-4-1.glsl']);
    });
  });

  testWidgets('PlayerStatsOverlay renders diagnostics and updates on poll', (
    tester,
  ) async {
    var dropped = 0;
    var reads = 0;

    await tester.pumpWidget(
      _wrap(
        PlayerStatsOverlay(
          pollInterval: const Duration(seconds: 1),
          readStats: () async {
            reads++;
            return PlayerStatsSnapshot(
              playMethod: PlayMethod.directPlay,
              streamFormat: 'MKV',
              videoCodec: 'hevc',
              videoWidth: 1920,
              videoHeight: 1080,
              outputWidth: 2560,
              outputHeight: 1440,
              videoFps: 23.976,
              videoBitrateBps: 12400000,
              audioCodec: 'aac',
              audioChannels: 2,
              hwdec: 'videotoolbox',
              vo: 'libmpv',
              droppedFrames: dropped,
              dropRatePercent: dropped == 0 ? 0 : 1.5,
              cacheDurationSeconds: 14.2,
              cacheSpeedBytesPerSec: 3 * 1024 * 1024,
              shaderSummary: 'Anime4K · 效率',
              shaderChain: const [
                'Anime4K_Clamp_Highlights.glsl',
                'Anime4K_Restore_CNN_M.glsl',
              ],
            );
          },
        ),
      ),
    );
    await tester.pump();

    expect(find.byKey(const ValueKey('player-stats-overlay')), findsOneWidget);
    expect(find.text('原画直放 · MKV'), findsOneWidget);
    expect(
      find.text('HEVC · 1920×1080 → 2560×1440 · 23.98 fps · 12.4 Mbps'),
      findsOneWidget,
    );
    expect(find.text('AAC · 2ch'), findsOneWidget);
    expect(find.text('videotoolbox · vo=libmpv'), findsOneWidget);
    expect(find.text('0 (0.0%)'), findsOneWidget);
    expect(find.text('14.2s · 3.0 MB/s'), findsOneWidget);
    expect(find.text('Anime4K · 效率'), findsOneWidget);
    expect(find.text('Anime4K_Clamp_Highlights.glsl'), findsOneWidget);
    expect(find.text('Anime4K_Restore_CNN_M.glsl'), findsOneWidget);
    expect(reads, 1);

    dropped = 3;
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(find.text('3 (1.5%)'), findsOneWidget);
    expect(reads, 2);

    // Backgrounding pauses polling.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 3));
    expect(reads, 2);
  });

  testWidgets('PlayerStatsOverlay shows software decode and shaders off', (
    tester,
  ) async {
    await tester.pumpWidget(
      _wrap(
        PlayerStatsOverlay(
          readStats: () async => const PlayerStatsSnapshot(
            playMethod: PlayMethod.transcode,
            hwdec: 'no',
            shaderChain: [],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('服务端转码'), findsOneWidget);
    expect(find.text('软解'), findsOneWidget);
    expect(find.text('关闭'), findsOneWidget);
  });

  testWidgets('pressing I toggles playback stats in PlayerControls', (
    tester,
  ) async {
    var toggled = 0;
    final controller = _FakeControlsController();
    final itemId = ValueNotifier<String?>('item-1');
    final switching = ValueNotifier<bool>(false);
    addTearDown(() {
      controller.dispose();
      itemId.dispose();
      switching.dispose();
    });

    await tester.pumpWidget(
      _wrap(
        SizedBox(
          width: 800,
          height: 450,
          child: PlayerControls(
            controller: controller,
            onToggleFullscreen: () async {},
            onExitFullscreen: () async {},
            fullscreen: false,
            header: const SizedBox.shrink(),
            itemId: itemId,
            switching: switching,
            onSelectEpisode: (_) async {},
            onToggleStats: () => toggled++,
          ),
        ),
      ),
    );
    await tester.pump();

    await tester.sendKeyEvent(LogicalKeyboardKey.keyI);
    await tester.pump();
    expect(toggled, 1);
  });
}
