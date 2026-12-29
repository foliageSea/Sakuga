import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:sakuga_media/data/media_server/media_models.dart';
import 'package:sakuga_media/data/media_server/server_profile.dart';
import 'package:sakuga_media/data/metadata/metadata_models.dart';
import 'package:sakuga_media/data/sync/sync_models.dart';

import '../../core/http/api_error.dart';
import '../../core/security/security.dart';
import '../metadata/metadata_service.dart';
import '../playback/progress_store.dart';
import '../playback/skip_rule_store.dart';
import '../servers/server_directory.dart';

final _syncRandom = Random.secure();
final _syncTokenPattern = RegExp(r'^[A-Za-z0-9_-]{43}$');

String _generateSyncToken() {
  final bytes = Uint8List.fromList(
    List.generate(32, (_) => _syncRandom.nextInt(256)),
  );
  return base64Url.encode(bytes).replaceAll('=', '');
}

String _hashSyncToken(String token) =>
    crypto.sha256.convert(ascii.encode(token)).toString();

bool _constantTimeEqualStrings(String a, String b) {
  final left = utf8.encode(a);
  final right = utf8.encode(b);
  if (left.length != right.length) return false;
  var diff = 0;
  for (var i = 0; i < left.length; i++) {
    diff |= left[i] ^ right[i];
  }
  return diff == 0;
}

class _StoredSyncToken {
  const _StoredSyncToken({
    required this.id,
    required this.tokenHash,
    required this.deviceName,
    required this.createdAtMs,
    required this.lastUsedAtMs,
  });

  final String id;
  final String tokenHash;
  final String deviceName;
  final int createdAtMs;
  final int lastUsedAtMs;

  _StoredSyncToken withLastUsed(int ms) => _StoredSyncToken(
    id: id,
    tokenHash: tokenHash,
    deviceName: deviceName,
    createdAtMs: createdAtMs,
    lastUsedAtMs: ms,
  );

  String encode() => jsonEncode({
    'id': id,
    'tokenHash': tokenHash,
    'deviceName': deviceName,
    'createdAtMs': createdAtMs,
    'lastUsedAtMs': lastUsedAtMs,
  });

  static _StoredSyncToken parse(String raw) {
    final map = jsonDecode(raw) as Map<String, dynamic>;
    return _StoredSyncToken(
      id: map['id'] as String,
      tokenHash: map['tokenHash'] as String,
      deviceName: map['deviceName'] as String,
      createdAtMs: map['createdAtMs'] as int,
      lastUsedAtMs: map['lastUsedAtMs'] as int,
    );
  }

  SyncDeviceTokenInfo toPublic({bool current = false}) => SyncDeviceTokenInfo(
    id: id,
    deviceName: deviceName,
    createdAtMs: createdAtMs,
    lastUsedAtMs: lastUsedAtMs,
    current: current,
  );
}

class _ServerSyncMeta {
  const _ServerSyncMeta({
    required this.syncKey,
    required this.version,
    required this.updatedAtMs,
    required this.deleted,
  });

  final String syncKey;
  final int version;
  final int updatedAtMs;
  final bool deleted;

  String encode() => jsonEncode({
    'syncKey': syncKey,
    'version': version,
    'updatedAtMs': updatedAtMs,
    'deleted': deleted,
  });

  static _ServerSyncMeta parse(String raw) {
    final map = jsonDecode(raw) as Map<String, dynamic>;
    return _ServerSyncMeta(
      syncKey: map['syncKey'] as String,
      version: map['version'] as int,
      updatedAtMs: map['updatedAtMs'] as int,
      deleted: map['deleted'] == true,
    );
  }
}

class _ProgressSyncMeta {
  const _ProgressSyncMeta({
    required this.serverSyncKey,
    required this.itemId,
    required this.version,
    required this.positionMs,
    required this.completed,
    required this.updatedAtMs,
  });

  final String serverSyncKey;
  final String itemId;
  final int version;
  final int positionMs;
  final bool completed;
  final int updatedAtMs;

  String encode() => jsonEncode({
    'serverSyncKey': serverSyncKey,
    'itemId': itemId,
    'version': version,
    'positionMs': positionMs,
    'completed': completed,
    'updatedAtMs': updatedAtMs,
  });

  static _ProgressSyncMeta parse(String raw) {
    final map = jsonDecode(raw) as Map<String, dynamic>;
    return _ProgressSyncMeta(
      serverSyncKey: map['serverSyncKey'] as String,
      itemId: map['itemId'] as String,
      version: map['version'] as int,
      positionMs: map['positionMs'] as int,
      completed: map['completed'] == true,
      updatedAtMs: map['updatedAtMs'] as int,
    );
  }

  SyncProgressRecord toRecord() => SyncProgressRecord(
    serverSyncKey: serverSyncKey,
    itemId: itemId,
    positionMs: positionMs,
    completed: completed,
    updatedAtMs: updatedAtMs,
  );
}

class _BindingSyncMeta {
  const _BindingSyncMeta({
    required this.serverSyncKey,
    required this.normalizedPath,
    required this.version,
    required this.updatedAtMs,
    required this.deleted,
    this.provider,
    this.externalId,
    this.mediaKind,
    this.seasonNumber,
    this.backdropUrl,
  });

  final String serverSyncKey;
  final String normalizedPath;
  final int version;
  final int updatedAtMs;
  final bool deleted;
  final MetadataProviderKind? provider;
  final String? externalId;
  final MetadataMediaKind? mediaKind;
  final int? seasonNumber;
  final String? backdropUrl;

  String encode() => jsonEncode({
    'serverSyncKey': serverSyncKey,
    'normalizedPath': normalizedPath,
    'version': version,
    'updatedAtMs': updatedAtMs,
    'deleted': deleted,
    if (!deleted && provider != null) 'provider': provider!.name,
    if (!deleted && externalId != null) 'externalId': externalId,
    if (!deleted && mediaKind != null) 'mediaKind': mediaKind!.name,
    if (!deleted && seasonNumber != null) 'seasonNumber': seasonNumber,
    if (!deleted && backdropUrl != null) 'backdropUrl': backdropUrl,
  });

  static _BindingSyncMeta parse(String raw) {
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final deleted = map['deleted'] == true;
    final providerRaw = map['provider'] as String?;
    final kindRaw = map['mediaKind'] as String?;
    return _BindingSyncMeta(
      serverSyncKey: map['serverSyncKey'] as String,
      normalizedPath: map['normalizedPath'] as String,
      version: map['version'] as int,
      updatedAtMs: map['updatedAtMs'] as int,
      deleted: deleted,
      provider: providerRaw == null
          ? null
          : MetadataProviderKind.values
                .where((p) => p.name == providerRaw)
                .firstOrNull,
      externalId: map['externalId'] as String?,
      mediaKind: kindRaw == null
          ? null
          : MetadataMediaKind.values
                .where((k) => k.name == kindRaw)
                .firstOrNull,
      seasonNumber: map['seasonNumber'] as int?,
      backdropUrl: map['backdropUrl'] as String?,
    );
  }

  SyncMetadataBindingRecord toRecord() => SyncMetadataBindingRecord(
    serverSyncKey: serverSyncKey,
    normalizedPath: normalizedPath,
    updatedAtMs: updatedAtMs,
    deleted: deleted,
    provider: provider,
    externalId: externalId,
    mediaKind: mediaKind,
    seasonNumber: seasonNumber,
    backdropUrl: backdropUrl,
  );
}

class _SkipRuleSyncMeta {
  const _SkipRuleSyncMeta({
    required this.serverSyncKey,
    required this.seriesId,
    required this.version,
    required this.updatedAtMs,
    required this.deleted,
    this.introSeconds,
    this.outroSeconds,
  });

  final String serverSyncKey;
  final String seriesId;
  final int version;
  final int updatedAtMs;
  final bool deleted;
  final int? introSeconds;
  final int? outroSeconds;

  String encode() => jsonEncode({
    'serverSyncKey': serverSyncKey,
    'seriesId': seriesId,
    'version': version,
    'updatedAtMs': updatedAtMs,
    'deleted': deleted,
    if (!deleted && introSeconds != null && introSeconds! > 0)
      'introSeconds': introSeconds,
    if (!deleted && outroSeconds != null && outroSeconds! > 0)
      'outroSeconds': outroSeconds,
  });

  static _SkipRuleSyncMeta parse(String raw) {
    final map = jsonDecode(raw) as Map<String, dynamic>;
    final deleted = map['deleted'] == true;
    return _SkipRuleSyncMeta(
      serverSyncKey: map['serverSyncKey'] as String,
      seriesId: map['seriesId'] as String,
      version: map['version'] as int,
      updatedAtMs: map['updatedAtMs'] as int,
      deleted: deleted,
      introSeconds: deleted ? null : map['introSeconds'] as int?,
      outroSeconds: deleted ? null : map['outroSeconds'] as int?,
    );
  }

  SyncSkipRuleRecord toRecord() => SyncSkipRuleRecord(
    serverSyncKey: serverSyncKey,
    seriesId: seriesId,
    updatedAtMs: updatedAtMs,
    deleted: deleted,
    introSeconds: deleted ? null : introSeconds,
    outroSeconds: deleted ? null : outroSeconds,
  );
}

/// Manages Native-to-Gateway bidirectional synchronization:
/// - Independent durable Bearer Sync Tokens (hashed at rest in [EncryptedStore])
/// - Incremental versioned exchange of server configurations, local playback
///   progress (Ugreen / WebDAV / OpenList / future SMB), manual metadata
///   bindings, and per-series skip intro/outro rules between native clients
///   and the self-hosted gateway.
class SyncService {
  SyncService._({
    required EncryptedStore store,
    required ServerDirectory directory,
    required ProgressStore progress,
    required SkipRuleStore skipRules,
    required MetadataService metadata,
    required DateTime Function() now,
    required int version,
    required Map<String, _StoredSyncToken> tokens,
    required Map<String, _ServerSyncMeta> serverMeta,
    required Map<String, _ProgressSyncMeta> progressMeta,
    required Map<String, _BindingSyncMeta> bindingMeta,
    required Map<String, _SkipRuleSyncMeta> skipRuleMeta,
    required String gatewayInstanceId,
  }) : _store = store,
       _directory = directory,
       _progress = progress,
       _skipRules = skipRules,
       _metadata = metadata,
       _now = now,
       _version = version,
       _tokens = tokens,
       _serverMeta = serverMeta,
       _progressMeta = progressMeta,
       _bindingMeta = bindingMeta,
       _skipRuleMeta = skipRuleMeta,
       _gatewayInstanceId = gatewayInstanceId;

  static const _nsMeta = 'sync_meta';
  static const _nsTokens = 'sync_tokens';
  static const _nsServers = 'sync_servers';
  static const _nsProgress = 'sync_progress';
  static const _nsBindings = 'sync_bindings';
  static const _nsSkipRules = 'sync_skip_rules';
  static const _versionKey = 'version';
  static const _maxTokens = 64;

  final EncryptedStore _store;
  final ServerDirectory _directory;
  final ProgressStore _progress;
  final SkipRuleStore _skipRules;
  final MetadataService _metadata;
  final DateTime Function() _now;
  final String _gatewayInstanceId;
  final _queue = SerialQueue();

  int _version;
  final Map<String, _StoredSyncToken> _tokens;
  final Map<String, _ServerSyncMeta> _serverMeta;
  final Map<String, _ProgressSyncMeta> _progressMeta;
  final Map<String, _BindingSyncMeta> _bindingMeta;
  final Map<String, _SkipRuleSyncMeta> _skipRuleMeta;

  bool isTokenIdActive(String id) => _tokens.containsKey(id);

  static Future<SyncService> open({
    required EncryptedStore store,
    required ServerDirectory directory,
    required ProgressStore progress,
    SkipRuleStore? skipRules,
    required MetadataService metadata,
    String gatewayInstanceId = '',
    DateTime Function()? clock,
  }) async {
    final resolvedSkipRules = skipRules ?? SkipRuleStore(store);
    final now = clock ?? () => DateTime.now().toUtc();
    final versionRaw = await store.load(_nsMeta, _versionKey);
    var version = versionRaw == null ? 0 : (int.tryParse(versionRaw) ?? 0);

    final tokens = <String, _StoredSyncToken>{};
    for (final entry in (await store.loadAll(_nsTokens)).entries) {
      try {
        final parsed = _StoredSyncToken.parse(entry.value);
        tokens[parsed.id] = parsed;
      } catch (_) {}
    }

    final serverMeta = <String, _ServerSyncMeta>{};
    for (final entry in (await store.loadAll(_nsServers)).entries) {
      try {
        final parsed = _ServerSyncMeta.parse(entry.value);
        serverMeta[parsed.syncKey] = parsed;
      } catch (_) {}
    }

    final progressMeta = <String, _ProgressSyncMeta>{};
    for (final entry in (await store.loadAll(_nsProgress)).entries) {
      try {
        final parsed = _ProgressSyncMeta.parse(entry.value);
        progressMeta[encodeCompositeSyncKey(
              parsed.serverSyncKey,
              parsed.itemId,
            )] =
            parsed;
      } catch (_) {}
    }

    final bindingMeta = <String, _BindingSyncMeta>{};
    for (final entry in (await store.loadAll(_nsBindings)).entries) {
      try {
        final parsed = _BindingSyncMeta.parse(entry.value);
        bindingMeta[encodeCompositeSyncKey(
              parsed.serverSyncKey,
              parsed.normalizedPath,
            )] =
            parsed;
      } catch (_) {}
    }

    final skipRuleMeta = <String, _SkipRuleSyncMeta>{};
    for (final entry in (await store.loadAll(_nsSkipRules)).entries) {
      try {
        final parsed = _SkipRuleSyncMeta.parse(entry.value);
        skipRuleMeta[encodeCompositeSyncKey(
              parsed.serverSyncKey,
              parsed.seriesId,
            )] =
            parsed;
      } catch (_) {}
    }

    final service = SyncService._(
      store: store,
      directory: directory,
      progress: progress,
      skipRules: resolvedSkipRules,
      metadata: metadata,
      now: now,
      version: version,
      tokens: tokens,
      serverMeta: serverMeta,
      progressMeta: progressMeta,
      bindingMeta: bindingMeta,
      skipRuleMeta: skipRuleMeta,
      gatewayInstanceId: gatewayInstanceId,
    );

    // Seed metadata for any pre-existing gateway servers, local progress, or
    // manual metadata bindings created before SyncService was enabled.
    await service._seedExistingGatewayData();
    return service;
  }

  Future<void> _seedExistingGatewayData() async {
    final nowMs = _now().toUtc().millisecondsSinceEpoch;
    var dirtyVersion = false;

    for (final bound in _directory.servers) {
      final syncKey = computeServerSyncKey(bound.profile);
      if (!_serverMeta.containsKey(syncKey) ||
          _serverMeta[syncKey]!.deleted) {
        final v = ++_version;
        dirtyVersion = true;
        final meta = _ServerSyncMeta(
          syncKey: syncKey,
          version: v,
          updatedAtMs: nowMs,
          deleted: false,
        );
        _serverMeta[syncKey] = meta;
        await _store.save(_nsServers, syncKey, meta.encode());
      }

      if (!bound.profile.type.syncsPlaybackProgress) {
        final existingProgress = await _progress.entries(bound);
        for (final entry in existingProgress.entries) {
          final composite = encodeCompositeSyncKey(syncKey, entry.key);
          final updatedAtMs = entry.value.updatedAt.toUtc().millisecondsSinceEpoch;
          final current = _progressMeta[composite];
          if (current == null || updatedAtMs > current.updatedAtMs) {
            final v = ++_version;
            dirtyVersion = true;
            final meta = _ProgressSyncMeta(
              serverSyncKey: syncKey,
              itemId: entry.key,
              version: v,
              positionMs: entry.value.position.inMilliseconds,
              completed: entry.value.completed,
              updatedAtMs: updatedAtMs,
            );
            _progressMeta[composite] = meta;
            await _store.save(_nsProgress, composite, meta.encode());
          }
        }
      }

      if (bound.profile.type.supportsDirectoryMetadata) {
        final manuals = _metadata.store.listManualBindings(serverId: bound.id);
        for (final b in manuals) {
          final composite = encodeCompositeSyncKey(syncKey, b.normalizedPath);
          final updatedAtMs = b.updatedAt.toUtc().millisecondsSinceEpoch;
          final current = _bindingMeta[composite];
          if (current == null || updatedAtMs > current.updatedAtMs) {
            final v = ++_version;
            dirtyVersion = true;
            final meta = _BindingSyncMeta(
              serverSyncKey: syncKey,
              normalizedPath: b.normalizedPath,
              version: v,
              updatedAtMs: updatedAtMs,
              deleted: false,
              provider: b.provider,
              externalId: b.externalId,
              mediaKind: b.mediaKind,
              seasonNumber: b.seasonNumber,
              backdropUrl: b.backdropUrl,
            );
            _bindingMeta[composite] = meta;
            await _store.save(_nsBindings, composite, meta.encode());
          }
        }
      }
      final existingRules = await _skipRules.entries(bound);
      for (final entry in existingRules.entries) {
        final composite = encodeCompositeSyncKey(syncKey, entry.key);
        final current = _skipRuleMeta[composite];
        if (current == null || entry.value.updatedAtMs > current.updatedAtMs) {
          final v = ++_version;
          dirtyVersion = true;
          final meta = _SkipRuleSyncMeta(
            serverSyncKey: syncKey,
            seriesId: entry.key,
            version: v,
            updatedAtMs: entry.value.updatedAtMs,
            deleted: false,
            introSeconds: entry.value.introSeconds,
            outroSeconds: entry.value.outroSeconds,
          );
          _skipRuleMeta[composite] = meta;
          await _store.save(_nsSkipRules, composite, meta.encode());
        }
      }
    }

    if (dirtyVersion) {
      await _persistVersion();
    }
  }

  Future<void> _persistVersion() =>
      _store.save(_nsMeta, _versionKey, _version.toString());

  int _bumpVersion() => ++_version;

  // ---------------------------------------------------------------------------
  // Device Sync Tokens
  // ---------------------------------------------------------------------------

  Future<({SyncDeviceTokenInfo device, String token})> issueToken(
    String deviceName,
  ) => _queue.run(() async {
    final cleaned = deviceName.trim();
    if (cleaned.isEmpty || cleaned.length > 128) {
      throw ApiError.invalid;
    }
    if (_tokens.length >= _maxTokens) {
      throw const ApiError(429, 'rateLimited');
    }
    final nowMs = _now().toUtc().millisecondsSinceEpoch;
    final id = newToken();
    final rawToken = _generateSyncToken();
    final stored = _StoredSyncToken(
      id: id,
      tokenHash: _hashSyncToken(rawToken),
      deviceName: cleaned,
      createdAtMs: nowMs,
      lastUsedAtMs: nowMs,
    );
    await _store.save(_nsTokens, id, stored.encode());
    _tokens[id] = stored;
    return (device: stored.toPublic(current: true), token: rawToken);
  });

  /// Extracts and verifies an `Authorization: Bearer <token>` header.
  /// Returns the matching device info or `null` if absent/invalid.
  Future<SyncDeviceTokenInfo?> authenticateBearer(HttpRequest request) async {
    final header = request.headers.value(HttpHeaders.authorizationHeader);
    if (header == null) return null;
    const prefix = 'Bearer ';
    if (!header.startsWith(prefix)) return null;
    final rawToken = header.substring(prefix.length).trim();
    if (!_syncTokenPattern.hasMatch(rawToken)) return null;
    final candidateHash = _hashSyncToken(rawToken);

    _StoredSyncToken? match;
    for (final stored in _tokens.values) {
      if (_constantTimeEqualStrings(stored.tokenHash, candidateHash)) {
        match = stored;
      }
    }
    if (match == null) return null;

    final nowMs = _now().toUtc().millisecondsSinceEpoch;
    // Throttle persisting lastUsedAtMs to once per minute to reduce write churn.
    if (nowMs - match.lastUsedAtMs >= 60 * 1000) {
      final updated = match.withLastUsed(nowMs);
      await _queue.run(() async {
        if (!_tokens.containsKey(updated.id)) return;
        _tokens[updated.id] = updated;
        await _store.save(_nsTokens, updated.id, updated.encode());
      });
      return updated.toPublic(current: true);
    }
    return match.toPublic(current: true);
  }

  List<SyncDeviceTokenInfo> listTokens({String? currentId}) {
    final list = [
      for (final t in _tokens.values)
        t.toPublic(current: currentId != null && t.id == currentId),
    ]..sort((a, b) => b.lastUsedAtMs.compareTo(a.lastUsedAtMs));
    return list;
  }

  Future<void> revokeToken(String id) => _queue.run(() async {
    if (!_tokens.containsKey(id)) throw ApiError.notFound;
    await _store.delete(_nsTokens, id);
    _tokens.remove(id);
  });

  // ---------------------------------------------------------------------------
  // Gateway-side Web Activity Hooks
  // ---------------------------------------------------------------------------

  Future<void> recordServerSaved(BoundServer server) => _queue.run(() async {
    final syncKey = computeServerSyncKey(server.profile);
    final nowMs = _now().toUtc().millisecondsSinceEpoch;
    final meta = _ServerSyncMeta(
      syncKey: syncKey,
      version: _bumpVersion(),
      updatedAtMs: nowMs,
      deleted: false,
    );
    _serverMeta[syncKey] = meta;
    await _store.save(_nsServers, syncKey, meta.encode());
    await _persistVersion();
    await _hydrateOrphanDataForServer(server, syncKey);
  });

  Future<void> recordImportedServers() => _queue.run(() async {
    final nowMs = _now().toUtc().millisecondsSinceEpoch;
    var dirty = false;
    for (final bound in _directory.servers) {
      final syncKey = computeServerSyncKey(bound.profile);
      final existing = _serverMeta[syncKey];
      if (existing != null && !existing.deleted) continue;
      final meta = _ServerSyncMeta(
        syncKey: syncKey,
        version: _bumpVersion(),
        updatedAtMs: nowMs,
        deleted: false,
      );
      _serverMeta[syncKey] = meta;
      await _store.save(_nsServers, syncKey, meta.encode());
      await _hydrateOrphanDataForServer(bound, syncKey);
      dirty = true;
    }
    if (dirty) await _persistVersion();
  });

  Future<void> recordServerRemoved(BoundServer server) => _queue.run(() async {
    final syncKey = computeServerSyncKey(server.profile);
    final nowMs = _now().toUtc().millisecondsSinceEpoch;
    final meta = _ServerSyncMeta(
      syncKey: syncKey,
      version: _bumpVersion(),
      updatedAtMs: nowMs,
      deleted: true,
    );
    _serverMeta[syncKey] = meta;
    await _store.save(_nsServers, syncKey, meta.encode());
    await _persistVersion();
  });

  Future<void> recordProgressSaved(
    BoundServer server,
    String itemId,
    ProgressEntry entry,
  ) async {
    if (server.profile.type.syncsPlaybackProgress) return;
    await _queue.run(() async {
      final syncKey = computeServerSyncKey(server.profile);
      final composite = encodeCompositeSyncKey(syncKey, itemId);
      final updatedAtMs = entry.updatedAt.toUtc().millisecondsSinceEpoch;
      final meta = _ProgressSyncMeta(
        serverSyncKey: syncKey,
        itemId: itemId,
        version: _bumpVersion(),
        positionMs: entry.position.inMilliseconds,
        completed: entry.completed,
        updatedAtMs: updatedAtMs,
      );
      _progressMeta[composite] = meta;
      await _store.save(_nsProgress, composite, meta.encode());
      await _persistVersion();
    });
  }

  Future<void> recordManualBindingSaved(
    BoundServer server,
    String normalizedPath,
  ) async {
    if (!server.profile.type.supportsDirectoryMetadata) return;
    final binding = _metadata.store.getBinding(server.id, normalizedPath);
    if (binding == null || binding.matchSource != MetadataMatchSource.manual) {
      return;
    }
    await _queue.run(() async {
      final syncKey = computeServerSyncKey(server.profile);
      final composite = encodeCompositeSyncKey(syncKey, binding.normalizedPath);
      final meta = _BindingSyncMeta(
        serverSyncKey: syncKey,
        normalizedPath: binding.normalizedPath,
        version: _bumpVersion(),
        updatedAtMs: binding.updatedAt.toUtc().millisecondsSinceEpoch,
        deleted: false,
        provider: binding.provider,
        externalId: binding.externalId,
        mediaKind: binding.mediaKind,
        seasonNumber: binding.seasonNumber,
        backdropUrl: binding.backdropUrl,
      );
      _bindingMeta[composite] = meta;
      await _store.save(_nsBindings, composite, meta.encode());
      await _persistVersion();
    });
  }

  Future<void> recordManualBindingCleared(
    BoundServer server,
    String normalizedPath,
  ) async {
    if (!server.profile.type.supportsDirectoryMetadata) return;
    await _queue.run(() async {
      final syncKey = computeServerSyncKey(server.profile);
      final composite = encodeCompositeSyncKey(syncKey, normalizedPath);
      final nowMs = _now().toUtc().millisecondsSinceEpoch;
      final meta = _BindingSyncMeta(
        serverSyncKey: syncKey,
        normalizedPath: normalizedPath,
        version: _bumpVersion(),
        updatedAtMs: nowMs,
        deleted: true,
      );
      _bindingMeta[composite] = meta;
      await _store.save(_nsBindings, composite, meta.encode());
      await _persistVersion();
    });
  }

  Future<void> recordSkipRuleSaved(
    BoundServer server,
    SeriesSkipRule rule,
  ) async {
    await _queue.run(() async {
      final syncKey = computeServerSyncKey(server.profile);
      final composite = encodeCompositeSyncKey(syncKey, rule.seriesId);
      final meta = _SkipRuleSyncMeta(
        serverSyncKey: syncKey,
        seriesId: rule.seriesId,
        version: _bumpVersion(),
        updatedAtMs: rule.updatedAtMs,
        deleted: false,
        introSeconds: rule.introSeconds,
        outroSeconds: rule.outroSeconds,
      );
      _skipRuleMeta[composite] = meta;
      await _store.save(_nsSkipRules, composite, meta.encode());
      await _persistVersion();
    });
  }

  Future<void> recordSkipRuleDeleted(
    BoundServer server,
    String seriesId,
  ) async {
    await _queue.run(() async {
      final syncKey = computeServerSyncKey(server.profile);
      final composite = encodeCompositeSyncKey(syncKey, seriesId);
      final nowMs = _now().toUtc().millisecondsSinceEpoch;
      final meta = _SkipRuleSyncMeta(
        serverSyncKey: syncKey,
        seriesId: seriesId,
        version: _bumpVersion(),
        updatedAtMs: nowMs,
        deleted: true,
      );
      _skipRuleMeta[composite] = meta;
      await _store.save(_nsSkipRules, composite, meta.encode());
      await _persistVersion();
    });
  }

  // ---------------------------------------------------------------------------
  // Sync Status & Bidirectional Exchange
  // ---------------------------------------------------------------------------

  SyncStatusSummary status(SyncDeviceTokenInfo device) {
    final activeServers = _serverMeta.values.where((m) => !m.deleted).length;
    final activeBindings = _bindingMeta.values.where((m) => !m.deleted).length;
    return SyncStatusSummary(
      deviceId: device.id,
      deviceName: device.deviceName,
      serverVersion: _version,
      serverTimeMs: _now().toUtc().millisecondsSinceEpoch,
      serverCount: activeServers,
      progressCount: _progressMeta.length,
      manualBindingCount: activeBindings,
    );
  }

  Future<SyncExchangeResponse> exchange(
    SyncExchangeRequest request, {
    required void Function(BoundServer) invalidateServer,
  }) => _queue.run(() async {
    var appliedServers = 0;
    var appliedProgress = 0;
    var appliedBindings = 0;
    var appliedSkipRules = 0;
    var versionDirty = false;

    final clientWinningServers = <String>{};
    final clientWinningProgress = <String>{};
    final clientWinningBindings = <String>{};
    final clientWinningSkipRules = <String>{};

    // 1. Merge incoming servers
    if (request.syncServers) {
      for (final incoming in request.servers) {
        // Gateway is the sole authority for its own local mounts; never allow
        // remote sync clients to inject, modify, or delete local mounts.
        if (incoming.syncKey.startsWith('local|') ||
            incoming.profile?.type == MediaServerType.local) {
          continue;
        }
        final existing = _serverMeta[incoming.syncKey];
        final shouldApply =
            existing == null || incoming.updatedAtMs > existing.updatedAtMs;
        if (!shouldApply) continue;

        if (incoming.deleted) {
          final removed = await _directory.syncRemoveBySyncKey(
            incoming.syncKey,
            invalidate: invalidateServer,
          );
          if (removed != null) {
            _metadata.clearServerCache(removed.id);
          }
          final meta = _ServerSyncMeta(
            syncKey: incoming.syncKey,
            version: _bumpVersion(),
            updatedAtMs: incoming.updatedAtMs,
            deleted: true,
          );
          _serverMeta[incoming.syncKey] = meta;
          await _store.save(_nsServers, incoming.syncKey, meta.encode());
          versionDirty = true;
          appliedServers++;
          clientWinningServers.add(incoming.syncKey);
        } else if (incoming.profile != null) {
          final saved = await _directory.syncUpsert(
            incoming.profile!,
            applyCredentials: request.syncCredentials,
            invalidate: invalidateServer,
          );
          final meta = _ServerSyncMeta(
            syncKey: incoming.syncKey,
            version: _bumpVersion(),
            updatedAtMs: incoming.updatedAtMs,
            deleted: false,
          );
          _serverMeta[incoming.syncKey] = meta;
          await _store.save(_nsServers, incoming.syncKey, meta.encode());
          await _hydrateOrphanDataForServer(saved, incoming.syncKey);
          versionDirty = true;
          appliedServers++;
          clientWinningServers.add(incoming.syncKey);
        }
      }
    }

    // 2. Merge incoming local playback progress (Ugreen / WebDAV / OpenList / SMB)
    if (request.syncProgress) {
      for (final incoming in request.progress) {
        final composite = encodeCompositeSyncKey(
          incoming.serverSyncKey,
          incoming.itemId,
        );
        final existing = _progressMeta[composite];
        final shouldApply =
            existing == null || incoming.updatedAtMs > existing.updatedAtMs;
        if (!shouldApply) continue;

        final bound = _directory.findBySyncKey(incoming.serverSyncKey);
        if (bound != null && bound.profile.type.syncsPlaybackProgress) {
          continue;
        }
        if (bound != null) {
          await _progress.save(
            bound,
            incoming.itemId,
            ProgressEntry(
              Duration(milliseconds: incoming.positionMs),
              incoming.completed,
              DateTime.fromMillisecondsSinceEpoch(
                incoming.updatedAtMs,
                isUtc: true,
              ),
            ),
            notifySync: false,
          );
        }
        final meta = _ProgressSyncMeta(
          serverSyncKey: incoming.serverSyncKey,
          itemId: incoming.itemId,
          version: _bumpVersion(),
          positionMs: incoming.positionMs,
          completed: incoming.completed,
          updatedAtMs: incoming.updatedAtMs,
        );
        _progressMeta[composite] = meta;
        await _store.save(_nsProgress, composite, meta.encode());
        versionDirty = true;
        appliedProgress++;
        clientWinningProgress.add(composite);
      }
    }

    // 3. Merge incoming manual metadata bindings & clear-match tombstones
    if (request.syncMetadataBindings) {
      for (final incoming in request.metadataBindings) {
        final composite = encodeCompositeSyncKey(
          incoming.serverSyncKey,
          incoming.normalizedPath,
        );
        final existing = _bindingMeta[composite];
        final shouldApply =
            existing == null || incoming.updatedAtMs > existing.updatedAtMs;
        if (!shouldApply) continue;

        final bound = _directory.findBySyncKey(incoming.serverSyncKey);
        if (bound != null && bound.profile.type.supportsDirectoryMetadata) {
          if (incoming.deleted) {
            _metadata.store.deleteBinding(bound.id, incoming.normalizedPath);
          } else {
            _metadata.store.saveBinding(
              MetadataBinding(
                serverId: bound.id,
                normalizedPath: incoming.normalizedPath,
                provider: incoming.provider,
                externalId: incoming.externalId,
                mediaKind: incoming.mediaKind!,
                seasonNumber: incoming.seasonNumber,
                matchSource: MetadataMatchSource.manual,
                backdropUrl: incoming.backdropUrl,
                updatedAt: DateTime.fromMillisecondsSinceEpoch(
                  incoming.updatedAtMs,
                  isUtc: true,
                ),
                expiresAt: null,
              ),
            );
          }
        }
        final meta = _BindingSyncMeta(
          serverSyncKey: incoming.serverSyncKey,
          normalizedPath: incoming.normalizedPath,
          version: _bumpVersion(),
          updatedAtMs: incoming.updatedAtMs,
          deleted: incoming.deleted,
          provider: incoming.provider,
          externalId: incoming.externalId,
          mediaKind: incoming.mediaKind,
          seasonNumber: incoming.seasonNumber,
          backdropUrl: incoming.backdropUrl,
        );
        _bindingMeta[composite] = meta;
        await _store.save(_nsBindings, composite, meta.encode());
        versionDirty = true;
        appliedBindings++;
        clientWinningBindings.add(composite);
      }
    }

    // 3b. Merge incoming per-series skip intro/outro rules
    if (request.syncProgress) {
      for (final incoming in request.skipRules) {
        final composite = encodeCompositeSyncKey(
          incoming.serverSyncKey,
          incoming.seriesId,
        );
        final existing = _skipRuleMeta[composite];
        final shouldApply =
            existing == null || incoming.updatedAtMs > existing.updatedAtMs;
        if (!shouldApply) continue;

        final bound = _directory.findBySyncKey(incoming.serverSyncKey);
        if (bound != null) {
          if (incoming.deleted) {
            await _skipRules.delete(
              bound,
              incoming.seriesId,
              notifySync: false,
            );
          } else {
            await _skipRules.save(
              bound,
              SeriesSkipRule(
                serverId: bound.id,
                seriesId: incoming.seriesId,
                introSeconds: incoming.introSeconds,
                outroSeconds: incoming.outroSeconds,
                updatedAtMs: incoming.updatedAtMs,
              ),
              notifySync: false,
            );
          }
        }
        final meta = _SkipRuleSyncMeta(
          serverSyncKey: incoming.serverSyncKey,
          seriesId: incoming.seriesId,
          version: _bumpVersion(),
          updatedAtMs: incoming.updatedAtMs,
          deleted: incoming.deleted,
          introSeconds: incoming.introSeconds,
          outroSeconds: incoming.outroSeconds,
        );
        _skipRuleMeta[composite] = meta;
        await _store.save(_nsSkipRules, composite, meta.encode());
        versionDirty = true;
        appliedSkipRules++;
        clientWinningSkipRules.add(composite);
      }
    }

    if (versionDirty) {
      await _persistVersion();
    }

    // 4. Build delta response for records newer than sinceVersion (excluding
    //    records that this very client just won, while returning records where
    //    the server had a newer winner than the client's push).
    final outgoingServers = <SyncServerRecord>[];
    if (request.syncServers) {
      final clientRejectedKeys = <String>{
        for (final r in request.servers)
          if (!clientWinningServers.contains(r.syncKey)) r.syncKey,
      };
      for (final meta in _serverMeta.values) {
        final include =
            (meta.version > request.sinceVersion &&
                !clientWinningServers.contains(meta.syncKey)) ||
            clientRejectedKeys.contains(meta.syncKey);
        if (!include) continue;
        if (meta.deleted) {
          outgoingServers.add(
            SyncServerRecord(
              syncKey: meta.syncKey,
              updatedAtMs: meta.updatedAtMs,
              deleted: true,
            ),
          );
        } else {
          final bound = _directory.findBySyncKey(meta.syncKey);
          if (bound == null) continue;
          outgoingServers.add(
            SyncServerRecord(
              syncKey: meta.syncKey,
              updatedAtMs: meta.updatedAtMs,
              deleted: false,
              profile: SyncServerPayload.fromProfile(
                bound.profile,
                includeCredentials: request.syncCredentials,
                overrideGatewayServerId:
                    bound.profile.type == MediaServerType.local
                    ? bound.id
                    : null,
                overrideGatewayInstanceId:
                    bound.profile.type == MediaServerType.local
                    ? _gatewayInstanceId
                    : null,
              ),
            ),
          );
        }
      }
    }

    final outgoingProgress = <SyncProgressRecord>[];
    if (request.syncProgress) {
      final clientRejectedKeys = <String>{
        for (final r in request.progress)
          if (!clientWinningProgress.contains(
            encodeCompositeSyncKey(r.serverSyncKey, r.itemId),
          ))
            encodeCompositeSyncKey(r.serverSyncKey, r.itemId),
      };
      for (final entry in _progressMeta.entries) {
        final meta = entry.value;
        final include =
            (meta.version > request.sinceVersion &&
                !clientWinningProgress.contains(entry.key)) ||
            clientRejectedKeys.contains(entry.key);
        if (!include) continue;
        outgoingProgress.add(meta.toRecord());
      }
    }

    final outgoingBindings = <SyncMetadataBindingRecord>[];
    if (request.syncMetadataBindings) {
      final clientRejectedKeys = <String>{
        for (final r in request.metadataBindings)
          if (!clientWinningBindings.contains(
            encodeCompositeSyncKey(r.serverSyncKey, r.normalizedPath),
          ))
            encodeCompositeSyncKey(r.serverSyncKey, r.normalizedPath),
      };
      for (final entry in _bindingMeta.entries) {
        final meta = entry.value;
        final include =
            (meta.version > request.sinceVersion &&
                !clientWinningBindings.contains(entry.key)) ||
            clientRejectedKeys.contains(entry.key);
        if (!include) continue;
        outgoingBindings.add(meta.toRecord());
      }
    }

    final outgoingSkipRules = <SyncSkipRuleRecord>[];
    if (request.syncProgress) {
      final clientRejectedKeys = <String>{
        for (final r in request.skipRules)
          if (!clientWinningSkipRules.contains(
            encodeCompositeSyncKey(r.serverSyncKey, r.seriesId),
          ))
            encodeCompositeSyncKey(r.serverSyncKey, r.seriesId),
      };
      for (final entry in _skipRuleMeta.entries) {
        final meta = entry.value;
        final include =
            (meta.version > request.sinceVersion &&
                !clientWinningSkipRules.contains(entry.key)) ||
            clientRejectedKeys.contains(entry.key);
        if (!include) continue;
        outgoingSkipRules.add(meta.toRecord());
      }
    }

    return SyncExchangeResponse(
      serverVersion: _version,
      serverTimeMs: _now().toUtc().millisecondsSinceEpoch,
      servers: outgoingServers,
      progress: outgoingProgress,
      metadataBindings: outgoingBindings,
      skipRules: outgoingSkipRules,
      applied: SyncAppliedCounts(
        servers: appliedServers,
        progress: appliedProgress,
        metadataBindings: appliedBindings,
        skipRules: appliedSkipRules,
      ),
    );
  });

  /// When a server matching previously synced progress or manual bindings is
  /// added to the gateway, materialize those records into live gateway stores
  /// so the Web UI sees them immediately.
  Future<void> _hydrateOrphanDataForServer(
    BoundServer bound,
    String syncKey,
  ) async {
    if (!bound.profile.type.syncsPlaybackProgress) {
      final existing = await _progress.entries(bound);
      for (final meta in _progressMeta.values) {
        if (meta.serverSyncKey != syncKey) continue;
        final cur = existing[meta.itemId];
        if (cur == null ||
            meta.updatedAtMs > cur.updatedAt.toUtc().millisecondsSinceEpoch) {
          await _progress.save(
            bound,
            meta.itemId,
            ProgressEntry(
              Duration(milliseconds: meta.positionMs),
              meta.completed,
              DateTime.fromMillisecondsSinceEpoch(
                meta.updatedAtMs,
                isUtc: true,
              ),
            ),
            notifySync: false,
          );
        }
      }
    }
    if (bound.profile.type.supportsDirectoryMetadata) {
      for (final meta in _bindingMeta.values) {
        if (meta.serverSyncKey != syncKey || meta.deleted) continue;
        final cur = _metadata.store.getBinding(bound.id, meta.normalizedPath);
        if (cur == null ||
            cur.matchSource != MetadataMatchSource.manual ||
            meta.updatedAtMs > cur.updatedAt.toUtc().millisecondsSinceEpoch) {
          if (meta.provider != null &&
              meta.externalId != null &&
              meta.mediaKind != null) {
            _metadata.store.saveBinding(
              MetadataBinding(
                serverId: bound.id,
                normalizedPath: meta.normalizedPath,
                provider: meta.provider,
                externalId: meta.externalId,
                mediaKind: meta.mediaKind!,
                seasonNumber: meta.seasonNumber,
                matchSource: MetadataMatchSource.manual,
                backdropUrl: meta.backdropUrl,
                updatedAt: DateTime.fromMillisecondsSinceEpoch(
                  meta.updatedAtMs,
                  isUtc: true,
                ),
                expiresAt: null,
              ),
            );
          }
        }
      }
    }
    final existingRules = await _skipRules.entries(bound);
    for (final meta in _skipRuleMeta.values) {
      if (meta.serverSyncKey != syncKey || meta.deleted) continue;
      final cur = existingRules[meta.seriesId];
      if (cur == null || meta.updatedAtMs > cur.updatedAtMs) {
        await _skipRules.save(
          bound,
          SeriesSkipRule(
            serverId: bound.id,
            seriesId: meta.seriesId,
            introSeconds: meta.introSeconds,
            outroSeconds: meta.outroSeconds,
            updatedAtMs: meta.updatedAtMs,
          ),
          notifySync: false,
        );
      }
    }
  }

  Future<void> close() => _queue.idle;
}
