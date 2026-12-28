import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:sakuga/app/app.dart';
import 'package:sakuga/app/router.dart';
import 'package:sakuga/core/database/sakuga_database_io.dart';
import 'package:sakuga/core/logging/log_export_service.dart';
import 'package:sakuga/core/settings/settings.dart';
import 'package:sakuga/core/window/desktop_window.dart';
import 'package:sakuga/data/media_server/server_profile.dart';
import 'package:sakuga/data/media_server/server_repository.dart';
import 'package:sakuga/features/metadata/metadata_providers.dart';
import 'package:sakuga/features/player/playback_progress_repository.dart';
import 'package:sakuga/features/player/sqlite_playback_progress_repository.dart';
import 'package:sakuga/features/settings/settings_page.dart'
    show packageInfoProvider;
import 'package:sakuga/features/sync/gateway_discovery.dart';
import 'package:sakuga/features/sync/gateway_sync_client.dart';
import 'package:sakuga/features/sync/gateway_sync_service.dart';
import 'package:sakuga/features/sync/sync_config.dart';
import 'package:sakuga/features/sync/sync_local_store_io.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:sakuga_media/data/metadata/metadata_models.dart';
import 'package:sakuga_media/data/metadata/sqlite_metadata_store.dart';
import 'package:sakuga_media/data/sync/gateway_discovery_models.dart';
import 'package:sakuga_media/data/sync/sync_models.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import 'fakes.dart';
import 'widget_test.dart' show settle;

class _MemorySyncConfigRepo implements GatewaySyncConfigRepository {
  GatewaySyncConfig _config = const GatewaySyncConfig();

  @override
  Future<GatewaySyncConfig> load() async => _config;

  @override
  Future<void> save(GatewaySyncConfig config) async => _config = config;

  @override
  Future<void> clear() async => _config = const GatewaySyncConfig();
}

class _MemoryServerRepo implements ServerRepository {
  _MemoryServerRepo([List<ServerProfile>? initial])
    : _servers = List<ServerProfile>.from(initial ?? const []);

  List<ServerProfile> _servers;

  @override
  Future<List<ServerProfile>> load() async => List<ServerProfile>.from(_servers);

  @override
  Future<void> save(List<ServerProfile> servers) async {
    _servers = List<ServerProfile>.from(servers);
  }
}

class _FakeDiscoverySession implements GatewayDiscoverySession {
  _FakeDiscoverySession(this._results);

  final List<DiscoveredGateway> _results;
  bool cancelled = false;

  @override
  Future<List<DiscoveredGateway>> get done =>
      Future<List<DiscoveredGateway>>.value(_results);

  @override
  void cancel() {
    cancelled = true;
  }
}

class _FakeGatewayDiscoveryService implements GatewayDiscoveryService {
  _FakeGatewayDiscoveryService(this.responses);

  final List<List<DiscoveredGateway>> responses;
  int scanCount = 0;

  @override
  bool get isSupported => true;

  @override
  GatewayDiscoverySession startDiscovery({
    Duration timeout = const Duration(milliseconds: 1500),
    void Function(DiscoveredGateway gateway)? onFound,
  }) {
    final index = scanCount < responses.length
        ? scanCount
        : responses.length - 1;
    scanCount += 1;
    final list = responses.isEmpty ? const <DiscoveredGateway>[] : responses[index];
    for (final item in list) {
      onFound?.call(item);
    }
    return _FakeDiscoverySession(list);
  }
}

/// In-memory fake sync hub matching the gateway `/api/v1/sync/*` contract so
/// two independent native clients can execute full bidirectional exchanges.
class _FakeGatewaySyncHub {
  int version = 0;
  final tokens = <String, ({String id, String deviceName, int createdAtMs})>{};
  final servers = <String, ({int version, SyncServerRecord record})>{};
  final progress = <String, ({int version, SyncProgressRecord record})>{};
  final bindings = <String, ({int version, SyncMetadataBindingRecord record})>{};
  final String password;

  _FakeGatewaySyncHub({this.password = 'site-pass'});

  http.Response _jsonResponse(Object body, int status) => http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    status,
    headers: const {'content-type': 'application/json; charset=utf-8'},
  );

  http.Client createHttpClient() => MockClient((request) async {
    final path = request.url.path;
    if (path.endsWith('/api/v1/sync/tokens') && request.method == 'POST') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      if (body['password'] != password) {
        return _jsonResponse({'error': 'siteAuth'}, 401);
      }
      final id = 'tok-${tokens.length + 1}';
      final rawToken = 'token-secret-${tokens.length + 1}';
      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
      tokens[rawToken] = (
        id: id,
        deviceName: body['deviceName'] as String,
        createdAtMs: nowMs,
      );
      return _jsonResponse({
        'device': {
          'id': id,
          'deviceName': body['deviceName'],
          'createdAtMs': nowMs,
          'lastUsedAtMs': nowMs,
          'current': true,
        },
        'token': rawToken,
      }, 201);
    }

    final auth = request.headers['Authorization'] ?? '';
    final bearer = auth.startsWith('Bearer ') ? auth.substring(7) : '';
    final device = tokens[bearer];
    if (device == null) {
      return _jsonResponse({'error': 'siteAuth'}, 401);
    }

    if (path.endsWith('/api/v1/sync/tokens') && request.method == 'GET') {
      return _jsonResponse({
        'devices': [
          for (final entry in tokens.values)
            {
              'id': entry.id,
              'deviceName': entry.deviceName,
              'createdAtMs': entry.createdAtMs,
              'lastUsedAtMs': entry.createdAtMs,
              'current': entry.id == device.id,
            },
        ],
      }, 200);
    }

    if (path.contains('/api/v1/sync/tokens/') && request.method == 'DELETE') {
      final id = path.split('/').last;
      tokens.removeWhere((_, v) => v.id == id);
      return http.Response('', 204);
    }

    if (path.endsWith('/api/v1/sync/exchange') && request.method == 'POST') {
      final req = SyncExchangeRequest.fromJson(
        jsonDecode(request.body) as Map<String, dynamic>,
      );
      final wonServers = <String>{};
      final wonProgress = <String>{};
      final wonBindings = <String>{};

      if (req.syncServers) {
        for (final s in req.servers) {
          final existing = servers[s.syncKey];
          if (existing == null || s.updatedAtMs > existing.record.updatedAtMs) {
            version++;
            servers[s.syncKey] = (version: version, record: s);
            wonServers.add(s.syncKey);
          }
        }
      }
      if (req.syncProgress) {
        for (final p in req.progress) {
          final k = encodeCompositeSyncKey(p.serverSyncKey, p.itemId);
          final existing = progress[k];
          if (existing == null || p.updatedAtMs > existing.record.updatedAtMs) {
            version++;
            progress[k] = (version: version, record: p);
            wonProgress.add(k);
          }
        }
      }
      if (req.syncMetadataBindings) {
        for (final b in req.metadataBindings) {
          final k = encodeCompositeSyncKey(b.serverSyncKey, b.normalizedPath);
          final existing = bindings[k];
          if (existing == null || b.updatedAtMs > existing.record.updatedAtMs) {
            version++;
            bindings[k] = (version: version, record: b);
            wonBindings.add(k);
          }
        }
      }

      final outServers = <SyncServerRecord>[
        if (req.syncServers)
          for (final entry in servers.values)
            if (entry.version > req.sinceVersion &&
                !wonServers.contains(entry.record.syncKey))
              SyncServerRecord(
                syncKey: entry.record.syncKey,
                updatedAtMs: entry.record.updatedAtMs,
                deleted: entry.record.deleted,
                profile: entry.record.deleted
                    ? null
                    : (req.syncCredentials
                          ? entry.record.profile
                          : entry.record.profile?.withoutCredentials()),
              ),
      ];
      final outProgress = <SyncProgressRecord>[
        if (req.syncProgress)
          for (final entry in progress.entries)
            if (entry.value.version > req.sinceVersion &&
                !wonProgress.contains(entry.key))
              entry.value.record,
      ];
      final outBindings = <SyncMetadataBindingRecord>[
        if (req.syncMetadataBindings)
          for (final entry in bindings.entries)
            if (entry.value.version > req.sinceVersion &&
                !wonBindings.contains(entry.key))
              entry.value.record,
      ];

      return _jsonResponse(
        SyncExchangeResponse(
          serverVersion: version,
          serverTimeMs: DateTime.now().toUtc().millisecondsSinceEpoch,
          servers: outServers,
          progress: outProgress,
          metadataBindings: outBindings,
          applied: SyncAppliedCounts(
            servers: wonServers.length,
            progress: wonProgress.length,
            metadataBindings: wonBindings.length,
          ),
        ).toJson(includeCredentials: req.syncCredentials),
        200,
      );
    }

    return _jsonResponse({'error': 'notFound'}, 404);
  });
}

void main() {
  late SharedPreferencesAsyncPlatform? originalPrefs;

  setUp(() {
    originalPrefs = SharedPreferencesAsyncPlatform.instance;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  tearDown(() {
    SharedPreferencesAsyncPlatform.instance = originalPrefs;
  });

  group('validateSyncGatewayUrl', () {
    test('allows HTTPS and private LAN/loopback HTTP, rejects public HTTP', () {
      expect(
        validateSyncGatewayUrl('https://sakuga.example.com/').status,
        SyncGatewayUrlStatus.validHttps,
      );
      expect(
        validateSyncGatewayUrl('sakuga.example.com').normalizedUrl,
        'https://sakuga.example.com',
      );
      expect(
        validateSyncGatewayUrl('http://192.168.1.20:8080/').status,
        SyncGatewayUrlStatus.validLanHttp,
      );
      expect(
        validateSyncGatewayUrl('http://127.0.0.1:8080').status,
        SyncGatewayUrlStatus.validLanHttp,
      );
      expect(
        validateSyncGatewayUrl('http://nas.local:8080').status,
        SyncGatewayUrlStatus.validLanHttp,
      );
      expect(
        validateSyncGatewayUrl('http://public.example.com:8080').status,
        SyncGatewayUrlStatus.insecurePublicHttp,
      );
      expect(
        validateSyncGatewayUrl('ftp://nas.local').status,
        SyncGatewayUrlStatus.invalid,
      );
    });
  });

  group('SakugaDatabase v1 -> v2 migration', () {
    test('upgrades existing v1 database idempotently without losing progress', () async {
      final tempDir = await Directory.systemTemp.createTemp('sakuga_v1_mig_');
      addTearDown(() => tempDir.delete(recursive: true));
      final dbPath = '${tempDir.path}${Platform.pathSeparator}sakuga.db';

      // Create a genuine v1 database first.
      final rawV1 = sqlite.sqlite3.open(dbPath);
      rawV1.execute('''
        CREATE TABLE app_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
        CREATE TABLE playback_progress (
          server_id TEXT NOT NULL,
          user_id TEXT NOT NULL,
          item_id TEXT NOT NULL,
          position_ticks INTEGER NOT NULL,
          played INTEGER NOT NULL DEFAULT 0,
          last_played_at INTEGER NOT NULL DEFAULT 0,
          pending_sync INTEGER NOT NULL DEFAULT 0,
          sync_position_ticks INTEGER,
          sync_played INTEGER,
          sync_updated_at INTEGER,
          PRIMARY KEY (server_id, user_id, item_id)
        );
        CREATE TABLE download_records (
          id TEXT PRIMARY KEY, server_id TEXT NOT NULL, user_id TEXT NOT NULL,
          item_id TEXT NOT NULL, series_id TEXT, status TEXT NOT NULL,
          created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
          payload_json TEXT NOT NULL
        );
        CREATE TABLE metadata_bindings (
          server_id TEXT NOT NULL, normalized_path TEXT NOT NULL,
          provider TEXT, external_id TEXT, media_kind TEXT NOT NULL,
          season_number INTEGER, match_source TEXT NOT NULL, backdrop_url TEXT,
          updated_at INTEGER NOT NULL, expires_at INTEGER,
          PRIMARY KEY (server_id, normalized_path)
        );
        CREATE TABLE metadata_entities (
          provider TEXT NOT NULL, external_id TEXT NOT NULL, language TEXT NOT NULL,
          title TEXT NOT NULL, original_title TEXT, overview TEXT, year INTEGER,
          rating REAL, official_rating TEXT, poster_url TEXT, backdrop_url TEXT,
          logo_url TEXT, genres_json TEXT NOT NULL DEFAULT '[]',
          studios_json TEXT NOT NULL DEFAULT '[]',
          people_json TEXT NOT NULL DEFAULT '[]',
          is_ongoing INTEGER NOT NULL DEFAULT 0,
          fetched_at INTEGER NOT NULL, expires_at INTEGER NOT NULL,
          PRIMARY KEY (provider, external_id, language)
        );
        CREATE TABLE metadata_episodes (
          provider TEXT NOT NULL, external_id TEXT NOT NULL,
          season_number INTEGER NOT NULL, episode_number INTEGER NOT NULL,
          title TEXT, overview TEXT, still_url TEXT, runtime_minutes INTEGER,
          air_date TEXT, fetched_at INTEGER NOT NULL,
          PRIMARY KEY (provider, external_id, season_number, episode_number)
        );
        INSERT INTO playback_progress (server_id, user_id, item_id, position_ticks, played, last_played_at)
        VALUES ('srv-1', 'webdav', 'item-1', 600000000, 0, 1700000000000000);
        PRAGMA user_version = 1;
      ''');
      rawV1.dispose();

      final migrated = await SakugaDatabase.open(path: dbPath);
      addTearDown(migrated.close);

      expect(
        migrated.raw.select('PRAGMA user_version;').first.values.first,
        sakugaSchemaVersion,
      );
      final cols = migrated.raw.select('PRAGMA table_info(playback_progress);');
      expect(cols.any((c) => c['name'] == 'gateway_sync_dirty'), isTrue);
      final rows = migrated.raw.select('SELECT * FROM playback_progress;');
      expect(rows, hasLength(1));
      expect(rows.first['position_ticks'], 600000000);
      expect(
        migrated.raw.select('SELECT * FROM sync_server_meta;'),
        isEmpty,
      );
    });
  });

  group('Two-device native bidirectional sync', () {
    test('syncs servers (preserving local credentials), local progress, and manual metadata matches across two native clients', () async {
      final hub = _FakeGatewaySyncHub(password: 'my-gateway-pass');

      // Device A setup
      final dbA = SakugaDatabase.openInMemory();
      addTearDown(dbA.close);
      final metaA = SqliteMetadataStore(dbA.raw);
      final progressRepoA = SqlitePlaybackProgressRepository(
        databaseProvider: () async => dbA,
      );
      const webdavA = ServerProfile(
        id: 'devA-dav',
        name: 'Home WebDAV',
        type: MediaServerType.webdav,
        baseUrl: 'http://192.168.1.2:5244/dav',
        username: 'alice',
        accessToken: 'device-a-secret',
        webDavMetadataMode: WebDavMetadataMode.auto,
        directoryLibraries: [DirectoryLibrary(path: '/Anime', name: '番剧')],
      );
      final containerA = ProviderContainer(
        overrides: [
          serverRepositoryProvider.overrideWithValue(_MemoryServerRepo([webdavA])),
          gatewaySyncConfigRepositoryProvider.overrideWithValue(
            _MemorySyncConfigRepo(),
          ),
          gatewaySyncClientProvider.overrideWithValue(
            GatewaySyncClient(client: hub.createHttpClient()),
          ),
          gatewayDiscoveryServiceProvider.overrideWithValue(
            _FakeGatewayDiscoveryService(const [[]]),
          ),
          syncLocalStoreProvider.overrideWithValue(
            SqliteSyncLocalStore(() async => dbA),
          ),
          playbackProgressRepositoryProvider.overrideWithValue(progressRepoA),
          metadataStoreFutureProvider.overrideWith((_) async => metaA),
        ],
      );
      addTearDown(containerA.dispose);

      // Device A saves local progress and manual metadata binding before pairing
      await progressRepoA.save(
        serverId: webdavA.id,
        userId: 'webdav',
        itemId: 'ep-01',
        positionTicks: 900000000, // 90s
        played: false,
      );
      metaA.saveBinding(
        MetadataBinding(
          serverId: webdavA.id,
          normalizedPath: '/Anime/Frieren',
          provider: MetadataProviderKind.bangumi,
          externalId: '400602',
          mediaKind: MetadataMediaKind.series,
          matchSource: MetadataMatchSource.manual,
          updatedAt: DateTime.utc(2026, 12, 24, 12, 0),
        ),
      );

      // Pair Device A -> runs initial sync pushing server, progress, and binding
      await containerA.read(gatewaySyncProvider.notifier).pair(
        rawGatewayUrl: 'https://sync.example.com',
        password: 'my-gateway-pass',
        deviceName: 'MacBook',
      );
      expect(containerA.read(gatewaySyncProvider).isConnected, isTrue);

      // Device B starts with empty servers, empty progress, empty bindings
      final dbB = SakugaDatabase.openInMemory();
      addTearDown(dbB.close);
      final metaB = SqliteMetadataStore(dbB.raw);
      final progressRepoB = SqlitePlaybackProgressRepository(
        databaseProvider: () async => dbB,
      );
      final containerB = ProviderContainer(
        overrides: [
          serverRepositoryProvider.overrideWithValue(_MemoryServerRepo()),
          gatewaySyncConfigRepositoryProvider.overrideWithValue(
            _MemorySyncConfigRepo(),
          ),
          gatewaySyncClientProvider.overrideWithValue(
            GatewaySyncClient(client: hub.createHttpClient()),
          ),
          gatewayDiscoveryServiceProvider.overrideWithValue(
            _FakeGatewayDiscoveryService(const [[]]),
          ),
          syncLocalStoreProvider.overrideWithValue(
            SqliteSyncLocalStore(() async => dbB),
          ),
          playbackProgressRepositoryProvider.overrideWithValue(progressRepoB),
          metadataStoreFutureProvider.overrideWith((_) async => metaB),
        ],
      );
      addTearDown(containerB.dispose);

      await containerB.read(gatewaySyncProvider.notifier).pair(
        rawGatewayUrl: 'https://sync.example.com',
        password: 'my-gateway-pass',
        deviceName: 'Pixel',
      );

      // Verify Device B received the server (without credentials), progress, and manual metadata binding
      final serversB = await containerB.read(serversProvider.future);
      expect(serversB, hasLength(1));
      expect(serversB.single.name, 'Home WebDAV');
      expect(serversB.single.accessToken, isEmpty);
      expect(serversB.single.directoryLibraries.single.path, '/Anime');

      final pulledProgressB = await progressRepoB.loadEntry(
        serverId: serversB.single.id,
        userId: 'webdav',
        itemId: 'ep-01',
      );
      expect(pulledProgressB, isNotNull);
      expect(pulledProgressB!.positionTicks, 900000000);
      expect(pulledProgressB.played, isFalse);

      final pulledBindingB = metaB.getBinding(
        serversB.single.id,
        '/Anime/Frieren',
      );
      expect(pulledBindingB, isNotNull);
      expect(pulledBindingB!.matchSource, MetadataMatchSource.manual);
      expect(pulledBindingB.externalId, '400602');

      // Device B disconnects -> local data remains intact
      await containerB.read(gatewaySyncProvider.notifier).disconnect();
      expect(containerB.read(gatewaySyncProvider).isConnected, isFalse);
      expect(await containerB.read(serversProvider.future), hasLength(1));
    });
  });

  group('GatewaySyncSection widget', () {
    testWidgets('connects to gateway, toggles sync preferences, and disconnects', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final hub = _FakeGatewaySyncHub(password: 'site-pass');
      final db = SakugaDatabase.openInMemory();
      addTearDown(db.close);
      final meta = SqliteMetadataStore(db.raw);

      final container = ProviderContainer(
        overrides: [
          initialSettingsProvider.overrideWithValue(
            const AppSettings(language: 'en'),
          ),
          settingsRepositoryProvider.overrideWithValue(MemorySettings()),
          desktopWindowProvider.overrideWithValue(FakeWindow()),
          serverRepositoryProvider.overrideWithValue(_MemoryServerRepo()),
          logExportServiceProvider.overrideWithValue(FakeLogExporter()),
          packageInfoProvider.overrideWith(
            (_) async => PackageInfo(
              appName: 'Sakuga',
              packageName: 'sakuga',
              version: '0.3.0',
              buildNumber: '13',
            ),
          ),
          gatewaySyncConfigRepositoryProvider.overrideWithValue(
            _MemorySyncConfigRepo(),
          ),
          gatewaySyncClientProvider.overrideWithValue(
            GatewaySyncClient(client: hub.createHttpClient()),
          ),
          gatewayDiscoveryServiceProvider.overrideWithValue(
            _FakeGatewayDiscoveryService(const [[]]),
          ),
          syncLocalStoreProvider.overrideWithValue(
            SqliteSyncLocalStore(() async => db),
          ),
          metadataStoreFutureProvider.overrideWith((_) async => meta),
        ],
      );
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const SakugaApp(),
        ),
      );
      container.read(routerProvider).go('/settings');
      await settle(tester);

      final general = find.text('General');
      await tester.ensureVisible(general);
      await tester.tap(general);
      await settle(tester);

      final connectBtn = find.byKey(
        const ValueKey('gateway-sync-connect-button'),
      );
      await tester.ensureVisible(connectBtn);
      expect(connectBtn, findsOneWidget);
      await tester.tap(connectBtn);
      await settle(tester);

      await tester.enterText(
        find.byKey(const ValueKey('sync-gateway-url-field')),
        'https://sync.example.com',
      );
      await tester.enterText(
        find.byKey(const ValueKey('sync-site-password-field')),
        'site-pass',
      );
      await tester.tap(find.byKey(const ValueKey('sync-connect-submit')));
      await settle(tester);

      expect(
        find.byKey(const ValueKey('gateway-sync-url')),
        findsOneWidget,
      );
      expect(find.text('https://sync.example.com'), findsOneWidget);

      // Disconnect and confirm
      final disconnectBtn = find.byKey(
        const ValueKey('gateway-sync-disconnect-button'),
      );
      await tester.ensureVisible(disconnectBtn);
      await tester.tap(disconnectBtn);
      await settle(tester);
      await tester.tap(
        find.byKey(const ValueKey('gateway-sync-disconnect-confirm')),
      );
      await settle(tester);

      expect(
        find.byKey(const ValueKey('gateway-sync-connect-button')),
        findsOneWidget,
      );
    });

    testWidgets(
      'shows Docker host hint when empty, rescans, and fills URL on tap',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final hub = _FakeGatewaySyncHub(password: 'site-pass');
        final db = SakugaDatabase.openInMemory();
        addTearDown(db.close);
        final meta = SqliteMetadataStore(db.raw);
        final discovery = _FakeGatewayDiscoveryService(const [
          [],
          [
            DiscoveredGateway(
              id: 'gw-lan-1',
              url: 'http://192.168.1.10:8080',
              host: '192.168.1.10',
              port: 8080,
              name: 'Home NAS',
            ),
          ],
        ]);

        final container = ProviderContainer(
          overrides: [
            initialSettingsProvider.overrideWithValue(
              const AppSettings(language: 'en'),
            ),
            settingsRepositoryProvider.overrideWithValue(MemorySettings()),
            desktopWindowProvider.overrideWithValue(FakeWindow()),
            serverRepositoryProvider.overrideWithValue(_MemoryServerRepo()),
            logExportServiceProvider.overrideWithValue(FakeLogExporter()),
            packageInfoProvider.overrideWith(
              (_) async => PackageInfo(
                appName: 'Sakuga',
                packageName: 'sakuga',
                version: '0.4.0',
                buildNumber: '14',
              ),
            ),
            gatewaySyncConfigRepositoryProvider.overrideWithValue(
              _MemorySyncConfigRepo(),
            ),
            gatewaySyncClientProvider.overrideWithValue(
              GatewaySyncClient(client: hub.createHttpClient()),
            ),
            gatewayDiscoveryServiceProvider.overrideWithValue(discovery),
            syncLocalStoreProvider.overrideWithValue(
              SqliteSyncLocalStore(() async => db),
            ),
            metadataStoreFutureProvider.overrideWith((_) async => meta),
          ],
        );
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const SakugaApp(),
          ),
        );
        container.read(routerProvider).go('/settings');
        await settle(tester);

        final general = find.text('General');
        await tester.ensureVisible(general);
        await tester.tap(general);
        await settle(tester);

        final connectBtn = find.byKey(
          const ValueKey('gateway-sync-connect-button'),
        );
        await tester.ensureVisible(connectBtn);
        await tester.tap(connectBtn);
        await settle(tester);

        expect(discovery.scanCount, 1);
        expect(
          find.byKey(const ValueKey('sync-gateway-discovery-empty')),
          findsOneWidget,
        );
        expect(find.textContaining('network_mode: host'), findsOneWidget);

        await tester.tap(
          find.byKey(const ValueKey('sync-gateway-discovery-rescan')),
        );
        await settle(tester);

        expect(discovery.scanCount, 2);
        final tile = find.byKey(
          const ValueKey('sync-discovered-gateway-gw-lan-1'),
        );
        expect(tile, findsOneWidget);
        expect(find.text('Home NAS'), findsOneWidget);
        expect(find.text('http://192.168.1.10:8080'), findsOneWidget);

        await tester.tap(tile);
        await settle(tester);

        await tester.enterText(
          find.byKey(const ValueKey('sync-site-password-field')),
          'site-pass',
        );
        await tester.tap(find.byKey(const ValueKey('sync-connect-submit')));
        await settle(tester);

        expect(find.byKey(const ValueKey('gateway-sync-url')), findsOneWidget);
        expect(find.text('http://192.168.1.10:8080'), findsOneWidget);
      },
    );
  });
}
