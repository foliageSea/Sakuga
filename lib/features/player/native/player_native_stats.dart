import 'dart:math' as math;

import '../../../data/media_server/playback_models.dart';
import '../controls/player_stats.dart';
import 'player_assets.dart';

typedef NativePropertyReader = Future<String> Function(String name);

/// Reads real-time diagnostics from libmpv properties and tracks cumulative
/// expected frames for dropped-frame rate calculation across playback.
class NativePlayerStatsReader {
  NativePlayerStatsReader({
    required this.getProperty,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  final NativePropertyReader getProperty;
  final DateTime Function() _now;

  DateTime? _lastSampleAt;
  double _estimatedTotalFrames = 0;

  void reset() {
    _lastSampleAt = null;
    _estimatedTotalFrames = 0;
  }

  Future<String?> _read(String name) async {
    try {
      final raw = (await getProperty(name)).trim();
      if (raw.isEmpty || raw == 'unavailable') return null;
      return raw;
    } catch (_) {
      return null;
    }
  }

  Future<PlayerStatsSnapshot> read({
    required PlayMethod? playMethod,
    required SuperResolutionMode superResolutionMode,
    required bool playing,
    required Duration bufferAhead,
    String? shaderSummary,
  }) async {
    final results = await Future.wait<String?>([
      _read('file-format'),
      _read('video-format'),
      _read('video-codec'),
      _read('video-params/w'),
      _read('video-params/h'),
      _read('osd-width'),
      _read('osd-height'),
      _read('estimated-vf-fps'),
      _read('container-fps'),
      _read('video-bitrate'),
      _read('audio-codec-name'),
      _read('audio-params/channel-count'),
      _read('audio-bitrate'),
      _read('hwdec-current'),
      _read('current-vo'),
      _read('frame-drop-count'),
      _read('decoder-frame-drop-count'),
      _read('demuxer-cache-duration'),
      _read('cache-speed'),
      _read('glsl-shaders'),
    ]);

    final fileFormat = results[0];
    final videoCodec = results[1] ?? results[2];
    final videoWidth = int.tryParse(results[3] ?? '');
    final videoHeight = int.tryParse(results[4] ?? '');
    final outputWidth = int.tryParse(results[5] ?? '');
    final outputHeight = int.tryParse(results[6] ?? '');
    final fps =
        double.tryParse(results[7] ?? '') ?? double.tryParse(results[8] ?? '');
    final videoBitrate = double.tryParse(results[9] ?? '');
    final audioCodec = results[10];
    final audioChannels = int.tryParse(results[11] ?? '');
    final audioBitrate = double.tryParse(results[12] ?? '');
    final hwdec = results[13] ?? 'no';
    final vo = results[14];
    final voDrops = int.tryParse(results[15] ?? '');
    final decDrops = int.tryParse(results[16] ?? '');
    final cacheDuration =
        double.tryParse(results[17] ?? '') ??
        (bufferAhead > Duration.zero ? bufferAhead.inMilliseconds / 1000 : null);
    final cacheSpeed = double.tryParse(results[18] ?? '');
    final rawShaders = results[19];

    final now = _now();
    if (playing && fps != null && fps.isFinite && fps > 0) {
      final previous = _lastSampleAt;
      if (previous != null) {
        final elapsed = now.difference(previous).inMicroseconds / 1e6;
        if (elapsed > 0 && elapsed <= 10) {
          _estimatedTotalFrames += fps * elapsed;
        }
      }
      _lastSampleAt = now;
    } else {
      _lastSampleAt = null;
    }

    final int? droppedFrames = (voDrops != null || decDrops != null)
        ? (voDrops ?? 0) + (decDrops ?? 0)
        : null;
    double? dropRatePercent;
    if (droppedFrames != null) {
      if (droppedFrames == 0) {
        dropRatePercent = 0;
      } else {
        final denom = math.max(_estimatedTotalFrames, droppedFrames.toDouble());
        dropRatePercent = denom > 0 ? (droppedFrames / denom) * 100 : null;
      }
    }

    var shaderChain = parseMpvShaderChain(rawShaders);
    if (shaderChain.isEmpty && superResolutionMode != SuperResolutionMode.off) {
      shaderChain = superResolutionShaderAssets[superResolutionMode] ?? const [];
    }

    return PlayerStatsSnapshot(
      playMethod: playMethod,
      streamFormat: _formatContainer(fileFormat),
      videoCodec: videoCodec,
      videoWidth: videoWidth,
      videoHeight: videoHeight,
      outputWidth: outputWidth,
      outputHeight: outputHeight,
      videoFps: fps,
      videoBitrateBps: videoBitrate,
      audioCodec: audioCodec,
      audioChannels: audioChannels,
      audioBitrateBps: audioBitrate,
      hwdec: hwdec,
      vo: vo,
      droppedFrames: droppedFrames,
      dropRatePercent: dropRatePercent,
      cacheDurationSeconds: cacheDuration,
      cacheSpeedBytesPerSec: cacheSpeed,
      shaderChain: shaderChain,
      shaderSummary: superResolutionMode == SuperResolutionMode.off
          ? null
          : shaderSummary,
    );
  }

  static String? _formatContainer(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    // mpv often returns comma-separated demuxer aliases like "matroska,webm"
    // or "mov,mp4,m4a,3gp,3g2,mj2".
    final primary = raw.split(',').first.trim();
    if (primary.isEmpty) return null;
    return switch (primary) {
      'matroska' => 'MKV',
      'mov' => 'MP4',
      'mpegts' => 'TS',
      'hls' => 'HLS',
      _ => primary.toUpperCase(),
    };
  }
}
