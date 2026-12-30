import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:sakuga_media/data/dlna/desktop_ffmpeg_service.dart' as shared;
import 'package:sakuga_media/data/media_server/playback_models.dart';

export 'package:sakuga_media/data/dlna/desktop_ffmpeg_service.dart'
    hide startDesktopCastTranscode;

String? _cachedFontsDir;

Future<String?> _ensureMiSansFontsDir() async {
  final existing = _cachedFontsDir;
  if (existing != null && await Directory(existing).exists()) {
    return existing;
  }
  try {
    final bytes = await rootBundle.load('assets/MiSans-Regular.ttf');
    final dir = Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}sakuga_cast_fonts',
    );
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final fontFile = File(
      '${dir.path}${Platform.pathSeparator}MiSans-Regular.ttf',
    );
    if (!await fontFile.exists()) {
      await fontFile.writeAsBytes(
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
        flush: true,
      );
    }
    _cachedFontsDir = dir.path;
    return dir.path;
  } catch (_) {
    return null;
  }
}

/// Starts a local FFmpeg HLS transcode or remux session with Flutter's bundled
/// MiSans font extracted for ASS/SRT text subtitle burning.
Future<shared.DesktopTranscodeSession> startDesktopCastTranscode({
  required shared.DesktopFfmpegCapabilities capabilities,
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
  final fontsDir = subtitle != null && !shared.isBitmapSubtitleCodec(subtitle.codec)
      ? await _ensureMiSansFontsDir()
      : null;
  return shared.startDesktopCastTranscode(
    capabilities: capabilities,
    inputUrlOrPath: inputUrlOrPath,
    headers: headers,
    audioStreamIndex: audioStreamIndex,
    subtitle: subtitle,
    subtitleOrdinal: subtitleOrdinal,
    externalSubtitleLocalPath: externalSubtitleLocalPath,
    fontsDirOverride: fontsDir,
    forceVideo: forceVideo,
    lowBitrate: lowBitrate,
    startPosition: startPosition,
  );
}
