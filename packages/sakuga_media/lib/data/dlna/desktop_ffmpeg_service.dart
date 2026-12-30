import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../media_server/playback_models.dart';
import 'desktop_ffmpeg_models.dart';

export 'desktop_ffmpeg_models.dart';

bool get isDesktopFfmpegSupported =>
    Platform.isWindows || Platform.isMacOS || Platform.isLinux;

bool get isLocalFfmpegSupported =>
    isDesktopFfmpegSupported || Platform.isAndroid;

String _cachedKey = '';
DesktopFfmpegCapabilities? _cachedCapabilities;
bool _hasCachedLookup = false;

/// Detects local `ffmpeg` and `ffprobe` binaries (including bundled
/// `libffmpeg.so` / `libffprobe.so` on Android) and queries available H.264
/// encoders and subtitle filters.
Future<DesktopFfmpegCapabilities?> detectDesktopFfmpeg({
  String customFfmpegPath = '',
  String? androidNativeLibDir,
  bool forceRefresh = false,
}) async {
  if (!isLocalFfmpegSupported) return null;
  final normalizedCustom = Platform.isAndroid
      ? (androidNativeLibDir?.trim() ?? '')
      : customFfmpegPath.trim();
  if (!forceRefresh && _hasCachedLookup && _cachedKey == normalizedCustom) {
    return _cachedCapabilities;
  }

  final String? ffmpegPath;
  final String? ffprobePath;
  if (Platform.isAndroid) {
    if (normalizedCustom.isEmpty) {
      return null;
    }
    final bundledFfmpeg = File('$normalizedCustom/libffmpeg.so');
    if (!await bundledFfmpeg.exists()) {
      _cachedKey = normalizedCustom;
      _cachedCapabilities = null;
      _hasCachedLookup = true;
      return null;
    }
    ffmpegPath = bundledFfmpeg.path;
    final bundledFfprobe = File('$normalizedCustom/libffprobe.so');
    ffprobePath = await bundledFfprobe.exists() ? bundledFfprobe.path : null;
  } else {
    ffmpegPath = await _locateExecutable(
      binaryBaseName: 'ffmpeg',
      customPath: normalizedCustom,
    );
    if (ffmpegPath == null) {
      _cachedKey = normalizedCustom;
      _cachedCapabilities = null;
      _hasCachedLookup = true;
      return null;
    }
    ffprobePath = await _locateSiblingOrPath(
      ffmpegPath: ffmpegPath,
      binaryBaseName: 'ffprobe',
    );
  }

  final results = await Future.wait([
    _runQuiet(ffmpegPath, const ['-version']),
    _runQuiet(ffmpegPath, const ['-hide_banner', '-encoders']),
    _runQuiet(ffmpegPath, const ['-hide_banner', '-filters']),
  ]);

  final versionText = results[0];
  String? version;
  if (versionText != null && versionText.isNotEmpty) {
    final firstLine = versionText.split(RegExp(r'\r?\n')).first.trim();
    final match = RegExp(r'ffmpeg version\s+(\S+)').firstMatch(firstLine);
    version = match?.group(1) ?? firstLine;
  }

  final encoders = parseFfmpegEncoders(results[1] ?? '');
  final filters = parseFfmpegFilters(results[2] ?? '');
  final preferredEncoder = selectPreferredH264Encoder(
    encoders,
    operatingSystem: Platform.operatingSystem,
  );

  final caps = DesktopFfmpegCapabilities(
    ffmpegPath: ffmpegPath,
    ffprobePath: ffprobePath,
    version: version,
    preferredVideoEncoder: preferredEncoder,
    availableEncoders: encoders
        .where((e) => e.contains('264'))
        .toList(growable: false)
      ..sort(),
    hasSubtitlesFilter:
        filters.contains('subtitles') || filters.contains('ass'),
    hasOverlayFilter: filters.contains('overlay'),
  );

  _cachedKey = normalizedCustom;
  _cachedCapabilities = caps;
  _hasCachedLookup = true;
  return caps;
}

/// Probes embedded audio/subtitle tracks and duration via `ffprobe`.
Future<DesktopMediaProbeResult?> probeDesktopMedia({
  required String ffprobePath,
  required String inputUrlOrPath,
  Map<String, String> headers = const {},
  Duration timeout = const Duration(seconds: 8),
}) async {
  if (!isLocalFfmpegSupported || ffprobePath.isEmpty) return null;
  final args = <String>[
    '-v',
    'quiet',
    '-print_format',
    'json',
    '-show_format',
    '-show_streams',
  ];
  final lower = inputUrlOrPath.toLowerCase();
  if (headers.isNotEmpty &&
      (lower.startsWith('http://') || lower.startsWith('https://'))) {
    final headerText = headers.entries
        .map((e) => '${e.key}: ${e.value}\r\n')
        .join();
    args.addAll(['-headers', headerText]);
  }
  args.add(inputUrlOrPath);

  Process? proc;
  try {
    proc = await Process.start(ffprobePath, args);
    final stdoutFuture = utf8.decodeStream(proc.stdout);
    final stderrFuture = proc.stderr.drain<void>();
    final exitCode = await proc.exitCode.timeout(timeout);
    await stderrFuture;
    final out = await stdoutFuture;
    if (exitCode != 0 || out.trim().isEmpty) return null;
    return parseFfprobeJson(out);
  } catch (_) {
    try {
      proc?.kill(ProcessSignal.sigkill);
    } catch (_) {}
    return null;
  }
}

/// Starts a local FFmpeg HLS transcode or remux session and waits until the
/// first segment is ready on disk.
Future<DesktopTranscodeSession> startDesktopCastTranscode({
  required DesktopFfmpegCapabilities capabilities,
  required String inputUrlOrPath,
  Map<String, String> headers = const {},
  int? audioStreamIndex,
  SubtitleSource? subtitle,
  int? subtitleOrdinal,
  String? externalSubtitleLocalPath,
  String? fontsDirOverride,
  bool forceVideo = false,
  bool lowBitrate = false,
  Duration startPosition = Duration.zero,
}) async {
  if (!isLocalFfmpegSupported) {
    throw UnsupportedError('Local FFmpeg transcoding is not supported here.');
  }

  final mode = forceVideo && subtitle == null
      ? DesktopTranscodeMode.compatible
      : _resolveTranscodeMode(subtitle);
  final fontsDir = mode == DesktopTranscodeMode.burnTextSubtitle
      ? await _resolveFontsDir(fontsDirOverride)
      : null;

  final encodersToTry = <String>[
    if (mode == DesktopTranscodeMode.remux)
      'copy'
    else ...[
      capabilities.preferredVideoEncoder,
      if (capabilities.preferredVideoEncoder != 'libx264' &&
          capabilities.availableEncoders.contains('libx264'))
        'libx264',
      if (capabilities.preferredVideoEncoder != 'libopenh264' &&
          capabilities.availableEncoders.contains('libopenh264'))
        'libopenh264',
    ],
  ];

  Object? lastError;
  for (final encoder in encodersToTry) {
    final tempDir = await Directory.systemTemp.createTemp('sakuga_cast_hls_');
    String? preparedExternalSubPath = externalSubtitleLocalPath;
    try {
      if (mode == DesktopTranscodeMode.burnTextSubtitle &&
          (preparedExternalSubPath == null ||
              preparedExternalSubPath.isEmpty) &&
          subtitle != null &&
          subtitle.url.isNotEmpty) {
        preparedExternalSubPath = await _downloadExternalSubtitle(
          subtitleUrl: subtitle.url,
          headers: headers,
          targetDir: tempDir,
        );
      }

      const playlistName = 'index.m3u8';
      final playlistPath = '${tempDir.path}${Platform.pathSeparator}$playlistName';
      final segmentPattern =
          '${tempDir.path}${Platform.pathSeparator}seg_%05d.ts';

      final args = buildDesktopTranscodeArgs(
        inputUrlOrPath: inputUrlOrPath,
        outputPlaylistPath: playlistPath,
        segmentPatternPath: segmentPattern,
        mode: mode,
        videoEncoder: encoder,
        lowBitrate: lowBitrate,
        headers: headers,
        audioStreamIndex: audioStreamIndex,
        externalSubtitlePath: preparedExternalSubPath,
        embeddedSubtitleStreamIndex: subtitle?.index,
        embeddedSubtitleOrdinal: subtitleOrdinal,
        fontsDir: fontsDir,
        startPosition: startPosition,
      );

      args.insertAll(0, const ['-nostats', '-progress', 'pipe:1']);
      final process = await Process.start(capabilities.ffmpegPath, args);
      final stats = CastTranscodeStats();
      // Drain stdout/stderr so buffers never block ffmpeg.
      final stderrLines = <String>[];
      final stdoutSub = process.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen(stats.progress);
      final stderrSub = process.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen((line) {
            if (stderrLines.length < 24) stderrLines.add(line);
          });

      var exited = false;
      int? exitCode;
      unawaited(
        process.exitCode.then((code) {
          exited = true;
          exitCode = code;
        }),
      );

      final ready = await _waitForFirstHlsSegment(
        playlistFile: File(playlistPath),
        hasExited: () => exited,
        timeout: const Duration(seconds: 12),
      );

      if (!ready) {
        try {
          process.kill(ProcessSignal.sigkill);
        } catch (_) {}
        await stdoutSub.cancel();
        await stderrSub.cancel();
        try {
          await tempDir.delete(recursive: true);
        } catch (_) {}
        final detail = stderrLines.isEmpty ? '' : ' (${stderrLines.last})';
        lastError = ProcessException(
          capabilities.ffmpegPath,
          args,
          'FFmpeg ($encoder) failed to produce HLS segment (exit=$exitCode)$detail',
        );
        continue;
      }

      // Probe one locally generated segment, never reopen the remote source.
      final probe = capabilities.ffprobePath;
      if (probe != null && probe.isNotEmpty) {
        final segment = File(
          '${tempDir.path}${Platform.pathSeparator}seg_00000.ts',
        );
        unawaited(
          probeDesktopMedia(
            ffprobePath: probe,
            inputUrlOrPath: segment.path,
            timeout: const Duration(seconds: 3),
          ).then((result) {
            stats.output = result?.facts;
          }),
        );
      }
      var closed = false;
      var sampling = false;
      Future<void> sample() async {
        if (closed || sampling) return;
        sampling = true;
        try {
          final rate = await measureCastBitrate(File(playlistPath));
          if (!closed && rate != null) stats.bitrate = rate;
        } on FileSystemException {
          // The playlist may be replaced or removed while the sample is read.
        } finally {
          sampling = false;
        }
      }

      unawaited(sample());
      final timer = Timer.periodic(const Duration(seconds: 2), (timer) {
        if (exited) timer.cancel();
        unawaited(sample());
      });
      Future<void> closeSession() async {
        if (closed) return;
        closed = true;
        timer.cancel();
        try {
          process.kill(ProcessSignal.sigterm);
        } catch (_) {}
        try {
          await process.exitCode.timeout(const Duration(seconds: 2));
        } catch (_) {
          try {
            process.kill(ProcessSignal.sigkill);
          } catch (_) {}
        }
        await stdoutSub.cancel();
        await stderrSub.cancel();
        try {
          if (await tempDir.exists()) {
            await tempDir.delete(recursive: true);
          }
        } catch (_) {}
      }

      return DesktopTranscodeSession(
        stats: stats,
        hlsDirectoryPath: tempDir.path,
        playlistFileName: playlistName,
        mode: mode,
        videoEncoder: encoder,
        startOffset: startPosition,
        close: closeSession,
      );
    } catch (error) {
      lastError = error;
      try {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      } catch (_) {}
    }
  }

  throw lastError ?? StateError('FFmpeg transcoding failed');
}

DesktopTranscodeMode _resolveTranscodeMode(SubtitleSource? subtitle) {
  if (subtitle == null) return DesktopTranscodeMode.remux;
  if (isBitmapSubtitleCodec(subtitle.codec)) {
    return DesktopTranscodeMode.burnBitmapSubtitle;
  }
  return DesktopTranscodeMode.burnTextSubtitle;
}

Future<bool> _waitForFirstHlsSegment({
  required File playlistFile,
  required bool Function() hasExited,
  required Duration timeout,
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (await playlistFile.exists()) {
      try {
        final content = await playlistFile.readAsString();
        if (content.contains('.ts')) {
          return true;
        }
      } catch (_) {}
    }
    if (hasExited()) {
      // Short clips can finish completely before the next poll; re-check once.
      if (await playlistFile.exists()) {
        try {
          if ((await playlistFile.readAsString()).contains('.ts')) {
            return true;
          }
        } catch (_) {}
      }
      return false;
    }
    await Future<void>.delayed(const Duration(milliseconds: 150));
  }
  return false;
}

Future<String> _downloadExternalSubtitle({
  required String subtitleUrl,
  required Map<String, String> headers,
  required Directory targetDir,
}) async {
  final uri = Uri.parse(subtitleUrl);
  if (uri.scheme == 'file') {
    return uri.toFilePath();
  }
  final ext = uri.path.toLowerCase().endsWith('.ssa')
      ? 'ssa'
      : uri.path.toLowerCase().endsWith('.ass')
      ? 'ass'
      : uri.path.toLowerCase().endsWith('.vtt')
      ? 'vtt'
      : 'srt';
  final dest = File('${targetDir.path}${Platform.pathSeparator}external.$ext');
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final req = await client.getUrl(uri);
    headers.forEach((k, v) => req.headers.set(k, v));
    final resp = await req.close().timeout(const Duration(seconds: 15));
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw HttpException(
        'Failed to download external subtitle (${resp.statusCode})',
        uri: uri,
      );
    }
    final sink = dest.openWrite();
    await resp.pipe(sink);
    return dest.path;
  } finally {
    client.close(force: true);
  }
}

Future<String?> _resolveFontsDir(String? override) async {
  if (override != null &&
      override.trim().isNotEmpty &&
      await Directory(override.trim()).exists()) {
    return override.trim();
  }
  const bundledGatewayFontsDir = '/opt/sakuga/web/assets/assets';
  if (await File('$bundledGatewayFontsDir/MiSans-Regular.ttf').exists()) {
    return bundledGatewayFontsDir;
  }
  return null;
}

Future<String?> _locateExecutable({
  required String binaryBaseName,
  required String customPath,
}) async {
  final ext = Platform.isWindows ? '.exe' : '';
  final fileName = '$binaryBaseName$ext';

  if (customPath.isNotEmpty) {
    final customFile = File(customPath);
    if (await customFile.exists()) return customFile.path;
    final customDirCandidate = File(
      '$customPath${Platform.pathSeparator}$fileName',
    );
    if (await customDirCandidate.exists()) return customDirCandidate.path;
  }

  // Check executable sibling directories.
  try {
    final exeDir = File(Platform.resolvedExecutable).parent.path;
    for (final candidate in [
      '$exeDir${Platform.pathSeparator}$fileName',
      '$exeDir${Platform.pathSeparator}ffmpeg${Platform.pathSeparator}$fileName',
      '$exeDir${Platform.pathSeparator}bin${Platform.pathSeparator}$fileName',
    ]) {
      if (await File(candidate).exists()) return candidate;
    }
  } catch (_) {}

  // Check common Unix package-manager paths (macOS GUI apps often lack Homebrew in PATH).
  if (Platform.isMacOS || Platform.isLinux) {
    for (final dir in const [
      '/opt/homebrew/bin',
      '/usr/local/bin',
      '/usr/bin',
    ]) {
      final candidate = '$dir/$fileName';
      if (await File(candidate).exists()) return candidate;
    }
  }

  // Check system PATH via `where` / `which`.
  final lookupCmd = Platform.isWindows ? 'where' : 'which';
  final output = await _runQuiet(lookupCmd, [binaryBaseName]);
  if (output != null) {
    for (final rawLine in output.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isNotEmpty && await File(line).exists()) {
        return line;
      }
    }
  }

  return null;
}

Future<String?> _locateSiblingOrPath({
  required String ffmpegPath,
  required String binaryBaseName,
}) async {
  final ext = Platform.isWindows ? '.exe' : '';
  final sibling = File(
    '${File(ffmpegPath).parent.path}${Platform.pathSeparator}$binaryBaseName$ext',
  );
  if (await sibling.exists()) return sibling.path;
  return _locateExecutable(binaryBaseName: binaryBaseName, customPath: '');
}

Future<String?> _runQuiet(
  String executable,
  List<String> args, {
  Duration timeout = const Duration(seconds: 5),
}) async {
  try {
    final result = await Process.run(executable, args).timeout(timeout);
    if (result.exitCode != 0) return null;
    return result.stdout?.toString();
  } catch (_) {
    return null;
  }
}

/// Average muxed bitrate of the last three completed local HLS segments.
Future<int?> measureCastBitrate(File playlist) async {
  final lines = await playlist.readAsLines();
  var count = 0, bytes = 0;
  var seconds = 0.0;
  for (var i = lines.length - 1; i > 0 && count < 3; i--) {
    final name = lines[i].trim();
    if (!RegExp(r'^seg_[0-9]+[.]ts$').hasMatch(name)) continue;
    final tag = lines[i - 1];
    if (!tag.startsWith('#EXTINF:')) continue;
    final duration = double.tryParse(tag.substring(8).split(',').first);
    if (duration == null || !duration.isFinite || duration <= 0) continue;
    final length = await File.fromUri(playlist.uri.resolve(name)).length();
    if (length <= 0) continue;
    bytes += length;
    seconds += duration;
    count++;
  }
  return seconds > 0 ? (bytes * 8 / seconds).round() : null;
}
