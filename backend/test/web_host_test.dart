import 'dart:convert';
import 'dart:io';

import 'package:sakuga_backend/src/app/web_host.dart';
import 'package:test/test.dart';

void main() {
  late Directory work;
  late Directory root;
  late HttpServer server;
  late HttpClient client;
  late List<String> gatewayPaths;

  Future<void> put(String name, String content) async {
    final file = File('${root.path}/$name');
    await file.parent.create(recursive: true);
    await file.writeAsString(content);
  }

  setUp(() async {
    work = await Directory.systemTemp.createTemp('sakuga-web-host-');
    addTearDown(() => work.delete(recursive: true));
    root = await Directory('${work.path}/web').create();
    await put('index.html', '<!doctype html>Flutter shell');
    await put('flutter_bootstrap.js', '// bootstrap');
    await put('main.dart.js', 'console.log("Sakuga");');
    await put('sakuga_upscaler.js', '// upscaler');
    await put('sakuga_ass_renderer.js', '// ass renderer');
    await put('canvaskit/canvaskit.wasm', 'sample wasm');
    await put('vendor/hls.js/1.7.4/hls.min.js', '// hls');
    await put('vendor/anime4k-webgpu/1.0.0/index.js', '// anime4k');
    await put('vendor/jassub/1.8.8/jassub.umd.js', '// jassub');
    await put('vendor/jassub/1.8.8/jassub-worker.js', '// worker');
    await put('vendor/jassub/1.8.8/jassub-worker.wasm', 'wasm');
    await put('vendor/jassub/1.8.8/COPYRIGHT', 'copyright');
    await put('vendor/flutter-fonts/fallback.woff2', 'sample font');
    await put('assets/FontManifest.json', '{}');
    await put('LICENSE', 'license');
    await put('.env', 'hidden-root-file');
    await put('assets/.secret.txt', 'hidden-asset');
    await put('assets/private.sqlite3', 'not a build asset');
    await put('flutter_service_worker.js', 'disabled worker');
    await put('api/v1/staged.js', 'not an API route');
    final outside = await File('${work.path}/private.txt')
        .writeAsString('private');
    if (!Platform.isWindows) {
      await Link('${root.path}/assets/linked.txt').create(outside.path);
      await Link('${root.path}/assets/linked-dir').create(work.path);
    }
    final host = await WebHost.open(root.path);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    client = HttpClient()..findProxy = (_) => 'DIRECT';
    addTearDown(() => client.close(force: true));
    gatewayPaths = [];
    server.listen(
      (request) => host.handle(request, (forwarded) async {
        gatewayPaths.add(forwarded.uri.path);
        final response = forwarded.response;
        response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
        response.write('gateway');
        await response.close();
      }),
    );
  });

  Future<({int status, HttpHeaders headers, String body})> request(
    String path, {
    String method = 'GET',
    String? etag,
  }) async {
    final req = await client.openUrl(
      method,
      Uri.parse('http://127.0.0.1:${server.port}$path'),
    );
    if (etag != null) req.headers.set(HttpHeaders.ifNoneMatchHeader, etag);
    final res = await req.close();
    return (
      status: res.statusCode,
      headers: res.headers,
      body: await utf8.decoder.bind(res).join(),
    );
  }

  test('serves the Flutter shell for real app deep links only', () async {
    for (final path in [
      '/',
      '/home',
      '/library/',
      '/library/one.item',
      '/library/a%20b',
      '/player?item=abc',
      '/settings',
      '/login',
    ]) {
      final res = await request(path);
      expect(res.status, 200, reason: path);
      expect(res.body, '<!doctype html>Flutter shell');
      expect(res.headers.contentType?.mimeType, 'text/html');
      expect(
        res.headers.value(HttpHeaders.cacheControlHeader),
        'public, no-cache',
      );
      expect(
        res.headers.value('content-security-policy'),
        contains("frame-ancestors 'none'"),
      );
    }
    final method = await request('/settings', method: 'POST');
    expect(method.status, 405);
    expect(method.headers.value(HttpHeaders.allowHeader), 'GET, HEAD');
    expect(method.body, isEmpty);
    expect(gatewayPaths, isEmpty);
  });

  test(
    'streams assets with MIME, HEAD, ETag and versioned cache policy',
    () async {
      final get = await request('/main.dart.js');
      expect(get.status, 200);
      expect(get.headers.contentType?.mimeType, 'text/javascript');
      expect(get.headers.contentLength, utf8.encode(get.body).length);
      final tag = get.headers.value(HttpHeaders.etagHeader)!;
      final head = await request('/main.dart.js', method: 'HEAD');
      expect(head.status, 200);
      expect(head.body, isEmpty);
      expect(head.headers.contentLength, get.headers.contentLength);
      expect(head.headers.value(HttpHeaders.etagHeader), tag);
      for (final match in [tag, 'W/$tag', '"other", $tag', '*']) {
        final cached = await request('/main.dart.js', etag: match);
        expect(cached.status, 304);
        expect(cached.body, isEmpty);
        expect(cached.headers.value(HttpHeaders.etagHeader), tag);
      }
      expect((await request('/main.dart.js', etag: '"stale"')).status, 200);
      final wasm = await request('/canvaskit/canvaskit.wasm');
      expect(wasm.headers.contentType?.mimeType, 'application/wasm');
      final font = await request('/vendor/flutter-fonts/fallback.woff2');
      expect(font.headers.contentType?.mimeType, 'font/woff2');
      expect(
        font.headers.value(HttpHeaders.cacheControlHeader),
        'public, no-cache',
      );
      final hls = await request('/vendor/hls.js/1.7.4/hls.min.js');
      expect(
        hls.headers.value(HttpHeaders.cacheControlHeader),
        'public, max-age=31536000, immutable',
      );
      final anime4k = await request('/vendor/anime4k-webgpu/1.0.0/index.js');
      expect(anime4k.status, 200);
      expect(anime4k.headers.contentType?.mimeType, 'text/javascript');
      expect(
        anime4k.headers.value(HttpHeaders.cacheControlHeader),
        'public, max-age=31536000, immutable',
      );
      final upscaler = await request('/sakuga_upscaler.js');
      expect(upscaler.status, 200);
      expect(upscaler.headers.contentType?.mimeType, 'text/javascript');
      expect(
        upscaler.headers.value(HttpHeaders.cacheControlHeader),
        'public, no-cache',
      );
      final assRenderer = await request('/sakuga_ass_renderer.js');
      expect(assRenderer.status, 200);
      expect(assRenderer.headers.contentType?.mimeType, 'text/javascript');
      expect(
        assRenderer.headers.value(HttpHeaders.cacheControlHeader),
        'public, no-cache',
      );
      final jassubJs = await request('/vendor/jassub/1.8.8/jassub.umd.js');
      expect(jassubJs.status, 200);
      expect(jassubJs.headers.contentType?.mimeType, 'text/javascript');
      expect(
        jassubJs.headers.value(HttpHeaders.cacheControlHeader),
        'public, max-age=31536000, immutable',
      );
      final jassubWasm = await request('/vendor/jassub/1.8.8/jassub-worker.wasm');
      expect(jassubWasm.status, 200);
      expect(jassubWasm.headers.contentType?.mimeType, 'application/wasm');
      expect(
        jassubWasm.headers.value(HttpHeaders.cacheControlHeader),
        'public, max-age=31536000, immutable',
      );
      final jassubCopyright = await request('/vendor/jassub/1.8.8/COPYRIGHT');
      expect(jassubCopyright.status, 200);
      expect(jassubCopyright.headers.contentType?.mimeType, 'text/plain');
    },
  );

  test('reserved, hidden, missing and linked paths never serve the shell or private data', () async {
    for (final path in [
      '/unknown',
      '/library/id/extra',
      '/api',
      '/api/v1',
      '/api/other',
      '/media',
      '/assets',
      '/assets/missing.js',
      '/assets/.secret.txt',
      '/assets/private.sqlite3',
      '/.env',
      '/assets/linked.txt',
      '/assets/linked-dir/private.txt',
      '/assets/%252e%252e/private.txt',
      '/assets/a%2Fb.js',
      '/assets/a%5Cb.js',
      '/assets/%FF.js',
      '/flutter_service_worker.js',
      '/main.dart.js/',
    ]) {
      final res = await request(path);
      expect(res.status, 404, reason: path);
      expect(res.body, isEmpty, reason: path);
      expect(
        res.headers.value(HttpHeaders.cacheControlHeader),
        'no-store',
        reason: path,
      );
    }
    expect(gatewayPaths, isEmpty);
  });

  test('delegates API writes and media requests without substituting static responses', () async {
    for (final (path, method) in [
      ('/api/v1/auth/login', 'POST'),
      ('/api/v1/staged.js', 'GET'),
      ('/media/image/opaque', 'GET'),
    ]) {
      final res = await request(path, method: method);
      expect(res.status, 200);
      expect(res.body, 'gateway');
      expect(res.headers.value(HttpHeaders.cacheControlHeader), 'no-store');
    }
    expect(gatewayPaths, [
      '/api/v1/auth/login',
      '/api/v1/staged.js',
      '/media/image/opaque',
    ]);
  });

  test(
    'configured root must contain readable, nonempty release assets',
    () async {
      await expectLater(WebHost.open(''), throwsFormatException);
      await File('${root.path}/canvaskit/canvaskit.wasm').writeAsString('');
      await expectLater(WebHost.open(root.path), throwsFormatException);
    },
  );
}
