import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'download_engine.dart';
import 'download_models.dart';
import 'download_poster_cache.dart';
import 'download_poster_cache_io.dart';

DownloadTransferRunner createPlatformDownloadTransferRunner() =>
    HttpDownloadTransferRunner();

/// HTTP streaming downloader supporting `Range` resume, progress throttling,
/// optional certificate SHA-256 pinning (UGREEN), and external subtitle +
/// poster caching.
class HttpDownloadTransferRunner implements DownloadTransferRunner {
  HttpDownloadTransferRunner({DownloadPosterCache? posterCache})
      : _posterCache = posterCache ?? ArtworkDownloadPosterCache();

  final DownloadPosterCache _posterCache;
  @override
  Future<DownloadTransferResult> download({
    required DownloadSource source,
    required String itemDirectory,
    required DownloadCancelToken cancelToken,
    required DownloadProgressCallback onProgress,
    String? trustedCertificateSha256,
  }) async {
    final dir = Directory(itemDirectory);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final sep = Platform.pathSeparator;
    final mediaFileName = 'media.${source.suggestedExtension}';
    final finalFile = File('$itemDirectory$sep$mediaFileName');
    final partFile = File('$itemDirectory$sep$mediaFileName.part');

    final client = _createHttpClient(trustedCertificateSha256);
    cancelToken.addListener(() {
      client.close(force: true);
    });

    try {
      var existingBytes = 0;
      if (source.supportsRange && await partFile.exists()) {
        existingBytes = await partFile.length();
      } else if (await partFile.exists()) {
        await partFile.delete();
      }

      final uri = Uri.parse(source.url);
      final request = await client.getUrl(uri);
      source.headers.forEach((key, value) {
        request.headers.set(key, value);
      });
      if (source.supportsRange && existingBytes > 0) {
        request.headers.set(HttpHeaders.rangeHeader, 'bytes=$existingBytes-');
      }

      final response = await request.close();
      if (cancelToken.isCancelled) throw const DownloadCancelledException();

      var resumeAccepted = false;
      if (response.statusCode == HttpStatus.partialContent) {
        resumeAccepted = true;
      } else if (response.statusCode == HttpStatus.requestedRangeNotSatisfiable &&
          existingBytes > 0) {
        // Already completely downloaded in the `.part` file.
        await partFile.rename(finalFile.path);
        final length = await finalFile.length();
        final subtitles = await _downloadSubtitles(
          client: client,
          source: source,
          itemDirectory: itemDirectory,
          cancelToken: cancelToken,
        );
        final artwork = await _downloadArtwork(
          source: source,
          itemDirectory: itemDirectory,
          cancelToken: cancelToken,
        );
        return DownloadTransferResult(
          mediaFileName: mediaFileName,
          totalBytes: length,
          posterFileName: artwork.posterFileName,
          thumbnailFileName: artwork.thumbnailFileName,
          backdropFileName: artwork.backdropFileName,
          subtitles: subtitles,
        );
      } else if (response.statusCode < 200 || response.statusCode >= 300) {
        throw HttpException(
          'HTTP ${response.statusCode}',
          uri: uri,
        );
      }

      if (!resumeAccepted) {
        existingBytes = 0;
      }
      final contentLength = response.contentLength;
      final totalBytes =
          contentLength > 0 ? existingBytes + contentLength : 0;

      final sink = partFile.openWrite(
        mode: resumeAccepted ? FileMode.append : FileMode.write,
      );
      var bytesDownloaded = existingBytes;
      var windowBytes = 0;
      var lastEmit = DateTime.now();
      onProgress(bytesDownloaded, totalBytes, 0);

      try {
        await for (final chunk in response) {
          if (cancelToken.isCancelled) {
            throw const DownloadCancelledException();
          }
          sink.add(chunk);
          bytesDownloaded += chunk.length;
          windowBytes += chunk.length;
          final now = DateTime.now();
          final elapsedMs = now.difference(lastEmit).inMilliseconds;
          if (elapsedMs >= 250) {
            final speed = windowBytes * 1000.0 / elapsedMs;
            onProgress(bytesDownloaded, totalBytes, speed);
            windowBytes = 0;
            lastEmit = now;
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      if (cancelToken.isCancelled) throw const DownloadCancelledException();
      if (await finalFile.exists()) {
        await finalFile.delete();
      }
      await partFile.rename(finalFile.path);
      final finalBytes = await finalFile.length();
      onProgress(finalBytes, finalBytes, 0);

      final subtitles = await _downloadSubtitles(
        client: client,
        source: source,
        itemDirectory: itemDirectory,
        cancelToken: cancelToken,
      );
      final artwork = await _downloadArtwork(
        source: source,
        itemDirectory: itemDirectory,
        cancelToken: cancelToken,
      );

      return DownloadTransferResult(
        mediaFileName: mediaFileName,
        totalBytes: finalBytes,
        posterFileName: artwork.posterFileName,
        thumbnailFileName: artwork.thumbnailFileName,
        backdropFileName: artwork.backdropFileName,
        subtitles: subtitles,
      );
    } on SocketException {
      if (cancelToken.isCancelled) throw const DownloadCancelledException();
      rethrow;
    } on HttpException {
      if (cancelToken.isCancelled) throw const DownloadCancelledException();
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  Future<List<OfflineSubtitleFile>> _downloadSubtitles({
    required HttpClient client,
    required DownloadSource source,
    required String itemDirectory,
    required DownloadCancelToken cancelToken,
  }) async {
    if (source.subtitles.isEmpty) return const [];
    final sep = Platform.pathSeparator;
    final subDir = Directory('$itemDirectory${sep}subtitles');
    if (!await subDir.exists()) {
      await subDir.create(recursive: true);
    }
    final saved = <OfflineSubtitleFile>[];
    for (var i = 0; i < source.subtitles.length; i++) {
      if (cancelToken.isCancelled) break;
      final sub = source.subtitles[i];
      if (sub.embedded == true || sub.url.isEmpty) continue;
      try {
        final uri = Uri.parse(sub.url);
        final req = await client.getUrl(uri);
        source.headers.forEach((k, v) => req.headers.set(k, v));
        final res = await req.close();
        if (res.statusCode < 200 || res.statusCode >= 300) {
          await res.drain<void>();
          continue;
        }
        final ext = _subtitleExtension(sub.url);
        final lang = (sub.language ?? 'und').replaceAll(
          RegExp(r'[^a-zA-Z0-9_-]'),
          '',
        );
        final fileName = '${sub.index ?? i}_$lang.$ext';
        final outFile = File('${subDir.path}$sep$fileName');
        final sink = outFile.openWrite();
        await res.pipe(sink);
        saved.add(
          OfflineSubtitleFile(
            fileName: fileName,
            index: sub.index,
            title: sub.title,
            language: sub.language,
          ),
        );
      } catch (_) {
        // Non-fatal: keep video playable even if one subtitle track fails.
      }
    }
    return saved;
  }

  Future<
    ({
      String? posterFileName,
      String? thumbnailFileName,
      String? backdropFileName,
    })
  >
  _downloadArtwork({
    required DownloadSource source,
    required String itemDirectory,
    required DownloadCancelToken cancelToken,
  }) async {
    Future<String?> fetch(
      String? url,
      Map<String, String> headers,
      String fileName,
    ) async {
      if (url == null || url.isEmpty || cancelToken.isCancelled) return null;
      return _posterCache.cachePoster(
        url: url,
        headers: headers,
        itemDirectory: itemDirectory,
        fileName: fileName,
        cancelToken: cancelToken,
      );
    }

    final posterFileName = await fetch(
      source.posterUrl,
      source.posterHeaders,
      'poster.jpg',
    );
    final thumbnailFileName = await fetch(
      source.thumbnailUrl,
      source.thumbnailHeaders,
      'thumbnail.jpg',
    );
    final backdropFileName = await fetch(
      source.backdropUrl,
      source.backdropHeaders,
      'backdrop.jpg',
    );
    return (
      posterFileName: posterFileName,
      thumbnailFileName: thumbnailFileName,
      backdropFileName: backdropFileName,
    );
  }

  static HttpClient _createHttpClient(String? trustedSha256) {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    if (trustedSha256 != null && trustedSha256.isNotEmpty) {
      final expected = trustedSha256.replaceAll(':', '').toLowerCase();
      client.badCertificateCallback = (cert, _, _) {
        final actual = sha256.convert(cert.der).toString().toLowerCase();
        return actual == expected;
      };
    }
    return client;
  }

  static String _subtitleExtension(String url) {
    final lower = url.toLowerCase();
    if (lower.contains('.ass')) return 'ass';
    if (lower.contains('.ssa')) return 'ssa';
    if (lower.contains('.vtt')) return 'vtt';
    return 'srt';
  }
}
