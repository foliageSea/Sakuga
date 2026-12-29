import 'dart:convert';

import '../local/local_media_paths.dart';
import '../media_server/server_profile.dart';
import '../metadata/metadata_models.dart';
import '../ugreen/ugreen_transport.dart';

/// Maximum JSON payload size accepted for a single sync exchange request.
const syncExchangeMaxBytes = 2 * 1024 * 1024;

/// Normalizes [baseUrl] according to [type] using the same rules as
/// `ServerConfig` backup/import so devices and the gateway converge on the
/// exact same logical identity key.
String normalizeSyncBaseUrl(String baseUrl, MediaServerType type) {
  final trimmed = baseUrl.trim();
  if (type == MediaServerType.local) {
    return canonicalLocalSyncPath(trimmed);
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.host.isEmpty ||
      uri.authority.contains('@') ||
      uri.hasQuery ||
      uri.hasFragment ||
      uri.port < 1 ||
      uri.port > 65535) {
    throw const FormatException('Invalid server baseUrl');
  }
  return type == MediaServerType.ugreen
      ? normalizeUgreenBaseUrl(trimmed)
      : uri.toString().replaceFirst(RegExp(r'/+$'), '');
}

/// Computes the stable cross-device logical identity key for a media server.
///
/// Matches the deduplication identity used by `previewServerConfigMerge`:
/// `(type, normalizedBaseUrl, authMode, username)`.
String computeServerSyncKey(ServerProfile server) {
  var url = server.baseUrl.trim();
  try {
    url = normalizeSyncBaseUrl(url, server.type);
  } on FormatException {
    url = url.replaceFirst(RegExp(r'/+$'), '');
  }
  final authMode = server.usesAccount ? 'account' : 'apiKey';
  final username = server.usesAccount ? server.username.trim() : '';
  return '${server.type.name}|$authMode|'
      '${Uri.encodeComponent(url)}|'
      '${Uri.encodeComponent(username)}';
}

/// Resolves the canonical local `userId` stored in native `playback_progress`
/// for servers whose progress is tracked locally (Ugreen, WebDAV, OpenList,
/// and future SMB).
String effectiveLocalProgressUserId(ServerProfile server) =>
    switch (server.type) {
      MediaServerType.webdav =>
        server.userId.isEmpty ? 'webdav' : server.userId,
      MediaServerType.local =>
        server.userId.isEmpty ? 'local' : server.userId,
      MediaServerType.openlist =>
        server.userId.isNotEmpty ? server.userId : 'openlist',
      MediaServerType.fnmovie =>
        server.userId.isNotEmpty ? server.userId : server.id,
      _ => server.userId,
    };

/// Server configuration payload transmitted during sync.
class SyncServerPayload {
  const SyncServerPayload({
    required this.name,
    required this.type,
    required this.baseUrl,
    required this.usesAccount,
    this.username = '',
    this.userId = '',
    this.apiKey = '',
    this.accessToken = '',
    this.deviceId = '',
    this.remoteServerId = '',
    this.certificateFingerprint = '',
    this.webDavMetadataMode = WebDavMetadataMode.off,
    this.directoryLibraries = const [],
    this.gatewayServerId = '',
    this.gatewayInstanceId = '',
  });

  final String name;
  final MediaServerType type;
  final String baseUrl;
  final bool usesAccount;
  final String username;
  final String userId;
  final String apiKey;
  final String accessToken;
  final String deviceId;
  final String remoteServerId;
  final String certificateFingerprint;
  final WebDavMetadataMode webDavMetadataMode;
  final List<DirectoryLibrary> directoryLibraries;
  final String gatewayServerId;
  final String gatewayInstanceId;

  bool get hasCredentials =>
      usesAccount ? accessToken.isNotEmpty : apiKey.isNotEmpty;

  factory SyncServerPayload.fromProfile(
    ServerProfile server, {
    required bool includeCredentials,
    String? overrideGatewayServerId,
    String? overrideGatewayInstanceId,
  }) {
    final normalizedUrl = normalizeSyncBaseUrl(server.baseUrl, server.type);
    final account = server.usesAccount;
    return SyncServerPayload(
      name: server.name.trim(),
      type: server.type,
      baseUrl: normalizedUrl,
      usesAccount: account,
      username: account ? server.username.trim() : '',
      userId: account && server.type != MediaServerType.fnmovie
          ? server.userId.trim()
          : '',
      apiKey: !account && includeCredentials ? server.apiKey : '',
      accessToken: account && includeCredentials ? server.accessToken : '',
      deviceId: account && includeCredentials ? server.deviceId : '',
      remoteServerId: account && includeCredentials
          ? server.remoteServerId
          : '',
      certificateFingerprint: server.type == MediaServerType.ugreen
          ? normalizeUgreenFingerprint(server.certificateFingerprint)
          : '',
      webDavMetadataMode: server.type.supportsDirectoryMetadata
          ? server.webDavMetadataMode
          : WebDavMetadataMode.off,
      directoryLibraries: server.type.supportsDirectoryBrowsing
          ? DirectoryLibrary.normalizeList(server.directoryLibraries)
          : const [],
      gatewayServerId: server.type == MediaServerType.local
          ? (overrideGatewayServerId ?? server.gatewayServerId).trim()
          : '',
      gatewayInstanceId: server.type == MediaServerType.local
          ? (overrideGatewayInstanceId ?? server.gatewayInstanceId).trim()
          : '',
    );
  }

  /// Strips credentials for non-credential sync exchanges.
  SyncServerPayload withoutCredentials() => SyncServerPayload(
    name: name,
    type: type,
    baseUrl: baseUrl,
    usesAccount: usesAccount,
    username: username,
    userId: userId,
    certificateFingerprint: certificateFingerprint,
    webDavMetadataMode: webDavMetadataMode,
    directoryLibraries: directoryLibraries,
    gatewayServerId: gatewayServerId,
    gatewayInstanceId: gatewayInstanceId,
  );

  /// Converts to a [ServerProfile], optionally preserving credentials from an
  /// [existing] local profile when [applyCredentials] is false or incoming
  /// credentials are empty.
  ServerProfile toServerProfile({
    required String id,
    ServerProfile? existing,
    required bool applyCredentials,
  }) {
    final keepCreds = existing != null && existing.usesAccount == usesAccount;
    final resolvedApiKey = !usesAccount
        ? (applyCredentials && apiKey.isNotEmpty
              ? apiKey
              : (keepCreds ? existing.apiKey : ''))
        : '';
    final resolvedAccessToken = usesAccount
        ? (applyCredentials && accessToken.isNotEmpty
              ? accessToken
              : (keepCreds ? existing.accessToken : ''))
        : '';
    final resolvedDeviceId = usesAccount
        ? (applyCredentials && deviceId.isNotEmpty
              ? deviceId
              : (keepCreds ? existing.deviceId : ''))
        : '';
    final resolvedRemoteServerId = usesAccount
        ? (applyCredentials && remoteServerId.isNotEmpty
              ? remoteServerId
              : (keepCreds ? existing.remoteServerId : ''))
        : '';
    final resolvedUserId = switch (type) {
      MediaServerType.fnmovie =>
        resolvedAccessToken.isNotEmpty
            ? (keepCreds && existing.userId.isNotEmpty ? existing.userId : id)
            : '',
      MediaServerType.webdav =>
        userId.isNotEmpty
            ? userId
            : (keepCreds && existing.userId.isNotEmpty
                  ? existing.userId
                  : 'webdav'),
      MediaServerType.local =>
        userId.isNotEmpty
            ? userId
            : (keepCreds && existing.userId.isNotEmpty
                  ? existing.userId
                  : 'local'),
      _ =>
        usesAccount
            ? (userId.isNotEmpty
                  ? userId
                  : (keepCreds ? existing.userId : ''))
            : '',
    };

    return ServerProfile(
      id: id,
      name: name,
      type: type,
      baseUrl: baseUrl,
      username: usesAccount ? username : '',
      userId: resolvedUserId,
      apiKey: resolvedApiKey,
      accessToken: resolvedAccessToken,
      deviceId: resolvedDeviceId,
      remoteServerId: resolvedRemoteServerId,
      certificateFingerprint: type == MediaServerType.ugreen
          ? certificateFingerprint
          : '',
      webDavMetadataMode: type.supportsDirectoryMetadata
          ? webDavMetadataMode
          : WebDavMetadataMode.off,
      directoryLibraries: type.supportsDirectoryBrowsing
          ? directoryLibraries
          : const [],
      gatewayServerId: type == MediaServerType.local
          ? (gatewayServerId.isNotEmpty
                ? gatewayServerId
                : (existing?.gatewayServerId ?? ''))
          : '',
      gatewayInstanceId: type == MediaServerType.local
          ? (gatewayInstanceId.isNotEmpty
                ? gatewayInstanceId
                : (existing?.gatewayInstanceId ?? ''))
          : '',
    );
  }

  Map<String, Object?> toJson({required bool includeCredentials}) => {
    'name': name,
    'type': type.name,
    'baseUrl': baseUrl,
    'authMode': usesAccount ? 'account' : 'apiKey',
    if (usesAccount) 'username': username,
    if (usesAccount && userId.isNotEmpty) 'userId': userId,
    if (includeCredentials) ...{
      if (!usesAccount && apiKey.isNotEmpty) 'apiKey': apiKey,
      if (usesAccount && accessToken.isNotEmpty) 'accessToken': accessToken,
      if (usesAccount && deviceId.isNotEmpty) 'deviceId': deviceId,
      if (usesAccount && remoteServerId.isNotEmpty)
        'remoteServerId': remoteServerId,
    },
    if (type == MediaServerType.ugreen && certificateFingerprint.isNotEmpty)
      'certificateFingerprint': certificateFingerprint,
    if (type.supportsDirectoryMetadata &&
        webDavMetadataMode != WebDavMetadataMode.off)
      'webDavMetadataMode': webDavMetadataMode.name,
    if (type.supportsDirectoryBrowsing && directoryLibraries.isNotEmpty)
      'directoryLibraries': [
        for (final lib in DirectoryLibrary.normalizeList(directoryLibraries))
          lib.toJson(),
      ],
    if (type == MediaServerType.local && gatewayServerId.isNotEmpty)
      'gatewayServerId': gatewayServerId,
    if (type == MediaServerType.local && gatewayInstanceId.isNotEmpty)
      'gatewayInstanceId': gatewayInstanceId,
  };

  factory SyncServerPayload.fromJson(Map<String, dynamic> json) {
    String readStr(String key, {bool required = false, int max = 4096}) {
      if (!json.containsKey(key) || json[key] == null) {
        if (required) throw FormatException('Missing $key');
        return '';
      }
      final v = json[key];
      if (v is! String || v.length > max) {
        throw FormatException('Invalid $key');
      }
      if (required && v.trim().isEmpty) {
        throw FormatException('Empty $key');
      }
      return v;
    }

    final typeName = readStr('type', required: true, max: 32);
    final type = MediaServerType.values
        .where((v) => v.name == typeName)
        .firstOrNull;
    if (type == null) throw const FormatException('Unknown server type');

    final authMode = readStr('authMode', required: true, max: 16);
    if (authMode != 'account' && authMode != 'apiKey') {
      throw const FormatException('Invalid authMode');
    }
    final usesAccount = authMode == 'account';
    if (!usesAccount && !type.supportsApiKeyAuth) {
      throw const FormatException('apiKey unsupported for server type');
    }

    final baseUrl = normalizeSyncBaseUrl(
      readStr('baseUrl', required: true, max: 2048),
      type,
    );
    final name = readStr('name', required: true, max: 256).trim();
    final username = usesAccount ? readStr('username', max: 256).trim() : '';
    final userId = usesAccount ? readStr('userId', max: 256).trim() : '';
    final apiKey = !usesAccount ? readStr('apiKey', max: 4096) : '';
    final accessToken = usesAccount ? readStr('accessToken', max: 4096) : '';
    final deviceId = usesAccount ? readStr('deviceId', max: 256) : '';
    final remoteServerId = usesAccount
        ? readStr('remoteServerId', max: 256)
        : '';
    final fingerprint = type == MediaServerType.ugreen
        ? normalizeUgreenFingerprint(readStr('certificateFingerprint', max: 256))
        : '';
    final metaModeRaw = readStr('webDavMetadataMode', max: 32);
    final metaMode = type.supportsDirectoryMetadata
        ? (WebDavMetadataMode.values
                  .where((m) => m.name == metaModeRaw)
                  .firstOrNull ??
              WebDavMetadataMode.off)
        : WebDavMetadataMode.off;

    final rawLibs = json['directoryLibraries'];
    final libs = <DirectoryLibrary>[];
    if (type.supportsDirectoryBrowsing && rawLibs != null) {
      if (rawLibs is! List || rawLibs.length > 64) {
        throw const FormatException('Invalid directoryLibraries');
      }
      for (final item in rawLibs) {
        if (item is! Map<String, dynamic>) {
          throw const FormatException('Invalid directory library entry');
        }
        final path = item['path'];
        final libName = item['name'];
        if (path is! String || path.trim().isEmpty || path.length > 1024) {
          throw const FormatException('Invalid directory library path');
        }
        if (libName != null && (libName is! String || libName.length > 128)) {
          throw const FormatException('Invalid directory library name');
        }
        libs.add(DirectoryLibrary(path: path, name: (libName ?? '').trim()));
      }
    }

    return SyncServerPayload(
      name: name,
      type: type,
      baseUrl: baseUrl,
      usesAccount: usesAccount,
      username: username,
      userId: userId,
      apiKey: apiKey,
      accessToken: accessToken,
      deviceId: deviceId,
      remoteServerId: remoteServerId,
      certificateFingerprint: fingerprint,
      webDavMetadataMode: metaMode,
      directoryLibraries: DirectoryLibrary.normalizeList(libs),
      gatewayServerId: type == MediaServerType.local
          ? readStr('gatewayServerId', max: 128).trim()
          : '',
      gatewayInstanceId: type == MediaServerType.local
          ? readStr('gatewayInstanceId', max: 128).trim()
          : '',
    );
  }
}

/// A single server change or deletion tombstone exchanged during sync.
class SyncServerRecord {
  const SyncServerRecord({
    required this.syncKey,
    required this.updatedAtMs,
    this.deleted = false,
    this.profile,
  });

  final String syncKey;
  final int updatedAtMs;
  final bool deleted;
  final SyncServerPayload? profile;

  Map<String, Object?> toJson({required bool includeCredentials}) => {
    'syncKey': syncKey,
    'updatedAtMs': updatedAtMs,
    'deleted': deleted,
    if (!deleted && profile != null)
      'profile': profile!.toJson(includeCredentials: includeCredentials),
  };

  factory SyncServerRecord.fromJson(Map<String, dynamic> json) {
    final syncKey = json['syncKey'];
    final updatedAtMs = json['updatedAtMs'];
    final deleted = json['deleted'];
    if (syncKey is! String ||
        syncKey.isEmpty ||
        syncKey.length > 2560 ||
        updatedAtMs is! int ||
        updatedAtMs < 0 ||
        deleted is! bool) {
      throw const FormatException('Invalid SyncServerRecord');
    }
    SyncServerPayload? payload;
    if (!deleted) {
      final rawProfile = json['profile'];
      if (rawProfile is! Map<String, dynamic>) {
        throw const FormatException('Missing profile in SyncServerRecord');
      }
      payload = SyncServerPayload.fromJson(rawProfile);
      final expectedKey = computeServerSyncKey(
        payload.toServerProfile(id: 'check', applyCredentials: false),
      );
      if (expectedKey != syncKey) {
        throw const FormatException('syncKey mismatch with profile');
      }
    }
    return SyncServerRecord(
      syncKey: syncKey,
      updatedAtMs: updatedAtMs,
      deleted: deleted,
      profile: payload,
    );
  }
}

/// A single local playback progress entry exchanged during sync.
class SyncProgressRecord {
  const SyncProgressRecord({
    required this.serverSyncKey,
    required this.itemId,
    required this.positionMs,
    required this.completed,
    required this.updatedAtMs,
  });

  final String serverSyncKey;
  final String itemId;
  final int positionMs;
  final bool completed;
  final int updatedAtMs;

  Map<String, Object?> toJson() => {
    'serverSyncKey': serverSyncKey,
    'itemId': itemId,
    'positionMs': positionMs,
    'completed': completed,
    'updatedAtMs': updatedAtMs,
  };

  factory SyncProgressRecord.fromJson(Map<String, dynamic> json) {
    final serverSyncKey = json['serverSyncKey'];
    final itemId = json['itemId'];
    final positionMs = json['positionMs'];
    final completed = json['completed'];
    final updatedAtMs = json['updatedAtMs'];
    if (serverSyncKey is! String ||
        serverSyncKey.isEmpty ||
        serverSyncKey.length > 2560 ||
        itemId is! String ||
        itemId.isEmpty ||
        itemId.length > 1024 ||
        positionMs is! int ||
        positionMs < 0 ||
        completed is! bool ||
        updatedAtMs is! int ||
        updatedAtMs < 0) {
      throw const FormatException('Invalid SyncProgressRecord');
    }
    return SyncProgressRecord(
      serverSyncKey: serverSyncKey,
      itemId: itemId,
      positionMs: positionMs,
      completed: completed,
      updatedAtMs: updatedAtMs,
    );
  }
}

/// A single user-locked manual metadata binding or clear-match tombstone.
class SyncMetadataBindingRecord {
  const SyncMetadataBindingRecord({
    required this.serverSyncKey,
    required this.normalizedPath,
    required this.updatedAtMs,
    this.deleted = false,
    this.provider,
    this.externalId,
    this.mediaKind,
    this.seasonNumber,
    this.backdropUrl,
  });

  final String serverSyncKey;
  final String normalizedPath;
  final int updatedAtMs;
  final bool deleted;
  final MetadataProviderKind? provider;
  final String? externalId;
  final MetadataMediaKind? mediaKind;
  final int? seasonNumber;
  final String? backdropUrl;

  Map<String, Object?> toJson() => {
    'serverSyncKey': serverSyncKey,
    'normalizedPath': normalizedPath,
    'updatedAtMs': updatedAtMs,
    'deleted': deleted,
    if (!deleted) ...{
      if (provider != null) 'provider': provider!.name,
      if (externalId != null) 'externalId': externalId,
      if (mediaKind != null) 'mediaKind': mediaKind!.name,
      if (seasonNumber != null) 'seasonNumber': seasonNumber,
      if (backdropUrl != null) 'backdropUrl': backdropUrl,
    },
  };

  factory SyncMetadataBindingRecord.fromJson(Map<String, dynamic> json) {
    final serverSyncKey = json['serverSyncKey'];
    final normalizedPath = json['normalizedPath'];
    final updatedAtMs = json['updatedAtMs'];
    final deleted = json['deleted'];
    if (serverSyncKey is! String ||
        serverSyncKey.isEmpty ||
        serverSyncKey.length > 2560 ||
        normalizedPath is! String ||
        normalizedPath.isEmpty ||
        normalizedPath.length > 2048 ||
        updatedAtMs is! int ||
        updatedAtMs < 0 ||
        deleted is! bool) {
      throw const FormatException('Invalid SyncMetadataBindingRecord');
    }
    if (deleted) {
      return SyncMetadataBindingRecord(
        serverSyncKey: serverSyncKey,
        normalizedPath: normalizedPath,
        updatedAtMs: updatedAtMs,
        deleted: true,
      );
    }
    final providerRaw = json['provider'];
    final externalId = json['externalId'];
    final kindRaw = json['mediaKind'];
    final seasonNumber = json['seasonNumber'];
    final backdropUrl = json['backdropUrl'];
    final provider = providerRaw is String
        ? MetadataProviderKind.values
              .where((p) => p.name == providerRaw)
              .firstOrNull
        : null;
    final mediaKind = kindRaw is String
        ? MetadataMediaKind.values.where((k) => k.name == kindRaw).firstOrNull
        : null;
    if (provider == null ||
        externalId is! String ||
        externalId.trim().isEmpty ||
        externalId.length > 128 ||
        mediaKind == null) {
      throw const FormatException('Incomplete manual metadata binding');
    }
    if (seasonNumber != null &&
        (seasonNumber is! int || seasonNumber < 0 || seasonNumber > 99)) {
      throw const FormatException('Invalid seasonNumber');
    }
    if (backdropUrl != null &&
        (backdropUrl is! String || backdropUrl.length > 2048)) {
      throw const FormatException('Invalid backdropUrl');
    }
    return SyncMetadataBindingRecord(
      serverSyncKey: serverSyncKey,
      normalizedPath: normalizedPath,
      updatedAtMs: updatedAtMs,
      provider: provider,
      externalId: externalId.trim(),
      mediaKind: mediaKind,
      seasonNumber: seasonNumber as int?,
      backdropUrl: (backdropUrl as String?)?.trim().isEmpty == true
          ? null
          : backdropUrl,
    );
  }
}

/// A per-series manual skip intro/outro rule or deletion tombstone exchanged
/// during sync.
class SyncSkipRuleRecord {
  const SyncSkipRuleRecord({
    required this.serverSyncKey,
    required this.seriesId,
    required this.updatedAtMs,
    this.deleted = false,
    this.introSeconds,
    this.outroSeconds,
  });

  final String serverSyncKey;
  final String seriesId;
  final int updatedAtMs;
  final bool deleted;
  final int? introSeconds;
  final int? outroSeconds;

  Map<String, Object?> toJson() => {
    'serverSyncKey': serverSyncKey,
    'seriesId': seriesId,
    'updatedAtMs': updatedAtMs,
    'deleted': deleted,
    if (!deleted) ...{
      if (introSeconds != null && introSeconds! > 0)
        'introSeconds': introSeconds,
      if (outroSeconds != null && outroSeconds! > 0)
        'outroSeconds': outroSeconds,
    },
  };

  factory SyncSkipRuleRecord.fromJson(Map<String, dynamic> json) {
    final serverSyncKey = json['serverSyncKey'];
    final seriesId = json['seriesId'];
    final updatedAtMs = json['updatedAtMs'];
    final deleted = json['deleted'];
    if (serverSyncKey is! String ||
        serverSyncKey.isEmpty ||
        serverSyncKey.length > 2560 ||
        seriesId is! String ||
        seriesId.isEmpty ||
        seriesId.length > 1024 ||
        updatedAtMs is! int ||
        updatedAtMs < 0 ||
        deleted is! bool) {
      throw const FormatException('Invalid SyncSkipRuleRecord');
    }
    if (deleted) {
      return SyncSkipRuleRecord(
        serverSyncKey: serverSyncKey,
        seriesId: seriesId,
        updatedAtMs: updatedAtMs,
        deleted: true,
      );
    }
    final intro = json['introSeconds'];
    final outro = json['outroSeconds'];
    if (intro != null && (intro is! int || intro < 0 || intro > 600)) {
      throw const FormatException('Invalid introSeconds');
    }
    if (outro != null && (outro is! int || outro < 0 || outro > 600)) {
      throw const FormatException('Invalid outroSeconds');
    }
    final normalizedIntro = intro is int && intro > 0 ? intro : null;
    final normalizedOutro = outro is int && outro > 0 ? outro : null;
    if (normalizedIntro == null && normalizedOutro == null) {
      return SyncSkipRuleRecord(
        serverSyncKey: serverSyncKey,
        seriesId: seriesId,
        updatedAtMs: updatedAtMs,
        deleted: true,
      );
    }
    return SyncSkipRuleRecord(
      serverSyncKey: serverSyncKey,
      seriesId: seriesId,
      updatedAtMs: updatedAtMs,
      introSeconds: normalizedIntro,
      outroSeconds: normalizedOutro,
    );
  }
}

class SyncExchangeRequest {
  const SyncExchangeRequest({
    required this.sinceVersion,
    required this.syncServers,
    required this.syncCredentials,
    required this.syncProgress,
    required this.syncMetadataBindings,
    this.servers = const [],
    this.progress = const [],
    this.metadataBindings = const [],
    this.skipRules = const [],
  });

  final int sinceVersion;
  final bool syncServers;
  final bool syncCredentials;
  final bool syncProgress;
  final bool syncMetadataBindings;
  final List<SyncServerRecord> servers;
  final List<SyncProgressRecord> progress;
  final List<SyncMetadataBindingRecord> metadataBindings;
  final List<SyncSkipRuleRecord> skipRules;

  Map<String, Object?> toJson() => {
    'sinceVersion': sinceVersion,
    'syncServers': syncServers,
    'syncCredentials': syncCredentials,
    'syncProgress': syncProgress,
    'syncMetadataBindings': syncMetadataBindings,
    'servers': [
      for (final s in servers) s.toJson(includeCredentials: syncCredentials),
    ],
    'progress': [for (final p in progress) p.toJson()],
    'metadataBindings': [for (final b in metadataBindings) b.toJson()],
    'skipRules': [for (final r in skipRules) r.toJson()],
  };

  factory SyncExchangeRequest.fromJson(Map<String, dynamic> json) {
    final sinceVersion = json['sinceVersion'];
    final syncServers = json['syncServers'];
    final syncCredentials = json['syncCredentials'];
    final syncProgress = json['syncProgress'];
    final syncMetadataBindings = json['syncMetadataBindings'];
    if (sinceVersion is! int ||
        sinceVersion < 0 ||
        syncServers is! bool ||
        syncCredentials is! bool ||
        syncProgress is! bool ||
        syncMetadataBindings is! bool) {
      throw const FormatException('Invalid SyncExchangeRequest flags');
    }

    List<T> parseList<T>(
      Object? raw,
      T Function(Map<String, dynamic>) parser, {
      required int maxItems,
    }) {
      if (raw == null) return const [];
      if (raw is! List || raw.length > maxItems) {
        throw const FormatException('Invalid sync list');
      }
      return [
        for (final entry in raw)
          if (entry is Map<String, dynamic>)
            parser(entry)
          else
            throw const FormatException('Invalid sync list entry'),
      ];
    }

    return SyncExchangeRequest(
      sinceVersion: sinceVersion,
      syncServers: syncServers,
      syncCredentials: syncCredentials,
      syncProgress: syncProgress,
      syncMetadataBindings: syncMetadataBindings,
      servers: parseList(
        json['servers'],
        SyncServerRecord.fromJson,
        maxItems: 256,
      ),
      progress: parseList(
        json['progress'],
        SyncProgressRecord.fromJson,
        maxItems: 5000,
      ),
      metadataBindings: parseList(
        json['metadataBindings'],
        SyncMetadataBindingRecord.fromJson,
        maxItems: 5000,
      ),
      skipRules: parseList(
        json['skipRules'],
        SyncSkipRuleRecord.fromJson,
        maxItems: 5000,
      ),
    );
  }
}

class SyncAppliedCounts {
  const SyncAppliedCounts({
    this.servers = 0,
    this.progress = 0,
    this.metadataBindings = 0,
    this.skipRules = 0,
  });

  final int servers;
  final int progress;
  final int metadataBindings;
  final int skipRules;

  Map<String, int> toJson() => {
    'servers': servers,
    'progress': progress,
    'metadataBindings': metadataBindings,
    'skipRules': skipRules,
  };

  factory SyncAppliedCounts.fromJson(Map<String, dynamic> json) =>
      SyncAppliedCounts(
        servers: json['servers'] is int ? json['servers'] as int : 0,
        progress: json['progress'] is int ? json['progress'] as int : 0,
        metadataBindings: json['metadataBindings'] is int
            ? json['metadataBindings'] as int
            : 0,
        skipRules: json['skipRules'] is int ? json['skipRules'] as int : 0,
      );
}

class SyncExchangeResponse {
  const SyncExchangeResponse({
    required this.serverVersion,
    required this.serverTimeMs,
    this.servers = const [],
    this.progress = const [],
    this.metadataBindings = const [],
    this.skipRules = const [],
    this.applied = const SyncAppliedCounts(),
  });

  final int serverVersion;
  final int serverTimeMs;
  final List<SyncServerRecord> servers;
  final List<SyncProgressRecord> progress;
  final List<SyncMetadataBindingRecord> metadataBindings;
  final List<SyncSkipRuleRecord> skipRules;
  final SyncAppliedCounts applied;

  Map<String, Object?> toJson({required bool includeCredentials}) => {
    'serverVersion': serverVersion,
    'serverTimeMs': serverTimeMs,
    'servers': [
      for (final s in servers) s.toJson(includeCredentials: includeCredentials),
    ],
    'progress': [for (final p in progress) p.toJson()],
    'metadataBindings': [for (final b in metadataBindings) b.toJson()],
    'skipRules': [for (final r in skipRules) r.toJson()],
    'applied': applied.toJson(),
  };

  factory SyncExchangeResponse.fromJson(Map<String, dynamic> json) {
    final serverVersion = json['serverVersion'];
    final serverTimeMs = json['serverTimeMs'];
    if (serverVersion is! int ||
        serverVersion < 0 ||
        serverTimeMs is! int ||
        serverTimeMs < 0) {
      throw const FormatException('Invalid SyncExchangeResponse');
    }
    List<T> parseList<T>(Object? raw, T Function(Map<String, dynamic>) parser) {
      if (raw is! List) return const [];
      return [
        for (final entry in raw)
          if (entry is Map<String, dynamic>) parser(entry),
      ];
    }

    return SyncExchangeResponse(
      serverVersion: serverVersion,
      serverTimeMs: serverTimeMs,
      servers: parseList(json['servers'], SyncServerRecord.fromJson),
      progress: parseList(json['progress'], SyncProgressRecord.fromJson),
      metadataBindings: parseList(
        json['metadataBindings'],
        SyncMetadataBindingRecord.fromJson,
      ),
      skipRules: parseList(json['skipRules'], SyncSkipRuleRecord.fromJson),
      applied: json['applied'] is Map<String, dynamic>
          ? SyncAppliedCounts.fromJson(json['applied'] as Map<String, dynamic>)
          : const SyncAppliedCounts(),
    );
  }
}

class SyncDeviceTokenInfo {
  const SyncDeviceTokenInfo({
    required this.id,
    required this.deviceName,
    required this.createdAtMs,
    required this.lastUsedAtMs,
    this.current = false,
  });

  final String id;
  final String deviceName;
  final int createdAtMs;
  final int lastUsedAtMs;
  final bool current;

  Map<String, Object?> toJson() => {
    'id': id,
    'deviceName': deviceName,
    'createdAtMs': createdAtMs,
    'lastUsedAtMs': lastUsedAtMs,
    'current': current,
  };

  factory SyncDeviceTokenInfo.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final deviceName = json['deviceName'];
    final createdAtMs = json['createdAtMs'];
    final lastUsedAtMs = json['lastUsedAtMs'];
    if (id is! String ||
        id.isEmpty ||
        deviceName is! String ||
        createdAtMs is! int ||
        lastUsedAtMs is! int) {
      throw const FormatException('Invalid SyncDeviceTokenInfo');
    }
    return SyncDeviceTokenInfo(
      id: id,
      deviceName: deviceName,
      createdAtMs: createdAtMs,
      lastUsedAtMs: lastUsedAtMs,
      current: json['current'] == true,
    );
  }
}

class SyncStatusSummary {
  const SyncStatusSummary({
    required this.deviceId,
    required this.deviceName,
    required this.serverVersion,
    required this.serverTimeMs,
    required this.serverCount,
    required this.progressCount,
    required this.manualBindingCount,
  });

  final String deviceId;
  final String deviceName;
  final int serverVersion;
  final int serverTimeMs;
  final int serverCount;
  final int progressCount;
  final int manualBindingCount;

  Map<String, Object?> toJson() => {
    'deviceId': deviceId,
    'deviceName': deviceName,
    'serverVersion': serverVersion,
    'serverTimeMs': serverTimeMs,
    'serverCount': serverCount,
    'progressCount': progressCount,
    'manualBindingCount': manualBindingCount,
  };

  factory SyncStatusSummary.fromJson(Map<String, dynamic> json) {
    final deviceId = json['deviceId'];
    final deviceName = json['deviceName'];
    final serverVersion = json['serverVersion'];
    final serverTimeMs = json['serverTimeMs'];
    if (deviceId is! String ||
        deviceName is! String ||
        serverVersion is! int ||
        serverTimeMs is! int) {
      throw const FormatException('Invalid SyncStatusSummary');
    }
    return SyncStatusSummary(
      deviceId: deviceId,
      deviceName: deviceName,
      serverVersion: serverVersion,
      serverTimeMs: serverTimeMs,
      serverCount: json['serverCount'] is int ? json['serverCount'] as int : 0,
      progressCount: json['progressCount'] is int
          ? json['progressCount'] as int
          : 0,
      manualBindingCount: json['manualBindingCount'] is int
          ? json['manualBindingCount'] as int
          : 0,
    );
  }
}

/// Encodes a stable JSON string key from arbitrary string parts without
/// ambiguity when keys contain delimiters.
String encodeCompositeSyncKey(String left, String right) =>
    jsonEncode([left, right]);
