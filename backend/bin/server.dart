import 'dart:async';
import 'dart:io';

import 'package:logging/logging.dart';
import 'package:sakuga_backend/src/app/discovery_responder.dart';
import 'package:sakuga_backend/src/app/gateway.dart';
import 'package:sakuga_backend/src/app/web_host.dart';
import 'package:sakuga_backend/src/core/logging.dart';
import 'package:sakuga_backend/src/core/security/security.dart';
import 'package:sakuga_media/data/metadata/metadata_proxy.dart';
import 'package:sakuga_media/data/sync/gateway_discovery_models.dart';

final _log = Logger('sakuga.backend.Server');

enum _StartupStage {
  configuration,
  webRoot,
  authentication,
  storage,
  gateway,
  bind,
}

enum _StopReason { signal, listenerClosed, listenerError }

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
  final logs = initializeBackendLogging(level: env['SAKUGA_LOG_LEVEL']);
  var stage = _StartupStage.configuration;
  EncryptedStore? store;
  Gateway? gateway;
  HttpServer? server;
  GatewayDiscoveryResponder? discovery;
  final signals = <StreamSubscription<ProcessSignal>>[];
  try {
    final publicOrigin = env['SAKUGA_PUBLIC_ORIGIN'];
    if (publicOrigin == null) throw const FormatException();
    final origin = publicOrigin == '*' ? null : Uri.parse(publicOrigin);
    final port = _port();
    final discoveryEnabled = _discoveryEnabled(env);
    final discoveryPort = _discoveryPort(env);
    final gatewayName = env['SAKUGA_GATEWAY_NAME'];
    final webRoot = env['SAKUGA_WEB_ROOT'];
    final host = env['SAKUGA_HOST'] ?? '0.0.0.0';
    final dataDir = env['SAKUGA_DATA_DIR'] ?? '/var/lib/sakuga';
    final originsSetting = (env['SAKUGA_ALLOWED_ORIGINS'] ?? '').trim();
    final configuredOrigins = originsSetting
        .split(',')
        .map((origin) => origin.trim())
        .where((origin) => origin.isNotEmpty)
        .map(Uri.parse);
    final localMediaRoots = (env['SAKUGA_MEDIA_ROOTS'] ?? '')
        .split(',')
        .map((root) => root.trim())
        .where((root) => root.isNotEmpty)
        .toList();
    if (localMediaRoots.isNotEmpty) {
      _log.info('local_media_roots_enabled count=${localMediaRoots.length}');
    }
    final metadataProxyRaw = (env['SAKUGA_METADATA_PROXY'] ?? '').trim();
    final metadataProxyUrl = metadataProxyRaw.isEmpty
        ? ''
        : parseMetadataProxyUrl(metadataProxyRaw)!.normalizedUrl;
    if (metadataProxyUrl.isNotEmpty) {
      _log.info('metadata_proxy_configured');
    }
    final allowLoopbackUpstream = _boolEnv(
      env,
      'SAKUGA_ALLOW_LOOPBACK_UPSTREAM',
      defaultValue: false,
    );
    final allowDevLoopback =
        (env['SAKUGA_DEV_ALLOW_LOOPBACK'] == '1' ||
            env['SAKUGA_DEV_ALLOW_LOOPBACK'] == 'true') &&
        (host == '127.0.0.1' || host == '::1' || host == 'localhost');
    final allowLoopback = allowLoopbackUpstream || allowDevLoopback;
    if (allowLoopbackUpstream) {
      _log.warning(
        'Loopback upstream access enabled (SAKUGA_ALLOW_LOOPBACK_UPSTREAM).',
      );
    } else if (allowDevLoopback) {
      _log.warning('Loopback upstream access enabled (dev mode).');
    }
    final policy = OutboundPolicy(
      allowedOrigins: configuredOrigins,
      allowWebAuthorization: originsSetting.isEmpty,
      allowLoopbackForTesting: allowLoopback,
    );
    stage = _StartupStage.webRoot;
    final web = webRoot == null ? null : await WebHost.open(webRoot);
    stage = _StartupStage.authentication;
    final password = env['SAKUGA_PASSWORD'];
    final passwordFile = env['SAKUGA_PASSWORD_FILE'];
    final keyFile = env['SAKUGA_KEY_FILE'] ?? '/run/secrets/sakuga_key';
    final SiteAuth auth;
    if (password != null) {
      if (passwordFile != null) throw const FormatException();
      auth = SiteAuth.fromPassword(password: password, publicOrigin: origin);
    } else {
      final file = passwordFile ?? '/run/secrets/sakuga_password';
      if (await FileSystemEntity.identical(file, keyFile)) {
        throw const FormatException();
      }
      auth = await SiteAuth.fromPasswordFile(
        passwordFile: file,
        publicOrigin: origin,
      );
    }
    stage = _StartupStage.storage;
    await Directory(dataDir).create(recursive: true);
    store = await EncryptedStore.open(
      databasePath: '$dataDir/sakuga.sqlite3',
      keyFile: keyFile,
    );
    stage = _StartupStage.gateway;
    gateway = await Gateway.open(
      auth: auth,
      store: store,
      policy: policy,
      localMediaRoots: localMediaRoots,
      metadataDatabasePath: '$dataDir/metadata.sqlite3',
      metadataProxyUrl: metadataProxyUrl,
      displayName: gatewayName,
    );
    stage = _StartupStage.bind;
    server = await HttpServer.bind(host, port);
    server
      ..serverHeader = null
      ..idleTimeout = const Duration(seconds: 30);
    server.defaultResponseHeaders
      ..set('X-Content-Type-Options', 'nosniff')
      ..set('Referrer-Policy', 'no-referrer');
    if (discoveryEnabled) {
      try {
        discovery = await GatewayDiscoveryResponder.bind(
          instanceId: gateway.instanceId,
          httpPort: port,
          displayName: gateway.displayName,
          publicOrigin: origin?.origin,
          discoveryPort: discoveryPort,
        );
        _log.info('discovery_listening udp_port=${discovery.port}');
      } catch (_) {
        _log.warning('discovery_bind_failed udp_port=$discoveryPort');
      }
    }
    final handle = gateway.handle;
    final dispatch = web == null
        ? handle
        : (HttpRequest request) => web.handle(request, handle);
    final done = Completer<_StopReason>();
    void stop(_StopReason reason) {
      if (!done.isCompleted) done.complete(reason);
    }

    for (final signal in [
      ProcessSignal.sigint,
      if (!Platform.isWindows) ProcessSignal.sigterm,
    ]) {
      signals.add(signal.watch().listen((_) => stop(_StopReason.signal)));
    }
    server.listen(
      (request) => unawaited(_dispatch(request, dispatch)),
      onDone: () => stop(_StopReason.listenerClosed),
      onError: (Object _) {
        _log.severe('listener_failed');
        exitCode = 1;
        stop(_StopReason.listenerError);
      },
    );
    _log.info('listening port=$port web=${web != null}');
    final reason = await done.future;
    _log.info('stopping reason=${reason.name}');
  } catch (_) {
    // Exceptions can contain secret filenames, URLs, or other operator data.
    _log.severe('startup_failed stage=${stage.name}');
    exitCode = 1;
  } finally {
    for (final subscription in signals) {
      await _cleanup('signal', subscription.cancel);
    }
    if (discovery != null) {
      final boundDiscovery = discovery;
      await _cleanup('discovery', boundDiscovery.close);
    }
    if (server != null) {
      final boundServer = server;
      await _cleanup('listener', () => boundServer.close(force: true));
    }
    if (gateway != null) await _cleanup('gateway', gateway.close);
    if (store != null) await _cleanup('storage', store.close);
    _log.info('stopped exit_code=$exitCode');
    await logs.cancel();
    await stdout.flush();
    await stderr.flush();
  }
}

Future<void> _dispatch(
  HttpRequest request,
  Future<void> Function(HttpRequest) handle,
) async {
  try {
    await handle(request);
    return;
  } on IOException {
    // The transport can close while writing even a bodyless response.
    _log.fine('request_transport_closed');
  } catch (_) {
    _log.severe('request_dispatch_failed');
    final response = request.response;
    try {
      response.statusCode = HttpStatus.internalServerError;
      response.persistentConnection = false;
      response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    } catch (_) {
      // The handler may have already committed or detached the response.
    }
  }
  try {
    await request.response.close();
  } catch (_) {
    // The peer may already be gone.
  }
}

Future<void> _cleanup(String component, Future<void> Function() close) async {
  try {
    await close();
  } catch (_) {
    _log.severe('cleanup_failed component=$component');
    exitCode = 1;
  }
}

int _port() {
  final port = int.parse(Platform.environment['SAKUGA_PORT'] ?? '8080');
  if (port < 1 || port > 65535) throw const FormatException();
  return port;
}

bool _boolEnv(
  Map<String, String> env,
  String key, {
  required bool defaultValue,
}) {
  final raw = env[key]?.trim().toLowerCase();
  if (raw == null || raw.isEmpty) return defaultValue;
  if (raw == '1' || raw == 'true' || raw == 'yes' || raw == 'on') return true;
  if (raw == '0' || raw == 'false' || raw == 'no' || raw == 'off') return false;
  throw const FormatException();
}

bool _discoveryEnabled(Map<String, String> env) =>
    _boolEnv(env, 'SAKUGA_DISCOVERY_ENABLED', defaultValue: true);

int _discoveryPort(Map<String, String> env) {
  final raw = env['SAKUGA_DISCOVERY_PORT']?.trim();
  if (raw == null || raw.isEmpty) return gatewayDiscoveryDefaultPort;
  final port = int.parse(raw);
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
