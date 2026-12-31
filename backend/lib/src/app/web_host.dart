import 'dart:io';

import 'package:crypto/crypto.dart';

/// Hosts the packaged Flutter application alongside the API and media routes.
/// The asset root is an operator-provided, read-only build output, not a data
/// directory. URL paths only look up pre-indexed regular files.
final class WebHost {
  WebHost._(this._assets);

  final Map<String, _Asset> _assets;

  static const _rootFiles = {
    'index.html',
    'flutter.js',
    'flutter_bootstrap.js',
    'main.dart.js',
    'sakuga_upscaler.js',
    'sakuga_ass_renderer.js',
    'version.json',
    'LICENSE',
    'THIRD_PARTY_NOTICES.md',
  };
  static const _assetDirectories = {'assets', 'canvaskit', 'vendor'};
  static const _requiredFiles = {
    'index.html',
    'flutter_bootstrap.js',
    'main.dart.js',
    'canvaskit/canvaskit.wasm',
  };

  static Future<WebHost> open(String path) async {
    if (path.trim().isEmpty) throw const FormatException('Empty web root');
    final root = Directory(await Directory(path).resolveSymbolicLinks());
    final prefix = root.path.endsWith(Platform.pathSeparator)
        ? root.path
        : '${root.path}${Platform.pathSeparator}';
    final assets = <String, _Asset>{};
    Future<void> index(File file) async {
      final parts = file.path
          .substring(prefix.length)
          .split(Platform.pathSeparator);
      if (parts.any((part) => !_safeSegment(part))) return;
      final name = parts.join('/');
      if (parts.length > 1 && !_isBuildAsset(parts.last)) return;
      final stat = await file.stat();
      if (stat.type != FileSystemEntityType.file) return;
      final digest = await sha256.bind(file.openRead()).single;
      assets[name] = _Asset(file, stat.size, '"$digest"', _contentType(name));
    }

    await for (final entry in root.list(followLinks: false)) {
      final name = entry.path.substring(prefix.length);
      if (entry is File && _rootFiles.contains(name)) {
        await index(entry);
      } else if (entry is Directory && _assetDirectories.contains(name)) {
        await for (final child in entry.list(
          recursive: true,
          followLinks: false,
        )) {
          if (child is File) await index(child);
        }
      }
    }
    if (!_requiredFiles.every((name) => (assets[name]?.length ?? 0) > 0)) {
      throw const FormatException('Incomplete Flutter web build');
    }
    return WebHost._(Map.unmodifiable(assets));
  }

  /// Only the API and media namespaces are handed to the gateway. In
  /// particular no unknown API, asset, or media path can become index.html.
  Future<void> handle(
    HttpRequest request,
    Future<void> Function(HttpRequest) gateway,
  ) async {
    final response = request.response;
    final List<String> parts;
    try {
      parts = request.uri.pathSegments;
    } on FormatException {
      await _empty(request, HttpStatus.notFound);
      return;
    }
    final hasTrailingSlash = parts.isNotEmpty && parts.last.isEmpty;
    final segments = hasTrailingSlash
        ? parts.sublist(0, parts.length - 1)
        : parts;
    if (segments.any((part) => !_safeSegment(part))) {
      await _empty(request, HttpStatus.notFound);
      return;
    }
    if (segments.isNotEmpty) {
      final first = segments.first;
      if ((first == 'api' && segments.length >= 3 && segments[1] == 'v1') ||
          (first == 'media' && segments.length >= 2)) {
        await gateway(request);
        return;
      }
    }
    response.headers.contentType = ContentType.text;
    response.headers.set('Content-Security-Policy', _csp);
    if (request.method != 'GET' && request.method != 'HEAD') {
      response.headers.set(HttpHeaders.allowHeader, 'GET, HEAD');
      await _empty(request, HttpStatus.methodNotAllowed);
      return;
    }
    final name = segments.join('/');
    final file = hasTrailingSlash ? null : _assets[name];
    final asset =
        file ?? (_isAppRoute(segments) ? _assets['index.html'] : null);
    if (asset == null) {
      await _empty(request, HttpStatus.notFound);
      return;
    }
    final headers = response.headers;
    headers.contentType = asset.contentType;
    headers.set(HttpHeaders.etagHeader, asset.etag);
    // Only URL-versioned assets can be cached across a deployment. The main
    // bundle, HTML, and engine assets keep stable names and must revalidate.
    headers.set(
      HttpHeaders.cacheControlHeader,
      file != null && _versionedVendor.hasMatch(name)
          ? 'public, max-age=31536000, immutable'
          : 'public, no-cache',
    );
    final validators = request.headers[HttpHeaders.ifNoneMatchHeader];
    if (validators != null &&
        validators.expand((v) => v.split(',')).any((tag) {
          final value = tag.trim();
          return value == '*' ||
              value == asset.etag ||
              value == 'W/${asset.etag}';
        })) {
      response.statusCode = HttpStatus.notModified;
      await response.close();
      return;
    }
    response.contentLength = asset.length;
    try {
      if (request.method == 'GET')
        await response.addStream(asset.file.openRead());
      await response.close();
    } on IOException {
      // Changes to the deployment or a disconnected browser must not turn
      // file paths or socket errors into a response/log message.
      try {
        response.persistentConnection = false;
        await response.close();
      } catch (_) {}
    }
  }

  static Future<void> _empty(HttpRequest request, int status) async {
    final response = request.response;
    response.statusCode = status;
    response.contentLength = 0;
    response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    if (request.contentLength != 0) response.persistentConnection = false;
    await response.close();
  }

  static bool _safeSegment(String part) =>
      part.isNotEmpty &&
      !part.startsWith('.') &&
      !part.codeUnits.any(
        (unit) => unit < 32 || unit == 127 || unit == 47 || unit == 92,
      );

  static bool _isBuildAsset(String name) =>
      name == 'LICENSE' ||
      name == 'COPYRIGHT' ||
      _assetExtension.hasMatch(name);

  static final _assetExtension = RegExp(
    r'[.](json|bin|frag|glsl|m?js|css|map|symbols|wasm|png|gif|jpe?g|svg|webp|avif|ico|woff2?|ttf|otf|txt|md)$',
    caseSensitive: false,
  );
  static final _versionedVendor = RegExp(
    r'^vendor/(hls[.]js|anime4k-webgpu|jassub)/[0-9]+[.][0-9]+[.][0-9]+/',
  );
  static bool _isAppRoute(List<String> parts) => switch (parts) {
    [] || ['home' || 'library' || 'settings' || 'login' || 'player'] => true,
    ['library', _] => true,
    _ => false,
  };

  static ContentType _contentType(String name) {
    final slash = name.lastIndexOf('/');
    final base = (slash < 0 ? name : name.substring(slash + 1)).toLowerCase();
    if (base == 'license' || base == 'copyright') return ContentType.text;
    final dot = base.lastIndexOf('.');
    final ext = dot < 0 ? '' : base.substring(dot + 1);
    return switch (ext) {
      'html' => ContentType.html,
      'js' || 'mjs' => ContentType('text', 'javascript', charset: 'utf-8'),
      'css' => ContentType('text', 'css', charset: 'utf-8'),
      'json' || 'map' => ContentType.json,
      'wasm' => ContentType('application', 'wasm'),
      'woff' || 'woff2' || 'ttf' || 'otf' => ContentType('font', ext),
      'png' || 'gif' || 'webp' || 'avif' => ContentType('image', ext),
      'jpg' || 'jpeg' => ContentType('image', 'jpeg'),
      'ico' => ContentType('image', 'x-icon'),
      'svg' => ContentType('image', 'svg+xml'),
      'md' || 'txt' => ContentType.text,
      _ => ContentType.binary,
    };
  }

  static const _csp =
      "default-src 'self'; base-uri 'self'; object-src 'none'; "
      "frame-ancestors 'none'; form-action 'self'; script-src 'self' 'wasm-unsafe-eval'; "
      "style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; "
      "media-src 'self' blob:; worker-src 'self' blob:";
}

class _Asset {
  const _Asset(this.file, this.length, this.etag, this.contentType);

  final File file;
  final int length;
  final String etag;
  final ContentType contentType;
}
