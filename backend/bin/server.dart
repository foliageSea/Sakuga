import 'dart:async';
import 'dart:io';

import 'package:sakuga_backend/src/gateway.dart';
import 'package:sakuga_backend/src/security.dart';
import 'package:sakuga_backend/src/web_host.dart';

Future<void> main(List<String> args) async {
  if (args.length == 1 && args.single == '--healthcheck') {
    exitCode = await _healthy() ? 0 : 1;
    return;
  }
  if (args.isNotEmpty) {
    stderr.writeln('Usage: sakuga-gateway [--healthcheck]');
    exitCode = 64;
    return;
  }
  final env = Platform.environment;
  EncryptedStore? store;
  Gateway? gateway;
  HttpServer? server;
  final signals = <StreamSubscription<ProcessSignal>>[];
  try {
    final publicOrigin = env['SAKUGA_PUBLIC_ORIGIN'];
    if (publicOrigin == null) throw const FormatException();
    final port = _port();
    final webRoot = env['SAKUGA_WEB_ROOT'];
    final web = webRoot == null ? null : await WebHost.open(webRoot);
    final host = env['SAKUGA_HOST'] ?? '0.0.0.0';
    final dataDir = env['SAKUGA_DATA_DIR'] ?? '/var/lib/sakuga';
    final configuredOrigins = (env['SAKUGA_ALLOWED_ORIGINS'] ?? '')
        .split(',')
        .map((origin) => origin.trim())
        .where((origin) => origin.isNotEmpty)
        .map(Uri.parse);
    final policy = OutboundPolicy(allowedOrigins: configuredOrigins);
    final passwordFile =
        env['SAKUGA_PASSWORD_FILE'] ?? '/run/secrets/sakuga_password';
    final keyFile = env['SAKUGA_KEY_FILE'] ?? '/run/secrets/sakuga_key';
    if (await FileSystemEntity.identical(passwordFile, keyFile)) {
      throw const FormatException();
    }
    final auth = await SiteAuth.fromPasswordFile(
      passwordFile: passwordFile,
      publicOrigin: Uri.parse(publicOrigin),
    );
    await Directory(dataDir).create(recursive: true);
    store = await EncryptedStore.open(
      databasePath: '$dataDir/sakuga.sqlite3',
      keyFile: keyFile,
    );
    gateway = await Gateway.open(auth: auth, store: store, policy: policy);
    server = await HttpServer.bind(host, port);
    server
      ..serverHeader = null
      ..idleTimeout = const Duration(seconds: 30);
    server.defaultResponseHeaders
      ..set('X-Content-Type-Options', 'nosniff')
      ..set('Referrer-Policy', 'no-referrer');
    final handle = gateway.handle;
    final done = Completer<void>();
    for (final signal in [
      ProcessSignal.sigint,
      if (!Platform.isWindows) ProcessSignal.sigterm,
    ]) {
      signals.add(
        signal.watch().listen((_) {
          if (!done.isCompleted) done.complete();
        }),
      );
    }
    server.listen(
      web == null ? handle : (request) => web.handle(request, handle),
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      onError: (Object _) {
        if (!done.isCompleted) done.complete();
      },
    );
    stdout.writeln('Sakuga gateway listening on port $port.');
    await done.future;
  } catch (_) {
    // Startup errors can contain mounted credential filenames, URLs, or
    // filesystem data. Keep process logs useful without exposing their values.
    stderr.writeln(
      'Could not start Sakuga gateway. Check its bind settings, public origin, allowed origins, web root, data directory and secret files.',
    );
    exitCode = 1;
  } finally {
    for (final subscription in signals) {
      await subscription.cancel();
    }
    try {
      await server?.close(force: true);
      await gateway?.close();
    } finally {
      await store?.close();
    }
  }
}

int _port() {
  final port = int.parse(Platform.environment['SAKUGA_PORT'] ?? '8080');
  if (port < 1 || port > 65535) throw const FormatException();
  return port;
}

Future<bool> _healthy() async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 1)
    ..findProxy = (_) => 'DIRECT';
  try {
    return await (() async {
      final request = await client.getUrl(
        Uri(
          scheme: 'http',
          host: '127.0.0.1',
          port: _port(),
          path: '/api/v1/health',
        ),
      );
      request.followRedirects = false;
      final response = await request.close();
      return response.statusCode == HttpStatus.ok;
    })().timeout(const Duration(seconds: 2));
  } catch (_) {
    return false;
  } finally {
    client.close(force: true);
  }
}
