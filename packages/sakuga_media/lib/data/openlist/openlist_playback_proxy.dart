import 'dart:io';
import 'dart:math';

import '../media_server/playback_models.dart';
import '../media_server/playback_resource.dart';
import '../webdav/webdav_auth.dart';

/// Native loopback HTTP proxy for OpenList / AList video streams and external
/// subtitles.
///
/// Forwards `Range` / `If-Range` headers for seeking, injects cloud-storage
/// custom headers returned by `/api/fs/get` (e.g. `Referer`, `User-Agent`,
/// `Cookie`), strips the OpenList `Authorization` token when following
/// cross-origin 302 redirects, and falls back to [fallbackUpstream] (`/p/...`)
/// when the primary direct URL fails to connect or returns an error status.
class OpenListPlaybackProxy implements WebDavPlaybackResource {
  OpenListPlaybackProxy._(this._server, this._client, this.url, this.subtitles);

  final HttpServer _server;
  final HttpClient _client;
  @override
  final String url;
  @override
  final List<SubtitleSource> subtitles;
  bool _closed = false;

  static Future<OpenListPlaybackProxy> start({
    required Uri base,
    required Uri upstream,
    required Map<String, String> upstreamHeaders,
    Uri? fallbackUpstream,
    required String fileExtension,
    required List<OpenListSubtitleTarget> subtitles,
    required String token,
  }) async {
    final random = Random.secure();
    final sessionToken = List.generate(
      24,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final safeExt = RegExp(r'^[a-z0-9]{1,8}$').hasMatch(fileExtension)
        ? fileExtension
        : 'mkv';
    final mediaPath = '/$sessionToken/media.$safeExt';
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 12);

    final subtitleMap =
        <String, ({Uri uri, Map<String, String> headers, Uri? fallback})>{};
    final proxiedSubtitles = <SubtitleSource>[];
    for (var i = 0; i < subtitles.length; i++) {
      final sub = subtitles[i];
      final subExt = RegExp(r'^[a-z0-9]{1,8}$').hasMatch(sub.extension)
          ? sub.extension
          : 'srt';
      final subPath = '/$sessionToken/sub/$i.$subExt';
      subtitleMap[subPath] = (
        uri: sub.uri,
        headers: sub.headers,
        fallback: sub.fallbackUri,
      );
      proxiedSubtitles.add(
        SubtitleSource(
          url: 'http://127.0.0.1:${server.port}$subPath',
          title: sub.title,
          language: sub.language,
          index: i,
          embedded: false,
          codec: subExt,
        ),
      );
    }

    server.listen((request) async {
      final response = request.response;
      try {
        if (request.method != 'GET' && request.method != 'HEAD') {
          response.statusCode = HttpStatus.methodNotAllowed;
          return;
        }
        final Uri? initialTarget;
        final Map<String, String> targetHeaders;
        final Uri? fallbackTarget;
        final bool isMedia;
        if (request.uri.path == mediaPath) {
          initialTarget = upstream;
          targetHeaders = upstreamHeaders;
          fallbackTarget = fallbackUpstream;
          isMedia = true;
        } else {
          final entry = subtitleMap[request.uri.path];
          initialTarget = entry?.uri;
          targetHeaders = entry?.headers ?? const {};
          fallbackTarget = entry?.fallback;
          isMedia = false;
        }
        if (initialTarget == null) {
          response.statusCode = HttpStatus.notFound;
          return;
        }

        final delivered = await _forwardRequest(
          client: client,
          base: base,
          token: token,
          initialTarget: initialTarget,
          customHeaders: targetHeaders,
          request: request,
          response: response,
          forwardRange: isMedia,
          allowFallback: fallbackTarget != null && fallbackTarget != initialTarget,
        );
        if (!delivered &&
            fallbackTarget != null &&
            fallbackTarget != initialTarget) {
          await _forwardRequest(
            client: client,
            base: base,
            token: token,
            initialTarget: fallbackTarget,
            customHeaders: const {},
            request: request,
            response: response,
            forwardRange: isMedia,
            allowFallback: false,
          );
        }
      } catch (_) {
        try {
          if (response.headers.value(HttpHeaders.contentTypeHeader) == null) {
            response.statusCode = HttpStatus.badGateway;
          }
        } catch (_) {}
      } finally {
        try {
          await response.close();
        } catch (_) {}
      }
    });

    return OpenListPlaybackProxy._(
      server,
      client,
      'http://127.0.0.1:${server.port}$mediaPath',
      List.unmodifiable(proxiedSubtitles),
    );
  }

  /// Returns `true` if a response was written to [response], or `false` if the
  /// caller may retry with [fallbackTarget].
  static Future<bool> _forwardRequest({
    required HttpClient client,
    required Uri base,
    required String token,
    required Uri initialTarget,
    required Map<String, String> customHeaders,
    required HttpRequest request,
    required HttpResponse response,
    required bool forwardRange,
    required bool allowFallback,
  }) async {
    var target = initialTarget;
    for (var hop = 0; hop <= 5; hop++) {
      final HttpClientResponse incoming;
      try {
        final outgoing = await client.openUrl(request.method, target);
        outgoing.followRedirects = false;
        outgoing.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
        if (forwardRange) {
          for (final name in const [
            HttpHeaders.rangeHeader,
            HttpHeaders.ifRangeHeader,
          ]) {
            final value = request.headers[name];
            if (value != null) outgoing.headers.set(name, value);
          }
        }
        final sameOrigin = webDavSameOrigin(base, target);
        if (sameOrigin && token.isNotEmpty) {
          outgoing.headers.set(HttpHeaders.authorizationHeader, token);
        }
        if (!sameOrigin && customHeaders.isNotEmpty) {
          customHeaders.forEach(outgoing.headers.set);
        } else if (sameOrigin && customHeaders.isNotEmpty) {
          customHeaders.forEach((name, value) {
            if (name.toLowerCase() != 'authorization') {
              outgoing.headers.set(name, value);
            }
          });
        }

        incoming = await outgoing.close().timeout(
          const Duration(seconds: 20),
          onTimeout: () {
            outgoing.abort();
            throw const HttpException('OpenList request timed out');
          },
        );
      } catch (_) {
        if (allowFallback) return false;
        rethrow;
      }

      if (incoming.isRedirect) {
        final location = incoming.headers.value(HttpHeaders.locationHeader);
        await incoming.listen((_) {}).cancel();
        if (location == null || location.isEmpty) {
          if (allowFallback) return false;
          response.statusCode = HttpStatus.badGateway;
          return true;
        }
        target = target.resolve(location);
        continue;
      }

      if (allowFallback && incoming.statusCode >= 400) {
        await incoming.listen((_) {}).cancel();
        return false;
      }

      response.statusCode = incoming.statusCode;
      for (final name in const [
        HttpHeaders.contentTypeHeader,
        HttpHeaders.contentLengthHeader,
        HttpHeaders.contentRangeHeader,
        HttpHeaders.acceptRangesHeader,
        HttpHeaders.etagHeader,
        HttpHeaders.lastModifiedHeader,
      ]) {
        final values = incoming.headers[name];
        if (values != null) {
          response.headers.set(name, values);
        }
      }
      if (request.method == 'HEAD') {
        await incoming.listen((_) {}).cancel();
        return true;
      }
      await response.addStream(incoming);
      return true;
    }
    if (allowFallback) return false;
    response.statusCode = HttpStatus.badGateway;
    return true;
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _client.close(force: true);
    await _server.close(force: true);
  }
}
