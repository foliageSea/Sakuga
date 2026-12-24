import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sakuga_media/data/sync/sync_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/app_exception.dart';
import '../../core/settings/settings.dart';
import '../../features/sync/gateway_sync_service.dart';
import '../gateway/gateway_auth.dart';
import '../gateway/gateway_servers.dart';
import 'server_config.dart';
import 'server_profile.dart';

abstract interface class ServerRepository {
  Future<List<ServerProfile>> load();
  Future<void> save(List<ServerProfile> servers);
}

class PreferencesServerRepository implements ServerRepository {
  PreferencesServerRepository(this.preferences);

  final SharedPreferencesAsync preferences;
  static const key = 'sakuga.servers.v1';

  @override
  Future<List<ServerProfile>> load() async {
    try {
      final raw = await preferences.getString(key);
      if (raw == null || raw.isEmpty) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map<String, dynamic>>()
          .map(ServerProfile.fromJson)
          .where((server) => server.id.isNotEmpty && server.baseUrl.isNotEmpty)
          .toList();
    } catch (_) {
      throw const AppException(FailureKind.storage);
    }
  }

  @override
  Future<void> save(List<ServerProfile> servers) async {
    try {
      await preferences.setString(
        key,
        jsonEncode(servers.map((server) => server.toJson()).toList()),
      );
    } catch (_) {
      throw const AppException(FailureKind.storage);
    }
  }
}

final serverRepositoryProvider = Provider<ServerRepository>(
  (ref) => PreferencesServerRepository(ref.watch(preferencesProvider)),
);

final serversProvider =
    AsyncNotifierProvider<ServersNotifier, List<ServerProfile>>(
      ServersNotifier.new,
    );

class ServersNotifier extends AsyncNotifier<List<ServerProfile>> {
  static const _devUrl = String.fromEnvironment('DEV_SERVER_URL');
  static const _devApiKey = String.fromEnvironment('DEV_SERVER_API_KEY');

  @override
  Future<List<ServerProfile>> build() async {
    if (kIsWeb) {
      final auth = ref.watch(gatewayAuthProvider);
      if (auth.value != true) return const [];
      return ref.watch(gatewayServerDirectoryProvider).load();
    }
    final stored = await ref.watch(serverRepositoryProvider).load();
    if (stored.isEmpty && _devUrl.isNotEmpty) {
      return [
        ServerProfile(
          id: 'dev',
          name: 'Dev',
          baseUrl: _devUrl,
          apiKey: _devApiKey,
        ),
      ];
    }
    return stored;
  }

  Future<void> add(ServerProfile server) async {
    final current = state.value ?? await future;
    await _save([...current, server]);
    if (!kIsWeb) {
      unawaited(ref.read(gatewaySyncProvider.notifier).onLocalServerUpsert(server));
    }
  }

  Future<void> upsert(ServerProfile server, {String? replacingId}) async {
    final current = state.value ?? await future;
    final targetId = replacingId ?? server.id;
    final previous = current.where((item) => item.id == targetId).firstOrNull;
    await _save([
      for (final item in current)
        if (item.id == targetId) server else item,
    ]);
    if (!kIsWeb) {
      final sync = ref.read(gatewaySyncProvider.notifier);
      if (previous != null &&
          computeServerSyncKey(previous) != computeServerSyncKey(server)) {
        unawaited(sync.onLocalServerRemoved(previous));
      }
      unawaited(sync.onLocalServerUpsert(server));
    }
  }

  /// Applies a server list produced by gateway sync without re-marking
  /// incoming entries as dirty local edits.
  Future<void> applySyncedServers(List<ServerProfile> servers) async {
    await _save(servers);
  }

  /// The first saved profile is the active server used by all media providers.
  Future<void> setActive(String id) async {
    final current = state.value ?? await future;
    final index = current.indexWhere((server) => server.id == id);
    if (index <= 0) return;
    if (kIsWeb) {
      await ref.read(gatewayServerDirectoryProvider).setActive(id);
      if (ref.mounted && ref.read(gatewayAuthProvider).value == true) {
        state = AsyncData([
          current[index],
          ...current.where((server) => server.id != id),
        ]);
      }
      return;
    }
    await _save([
      current[index],
      ...current.where((server) => server.id != id),
    ]);
  }

  Future<void> remove(String id) async {
    final current = state.value ?? await future;
    final removed = current.where((server) => server.id == id).firstOrNull;
    await _save(current.where((server) => server.id != id).toList());
    if (!kIsWeb && removed != null) {
      unawaited(
        ref.read(gatewaySyncProvider.notifier).onLocalServerRemoved(removed),
      );
    }
  }

  Future<ServerConfigMerge> importConfig(List<ServerProfile> incoming) async {
    final current = state.value ?? await future;
    final preview = previewServerConfigMerge(current, incoming);
    if (preview.added.isEmpty) return preview;

    final usedIds = current.map((server) => server.id).toSet();
    var nextId = DateTime.now().microsecondsSinceEpoch;
    final added = <ServerProfile>[];
    for (final server in preview.added) {
      String id;
      do {
        id = (nextId++).toString();
      } while (!usedIds.add(id));
      added.add(
        server.copyWith(
          id: id,
          // fnOS uses the local profile ID in place of a server-issued user ID.
          userId: server.type == MediaServerType.fnmovie
              ? (server.accessToken.isEmpty ? '' : id)
              : server.userId,
        ),
      );
    }
    await _save([...current, ...added]);
    if (!kIsWeb) {
      final sync = ref.read(gatewaySyncProvider.notifier);
      for (final server in added) {
        unawaited(sync.onLocalServerUpsert(server));
      }
    }
    return (added: added, skipped: preview.skipped);
  }

  Future<void> _save(List<ServerProfile> servers) async {
    if (kIsWeb) throw UnsupportedError('Use the gateway server directory');
    await ref.read(serverRepositoryProvider).save(servers);
    state = AsyncData(servers);
  }
}
