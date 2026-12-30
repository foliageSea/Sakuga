import 'dart:convert';

import 'package:sakuga_media/data/media_server/playback_models.dart';

/// Detected desktop FFmpeg / FFprobe executables and encoding capabilities.
class DesktopFfmpegCapabilities {
  const DesktopFfmpegCapabilities({
    required this.ffmpegPath,
    this.ffprobePath,
    this.version,
    required this.preferredVideoEncoder,
    this.availableEncoders = const [],
    this.hasSubtitlesFilter = false,
    this.hasOverlayFilter = false,
  });

  final String ffmpegPath;
  final String? ffprobePath;
  final String? version;
  final String preferredVideoEncoder;
  final List<String> availableEncoders;
  final bool hasSubtitlesFilter;
  final bool hasOverlayFilter;

  bool get canTranscode => ffmpegPath.isNotEmpty;
  bool get canProbe => ffprobePath != null && ffprobePath!.isNotEmpty;
}

/// Container tracks discovered by `ffprobe` for non-MediaBrowser sources.
class DesktopMediaProbeResult {
  const DesktopMediaProbeResult({
    this.facts = const StreamFacts(),
    this.audioTracks = const [],
    this.subtitles = const [],
    this.subtitleOrdinals = const {},
    this.duration,
  });

  final StreamFacts facts;
  final List<PlaybackAudioTrack> audioTracks;
  final List<SubtitleSource> subtitles;

  /// Maps absolute stream index (`stream.index`) to 0-based subtitle track
  /// ordinal (`si` parameter for FFmpeg `subtitles` filter).
  final Map<int, int> subtitleOrdinals;
  final Duration? duration;
}

enum DesktopTranscodeMode {
  remux,
  compatible,
  burnTextSubtitle,
  burnBitmapSubtitle,
}

class CastTranscodeStats {
  StreamFacts? output;
  int? bitrate;
  double? speed;
  void progress(String line) {
    if (line == 'progress=end') speed = null;
    if (!line.startsWith('speed=')) return;
    final value = double.tryParse(
      line.substring(6).trim().replaceFirst(RegExp(r'x$'), ''),
    );
    speed = value != null && value.isFinite && value > 0 ? value : null;
  }
}

/// Running local FFmpeg HLS transcoding session managed by [CastController].
class DesktopTranscodeSession {
  const DesktopTranscodeSession({
    this.stats,
    required this.hlsDirectoryPath,
    required this.playlistFileName,
    required this.mode,
    required this.videoEncoder,
    required this.startOffset,
    required this.close,
  });

  final CastTranscodeStats? stats;
  final String hlsDirectoryPath;
  final String playlistFileName;
  final DesktopTranscodeMode mode;
  final String videoEncoder;
  final Duration startOffset;
  final Future<void> Function() close;
}

const _bitmapSubtitleCodecs = <String>{
  'pgssub',
  'hdmv_pgs_subtitle',
  'pgs',
  'dvdsub',
  'dvd_subtitle',
  'vobsub',
  'dvbsub',
  'dvb_subtitle',
  'xsub',
};

bool isBitmapSubtitleCodec(String? codec) {
  final normalized = codec?.trim().toLowerCase();
  return normalized != null && _bitmapSubtitleCodecs.contains(normalized);
}

bool isAssLikeSubtitle(SubtitleSource sub) {
  final codec = sub.codec?.trim().toLowerCase();
  if (codec == 'ass' || codec == 'ssa') return true;
  final path = (Uri.tryParse(sub.url)?.path ?? sub.url).toLowerCase();
  return path.endsWith('.ass') || path.endsWith('.ssa');
}

/// Parses `ffmpeg -hide_banner -encoders` stdout into encoder names.
Set<String> parseFfmpegEncoders(String output) {
  final result = <String>{};
  final lineRe = RegExp(r'^\s*[VAFSD\.]{6}\s+([a-zA-Z0-9_]+)\b');
  for (final line in output.split(RegExp(r'\r?\n'))) {
    final match = lineRe.firstMatch(line);
    if (match != null) {
      result.add(match.group(1)!.toLowerCase());
    }
  }
  return result;
}

/// Parses `ffmpeg -hide_banner -filters` stdout into filter names.
Set<String> parseFfmpegFilters(String output) {
  final result = <String>{};
  final lineRe = RegExp(r'^\s*[T\.][S\.][C\.]\s+([a-zA-Z0-9_]+)\b');
  for (final line in output.split(RegExp(r'\r?\n'))) {
    final match = lineRe.firstMatch(line);
    if (match != null) {
      result.add(match.group(1)!.toLowerCase());
    }
  }
  return result;
}

/// Selects the best available H.264 video encoder for [operatingSystem].
String selectPreferredH264Encoder(
  Set<String> encoders, {
  required String operatingSystem,
}) {
  final priority = switch (operatingSystem.toLowerCase()) {
    'windows' => const [
      'h264_nvenc',
      'h264_qsv',
      'h264_amf',
      'h264_mf',
      'libx264',
      'libopenh264',
    ],
    'macos' => const ['h264_videotoolbox', 'libx264', 'libopenh264'],
    'linux' => const [
      'h264_nvenc',
      'h264_qsv',
      'h264_vaapi',
      'libx264',
      'libopenh264',
    ],
    'android' => const [
      'h264_mediacodec',
      'libopenh264',
      'libx264',
    ],
    _ => const ['libx264', 'libopenh264'],
  };
  for (final candidate in priority) {
    if (encoders.contains(candidate)) return candidate;
  }
  return 'libx264';
}

/// Parses `ffprobe -print_format json -show_format -show_streams` output.
DesktopMediaProbeResult parseFfprobeJson(String jsonText) {
  final dynamic decoded;
  try {
    decoded = jsonDecode(jsonText);
  } catch (_) {
    return const DesktopMediaProbeResult();
  }
  if (decoded is! Map<String, dynamic>) {
    return const DesktopMediaProbeResult();
  }

  Duration? duration;
  final format = decoded['format'];
  if (format is Map<String, dynamic>) {
    final rawDuration = format['duration']?.toString();
    final seconds = rawDuration == null ? null : double.tryParse(rawDuration);
    if (seconds != null && seconds.isFinite && seconds > 0) {
      duration = Duration(milliseconds: (seconds * 1000).round());
    }
  }

  final streams = decoded['streams'];
  final facts = StreamFacts.fromStreams(
    streams,
    format is Map ? format['bit_rate'] : null,
    ffprobe: true,
  );
  if (streams is! List) {
    return DesktopMediaProbeResult(duration: duration, facts: facts);
  }

  final audioTracks = <PlaybackAudioTrack>[];
  final subtitles = <SubtitleSource>[];
  final subtitleOrdinals = <int, int>{};
  var subOrdinal = 0;

  for (final raw in streams.whereType<Map<String, dynamic>>()) {
    final codecType = raw['codec_type']?.toString().toLowerCase();
    final index = (raw['index'] as num?)?.toInt();
    if (index == null || index < 0) continue;

    final tags = raw['tags'] is Map
        ? (raw['tags'] as Map).map(
            (k, v) => MapEntry(k.toString().toLowerCase(), v?.toString()),
          )
        : const <String, String?>{};
    final title = _nonEmpty(tags['title']);
    final language = _nonEmpty(tags['language']);
    final codec = _nonEmpty(raw['codec_name']?.toString());

    if (codecType == 'audio') {
      audioTracks.add(
        PlaybackAudioTrack(index: index, title: title, language: language),
      );
    } else if (codecType == 'subtitle') {
      final currentOrdinal = subOrdinal++;
      subtitleOrdinals[index] = currentOrdinal;
      subtitles.add(
        SubtitleSource(
          url: '',
          title: title,
          language: language,
          index: index,
          embedded: true,
          codec: codec,
        ),
      );
    }
  }

  return DesktopMediaProbeResult(
    facts: facts,
    audioTracks: List.unmodifiable(audioTracks),
    subtitles: List.unmodifiable(subtitles),
    subtitleOrdinals: Map.unmodifiable(subtitleOrdinals),
    duration: duration,
  );
}

String? _nonEmpty(String? value) {
  final trimmed = value?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

/// Escapes a file path or HTTP URL for use inside an FFmpeg filtergraph
/// single-quoted value (e.g. `subtitles='...'`).
String escapeFfmpegFilterPath(String raw) {
  final normalized = raw.replaceAll('\\', '/');
  final buf = StringBuffer();
  for (var i = 0; i < normalized.length; i++) {
    final ch = normalized[i];
    switch (ch) {
      case ':':
        buf.write(r'\:');
      case "'":
        buf.write(r"\'");
      case '[':
        buf.write(r'\[');
      case ']':
        buf.write(r'\]');
      case ',':
        buf.write(r'\,');
      case ';':
        buf.write(r'\;');
      default:
        buf.write(ch);
    }
  }
  return buf.toString();
}

/// Builds FFmpeg CLI arguments for local HLS casting transcoding/remuxing.
List<String> buildDesktopTranscodeArgs({
  required String inputUrlOrPath,
  required String outputPlaylistPath,
  required String segmentPatternPath,
  required DesktopTranscodeMode mode,
  required String videoEncoder,
  bool lowBitrate = false,
  Map<String, String> headers = const {},
  int? audioStreamIndex,
  String? externalSubtitlePath,
  int? embeddedSubtitleStreamIndex,
  int? embeddedSubtitleOrdinal,
  String? fontsDir,
  Duration startPosition = Duration.zero,
}) {
  final args = <String>['-hide_banner', '-loglevel', 'warning', '-y'];

  if (headers.isNotEmpty && _isHttpUrl(inputUrlOrPath)) {
    final headerText = headers.entries
        .map((e) => '${e.key}: ${e.value}\r\n')
        .join();
    args.addAll(['-headers', headerText]);
  }

  final hasStart = startPosition > Duration.zero;
  final startSeconds = (startPosition.inMilliseconds / 1000.0).toStringAsFixed(
    3,
  );

  // Preserve timestamps when burning text subtitles so the subtitles filter
  // aligns with the seek position, then reset PTS to 0 at the end of the graph.
  if (hasStart) {
    if (mode == DesktopTranscodeMode.burnTextSubtitle) {
      args.add('-copyts');
    }
    args.addAll(['-ss', startSeconds]);
  }

  args.addAll(['-i', inputUrlOrPath]);

  final audioMap = audioStreamIndex != null ? '0:$audioStreamIndex' : '0:a:0?';

  const scale =
      "scale=w='min(1280,iw)':h='min(720,ih)':force_original_aspect_ratio=decrease:force_divisible_by=2";
  final videoArgs = _videoEncoderArgs(videoEncoder);
  switch (mode) {
    case DesktopTranscodeMode.compatible:
    case DesktopTranscodeMode.remux:
      args.addAll([
        '-map',
        '0:v:0',
        '-map',
        audioMap,
        '-sn',
        if (mode == DesktopTranscodeMode.remux) ...[
          '-c:v',
          'copy',
        ] else ...[
          if (lowBitrate) ...['-vf', scale],
          ...videoArgs,
        ],
        '-c:a',
        'aac',
        '-b:a',
        '192k',
        '-ac',
        '2',
      ]);

    case DesktopTranscodeMode.burnTextSubtitle:
      final subSource =
          externalSubtitlePath != null && externalSubtitlePath.isNotEmpty
          ? externalSubtitlePath
          : inputUrlOrPath;
      final filterParts = <String>[
        "subtitles='${escapeFfmpegFilterPath(subSource)}'",
        if (externalSubtitlePath == null && embeddedSubtitleOrdinal != null)
          'si=$embeddedSubtitleOrdinal',
        if (fontsDir != null && fontsDir.isNotEmpty)
          "fontsdir='${escapeFfmpegFilterPath(fontsDir)}'",
      ];
      final vf = hasStart
          ? '${filterParts.join(':')},setpts=PTS-STARTPTS'
          : filterParts.join(':');
      args.addAll([
        '-map',
        '0:v:0',
        '-map',
        audioMap,
        '-sn',
        '-vf',
        lowBitrate ? '$vf,$scale' : vf,
        if (hasStart) '-af',
        if (hasStart) 'asetpts=PTS-STARTPTS',
        ...videoArgs,
        '-c:a',
        'aac',
        '-b:a',
        '192k',
        '-ac',
        '2',
      ]);

    case DesktopTranscodeMode.burnBitmapSubtitle:
      final subIdx = embeddedSubtitleStreamIndex ?? 0;
      args.addAll([
        '-filter_complex',
        '[0:v:0][0:$subIdx]overlay=eof_action=pass${lowBitrate ? ',$scale' : ''}[v]',
        '-map',
        '[v]',
        '-map',
        audioMap,
        '-sn',
        ...videoArgs,
        '-c:a',
        'aac',
        '-b:a',
        '192k',
        '-ac',
        '2',
      ]);
  }

  if (lowBitrate && mode != DesktopTranscodeMode.remux) {
    for (final entry in const {
      '-b:v': '3M',
      '-maxrate': '4M',
      '-bufsize': '8M',
      '-b:a': '128k',
    }.entries) {
      final index = args.lastIndexOf(entry.key);
      if (index >= 0) args[index + 1] = entry.value;
    }
  }
  args.addAll([
    '-f',
    'hls',
    '-hls_time',
    '2',
    '-hls_list_size',
    '0',
    '-hls_playlist_type',
    'event',
    '-hls_flags',
    'independent_segments',
    '-hls_segment_filename',
    segmentPatternPath,
    outputPlaylistPath,
  ]);

  return args;
}

List<String> _videoEncoderArgs(String encoder) {
  final normalized = encoder.toLowerCase();
  return switch (normalized) {
    'h264_nvenc' => const [
      '-c:v',
      'h264_nvenc',
      '-preset',
      'p4',
      '-b:v',
      '8M',
      '-maxrate',
      '10M',
      '-bufsize',
      '16M',
      '-pix_fmt',
      'yuv420p',
      '-g',
      '48',
    ],
    'h264_qsv' => const [
      '-c:v',
      'h264_qsv',
      '-preset',
      'veryfast',
      '-b:v',
      '8M',
      '-pix_fmt',
      'yuv420p',
      '-g',
      '48',
    ],
    'h264_amf' => const [
      '-c:v',
      'h264_amf',
      '-quality',
      'speed',
      '-b:v',
      '8M',
      '-pix_fmt',
      'yuv420p',
      '-g',
      '48',
    ],
    'h264_mf' => const [
      '-c:v',
      'h264_mf',
      '-b:v',
      '8M',
      '-pix_fmt',
      'yuv420p',
      '-g',
      '48',
    ],
    'h264_videotoolbox' => const [
      '-c:v',
      'h264_videotoolbox',
      '-b:v',
      '8M',
      '-pix_fmt',
      'yuv420p',
      '-g',
      '48',
    ],
    'h264_vaapi' => const [
      '-c:v',
      'h264_vaapi',
      '-b:v',
      '8M',
      '-g',
      '48',
    ],
    'h264_mediacodec' => const [
      '-c:v',
      'h264_mediacodec',
      '-ndk_codec',
      '1',
      '-b:v',
      '6M',
      '-pix_fmt',
      'nv12',
      '-g',
      '48',
    ],
    'libopenh264' => const [
      '-c:v',
      'libopenh264',
      '-b:v',
      '8M',
      '-pix_fmt',
      'yuv420p',
      '-g',
      '48',
    ],
    _ => const [
      '-c:v',
      'libx264',
      '-preset',
      'veryfast',
      '-crf',
      '21',
      '-maxrate',
      '10M',
      '-bufsize',
      '16M',
      '-pix_fmt',
      'yuv420p',
      '-g',
      '48',
    ],
  };
}

bool _isHttpUrl(String value) {
  final lower = value.toLowerCase();
  return lower.startsWith('http://') || lower.startsWith('https://');
}
