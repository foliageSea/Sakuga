import 'dart:io';
import 'dart:math';

import '../media_server/playback_models.dart';
import '../media_server/playback_resource.dart';
import 'webdav_auth.dart';

/// Native loopback HTTP proxy for WebDAV video streams and external subtitles.
///
/// Handles HTTP Basic and Digest authentication (including `stale=true` nonce
/// refresh), forwards `Range` / `If-Range` headers for seeking, and strips
/// `Authorization` when following cross-origin 302 redirects (e.g. AList /
/// OpenList direct cloud storage links).
class WebDavPlaybackProxy implements WebDavPlaybackResource {
  WebDavPlaybackProxy._(this._server, this._client, this.url, this.subtitles);

  final HttpServer _server;
  final HttpClient _client;
  @override
  final String url;
  @override
  final List<SubtitleSource> subtitles;
  bool _closed = false;

  static Future<WebDavPlaybackProxy> start({
    required Uri base,
    required Uri upstream,
    required String fileExtension,
    required List<WebDavSubtitleTarget> subtitles,
    required String username,
    required String password,
  }) async {
    final random = Random.secure();
    final token = List.generate(
      24,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final safeExt = RegExp(r'^[a-z0-9]{1,8}$').hasMatch(fileExtension)
        ? fileExtension
        : 'mkv';
    final mediaPath = '/$token/media.$safeExt';
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 12);
    final auth = WebDavAuthManager(username: username, password: password);

    final subtitleMap = <String, Uri>{};
    final proxiedSubtitles = <SubtitleSource>[];
    for (var i = 0; i < subtitles.length; i++) {
      final sub = subtitles[i];
      final subExt = RegExp(r'^[a-z0-9]{1,8}$').hasMatch(sub.extension)
          ? sub.extension
          : 'srt';
      final subPath = '/$token/sub/$i.$subExt';
      subtitleMap[subPath] = sub.uri;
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
        final bool isMedia;
        if (request.uri.path == mediaPath) {
          initialTarget = upstream;
          isMedia = true;
        } else {
          initialTarget = subtitleMap[request.uri.path];
          isMedia = false;
        }
        if (initialTarget == null) {
          response.statusCode = HttpStatus.notFound;
          return;
        }

        await _forwardRequest(
          client: client,
          auth: auth,
          base: base,
          initialTarget: initialTarget,
          request: request,
          response: response,
          forwardRange: isMedia,
        );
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

    return WebDavPlaybackProxy._(
      server,
      client,
      'http://127.0.0.1:${server.port}$mediaPath',
      List.unmodifiable(proxiedSubtitles),
    );
  }

  static Future<void> _forwardRequest({
    required HttpClient client,
    required WebDavAuthManager auth,
    required Uri base,
    required Uri initialTarget,
    required HttpRequest request,
    required HttpResponse response,
    required bool forwardRange,
  }) async {
    var target = initialTarget;
    var retriedAuth = false;
    for (var hop = 0; hop <= 5; hop++) {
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
      if (sameOrigin) {
        final authHeader = auth.authorizationHeader(request.method, target);
        if (authHeader != null) {
          outgoing.headers.set(HttpHeaders.authorizationHeader, authHeader);
        }
      }

      final incoming = await outgoing.close().timeout(
        const Duration(seconds: 20),
        onTimeout: () {
          outgoing.abort();
          throw const HttpException('WebDAV request timed out');
        },
      );

      if (incoming.statusCode == HttpStatus.unauthorized && sameOrigin) {
        final wwwAuth =
            incoming.headers[HttpHeaders.wwwAuthenticateHeader] ??
            const <String>[];
        await incoming.listen((_) {}).cancel();
        final nextAuth = auth.handleUnauthorized(
          request.method,
          target,
          wwwAuth,
          alreadyRetried: retriedAuth,
        );
        if (nextAuth != null) {
          retriedAuth = true;
          continue;
        }
        response.statusCode = HttpStatus.unauthorized;
        return;
      }

      if (incoming.isRedirect) {
        final location = incoming.headers.value(HttpHeaders.locationHeader);
        await incoming.listen((_) {}).cancel();
        if (location == null || location.isEmpty) {
          response.statusCode = HttpStatus.badGateway;
          return;
        }
        target = target.resolve(location);
        continue;
      }

      if (incoming.statusCode >= 200 && incoming.statusCode < 300) {
        auth.markAnonymousSucceeded();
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
        return;
      }
      await response.addStream(incoming);
      return;
    }
    response.statusCode = HttpStatus.badGateway;
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _client.close(force: true);
    await _server.close(force: true);
  }
}
