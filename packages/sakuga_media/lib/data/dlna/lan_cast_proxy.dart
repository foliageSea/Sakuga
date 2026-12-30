import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'dlna_client.dart';
import 'dlna_discovery.dart';
import 'dlna_models.dart';
import 'lan_cast_types.dart';

export 'lan_cast_types.dart';

Future<List<DlnaDevice>> discoverDlnaDevices({
  Duration timeout = const Duration(seconds: 3),
  void Function(DlnaDevice device)? onDeviceFound,
}) =>
    DlnaDiscovery().discover(timeout: timeout, onDeviceFound: onDeviceFound);

DlnaTransportGateway createDlnaTransportGateway() => _IoDlnaTransportGateway();

class _IoDlnaTransportGateway implements DlnaTransportGateway {
  final _client = DlnaClient();

  @override
  Future<void> setAvTransportUri(
    DlnaDevice device,
    Uri mediaUri, {
    DlnaMetadata? metadata,
  }) => _client.setAvTransportUri(device, mediaUri, metadata: metadata);

  @override
  Future<void> play(DlnaDevice device) => _client.play(device);

  @override
  Future<void> pause(DlnaDevice device) => _client.pause(device);

  @override
  Future<void> stop(DlnaDevice device) => _client.stop(device);

  @override
  Future<void> seek(DlnaDevice device, Duration position) =>
      _client.seek(device, position);

  @override
  Future<DlnaPositionInfo> getPositionInfo(DlnaDevice device) =>
      _client.getPositionInfo(device);

  @override
  Future<DlnaTransportState> getTransportInfo(DlnaDevice device) =>
      _client.getTransportInfo(device);

  @override
  Future<int> getVolume(DlnaDevice device) => _client.getVolume(device);

  @override
  Future<void> setVolume(DlnaDevice device, int volume) =>
      _client.setVolume(device, volume);

  @override
  Future<bool> getMute(DlnaDevice device) => _client.getMute(device);

  @override
  Future<void> setMute(DlnaDevice device, bool mute) =>
      _client.setMute(device, mute);

  @override
  void close() => _client.close();
}

/// Determines whether [sourceUrl] can be handed directly to a LAN DLNA
/// renderer or must be relayed through [LanCastProxy].
bool shouldRelayForDlna({
  required Uri sourceUri,
  required Map<String, String> headers,
  String? localFilePath,
}) {
  if (localFilePath != null && localFilePath.isNotEmpty) return true;
  if (headers.isNotEmpty) return true;
  if (sourceUri.scheme != 'http') return true;
  final host = sourceUri.host.toLowerCase();
  if (host.isEmpty ||
      host == '127.0.0.1' ||
      host == 'localhost' ||
      host == '::1' ||
      host == '0.0.0.0') {
    return true;
  }
  return false;
}

/// Resolves a playback source into a LAN-reachable URL for [targetDeviceHost].
///
/// Uses direct NAS URLs when safe (plain HTTP LAN URL with no required
/// headers), otherwise starts an ephemeral [LanCastProxy] bound to the local
/// IPv4 interface sharing the target device's subnet.
Future<LanCastMediaTarget> resolveLanCastTarget({
  required String targetDeviceHost,
  bool forceRelay = false,
  required String sourceUrl,
  required Map<String, String> headers,
  required String filenameHint,
  String? localFilePath,
  String? localHlsDirectoryPath,
  String localHlsPlaylistName = 'index.m3u8',
  String? subtitleUrl,
  String? subtitleLocalPath,
}) async {
  if (localHlsDirectoryPath != null && localHlsDirectoryPath.isNotEmpty) {
    final localIp = await resolveLocalIpv4ForTarget(targetDeviceHost);
    if (localIp == null || localIp.isEmpty) {
      throw const DlnaException('No active LAN IPv4 interface found for relay');
    }
    const hlsMime = 'application/vnd.apple.mpegurl';
    final proxy = await LanCastProxy.start(
      bindAddress: localIp,
      upstreamHeaders: const {},
      filenameHint: localHlsPlaylistName,
      mimeType: hlsMime,
      localHlsDirectory: Directory(localHlsDirectoryPath),
      localHlsPlaylistName: localHlsPlaylistName,
    );
    return LanCastMediaTarget(
      mediaUri: proxy.mediaUri!,
      mimeType: hlsMime,
      routeMode: LanCastRouteMode.relay,
      localHostIp: localIp,
      close: proxy.close,
      lastRequest: () => proxy.lastRequest,
    );
  }

  final sourceUri = Uri.parse(sourceUrl);
  final mimeType = inferDlnaVideoMimeType(
    localFilePath ??
        (sourceUri.path.isNotEmpty ? sourceUri.path : filenameHint),
  );
  final needsMediaRelay =
      forceRelay ||
      shouldRelayForDlna(
        sourceUri: sourceUri,
        headers: headers,
        localFilePath: localFilePath,
      );
  final subUri = subtitleUrl != null && subtitleUrl.isNotEmpty
      ? Uri.tryParse(subtitleUrl)
      : null;
  final needsSubtitleRelay =
      (subtitleLocalPath != null && subtitleLocalPath.isNotEmpty) ||
      (subUri != null &&
          shouldRelayForDlna(sourceUri: subUri, headers: headers));

  if (!needsMediaRelay && !needsSubtitleRelay) {
    return LanCastMediaTarget(
      mediaUri: sourceUri,
      mimeType: mimeType,
      routeMode: LanCastRouteMode.direct,
      subtitleUri: subUri,
    );
  }

  final localIp = await resolveLocalIpv4ForTarget(targetDeviceHost);
  if (localIp == null || localIp.isEmpty) {
    throw const DlnaException('No active LAN IPv4 interface found for relay');
  }

  final proxy = await LanCastProxy.start(
    bindAddress: localIp,
    upstreamMediaUri: needsMediaRelay && localFilePath == null ? sourceUri : null,
    localMediaFile: localFilePath != null ? File(localFilePath) : null,
    upstreamHeaders: headers,
    filenameHint: filenameHint,
    mimeType: mimeType,
    upstreamSubtitleUri:
        needsSubtitleRelay && subtitleLocalPath == null ? subUri : null,
    localSubtitleFile:
        subtitleLocalPath != null ? File(subtitleLocalPath) : null,
  );

  return LanCastMediaTarget(
    mediaUri: needsMediaRelay ? proxy.mediaUri! : sourceUri,
    mimeType: mimeType,
    routeMode:
        needsMediaRelay ? LanCastRouteMode.relay : LanCastRouteMode.direct,
    subtitleUri: needsSubtitleRelay ? proxy.subtitleUri : subUri,
    localHostIp: localIp,
    close: proxy.close,
    lastRequest: () => proxy.lastRequest,
  );
}

/// Ephemeral LAN HTTP relay server for casting protected streams, loopback
/// proxies (WebDAV / OpenList / FnMovie / Ugreen), and local offline files.
class LanCastProxy {
  LanCastProxy._(
    this._server,
    this._client, {
    required this.mediaUri,
    required this.subtitleUri,
  });

  final HttpServer _server;
  final HttpClient _client;
  final Uri? mediaUri;
  final Uri? subtitleUri;
  DateTime? lastRequest;
  bool _closed = false;

  static Future<LanCastProxy> start({
    required String bindAddress,
    required Map<String, String> upstreamHeaders,
    required String filenameHint,
    required String mimeType,
    Uri? upstreamMediaUri,
    File? localMediaFile,
    Directory? localHlsDirectory,
    String localHlsPlaylistName = 'index.m3u8',
    Uri? upstreamSubtitleUri,
    File? localSubtitleFile,
  }) async {
    final random = Random.secure();
    final token = List.generate(
      18,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
    final isLocalHls = localHlsDirectory != null;
    final safeName = isLocalHls
        ? _sanitizeFileName(localHlsPlaylistName, fallbackExt: 'm3u8')
        : _sanitizeFileName(
            localMediaFile?.uri.pathSegments.last ??
                (upstreamMediaUri?.pathSegments.isNotEmpty == true
                    ? upstreamMediaUri!.pathSegments.last
                    : filenameHint),
            fallbackExt: _extensionForMime(mimeType),
          );
    final mediaPath = '/$token/$safeName';
    final tokenPrefix = '/$token/';
    final rootPrefix = '/$token/__root__';
    final isHls =
        upstreamMediaUri != null &&
        (upstreamMediaUri.path.toLowerCase().endsWith('.m3u8') ||
            mimeType == 'application/vnd.apple.mpegurl');
    final subExt = localSubtitleFile != null
        ? inferSubtitleExtension(localSubtitleFile.path)
        : upstreamSubtitleUri != null
        ? inferSubtitleExtension(upstreamSubtitleUri.path)
        : 'srt';
    final subPath = '/$token/subtitle.$subExt';

    final server = await HttpServer.bind(InternetAddress(bindAddress), 0);
    final client = HttpClient()
      ..autoUncompress = false
      ..connectionTimeout = const Duration(seconds: 12);
    final hasMedia =
        isLocalHls || localMediaFile != null || upstreamMediaUri != null;
    final hasSub = localSubtitleFile != null || upstreamSubtitleUri != null;
    final mediaUri = hasMedia
        ? Uri.parse('http://$bindAddress:${server.port}$mediaPath')
        : null;
    final subtitleUri = hasSub
        ? Uri.parse('http://$bindAddress:${server.port}$subPath')
        : null;

    final proxy = LanCastProxy._(
      server,
      client,
      mediaUri: mediaUri,
      subtitleUri: subtitleUri,
    );
    server.listen((request) async {
      final response = request.response;
      try {
        if (request.method != 'GET' && request.method != 'HEAD') {
          response.statusCode = HttpStatus.methodNotAllowed;
          return;
        }
        response.headers.set('transferMode.dlna.org', 'Streaming');
        response.headers.set(
          'contentFeatures.dlna.org',
          'DLNA.ORG_OP=01;DLNA.ORG_CI=0',
        );

        if (isLocalHls && request.uri.path.startsWith(tokenPrefix)) {
          final rel = request.uri.path.substring(tokenPrefix.length);
          if (rel.isEmpty ||
              rel.contains('/') ||
              rel.contains('\\') ||
              rel.contains('..')) {
            response.statusCode = HttpStatus.notFound;
            return;
          }
          final lower = rel.toLowerCase();
          if (!lower.endsWith('.m3u8') && !lower.endsWith('.ts')) {
            response.statusCode = HttpStatus.notFound;
            return;
          }
          final file = File(
            '${localHlsDirectory.path}${Platform.pathSeparator}$rel',
          );
          if (request.method == 'GET' && await file.exists()) {
            proxy.lastRequest = DateTime.now();
          }
          if (lower.endsWith('.m3u8')) {
            response.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');
            await _serveLocalFile(
              file,
              mimeType: 'application/vnd.apple.mpegurl',
              request: request,
              response: response,
            );
          } else {
            await _serveLocalFile(
              file,
              mimeType: 'video/mp2t',
              request: request,
              response: response,
            );
          }
          return;
        }

        if (request.uri.path == mediaPath) {
          if (request.method == 'GET') proxy.lastRequest = DateTime.now();
          if (subtitleUri != null) {
            response.headers.set('CaptionInfo.sec', subtitleUri.toString());
          }
          if (localMediaFile != null) {
            await _serveLocalFile(
              localMediaFile,
              mimeType: mimeType,
              request: request,
              response: response,
            );
          } else if (upstreamMediaUri != null) {
            await _proxyUpstream(
              client: client,
              target: upstreamMediaUri,
              headers: upstreamHeaders,
              fallbackContentType: mimeType,
              request: request,
              response: response,
              hlsOrigin: isHls ? upstreamMediaUri.origin : null,
              hlsRootPrefix: isHls ? rootPrefix : null,
            );
          } else {
            response.statusCode = HttpStatus.notFound;
          }
          return;
        }

        if (isHls &&
            request.uri.path != subPath &&
            request.uri.path.startsWith(tokenPrefix)) {
          final Uri hlsTarget;
          if (request.uri.path.startsWith('$rootPrefix/')) {
            final origPath = request.uri.path.substring(rootPrefix.length);
            hlsTarget = upstreamMediaUri.replace(
              path: origPath,
              query: request.uri.hasQuery ? request.uri.query : null,
            );
          } else {
            final relPath = request.uri.path.substring(tokenPrefix.length);
            final resolved = upstreamMediaUri.resolve(relPath);
            hlsTarget = resolved.replace(
              query: request.uri.hasQuery ? request.uri.query : null,
            );
          }
          final segMime = hlsTarget.path.toLowerCase().endsWith('.m3u8')
              ? 'application/vnd.apple.mpegurl'
              : 'video/mp2t';
          await _proxyUpstream(
            client: client,
            target: hlsTarget,
            headers: upstreamHeaders,
            fallbackContentType: segMime,
            request: request,
            response: response,
            hlsOrigin: upstreamMediaUri.origin,
            hlsRootPrefix: rootPrefix,
          );
          return;
        }

        if (request.uri.path == subPath) {
          final subMime = inferDlnaSubtitleMimeType(subExt);
          if (localSubtitleFile != null) {
            await _serveLocalFile(
              localSubtitleFile,
              mimeType: subMime,
              request: request,
              response: response,
            );
          } else if (upstreamSubtitleUri != null) {
            await _proxyUpstream(
              client: client,
              target: upstreamSubtitleUri,
              headers: upstreamHeaders,
              fallbackContentType: subMime,
              request: request,
              response: response,
            );
          } else {
            response.statusCode = HttpStatus.notFound;
          }
          return;
        }

        response.statusCode = HttpStatus.notFound;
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

    return proxy;
  }

  static Future<void> _serveLocalFile(
    File file, {
    required String mimeType,
    required HttpRequest request,
    required HttpResponse response,
  }) async {
    if (!await file.exists()) {
      response.statusCode = HttpStatus.notFound;
      return;
    }
    final total = await file.length();
    response.headers.set(HttpHeaders.contentTypeHeader, mimeType);
    response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');

    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
    int start = 0;
    int end = total - 1;
    var partial = false;
    if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
      final spec = rangeHeader.substring('bytes='.length).split(',').first.trim();
      final parts = spec.split('-');
      if (parts.length == 2) {
        final parsedStart = int.tryParse(parts[0].trim());
        final parsedEnd = int.tryParse(parts[1].trim());
        if (parsedStart != null) {
          start = parsedStart;
          if (parsedEnd != null) end = parsedEnd;
          partial = true;
        } else if (parsedEnd != null && parsedEnd > 0) {
          start = (total - parsedEnd).clamp(0, total);
          partial = true;
        }
      }
    }

    if (total == 0) {
      response.statusCode = HttpStatus.ok;
      response.headers.set(HttpHeaders.contentLengthHeader, '0');
      return;
    }

    if (start < 0 || start >= total || end < start) {
      response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$total');
      return;
    }
    if (end >= total) end = total - 1;
    final length = end - start + 1;

    if (partial) {
      response.statusCode = HttpStatus.partialContent;
      response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/$total',
      );
    } else {
      response.statusCode = HttpStatus.ok;
    }
    response.headers.set(HttpHeaders.contentLengthHeader, '$length');

    if (request.method == 'HEAD') return;
    await response.addStream(file.openRead(start, end + 1));
  }

  static Future<void> _proxyUpstream({
    required HttpClient client,
    required Uri target,
    required Map<String, String> headers,
    required String fallbackContentType,
    required HttpRequest request,
    required HttpResponse response,
    String? hlsOrigin,
    String? hlsRootPrefix,
  }) async {
    var current = target;
    for (var hop = 0; hop <= 5; hop++) {
      final outgoing = await client.openUrl(request.method, current);
      outgoing.followRedirects = false;
      outgoing.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      if (hop == 0 ||
          (current.scheme == target.scheme &&
              current.host == target.host &&
              current.port == target.port)) {
        headers.forEach((key, value) {
          outgoing.headers.set(key, value);
        });
      }
      for (final name in const [
        HttpHeaders.rangeHeader,
        HttpHeaders.ifRangeHeader,
      ]) {
        final value = request.headers[name];
        if (value != null) outgoing.headers.set(name, value);
      }

      final incoming = await outgoing.close().timeout(
        const Duration(seconds: 20),
        onTimeout: () {
          outgoing.abort();
          throw const HttpException('LAN cast proxy upstream timed out');
        },
      );

      if (incoming.isRedirect) {
        final location = incoming.headers.value(HttpHeaders.locationHeader);
        await incoming.listen((_) {}).cancel();
        if (location == null || location.isEmpty) {
          response.statusCode = HttpStatus.badGateway;
          return;
        }
        current = current.resolve(location);
        continue;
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
      if (response.headers.value(HttpHeaders.contentTypeHeader) == null) {
        response.headers.set(HttpHeaders.contentTypeHeader, fallbackContentType);
      }
      if (response.headers.value(HttpHeaders.acceptRangesHeader) == null) {
        response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      }
      if (request.method == 'HEAD') {
        await incoming.listen((_) {}).cancel();
        return;
      }
      final respContentType =
          response.headers.value(HttpHeaders.contentTypeHeader)?.toLowerCase() ??
          '';
      final isPlaylist =
          hlsOrigin != null &&
          hlsRootPrefix != null &&
          (current.path.toLowerCase().endsWith('.m3u8') ||
              respContentType.contains('mpegurl'));
      if (isPlaylist && incoming.statusCode >= 200 && incoming.statusCode < 300) {
        final rawBody = await utf8.decodeStream(incoming);
        final rewritten = rewriteHlsPlaylist(
          rawBody,
          upstreamOrigin: hlsOrigin,
          rootPrefix: hlsRootPrefix,
        );
        final bytes = utf8.encode(rewritten);
        response.headers.set(HttpHeaders.contentLengthHeader, '${bytes.length}');
        response.add(bytes);
        return;
      }
      await response.addStream(incoming);
      return;
    }
    response.statusCode = HttpStatus.badGateway;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _client.close(force: true);
    await _server.close(force: true);
  }
}

String _sanitizeFileName(String raw, {required String fallbackExt}) {
  final trimmed = raw.trim();
  final clean = trimmed.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
  if (clean.isEmpty || clean == '.' || clean == '..') {
    return 'media.$fallbackExt';
  }
  if (!clean.contains('.')) {
    return '$clean.$fallbackExt';
  }
  return clean;
}

String _extensionForMime(String mimeType) => switch (mimeType) {
  'video/x-matroska' => 'mkv',
  'video/webm' => 'webm',
  'video/mp2t' => 'ts',
  'video/quicktime' => 'mov',
  'video/x-msvideo' => 'avi',
  'application/vnd.apple.mpegurl' => 'm3u8',
  _ => 'mp4',
};

/// Rewrites root-relative (`/videos/...`) and same-origin absolute URLs in an
/// HLS `.m3u8` playlist so every subsequent playlist and segment request stays
/// routed through [LanCastProxy].
String rewriteHlsPlaylist(
  String playlist, {
  required String upstreamOrigin,
  required String rootPrefix,
}) {
  final lines = playlist.split('\n');
  final out = <String>[];
  for (final rawLine in lines) {
    final hasCr = rawLine.endsWith('\r');
    final line = hasCr ? rawLine.substring(0, rawLine.length - 1) : rawLine;
    final trimmed = line.trim();
    var rewritten = line;
    if (trimmed.isNotEmpty && !trimmed.startsWith('#')) {
      if (trimmed.startsWith('/')) {
        rewritten = '$rootPrefix$trimmed';
      } else if (trimmed.startsWith('http://') ||
          trimmed.startsWith('https://')) {
        final parsed = Uri.tryParse(trimmed);
        if (parsed != null && parsed.origin == upstreamOrigin) {
          final suffix = parsed.hasQuery
              ? '${parsed.path}?${parsed.query}'
              : parsed.path;
          rewritten = '$rootPrefix$suffix';
        }
      }
    }
    out.add(hasCr ? '$rewritten\r' : rewritten);
  }
  return out.join('\n');
}
