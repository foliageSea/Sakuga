import 'package:sakuga_media/data/media_server/playback_models.dart';

import 'desktop_ffmpeg_models.dart';

export 'desktop_ffmpeg_models.dart';

/// Web stub: local FFmpeg/FFprobe integration is unavailable in browsers.
bool get isDesktopFfmpegSupported => false;

bool get isLocalFfmpegSupported => false;

Future<DesktopFfmpegCapabilities?> detectDesktopFfmpeg({
  String customFfmpegPath = '',
  String? androidNativeLibDir,
  bool forceRefresh = false,
}) async => null;

Future<DesktopMediaProbeResult?> probeDesktopMedia({
  required String ffprobePath,
  required String inputUrlOrPath,
  Map<String, String> headers = const {},
  Duration timeout = const Duration(seconds: 8),
}) async => null;

Future<DesktopTranscodeSession> startDesktopCastTranscode({
  required DesktopFfmpegCapabilities capabilities,
  required String inputUrlOrPath,
  Map<String, String> headers = const {},
  int? audioStreamIndex,
  SubtitleSource? subtitle,
  int? subtitleOrdinal,
  String? externalSubtitleLocalPath,
  bool forceVideo = false,
  bool lowBitrate = false,
  Duration startPosition = Duration.zero,
}) async {
  throw UnsupportedError('Desktop FFmpeg transcoding is not supported here.');
}
