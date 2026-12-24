import 'package:sakuga_media/data/media_server/server_profile.dart';
import 'package:sakuga_media/data/metadata/metadata_models.dart';
import 'package:sakuga_media/data/metadata/sqlite_metadata_store.dart';
import 'package:sakuga_media/data/sync/sync_models.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

void main() {
  group('computeServerSyncKey', () {
    test('normalizes trailing slashes and default Ugreen port consistently', () {
      const a = ServerProfile(
        id: 'local-1',
        name: 'NAS A',
        type: MediaServerType.webdav,
        baseUrl: 'http://192.168.1.2:5244/dav/',
        username: 'alice',
      );
      const b = ServerProfile(
        id: 'gateway-99',
        name: 'Renamed NAS',
        type: MediaServerType.webdav,
        baseUrl: 'http://192.168.1.2:5244/dav',
        username: ' alice ',
      );
      expect(computeServerSyncKey(a), computeServerSyncKey(b));

      const ugreenA = ServerProfile(
        id: 'u1',
        name: 'UGREEN',
        type: MediaServerType.ugreen,
        baseUrl: 'https://nas.local',
        username: 'media',
      );
      const ugreenB = ServerProfile(
        id: 'u2',
        name: 'UGREEN 2',
        type: MediaServerType.ugreen,
        baseUrl: 'https://nas.local:9443/',
        username: 'media',
      );
      expect(computeServerSyncKey(ugreenA), computeServerSyncKey(ugreenB));
    });

    test('distinguishes authMode and username', () {
      const account = ServerProfile(
        id: '1',
        name: 'JF',
        type: MediaServerType.jellyfin,
        baseUrl: 'https://jf.example.com',
        username: 'alice',
        accessToken: 'tok',
      );
      const apiKey = ServerProfile(
        id: '2',
        name: 'JF',
        type: MediaServerType.jellyfin,
        baseUrl: 'https://jf.example.com',
        apiKey: 'secret-key',
      );
      expect(computeServerSyncKey(account), isNot(computeServerSyncKey(apiKey)));
    });
  });

  group('SyncServerPayload credential handling', () {
    test('strips credentials by default and preserves local credentials on merge', () {
      const remoteServer = ServerProfile(
        id: 'remote-1',
        name: 'Home WebDAV Renamed',
        type: MediaServerType.webdav,
        baseUrl: 'https://dav.example.com/media',
        username: 'bob',
        accessToken: 'remote-secret',
        webDavMetadataMode: WebDavMetadataMode.auto,
        directoryLibraries: [DirectoryLibrary(path: '/Anime', name: '番剧')],
      );
      final payload = SyncServerPayload.fromProfile(
        remoteServer,
        includeCredentials: false,
      );
      expect(payload.accessToken, isEmpty);
      expect(payload.hasCredentials, isFalse);

      const existingLocal = ServerProfile(
        id: 'local-42',
        name: 'Old Name',
        type: MediaServerType.webdav,
        baseUrl: 'https://dav.example.com/media',
        username: 'bob',
        accessToken: 'local-secret',
      );
      final merged = payload.toServerProfile(
        id: existingLocal.id,
        existing: existingLocal,
        applyCredentials: false,
      );
      expect(merged.id, 'local-42');
      expect(merged.name, 'Home WebDAV Renamed');
      expect(merged.accessToken, 'local-secret');
      expect(merged.webDavMetadataMode, WebDavMetadataMode.auto);
      expect(merged.directoryLibraries.single.path, '/Anime');
    });
  });

  group('SyncExchangeRequest / Response serialization', () {
    test('round-trips full exchange payload and validates syncKey integrity', () {
      const profile = ServerProfile(
        id: 's1',
        name: 'OpenList',
        type: MediaServerType.openlist,
        baseUrl: 'https://alist.example.com',
        username: 'guest',
      );
      final key = computeServerSyncKey(profile);
      final req = SyncExchangeRequest(
        sinceVersion: 3,
        syncServers: true,
        syncCredentials: false,
        syncProgress: true,
        syncMetadataBindings: true,
        servers: [
          SyncServerRecord(
            syncKey: key,
            updatedAtMs: 1700000000000,
            profile: SyncServerPayload.fromProfile(
              profile,
              includeCredentials: false,
            ),
          ),
        ],
        progress: [
          SyncProgressRecord(
            serverSyncKey: key,
            itemId: 'item-1',
            positionMs: 45000,
            completed: false,
            updatedAtMs: 1700000001000,
          ),
        ],
        metadataBindings: [
          SyncMetadataBindingRecord(
            serverSyncKey: key,
            normalizedPath: '/Anime/Frieren',
            updatedAtMs: 1700000002000,
            provider: MetadataProviderKind.bangumi,
            externalId: '400602',
            mediaKind: MetadataMediaKind.series,
          ),
        ],
      );

      final parsed = SyncExchangeRequest.fromJson(req.toJson());
      expect(parsed.sinceVersion, 3);
      expect(parsed.servers.single.syncKey, key);
      expect(parsed.progress.single.positionMs, 45000);
      expect(parsed.metadataBindings.single.externalId, '400602');

      // Tampering syncKey must fail validation.
      final bad = req.toJson();
      final badServer = Map<String, dynamic>.from(
        (bad['servers'] as List).first as Map,
      )..['syncKey'] = 'wrong|key';
      bad['servers'] = [badServer];
      expect(() => SyncExchangeRequest.fromJson(bad), throwsFormatException);
    });
  });

  group('SqliteMetadataStore.listManualBindings', () {
    test('returns only manual bindings and filters by serverId', () {
      final db = sqlite3.openInMemory();
      addTearDown(db.dispose);
      SqliteMetadataStore.ensureTables(db);
      final store = SqliteMetadataStore(db);
      final now = DateTime.utc(2026, 12, 24);

      store.saveBinding(
        MetadataBinding(
          serverId: 'srv-a',
          normalizedPath: '/Auto',
          provider: MetadataProviderKind.bangumi,
          externalId: '1',
          mediaKind: MetadataMediaKind.series,
          matchSource: MetadataMatchSource.auto,
          updatedAt: now,
        ),
      );
      store.saveBinding(
        MetadataBinding(
          serverId: 'srv-a',
          normalizedPath: '/ManualA',
          provider: MetadataProviderKind.bangumi,
          externalId: '400602',
          mediaKind: MetadataMediaKind.series,
          matchSource: MetadataMatchSource.manual,
          updatedAt: now,
        ),
      );
      store.saveBinding(
        MetadataBinding(
          serverId: 'srv-b',
          normalizedPath: '/ManualB',
          provider: MetadataProviderKind.tmdb,
          externalId: 'tv:209867',
          mediaKind: MetadataMediaKind.series,
          matchSource: MetadataMatchSource.manual,
          updatedAt: now,
        ),
      );

      expect(store.listManualBindings(), hasLength(2));
      final onlyA = store.listManualBindings(serverId: 'srv-a');
      expect(onlyA, hasLength(1));
      expect(onlyA.single.normalizedPath, '/ManualA');
    });
  });
}
