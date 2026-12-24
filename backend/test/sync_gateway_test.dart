import 'dart:convert';
import 'dart:io';

import 'package:sakuga_backend/src/app/gateway.dart';
import 'package:sakuga_backend/src/core/security/security.dart';
import 'package:sakuga_backend/src/features/metadata/metadata_service.dart';
import 'package:sakuga_media/data/media_server/server_profile.dart';
import 'package:sakuga_media/data/metadata/metadata_models.dart';
import 'package:sakuga_media/data/sync/sync_models.dart';
import 'package:test/test.dart';

const _siteOrigin = 'http://site.example';
const _sitePassword = 'sync-secret-password';

class _SyncFixture {
  _SyncFixture._(
    this.dir,
    this.dbPath,
    this.metaDbPath,
    this.keyFile,
    this.store,
    this.gateway,
    this.server,
    this.httpClient,
  );

  final Directory dir;
  final String dbPath;
  final String metaDbPath;
  final String keyFile;
  EncryptedStore store;
  Gateway gateway;
  HttpServer server;
  final HttpClient httpClient;
  String? webCookie;

  static Future<_SyncFixture> open() async {
    final dir = await Directory.systemTemp.createTemp('sakuga_sync_gw_');
    final keyFile = '${dir.path}/storage.key';
    await File(keyFile).writeAsString(base64.encode(List.filled(32, 7)));
    final dbPath = '${dir.path}/gateway.sqlite3';
    final metaDbPath = '${dir.path}/metadata.sqlite3';
    final client = HttpClient()..autoUncompress = false;
    final created = await _start(dbPath, metaDbPath, keyFile);
    return _SyncFixture._(
      dir,
      dbPath,
      metaDbPath,
      keyFile,
      created.store,
      created.gateway,
      created.server,
      client,
    );
  }

  static Future<({EncryptedStore store, Gateway gateway, HttpServer server})>
  _start(String dbPath, String metaDbPath, String keyFile) async {
    final store = await EncryptedStore.open(
      databasePath: dbPath,
      keyFile: keyFile,
    );
    final policy = OutboundPolicy(
      allowedOrigins: const [],
      allowWebAuthorization: true,
    );
    final metadata = await MetadataService.open(
      encryptedStore: store,
      databasePath: metaDbPath,
    );
    final auth = SiteAuth.fromPassword(
      password: _sitePassword,
      publicOrigin: Uri.parse(_siteOrigin),
    );
    final gateway = await Gateway.open(
      auth: auth,
      store: store,
      policy: policy,
      metadataService: metadata,
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen(gateway.handle);
    return (store: store, gateway: gateway, server: server);
  }

  Future<void> restart() async {
    await server.close(force: true);
    await gateway.close();
    await store.close();
    webCookie = null;
    final restarted = await _start(dbPath, metaDbPath, keyFile);
    store = restarted.store;
    gateway = restarted.gateway;
    server = restarted.server;
  }

  Future<({int status, Object? json})> send(
    String method,
    String path, {
    Object? body,
    String? bearer,
    bool asWeb = false,
  }) async {
    final req = await httpClient.open(
      method,
      '127.0.0.1',
      server.port,
      '/api/v1/$path',
    );
    if (asWeb) {
      req.headers.set('Origin', _siteOrigin);
      if (webCookie != null) req.headers.set(HttpHeaders.cookieHeader, webCookie!);
    }
    if (bearer != null) {
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearer');
    }
    if (body != null) {
      req.headers.contentType = ContentType.json;
      req.add(utf8.encode(jsonEncode(body)));
    }
    final res = await req.close();
    if (asWeb) {
      for (final c in res.cookies) {
        if (c.name == SiteAuth.cookieName) {
          webCookie = '${c.name}=${c.value}';
        }
      }
    }
    final raw = await utf8.decodeStream(res);
    return (
      status: res.statusCode,
      json: raw.isEmpty ? null : jsonDecode(raw),
    );
  }

  Future<void> loginWeb() async {
    final res = await send(
      'POST',
      'auth/login',
      body: {'password': _sitePassword},
      asWeb: true,
    );
    expect(res.status, 200);
  }

  Future<({String id, String token})> pairNative(String deviceName) async {
    final res = await send(
      'POST',
      'sync/tokens',
      body: {'password': _sitePassword, 'deviceName': deviceName},
    );
    expect(res.status, 201);
    final map = res.json as Map<String, dynamic>;
    final device = map['device'] as Map<String, dynamic>;
    return (id: device['id'] as String, token: map['token'] as String);
  }

  Future<void> close() async {
    httpClient.close(force: true);
    await server.close(force: true);
    await gateway.close();
    await store.close();
    await dir.delete(recursive: true);
  }
}

void main() {
  late _SyncFixture fx;

  setUp(() async => fx = await _SyncFixture.open());
  tearDown(() async => fx.close());

  test('pairing enforces site password, isolates bearer scope, and supports device revocation', () async {
    final bad = await fx.send(
      'POST',
      'sync/tokens',
      body: {'password': 'wrong', 'deviceName': 'Phone'},
    );
    expect(bad.status, 401);

    final paired = await fx.pairNative('Pixel 9');

    // Sync bearer token can access /api/v1/sync/status
    final status = await fx.send('GET', 'sync/status', bearer: paired.token);
    expect(status.status, 200);
    expect((status.json as Map)['deviceName'], 'Pixel 9');

    // Sync bearer token MUST NOT grant access to web-only gateway routes
    final webServers = await fx.send('GET', 'servers', bearer: paired.token);
    expect(webServers.status, 401);

    // Web session can list and revoke paired native devices
    await fx.loginWeb();
    final listed = await fx.send('GET', 'sync/tokens', asWeb: true);
    expect(listed.status, 200);
    final devices = (listed.json as Map)['devices'] as List;
    expect(devices, hasLength(1));
    expect((devices.first as Map)['id'], paired.id);

    final revoked = await fx.send(
      'DELETE',
      'sync/tokens/${paired.id}',
      asWeb: true,
    );
    expect(revoked.status, 204);

    // Revoked token is immediately rejected
    final afterRevoke = await fx.send('GET', 'sync/status', bearer: paired.token);
    expect(afterRevoke.status, 401);
  });

  test('bidirectional sync exchanges servers, local progress, and manual metadata bindings with LWW and restart durability', () async {
    final deviceA = await fx.pairNative('MacBook');
    final deviceB = await fx.pairNative('Android');

    const webdav = ServerProfile(
      id: 'local-dav',
      name: 'Home WebDAV',
      type: MediaServerType.webdav,
      baseUrl: 'https://nas.example.com:5006/dav',
      username: 'alice',
      accessToken: 'secret-dav-pass',
      webDavMetadataMode: WebDavMetadataMode.auto,
      directoryLibraries: [DirectoryLibrary(path: '/Anime', name: '番剧')],
    );
    final davKey = computeServerSyncKey(webdav);

    // 1. Device A pushes server (without credentials), local progress, and manual metadata binding
    final pushA = await fx.send(
      'POST',
      'sync/exchange',
      bearer: deviceA.token,
      body: SyncExchangeRequest(
        sinceVersion: 0,
        syncServers: true,
        syncCredentials: false,
        syncProgress: true,
        syncMetadataBindings: true,
        servers: [
          SyncServerRecord(
            syncKey: davKey,
            updatedAtMs: 1000,
            profile: SyncServerPayload.fromProfile(
              webdav,
              includeCredentials: false,
            ),
          ),
        ],
        progress: [
          SyncProgressRecord(
            serverSyncKey: davKey,
            itemId: 'ep-01',
            positionMs: 120000,
            completed: false,
            updatedAtMs: 1000,
          ),
        ],
        metadataBindings: [
          SyncMetadataBindingRecord(
            serverSyncKey: davKey,
            normalizedPath: '/Anime/Frieren',
            updatedAtMs: 1000,
            provider: MetadataProviderKind.bangumi,
            externalId: '400602',
            mediaKind: MetadataMediaKind.series,
          ),
        ],
      ).toJson(),
    );
    expect(pushA.status, 200);
    final resA1 = SyncExchangeResponse.fromJson(
      pushA.json as Map<String, dynamic>,
    );
    expect(resA1.applied.servers, 1);
    expect(resA1.applied.progress, 1);
    expect(resA1.applied.metadataBindings, 1);
    expect(resA1.serverVersion, greaterThan(0));

    // Web UI immediately sees the synced server in /api/v1/servers
    await fx.loginWeb();
    final webList = await fx.send('GET', 'servers', asWeb: true);
    expect(webList.status, 200);
    final webServers = webList.json as List;
    expect(webServers, hasLength(1));
    expect((webServers.first as Map)['name'], 'Home WebDAV');

    // 2. Restart gateway to verify durable persistence of tokens, versions, and sync records
    await fx.restart();

    // 3. Device B pulls everything from version 0 and simultaneously pushes a newer progress timestamp
    final syncB = await fx.send(
      'POST',
      'sync/exchange',
      bearer: deviceB.token,
      body: SyncExchangeRequest(
        sinceVersion: 0,
        syncServers: true,
        syncCredentials: false,
        syncProgress: true,
        syncMetadataBindings: true,
        progress: [
          SyncProgressRecord(
            serverSyncKey: davKey,
            itemId: 'ep-01',
            positionMs: 240000,
            completed: false,
            updatedAtMs: 2000,
          ),
        ],
      ).toJson(),
    );
    expect(syncB.status, 200);
    final resB = SyncExchangeResponse.fromJson(
      syncB.json as Map<String, dynamic>,
    );
    expect(resB.servers, hasLength(1));
    expect(resB.servers.single.profile!.name, 'Home WebDAV');
    expect(resB.servers.single.profile!.accessToken, isEmpty);
    expect(resB.metadataBindings, hasLength(1));
    expect(resB.metadataBindings.single.externalId, '400602');
    expect(resB.applied.progress, 1);

    // 4. Device A pushes an older stale progress (1500 < 2000) and receives Device B's winning 240000ms
    final syncA2 = await fx.send(
      'POST',
      'sync/exchange',
      bearer: deviceA.token,
      body: SyncExchangeRequest(
        sinceVersion: resA1.serverVersion,
        syncServers: true,
        syncCredentials: false,
        syncProgress: true,
        syncMetadataBindings: true,
        progress: [
          SyncProgressRecord(
            serverSyncKey: davKey,
            itemId: 'ep-01',
            positionMs: 180000,
            completed: false,
            updatedAtMs: 1500,
          ),
        ],
      ).toJson(),
    );
    expect(syncA2.status, 200);
    final resA2 = SyncExchangeResponse.fromJson(
      syncA2.json as Map<String, dynamic>,
    );
    expect(resA2.applied.progress, 0);
    expect(resA2.progress, hasLength(1));
    expect(resA2.progress.single.positionMs, 240000);
    expect(resA2.progress.single.updatedAtMs, 2000);

    // 5. Device B clears the manual metadata binding -> tombstone propagates to Device A
    final clearB = await fx.send(
      'POST',
      'sync/exchange',
      bearer: deviceB.token,
      body: SyncExchangeRequest(
        sinceVersion: resB.serverVersion,
        syncServers: false,
        syncCredentials: false,
        syncProgress: false,
        syncMetadataBindings: true,
        metadataBindings: [
          SyncMetadataBindingRecord(
            serverSyncKey: davKey,
            normalizedPath: '/Anime/Frieren',
            updatedAtMs: 3000,
            deleted: true,
          ),
        ],
      ).toJson(),
    );
    expect(clearB.status, 200);

    final pullA3 = await fx.send(
      'POST',
      'sync/exchange',
      bearer: deviceA.token,
      body: SyncExchangeRequest(
        sinceVersion: resA2.serverVersion,
        syncServers: false,
        syncCredentials: false,
        syncProgress: false,
        syncMetadataBindings: true,
      ).toJson(),
    );
    final resA3 = SyncExchangeResponse.fromJson(
      pullA3.json as Map<String, dynamic>,
    );
    expect(resA3.metadataBindings, hasLength(1));
    expect(resA3.metadataBindings.single.deleted, isTrue);
    expect(resA3.metadataBindings.single.updatedAtMs, 3000);
  });

  test('opt-in credential sync transfers credentials only when requested', () async {
    final deviceA = await fx.pairNative('Desktop');
    final deviceB = await fx.pairNative('Phone');

    const jf = ServerProfile(
      id: 'jf-1',
      name: 'Jellyfin',
      type: MediaServerType.jellyfin,
      baseUrl: 'https://jf.example.com',
      apiKey: 'top-secret-api-key',
    );
    final jfKey = computeServerSyncKey(jf);

    // Device A pushes with syncCredentials = true
    final pushA = await fx.send(
      'POST',
      'sync/exchange',
      bearer: deviceA.token,
      body: SyncExchangeRequest(
        sinceVersion: 0,
        syncServers: true,
        syncCredentials: true,
        syncProgress: false,
        syncMetadataBindings: false,
        servers: [
          SyncServerRecord(
            syncKey: jfKey,
            updatedAtMs: 1000,
            profile: SyncServerPayload.fromProfile(
              jf,
              includeCredentials: true,
            ),
          ),
        ],
      ).toJson(),
    );
    expect(pushA.status, 200);

    // Device B pulls with syncCredentials = false -> apiKey omitted
    final pullNoCreds = await fx.send(
      'POST',
      'sync/exchange',
      bearer: deviceB.token,
      body: const SyncExchangeRequest(
        sinceVersion: 0,
        syncServers: true,
        syncCredentials: false,
        syncProgress: false,
        syncMetadataBindings: false,
      ).toJson(),
    );
    final noCreds = SyncExchangeResponse.fromJson(
      pullNoCreds.json as Map<String, dynamic>,
    );
    expect(noCreds.servers.single.profile!.apiKey, isEmpty);

    // Device B pulls with syncCredentials = true -> apiKey included
    final pullWithCreds = await fx.send(
      'POST',
      'sync/exchange',
      bearer: deviceB.token,
      body: const SyncExchangeRequest(
        sinceVersion: 0,
        syncServers: true,
        syncCredentials: true,
        syncProgress: false,
        syncMetadataBindings: false,
      ).toJson(),
    );
    final withCreds = SyncExchangeResponse.fromJson(
      pullWithCreds.json as Map<String, dynamic>,
    );
    expect(withCreds.servers.single.profile!.apiKey, 'top-secret-api-key');
  });
}
