import 'dart:async';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:sakuga_media/data/media_server/server_profile.dart';
import 'package:sakuga_media/data/sync/sync_models.dart';

import '../../core/database/sakuga_database.dart';
import '../../core/settings/settings.dart';
import '../../data/gateway/gateway_api.dart';
import '../../data/gateway/gateway_auth.dart';
import '../../data/media_server/server_repository.dart';
import '../home/home_providers.dart';
import '../metadata/metadata_providers.dart';
import '../player/playback_progress_repository.dart';
import '../player/skip_rule_repository.dart';
import '../player/sqlite_playback_progress_repository_stub.dart'
    if (dart.library.io) '../player/sqlite_playback_progress_repository.dart'
    as sqlite_progress;
import '../player/sqlite_skip_rule_repository_stub.dart'
    if (dart.library.io) '../player/sqlite_skip_rule_repository.dart'
    as sqlite_skip;
import 'gateway_sync_client.dart';
import 'sync_config.dart';
import 'sync_local_store.dart';
import 'sync_local_store_stub.dart'
    if (dart.library.io) 'sync_local_store_io.dart'
    as local_store_impl;

final _log = Logger('GatewaySync');

class GatewaySyncResult {
  const GatewaySyncResult({
    required this.serverVersion,
    required this.pushedServers,
    required this.pushedProgress,
    required this.pushedBindings,
    required this.pulledServers,
    required this.pulledProgress,
    required this.pulledBindings,
  });

  final int serverVersion;
  final int pushedServers;
  final int pushedProgress;
  final int pushedBindings;
  final int pulledServers;
  final int pulledProgress;
  final int pulledBindings;
}

class GatewaySyncState {
  const GatewaySyncState({
    this.loaded = false,
    this.config = const GatewaySyncConfig(),
    this.syncing = false,
    this.pairing = false,
    this.error,
    this.lastResult,
  });

  final bool loaded;
  final GatewaySyncConfig config;
  final bool syncing;
  final bool pairing;
  final GatewaySyncErrorKind? error;
  final GatewaySyncResult? lastResult;

  bool get isConnected => config.isConnected;

  GatewaySyncState copyWith({
    bool? loaded,
    GatewaySyncConfig? config,
    bool? syncing,
    bool? pairing,
    GatewaySyncErrorKind? error,
    bool clearError = false,
    GatewaySyncResult? lastResult,
    bool clearLastResult = false,
  }) => GatewaySyncState(
    loaded: loaded ?? this.loaded,
    config: config ?? this.config,
    syncing: syncing ?? this.syncing,
    pairing: pairing ?? this.pairing,
    error: clearError ? null : (error ?? this.error),
    lastResult: clearLastResult ? null : (lastResult ?? this.lastResult),
  );
}

final gatewaySyncConfigRepositoryProvider =
    Provider<GatewaySyncConfigRepository>(
      (ref) => PreferencesGatewaySyncConfigRepository(
        ref.watch(preferencesProvider),
      ),
    );

final gatewaySyncClientProvider = Provider<GatewaySyncClient>((ref) {
  final client = GatewaySyncClient();
  ref.onDispose(client.close);
  return client;
});

final syncLocalStoreProvider = Provider<SyncLocalStore?>((ref) {
  if (kIsWeb) return null;
  final dbProvider = ref.watch(sakugaDatabaseProvider);
  return local_store_impl.createSyncLocalStore(dbProvider);
});

final gatewaySyncProvider =
    NotifierProvider<GatewaySyncController, GatewaySyncState>(
      GatewaySyncController.new,
    );

class GatewaySyncController extends Notifier<GatewaySyncState> {
  Timer? _debounceTimer;
  Future<void>? _initFuture;
  Future<GatewaySyncResult?>? _inFlight;
  bool _rerunRequested = false;
  StreamSubscription<String>? _progressSub;
  StreamSubscription<String>? _skipRuleSub;

  @override
  GatewaySyncState build() {
    ref.onDispose(() {
      _debounceTimer?.cancel();
      _progressSub?.cancel();
      _skipRuleSub?.cancel();
    });
    if (!kIsWeb) {
      _initFuture = Future.microtask(_loadInitial);
    }
    return const GatewaySyncState();
  }

  void _attachProgressListener() {
    if (_progressSub != null) return;
    try {
      final repo = ref.read(playbackProgressRepositoryProvider);
      final stream = sqlite_progress.localProgressChangesOf(repo);
      if (stream != null) {
        _progressSub = stream.listen((serverId) {
          if (!ref.mounted) return;
          final cfg = state.config;
          if (!cfg.isConnected || !cfg.syncProgress) return;
          final servers = ref.read(serversProvider).value ?? const [];
          final match = servers.where((s) => s.id == serverId).firstOrNull;
          if (match == null ||
              match.type.syncsPlaybackProgress ||
              match.isDeviceLocalMount) {
            return;
          }
          scheduleAutoSync(delay: const Duration(seconds: 5));
        });
      }
    } catch (_) {
      // Optional listener: headless unit tests may not initialize platform prefs.
    }
    if (_skipRuleSub != null) return;
    try {
      final skipRepo = ref.read(skipRuleRepositoryProvider);
      final skipStream = sqlite_skip.localSkipRuleChangesOf(skipRepo);
      if (skipStream != null) {
        _skipRuleSub = skipStream.listen((serverId) {
          if (!ref.mounted) return;
          final cfg = state.config;
          if (!cfg.isConnected || !cfg.syncProgress) return;
          final servers = ref.read(serversProvider).value ?? const [];
          final match = servers.where((s) => s.id == serverId).firstOrNull;
          if (match == null || match.isDeviceLocalMount) return;
          scheduleAutoSync(delay: const Duration(seconds: 3));
        });
      }
    } catch (_) {}
  }

  Future<void> _loadInitial() async {
    try {
      final repo = ref.read(gatewaySyncConfigRepositoryProvider);
      final config = await repo.load();
      if (!ref.mounted) return;
      _attachProgressListener();
      state = state.copyWith(loaded: true, config: config);
      if (config.isConnected) {
        scheduleAutoSync(delay: const Duration(seconds: 2));
      }
    } catch (_) {
      if (ref.mounted) {
        state = state.copyWith(loaded: true);
      }
    }
  }

  Future<void> ensureLoaded() async {
    await _initFuture;
  }

  /// Pairs this native device with a self-hosted Sakuga Gateway using its
  /// site password, stores the issued Bearer Sync Token, and runs an initial
  /// bidirectional sync.
  Future<void> pair({
    required String rawGatewayUrl,
    required String password,
    required String deviceName,
  }) async {
    if (kIsWeb) return;
    await ensureLoaded();
    final validated = validateSyncGatewayUrl(rawGatewayUrl);
    if (validated.status == SyncGatewayUrlStatus.invalid ||
        validated.normalizedUrl == null) {
      state = state.copyWith(error: GatewaySyncErrorKind.invalidUrl);
      throw const GatewaySyncException(GatewaySyncErrorKind.invalidUrl);
    }
    if (validated.status == SyncGatewayUrlStatus.insecurePublicHttp) {
      state = state.copyWith(error: GatewaySyncErrorKind.insecureHttp);
      throw const GatewaySyncException(GatewaySyncErrorKind.insecureHttp);
    }

    state = state.copyWith(pairing: true, clearError: true);
    try {
      final client = ref.read(gatewaySyncClientProvider);
      final name = deviceName.trim().isEmpty
          ? defaultSyncDeviceName()
          : deviceName.trim();
      final issued = await client.pair(
        gatewayUrl: validated.normalizedUrl!,
        password: password,
        deviceName: name,
      );
      if (!ref.mounted) return;

      final nextConfig = state.config.copyWith(
        gatewayUrl: validated.normalizedUrl!,
        tokenId: issued.device.id,
        accessToken: issued.token,
        deviceName: issued.device.deviceName,
        lastSyncVersion: 0,
        clearLastSyncedAt: true,
      );
      await ref.read(gatewaySyncConfigRepositoryProvider).save(nextConfig);
      if (!ref.mounted) return;
      state = state.copyWith(
        loaded: true,
        pairing: false,
        config: nextConfig,
        clearError: true,
        clearLastResult: true,
      );
    } on GatewaySyncException catch (e) {
      if (ref.mounted) {
        state = state.copyWith(pairing: false, error: e.kind);
      }
      rethrow;
    } catch (_) {
      if (ref.mounted) {
        state = state.copyWith(
          pairing: false,
          error: GatewaySyncErrorKind.server,
        );
      }
      throw const GatewaySyncException(GatewaySyncErrorKind.server);
    }

    // Trigger immediate initial handshake after successful pairing.
    await syncNow(manual: true);
  }

  /// Disconnects from the gateway (best-effort token revocation on the server),
  /// clears sync tracking metadata, and preserves all local user data.
  Future<void> disconnect() async {
    if (kIsWeb) return;
    await ensureLoaded();
    _debounceTimer?.cancel();
    final cfg = state.config;
    if (cfg.isConnected && cfg.tokenId.isNotEmpty) {
      try {
        await ref.read(gatewaySyncClientProvider).revokeDevice(
          gatewayUrl: cfg.gatewayUrl,
          accessToken: cfg.accessToken,
          tokenId: cfg.tokenId,
        );
      } catch (_) {
        // Always allow local disconnect even if the gateway is unreachable.
      }
    }
    await ref.read(syncLocalStoreProvider)?.clearAllTracking();
    final cleared = GatewaySyncConfig(
      syncServers: cfg.syncServers,
      syncCredentials: cfg.syncCredentials,
      syncProgress: cfg.syncProgress,
      syncMetadataBindings: cfg.syncMetadataBindings,
    );
    await ref.read(gatewaySyncConfigRepositoryProvider).save(cleared);
    if (!ref.mounted) return;
    state = state.copyWith(
      config: cleared,
      syncing: false,
      clearError: true,
      clearLastResult: true,
    );
  }

  Future<void> updatePreferences({
    bool? syncServers,
    bool? syncCredentials,
    bool? syncProgress,
    bool? syncMetadataBindings,
  }) async {
    if (kIsWeb) return;
    await ensureLoaded();
    final prev = state.config;
    final nextSyncServers = syncServers ?? prev.syncServers;
    final nextSyncCredentials = nextSyncServers
        ? (syncCredentials ?? prev.syncCredentials)
        : false;
    final nextSyncProgress = syncProgress ?? prev.syncProgress;
    final nextSyncBindings =
        syncMetadataBindings ?? prev.syncMetadataBindings;

    // Enabling a previously disabled domain resets cursor to 0 so the next
    // exchange pulls existing records for that newly enabled domain.
    final enabledNewDomain =
        (!prev.syncServers && nextSyncServers) ||
        (!prev.syncCredentials && nextSyncCredentials) ||
        (!prev.syncProgress && nextSyncProgress) ||
        (!prev.syncMetadataBindings && nextSyncBindings);

    final next = prev.copyWith(
      syncServers: nextSyncServers,
      syncCredentials: nextSyncCredentials,
      syncProgress: nextSyncProgress,
      syncMetadataBindings: nextSyncBindings,
      lastSyncVersion: enabledNewDomain ? 0 : prev.lastSyncVersion,
    );
    await ref.read(gatewaySyncConfigRepositoryProvider).save(next);
    if (!ref.mounted) return;
    state = state.copyWith(config: next, clearError: true);
    if (next.isConnected && enabledNewDomain) {
      scheduleAutoSync(delay: const Duration(milliseconds: 800));
    }
  }

  Future<List<SyncDeviceTokenInfo>> listDevices() async {
    await ensureLoaded();
    final cfg = state.config;
    if (!cfg.isConnected) return const [];
    return ref.read(gatewaySyncClientProvider).listDevices(
      gatewayUrl: cfg.gatewayUrl,
      accessToken: cfg.accessToken,
    );
  }

  Future<void> revokeDevice(String tokenId) async {
    await ensureLoaded();
    final cfg = state.config;
    if (!cfg.isConnected) return;
    await ref.read(gatewaySyncClientProvider).revokeDevice(
      gatewayUrl: cfg.gatewayUrl,
      accessToken: cfg.accessToken,
      tokenId: tokenId,
    );
    if (tokenId == cfg.tokenId) {
      await disconnect();
    }
  }

  // ---------------------------------------------------------------------------
  // Local Change Hooks
  // ---------------------------------------------------------------------------

  Future<void> onLocalServerUpsert(ServerProfile server) async {
    if (kIsWeb || server.type == MediaServerType.local) return;
    try {
      final store = ref.read(syncLocalStoreProvider);
      if (store == null) return;
      await store.recordServerUpsert(computeServerSyncKey(server));
      if (ref.mounted && state.config.isConnected && state.config.syncServers) {
        scheduleAutoSync(delay: const Duration(seconds: 2));
      }
    } catch (_) {}
  }

  Future<void> onLocalServerRemoved(ServerProfile server) async {
    if (kIsWeb || server.type == MediaServerType.local) return;
    try {
      final store = ref.read(syncLocalStoreProvider);
      if (store == null) return;
      await store.recordServerDelete(computeServerSyncKey(server));
      if (ref.mounted && state.config.isConnected && state.config.syncServers) {
        scheduleAutoSync(delay: const Duration(seconds: 2));
      }
    } catch (_) {}
  }

  Future<void> onLocalManualBindingSaved(
    String serverId,
    String normalizedPath,
  ) async {
    if (kIsWeb) return;
    try {
      final store = ref.read(syncLocalStoreProvider);
      if (store == null) return;
      final servers = await ref.read(serversProvider.future);
      final server = servers.where((s) => s.id == serverId).firstOrNull;
      if (server == null || server.isDeviceLocalMount) return;
      await store.recordManualBindingSaved(
        computeServerSyncKey(server),
        normalizedPath,
      );
      if (ref.mounted &&
          state.config.isConnected &&
          state.config.syncMetadataBindings) {
        scheduleAutoSync(delay: const Duration(seconds: 2));
      }
    } catch (_) {}
  }

  Future<void> onLocalManualBindingCleared(
    String serverId,
    String normalizedPath,
  ) async {
    if (kIsWeb) return;
    try {
      final store = ref.read(syncLocalStoreProvider);
      if (store == null) return;
      final servers = await ref.read(serversProvider.future);
      final server = servers.where((s) => s.id == serverId).firstOrNull;
      if (server == null || server.isDeviceLocalMount) return;
      await store.recordManualBindingCleared(
        computeServerSyncKey(server),
        normalizedPath,
      );
      if (ref.mounted &&
          state.config.isConnected &&
          state.config.syncMetadataBindings) {
        scheduleAutoSync(delay: const Duration(seconds: 2));
      }
    } catch (_) {}
  }

  void onAppResumed() {
    if (kIsWeb || !state.config.isConnected) return;
    if (state.error == GatewaySyncErrorKind.auth) return;
    final last = state.config.lastSyncedAt;
    if (last != null &&
        DateTime.now().toUtc().difference(last) < const Duration(seconds: 15)) {
      return;
    }
    scheduleAutoSync(delay: const Duration(seconds: 1));
  }

  void scheduleAutoSync({Duration delay = const Duration(seconds: 3)}) {
    if (kIsWeb || !state.config.isConnected) return;
    if (state.error == GatewaySyncErrorKind.auth) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(delay, () {
      if (!ref.mounted) return;
      unawaited(syncNow(manual: false));
    });
  }

  // ---------------------------------------------------------------------------
  // Bidirectional Sync Engine
  // ---------------------------------------------------------------------------

  Future<GatewaySyncResult?> syncNow({bool manual = false}) async {
    if (kIsWeb) return null;
    await ensureLoaded();
    if (!state.config.isConnected) return null;

    if (_inFlight != null) {
      _rerunRequested = true;
      return _inFlight;
    }

    final future = _runSync(manual: manual);
    _inFlight = future;
    try {
      return await future;
    } finally {
      _inFlight = null;
      if (_rerunRequested && ref.mounted && state.config.isConnected) {
        _rerunRequested = false;
        if (state.error != GatewaySyncErrorKind.auth) {
          scheduleAutoSync(delay: const Duration(seconds: 1));
        }
      }
    }
  }

  Future<GatewaySyncResult?> _runSync({required bool manual}) async {
    final cfg = state.config;
    if (!cfg.isConnected) return null;
    final localStore = ref.read(syncLocalStoreProvider);
    if (localStore == null) return null;

    if (!cfg.syncServers && !cfg.syncProgress && !cfg.syncMetadataBindings) {
      return null;
    }

    state = state.copyWith(syncing: true, clearError: true);
    try {
      final includeAll = cfg.lastSyncVersion == 0;
      final currentServers = await ref.read(serversProvider.future);
      final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;

      // 1. Collect local server changes & tombstones
      // Device-local mounts never participate in cross-device sync.
      final syncableServers = [
        for (final s in currentServers)
          if (!s.isDeviceLocalMount) s,
      ];
      final outgoingServers = <SyncServerRecord>[];
      final serverMeta = await localStore.loadServerMeta();
      final currentBySyncKey = <String, ServerProfile>{};
      for (final s in syncableServers) {
        currentBySyncKey[computeServerSyncKey(s)] = s;
      }

      if (cfg.syncServers) {
        for (final entry in currentBySyncKey.entries) {
          // Gateway-hosted local mounts are owned by the gateway; never push
          // local edits back to the gateway's server table.
          if (entry.value.type == MediaServerType.local) continue;
          final meta = serverMeta[entry.key];
          final shouldPush = includeAll || meta == null || meta.dirty;
          if (!shouldPush) continue;
          try {
            final payload = SyncServerPayload.fromProfile(
              entry.value,
              includeCredentials: cfg.syncCredentials,
            );
            outgoingServers.add(
              SyncServerRecord(
                syncKey: entry.key,
                updatedAtMs: meta?.updatedAtMs ?? nowMs,
                deleted: false,
                profile: payload,
              ),
            );
          } on FormatException {
            // Skip legacy malformed URLs rather than aborting the whole sync.
          }
        }
        for (final meta in serverMeta.values) {
          if (meta.deleted &&
              (includeAll || meta.dirty) &&
              !currentBySyncKey.containsKey(meta.syncKey)) {
            outgoingServers.add(
              SyncServerRecord(
                syncKey: meta.syncKey,
                updatedAtMs: meta.updatedAtMs,
                deleted: true,
              ),
            );
          }
        }
      }

      // 2. Collect local playback progress & per-series skip rules
      final collectedProgress = cfg.syncProgress
          ? await localStore.collectLocalProgress(
              syncableServers,
              includeAll: includeAll,
            )
          : const <CollectedProgressSyncItem>[];
      final outgoingSkipRules = cfg.syncProgress
          ? await localStore.collectSkipRules(
              syncableServers,
              includeAll: includeAll,
            )
          : const <SyncSkipRuleRecord>[];

      // 3. Collect manual metadata bindings & tombstones
      final metadataStore = await ref.read(metadataStoreFutureProvider.future);
      final outgoingBindings = cfg.syncMetadataBindings
          ? await localStore.collectManualBindings(
              syncableServers,
              metadataStore,
              includeAll: includeAll,
            )
          : const <SyncMetadataBindingRecord>[];

      // 4. Execute atomic bidirectional exchange with gateway
      final client = ref.read(gatewaySyncClientProvider);
      final response = await client.exchange(
        gatewayUrl: cfg.gatewayUrl,
        accessToken: cfg.accessToken,
        request: SyncExchangeRequest(
          sinceVersion: cfg.lastSyncVersion,
          syncServers: cfg.syncServers,
          syncCredentials: cfg.syncCredentials,
          syncProgress: cfg.syncProgress,
          syncMetadataBindings: cfg.syncMetadataBindings,
          servers: outgoingServers,
          progress: [for (final p in collectedProgress) p.record],
          metadataBindings: outgoingBindings,
          skipRules: outgoingSkipRules,
        ),
      );
      if (!ref.mounted) return null;

      // 5. Apply remote server updates
      var latestServers = await ref.read(serversProvider.future);
      var pulledServers = 0;
      if (cfg.syncServers && response.servers.isNotEmpty) {
        final merged = _mergeRemoteServers(
          current: latestServers,
          remoteRecords: response.servers,
          localMeta: serverMeta,
          applyCredentials: cfg.syncCredentials,
        );
        pulledServers = merged.changedCount;
        if (merged.changedCount > 0) {
          await ref
              .read(serversProvider.notifier)
              .applySyncedServers(merged.servers);
          latestServers = merged.servers;
        }
      }

      if (cfg.syncServers) {
        await localStore.markServersSynced(
          pushedSyncKeys: [for (final s in outgoingServers) s.syncKey],
          remoteUpdates: {
            for (final r in response.servers)
              r.syncKey: (updatedAtMs: r.updatedAtMs, deleted: r.deleted),
          },
        );
      }

      // 6. Apply remote progress & skip rule updates (using post-merge server list)
      var pulledProgress = 0;
      if (cfg.syncProgress) {
        pulledProgress = await localStore.applyRemoteProgress(
          response.progress,
          latestServers,
        );
        await localStore.markProgressClean(collectedProgress);
        if (pulledProgress > 0 && ref.mounted) {
          ref.invalidate(resumeItemsProvider);
        }
        final pulledSkipRules = await localStore.applyRemoteSkipRules(
          response.skipRules,
          latestServers,
        );
        await localStore.markSkipRulesClean(outgoingSkipRules, latestServers);
        if (pulledSkipRules > 0 && ref.mounted) {
          ref.read(skipRuleRevisionProvider.notifier).bump();
        }
      }

      // 7. Apply remote manual metadata bindings (using post-merge server list)
      var pulledBindings = 0;
      if (cfg.syncMetadataBindings) {
        pulledBindings = await localStore.applyRemoteManualBindings(
          response.metadataBindings,
          latestServers,
          metadataStore,
        );
        await localStore.markManualBindingsClean(outgoingBindings);
        if (pulledBindings > 0 && ref.mounted) {
          ref.read(metadataCacheRevisionProvider.notifier).bump();
        }
      }

      // 8. Persist updated sync cursor
      final updatedConfig = state.config.copyWith(
        lastSyncVersion: response.serverVersion,
        lastSyncedAtMs: DateTime.now().toUtc().millisecondsSinceEpoch,
      );
      await ref.read(gatewaySyncConfigRepositoryProvider).save(updatedConfig);

      final result = GatewaySyncResult(
        serverVersion: response.serverVersion,
        pushedServers: outgoingServers.length,
        pushedProgress: collectedProgress.length,
        pushedBindings: outgoingBindings.length,
        pulledServers: pulledServers,
        pulledProgress: pulledProgress,
        pulledBindings: pulledBindings,
      );
      if (ref.mounted) {
        state = state.copyWith(
          syncing: false,
          config: updatedConfig,
          clearError: true,
          lastResult: result,
        );
      }
      return result;
    } on GatewaySyncException catch (e) {
      _log.warning('Gateway sync failed (${e.kind.name})', e);
      if (ref.mounted) {
        state = state.copyWith(syncing: false, error: e.kind);
      }
      if (manual) rethrow;
      return null;
    } catch (e, st) {
      _log.warning('Gateway sync failed unexpectedly', e, st);
      if (ref.mounted) {
        state = state.copyWith(
          syncing: false,
          error: GatewaySyncErrorKind.server,
        );
      }
      if (manual) {
        throw const GatewaySyncException(GatewaySyncErrorKind.server);
      }
      return null;
    }
  }

  static ({List<ServerProfile> servers, int changedCount}) _mergeRemoteServers({
    required List<ServerProfile> current,
    required List<SyncServerRecord> remoteRecords,
    required Map<String, LocalServerSyncMeta> localMeta,
    required bool applyCredentials,
  }) {
    final result = List<ServerProfile>.from(current);
    final usedIds = {for (final s in result) s.id};
    var nextId = DateTime.now().microsecondsSinceEpoch;
    var changed = 0;

    for (final remote in remoteRecords) {
      final localIdx = result.indexWhere(
        (s) =>
            !s.isDeviceLocalMount && computeServerSyncKey(s) == remote.syncKey,
      );
      final localTs = localMeta[remote.syncKey]?.updatedAtMs ?? 0;

      if (remote.deleted) {
        if (localIdx >= 0 && remote.updatedAtMs >= localTs) {
          result.removeAt(localIdx);
          changed++;
        }
        continue;
      }

      final payload = remote.profile;
      if (payload == null) continue;

      if (localIdx >= 0) {
        if (remote.updatedAtMs < localTs) continue;
        final existing = result[localIdx];
        final updated = payload.toServerProfile(
          id: existing.id,
          existing: existing,
          applyCredentials: applyCredentials,
        );
        result[localIdx] = updated;
        changed++;
      } else {
        String id;
        do {
          id = (nextId++).toString();
        } while (!usedIds.add(id));
        final added = payload.toServerProfile(
          id: id,
          applyCredentials: applyCredentials,
        );
        result.add(added);
        changed++;
      }
    }

    return (servers: result, changedCount: changed);
  }
}

/// Web-side provider to view and revoke paired native sync devices from the
/// self-hosted gateway UI.
final webSyncDevicesProvider =
    AsyncNotifierProvider<WebSyncDevicesNotifier, List<SyncDeviceTokenInfo>>(
      WebSyncDevicesNotifier.new,
    );

class WebSyncDevicesNotifier extends AsyncNotifier<List<SyncDeviceTokenInfo>> {
  @override
  Future<List<SyncDeviceTokenInfo>> build() async {
    if (!kIsWeb) return const [];
    final authed = ref.watch(gatewayAuthProvider).value == true;
    if (!authed) return const [];
    return _fetch();
  }

  Future<List<SyncDeviceTokenInfo>> _fetch() async {
    final raw = await ref.read(gatewayApiProvider).request('GET', const [
      'sync',
      'tokens',
    ]);
    if (raw is! Map<String, dynamic> || raw['devices'] is! List) {
      return const [];
    }
    return [
      for (final item in raw['devices'] as List)
        if (item is Map<String, dynamic>) SyncDeviceTokenInfo.fromJson(item),
    ];
  }

  Future<void> refresh() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(_fetch);
  }

  Future<void> revoke(String tokenId) async {
    await ref.read(gatewayApiProvider).request('DELETE', [
      'sync',
      'tokens',
      tokenId,
    ]);
    if (!ref.mounted) return;
    final current = state.value ?? const <SyncDeviceTokenInfo>[];
    state = AsyncData([
      for (final d in current)
        if (d.id != tokenId) d,
    ]);
  }
}
