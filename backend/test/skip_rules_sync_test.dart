import 'dart:convert';
import 'dart:io';

import 'package:sakuga_backend/src/core/security/security.dart';
import 'package:sakuga_backend/src/features/media/resources.dart';
import 'package:sakuga_backend/src/features/metadata/metadata_service.dart';
import 'package:sakuga_backend/src/features/playback/progress_store.dart';
import 'package:sakuga_backend/src/features/playback/skip_rule_store.dart';
import 'package:sakuga_backend/src/features/servers/server_directory.dart';
import 'package:sakuga_backend/src/features/sync/sync_service.dart';
import 'package:sakuga_media/data/media_server/server_profile.dart';
import 'package:sakuga_media/data/sync/sync_models.dart';
import 'package:test/test.dart';

void main() {
  test(
    'SyncService exchanges per-series skip rules bidirectionally with LWW & tombstones',
    () async {
      final tmp = await Directory.systemTemp.createTemp('sakuga-skip-sync-');
      addTearDown(() => tmp.delete(recursive: true));

      final keyFile = '${tmp.path}${Platform.pathSeparator}storage.key';
      await File(keyFile).writeAsString(base64.encode(List.filled(32, 9)));
      final store = await EncryptedStore.open(
        databasePath: '${tmp.path}${Platform.pathSeparator}store.sqlite3',
        keyFile: keyFile,
      );
      addTearDown(store.close);

      final policy = OutboundPolicy(
        allowedOrigins: const [],
        allowWebAuthorization: true,
      );
      final metadata = await MetadataService.open(
        encryptedStore: store,
        databasePath: '${tmp.path}${Platform.pathSeparator}meta.sqlite3',
      );
      addTearDown(metadata.close);

      final resources = ResourceService(policy: policy);
      final directory = await ServerDirectory.open(
        store,
        policy,
        resources,
        metadataStore: metadata.store,
      );
      final progress = ProgressStore(store);
      final skipRules = SkipRuleStore(store);
      final sync = await SyncService.open(
        store: store,
        directory: directory,
        progress: progress,
        skipRules: skipRules,
        metadata: metadata,
      );
      skipRules.onSaved = sync.recordSkipRuleSaved;
      skipRules.onDeleted = sync.recordSkipRuleDeleted;

      const server = ServerProfile(
        id: 'srv-1',
        name: 'Anime Server',
        type: MediaServerType.webdav,
        baseUrl: 'http://192.168.1.50:5244/dav',
        username: 'guest',
      );
      final syncKey = computeServerSyncKey(server);

      // Push a server and a skip rule from Device A.
      final pushA = await sync.exchange(
        SyncExchangeRequest(
          sinceVersion: 0,
          syncServers: true,
          syncCredentials: false,
          syncProgress: true,
          syncMetadataBindings: false,
          servers: [
            SyncServerRecord(
              syncKey: syncKey,
              updatedAtMs: 1000,
              profile: SyncServerPayload.fromProfile(
                server,
                includeCredentials: false,
              ),
            ),
          ],
          skipRules: [
            SyncSkipRuleRecord(
              serverSyncKey: syncKey,
              seriesId: 'series-A',
              updatedAtMs: 2000,
              introSeconds: 90,
              outroSeconds: 85,
            ),
          ],
        ),
        invalidateServer: (_) {},
      );
      expect(pushA.applied.skipRules, 1);

      final bound = directory.findBySyncKey(syncKey)!;
      final stored = await skipRules.get(bound, 'series-A');
      expect(stored?.introSeconds, 90);
      expect(stored?.outroSeconds, 85);

      // Device B pulls sinceVersion: 0 and receives the skip rule.
      final pullB = await sync.exchange(
        const SyncExchangeRequest(
          sinceVersion: 0,
          syncServers: false,
          syncCredentials: false,
          syncProgress: true,
          syncMetadataBindings: false,
        ),
        invalidateServer: (_) {},
      );
      expect(pullB.skipRules, hasLength(1));
      expect(pullB.skipRules.single.seriesId, 'series-A');
      expect(pullB.skipRules.single.introSeconds, 90);

      // Stale update from Device B is rejected and server winner is echoed back.
      final stalePush = await sync.exchange(
        SyncExchangeRequest(
          sinceVersion: pullB.serverVersion,
          syncServers: false,
          syncCredentials: false,
          syncProgress: true,
          syncMetadataBindings: false,
          skipRules: [
            SyncSkipRuleRecord(
              serverSyncKey: syncKey,
              seriesId: 'series-A',
              updatedAtMs: 1500,
              introSeconds: 60,
            ),
          ],
        ),
        invalidateServer: (_) {},
      );
      expect(stalePush.applied.skipRules, 0);
      expect(stalePush.skipRules, hasLength(1));
      expect(stalePush.skipRules.single.introSeconds, 90);

      // Web UI deletes the rule and Device A receives a tombstone.
      await skipRules.delete(bound, 'series-A');
      expect(await skipRules.get(bound, 'series-A'), isNull);

      final pullDelete = await sync.exchange(
        SyncExchangeRequest(
          sinceVersion: pullB.serverVersion,
          syncServers: false,
          syncCredentials: false,
          syncProgress: true,
          syncMetadataBindings: false,
        ),
        invalidateServer: (_) {},
      );
      expect(pullDelete.skipRules, hasLength(1));
      expect(pullDelete.skipRules.single.deleted, isTrue);
    },
  );
}
