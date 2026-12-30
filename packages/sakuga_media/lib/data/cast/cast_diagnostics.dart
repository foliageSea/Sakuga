import '../dlna/desktop_ffmpeg_models.dart';
import '../media_server/playback_models.dart';

/// A point-in-time, URL-free snapshot shared by native and gateway remotes.
class CastDiagnostics {
  const CastDiagnostics({
    this.video,
    this.audio,
    this.resolution,
    this.bitrate,
    this.outputVideo,
    this.outputAudio,
    this.outputResolution,
    this.outputBitrate,
    this.speed,
    this.encoder,
    this.subtitleMode,
    this.upstream = false,
    this.attempts = 0,
  });
  final String? video,
      audio,
      resolution,
      outputVideo,
      outputAudio,
      outputResolution,
      encoder,
      subtitleMode;
  final int? bitrate, outputBitrate;
  final double? speed;
  final bool upstream;
  final int attempts;

  factory CastDiagnostics.snapshot({
    required StreamFacts input,
    required int? audioIndex,
    required DesktopTranscodeSession? transcode,
    required bool upstream,
    required bool externalSubtitle,
    required int attempts,
    bool serverSubtitle = false,
  }) {
    final stats = transcode?.stats;
    final output = stats?.output;
    final burn =
        transcode?.mode == DesktopTranscodeMode.burnTextSubtitle ||
        transcode?.mode == DesktopTranscodeMode.burnBitmapSubtitle;
    return CastDiagnostics(
      video: input.video,
      audio: input.codecFor(audioIndex),
      resolution: input.resolution,
      bitrate: input.bitrate,
      outputVideo: output?.video,
      outputAudio: output?.codecFor(null),
      outputResolution: output?.resolution,
      outputBitrate: stats?.bitrate,
      speed: stats?.speed,
      encoder: transcode?.videoEncoder,
      subtitleMode: burn
          ? 'burn'
          : externalSubtitle
          ? 'external'
          : serverSubtitle
          ? 'server'
          : null,
      upstream: upstream,
      attempts: attempts,
    );
  }

  Map<String, Object?> toJson() => {
    'video': ?video,
    'audio': ?audio,
    'resolution': ?resolution,
    'bitrate': ?bitrate,
    'outputVideo': ?outputVideo,
    'outputAudio': ?outputAudio,
    'outputResolution': ?outputResolution,
    'outputBitrate': ?outputBitrate,
    'speed': ?speed,
    'encoder': ?encoder,
    'subtitleMode': ?subtitleMode,
    'upstream': upstream,
    'attempts': attempts,
  };

  factory CastDiagnostics.fromJson(Object? raw) {
    if (raw is! Map) return const CastDiagnostics();
    String? text(String key) => raw[key] is String ? raw[key] as String : null;
    num? number(String key) {
      final value = raw[key];
      return value is num && value.isFinite && value > 0 ? value : null;
    }

    return CastDiagnostics(
      video: text('video'),
      audio: text('audio'),
      resolution: text('resolution'),
      bitrate: number('bitrate')?.toInt(),
      outputVideo: text('outputVideo'),
      outputAudio: text('outputAudio'),
      outputResolution: text('outputResolution'),
      outputBitrate: number('outputBitrate')?.toInt(),
      speed: number('speed')?.toDouble(),
      encoder: text('encoder'),
      subtitleMode: text('subtitleMode'),
      upstream: raw['upstream'] == true,
      attempts: number('attempts')?.toInt() ?? 0,
    );
  }
}
