import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:sakuga_media/data/directory_media/directory_media_client.dart';
import 'package:sakuga_media/data/emby/emby_auth.dart';
import 'package:sakuga_media/data/emby/emby_client.dart';
import 'package:sakuga_media/data/fnmovie/fnmovie_auth.dart';
import 'package:sakuga_media/data/fnmovie/fnmovie_client.dart';
import 'package:sakuga_media/data/jellyfin/jellyfin_auth.dart';
import 'package:sakuga_media/data/jellyfin/jellyfin_client.dart';
import 'package:sakuga_media/data/local/local_media_client.dart';
import 'package:sakuga_media/data/local/local_media_paths.dart';
import 'package:sakuga_media/data/media_server/media_models.dart';
import 'package:sakuga_media/data/media_server/media_server_client.dart';
import 'package:sakuga_media/data/media_server/server_config.dart';
import 'package:sakuga_media/data/media_server/server_profile.dart';
import 'package:sakuga_media/data/media_server/server_probe.dart';
import 'package:sakuga_media/data/metadata/metadata_store.dart';
import 'package:sakuga_media/data/sync/sync_models.dart';
import 'package:sakuga_media/data/openlist/openlist_auth.dart';
import 'package:sakuga_media/data/openlist/openlist_client.dart';
import 'package:sakuga_media/data/ugreen/ugreen_auth.dart';
import 'package:sakuga_media/data/ugreen/ugreen_client.dart';
import 'package:sakuga_media/data/ugreen/ugreen_transport.dart';
import 'package:sakuga_media/data/webdav/webdav_client.dart';

import '../../core/http/api_error.dart';
import '../../core/security/security.dart';
import '../media/resources.dart';

class BoundServer {
  const BoundServer(
    this.profile,
    this.userId,
    this.revision,
    this.progressId,
    this.userDisplayName,
  );

  final ServerProfile profile;

  /// For key authentication this is NOT stored in ServerProfile.userId, since
  /// that model uses a nonempty userId to infer account authentication.
  final String userId;
  final String userDisplayName;
  final int revision;
  final String progressId;
  String get id => profile.id;
  String get authMode => profile.usesAccount ? 'account' : 'apiKey';
  bool get configured => switch (profile.type) {
    MediaServerType.webdav || MediaServerType.local => true,
    MediaServerType.openlist =>
      profile.usesAccount
          ? (profile.username.isEmpty || profile.accessToken.isNotEmpty) &&
                userId.isNotEmpty
          : profile.apiKey.isNotEmpty && userId.isNotEmpty,
    MediaServerType.jellyfin =>
      profile.usesAccount
          ? profile.accessToken.isNotEmpty && userId.isNotEmpty
          : profile.apiKey.isNotEmpty && userId.isNotEmpty,
    MediaServerType.emby ||
    MediaServerType.fnmovie ||
    MediaServerType.ugreen =>
      profile.accessToken.isNotEmpty && userId.isNotEmpty,
  };

  JsonObject toPublicJson({bool needsOriginAuthorization = false}) => {
    'id': id,
    'name': profile.name,
    'type': profile.type.name,
    'baseUrl': profile.baseUrl,
    'username': profile.usesAccount ? profile.username : userDisplayName,
    'authMode': authMode,
    'configured': configured,
    'revision': revision,
    'userId': userId,
    if (needsOriginAuthorization) 'needsOriginAuthorization': true,
    if (profile.type == MediaServerType.ugreen)
      'certificateFingerprint': profile.certificateFingerprint,
    if (profile.type.supportsDirectoryMetadata)
      'webDavMetadataMode': profile.webDavMetadataMode.name,
    if (profile.type.supportsDirectoryBrowsing)
      'directoryLibraries': [
        for (final lib in DirectoryLibrary.normalizeList(
          profile.directoryLibraries,
        ))
          lib.toJson(),
      ],
  };

  String toStorage() => jsonEncode({
    'profile': profile.toJson(),
    'boundUserId': userId,
    'userDisplayName': userDisplayName,
    'revision': revision,
    'progressId': progressId,
  });

  factory BoundServer.fromStorage(String data) {
    final json = jsonDecode(data) as JsonObject;
    return BoundServer(
      ServerProfile.fromJson(json['profile'] as JsonObject),
      json['boundUserId'] as String,
      json['revision'] as int,
      json['progressId'] as String,
      json['userDisplayName'] as String? ?? '',
    );
  }
}

class AdapterScope {
  AdapterScope(this.client, [this._dio]);
  final MediaServerClient client;
  final Dio? _dio;
  void close() => _dio?.close(force: true);
}

class ServerDirectory {
  ServerDirectory._(
    this._store,
    this._policy,
    this._resources,
    this._servers, {
    LocalMediaAccessPolicy localMediaPolicy = const LocalMediaAccessPolicy(
      allowedRoots: [],
    ),
    MetadataStore? metadataStore,
    String Function()? metadataLanguage,
    Future<Set<String>> Function(BoundServer server)? loadPlayedItemIds,
  }) : _localMediaPolicy = localMediaPolicy,
       _metadataStore = metadataStore,
       _metadataLanguage = metadataLanguage,
       _loadPlayedItemIds = loadPlayedItemIds;

  static Future<ServerDirectory> open(
    EncryptedStore store,
    OutboundPolicy policy,
    ResourceService resources, {
    LocalMediaAccessPolicy localMediaPolicy = const LocalMediaAccessPolicy(
      allowedRoots: [],
    ),
    MetadataStore? metadataStore,
    String Function()? metadataLanguage,
    Future<Set<String>> Function(BoundServer server)? loadPlayedItemIds,
  }) async {
    final saved = await store.loadAll('servers');
    final directory = ServerDirectory._(
      store,
      policy,
      resources,
      saved.map((id, value) => MapEntry(id, BoundServer.fromStorage(value))),
      localMediaPolicy: localMediaPolicy,
      metadataStore: metadataStore,
      metadataLanguage: metadataLanguage,
      loadPlayedItemIds: loadPlayedItemIds,
    );
    if (policy.webAuthorizationEnabled) {
      final savedOrigins = await store.loadAll(_originsNamespace);
      for (final raw in savedOrigins.values) {
        final origin = Uri.parse(raw);
        policy.activateWebAuthorization(origin);
        directory._authorizedOrigins.add(origin);
      }
    }
    return directory;
  }

  final EncryptedStore _store;
  final OutboundPolicy _policy;
  final ResourceService _resources;
  final LocalMediaAccessPolicy _localMediaPolicy;
  final MetadataStore? _metadataStore;
  final String Function()? _metadataLanguage;
  final Future<Set<String>> Function(BoundServer server)? _loadPlayedItemIds;
  final Map<String, BoundServer> _servers;

  bool get localMediaEnabled => _localMediaPolicy.hasAllowedRoots;
  List<String> get allowedLocalRoots => _localMediaPolicy.resolveAllowedRoots();
  final _browsers = <String, AdapterScope>{};
  static const _originsNamespace = 'authorizedOrigins';
  static const _maxWebOrigins = 128;

  final _writes = SerialQueue();
  final _authorizedOrigins = <Uri>{};
  int _verifications = 0;

  Future<T> _bounded<T>(Future<T> Function() operation) async {
    if (_verifications >= 8) throw const ApiError(429, 'rateLimited');
    _verifications++;
    try {
      return await operation();
    } finally {
      _verifications--;
    }
  }

  Iterable<BoundServer> get servers => _servers.values;
  BoundServer server(String id) => _servers[id] ?? (throw ApiError.notFound);
  BoundServer? findBySyncKey(String syncKey) {
    for (final entry in _servers.values) {
      if (computeServerSyncKey(entry.profile) == syncKey) return entry;
    }
    return null;
  }

  bool current(BoundServer server) => identical(_servers[server.id], server);
  void checkCurrent(BoundServer server) {
    if (!current(server)) throw ApiError.conflict;
  }

  AdapterScope browser(BoundServer server) => _browsers.putIfAbsent(
    server.id,
    () => _openAdapter(server.profile, boundServer: server),
  );

  AdapterScope player(
    BoundServer server,
    String owner, {
    bool forceTranscode = false,
    String? mediaSourceId,
    int? audioStreamIndex,
  }) => _openAdapter(
    server.profile,
    owner: owner,
    forceTranscode: forceTranscode,
    mediaSourceId: mediaSourceId,
    audioStreamIndex: audioStreamIndex,
  );

  AdapterScope _openAdapter(
    ServerProfile profile, {
    BoundServer? boundServer,
    String? owner,
    bool forceTranscode = false,
    String? mediaSourceId,
    int? audioStreamIndex,
  }) {
    final playedLoader =
        boundServer != null && _loadPlayedItemIds != null
        ? (String _) => _loadPlayedItemIds(boundServer)
        : null;
    if (profile.type == MediaServerType.local) {
      return AdapterScope(
        LocalMediaServerClient(
          server: profile,
          policy: _localMediaPolicy,
          startPlayback: owner == null
              ? null
              : _resources.localStarter(owner: owner, profile: profile),
          metadataStore: _metadataStore,
          metadataLanguage: _metadataLanguage?.call() ?? 'zh-CN',
          playedItemIdsLoader: playedLoader,
        ),
      );
    }
    final dio = _dio(profile);
    return AdapterScope(switch (profile.type) {
      MediaServerType.local => throw StateError('unreachable'),
      MediaServerType.jellyfin => JellyfinClient(
        server: profile,
        dio: dio,
        browserPlayback: owner != null,
        forceTranscode: forceTranscode,
        browserMediaSourceId: mediaSourceId,
        browserAudioStreamIndex: audioStreamIndex,
      ),
      MediaServerType.emby => EmbyClient(
        server: profile,
        dio: dio,
        browserPlayback: owner != null,
        forceTranscode: forceTranscode,
        browserMediaSourceId: mediaSourceId,
        browserAudioStreamIndex: audioStreamIndex,
      ),
      MediaServerType.fnmovie => FnMovieClient(
        server: profile,
        dio: dio,
        startPlayback: owner == null
            ? null
            : _resources.fnMovieStarter(owner: owner, profile: profile),
      ),
      MediaServerType.ugreen => UgreenClient(
        server: profile,
        dio: dio,
        startPlayback: owner == null
            ? null
            : _resources.ugreenStarter(owner: owner, profile: profile),
      ),
      MediaServerType.webdav => WebDavClient(
        server: profile,
        dio: dio,
        startPlayback: owner == null
            ? null
            : _resources.webDavStarter(owner: owner, profile: profile),
        metadataStore: _metadataStore,
        metadataLanguage: _metadataLanguage?.call() ?? 'zh-CN',
        playedItemIdsLoader: playedLoader,
      ),
      MediaServerType.openlist => OpenListClient(
        server: profile,
        dio: dio,
        preferSameOriginProxy: true,
        startPlayback: owner == null
            ? null
            : _resources.openListStarter(owner: owner, profile: profile),
        metadataStore: _metadataStore,
        metadataLanguage: _metadataLanguage?.call() ?? 'zh-CN',
        playedItemIdsLoader: playedLoader,
      ),
    }, dio);
  }

  Dio _dio(ServerProfile profile) {
    final origin = Uri.parse(profile.baseUrl);
    _policy.requireAllowed(origin);
    return Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 8),
          sendTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 15),
          followRedirects: false,
        ),
      )
      ..httpClientAdapter = IOHttpClientAdapter(
        createHttpClient: () => _policy.createClient(
          origin: origin,
          certificateSha256: profile.certificateFingerprint.isEmpty
              ? null
              : profile.certificateFingerprint,
        ),
      )
      ..interceptors.add(
        InterceptorsWrapper(
          onError: (error, handler) {
            if (error.error case SecurityException(code: 'certificate')) {
              // Auth adapters may intentionally discard the opaque Dio error.
              // Preserve the safe TLS failure category without exposing a cause.
              handler.next(
                error.copyWith(
                  type: DioExceptionType.badCertificate,
                  error: const HandshakeException(
                    'Upstream certificate rejected',
                  ),
                ),
              );
            } else {
              handler.next(error);
            }
          },
        ),
      );
  }

  bool needsOriginAuthorization(BoundServer server) {
    if (server.profile.type == MediaServerType.local) return false;
    try {
      final target = Uri.parse(server.profile.baseUrl);
      return _policy.originRequiringAuthorization(target) != null;
    } catch (_) {
      return false;
    }
  }

  Future<String?> authorizeOrigin(
    JsonObject input, {
    required void Function() checkOwner,
  }) async {
    checkOwner();
    final type = _serverType(str(input, 'type'));
    if (type == MediaServerType.local) return null;
    final target = Uri.parse(
      _baseUrl(str(input, 'baseUrl', max: 2048) ?? '', type),
    );
    final confirmation = str(input, 'confirmedOrigin');
    final origin = _policy.originRequiringAuthorization(target);
    if (origin == null) return null;
    final canonical = origin.toString();
    if (confirmation == null) return canonical;
    if (confirmation != canonical) throw ApiError.invalid;
    await _bounded(() => _policy.validateWebAuthorization(origin));

    return _writes.run(() async {
      checkOwner();
      if (_authorizedOrigins.contains(origin)) return null;
      if (_authorizedOrigins.length >= _maxWebOrigins) {
        throw const ApiError(429, 'rateLimited');
      }
      await _store.save(_originsNamespace, newToken(), canonical);
      _policy.activateWebAuthorization(origin);
      _authorizedOrigins.add(origin);
      return null;
    });
  }

  Future<String> fingerprint(JsonObject input) => _bounded(() async {
    final url = normalizeUgreenBaseUrl(str(input, 'baseUrl', max: 2048) ?? '');
    final origin = Uri.parse(url);
    return fetchUgreenCertificateFingerprint(
      url,
      resolveAddress: (uri) => _policy.resolveAddress(uri, origin: origin),
    );
  });

  Future<List<MediaUser>> test(
    JsonObject input, {
    required void Function() checkOwner,
  }) async {
    final id = str(input, 'id');
    final prior = id == null ? null : server(id);
    final expected = number(input, 'revision', min: 1);
    if (expected != null && prior?.revision != expected)
      throw ApiError.conflict;
    final candidate = await _bounded(() => _verify(input, prior, test: true));
    if (prior != null) checkCurrent(prior);
    checkOwner();
    return candidate.users;
  }

  Future<({String path, List<({String name, String path})> entries})>
  listDirectories(
    JsonObject input, {
    required void Function() checkOwner,
  }) async {
    final id = str(input, 'id');
    final prior = id == null ? null : server(id);
    final expected = number(input, 'revision', min: 1);
    if (expected != null && prior?.revision != expected) {
      throw ApiError.conflict;
    }
    final path = DirectoryLibrary.normalizeDirectoryPath(
      str(input, 'path', max: 1024) ?? '/',
    );
    final entries = await _bounded(() async {
      final candidate = await _verify(input, prior, test: true);
      if (!candidate.profile.type.supportsDirectoryBrowsing) {
        throw ApiError.unsupported;
      }
      final scoped = _openAdapter(candidate.profile);
      try {
        final client = scoped.client;
        if (client is! DirectoryMediaClient) {
          throw ApiError.unsupported;
        }
        final listed = await client.listDirectory(path);
        return [
          for (final entry in listed)
            if (entry.isDirectory)
              (name: entry.name, path: entry.relativePath),
        ];
      } finally {
        scoped.close();
      }
    });
    if (prior != null) checkCurrent(prior);
    checkOwner();
    return (path: path, entries: entries);
  }

  Future<BoundServer> save(
    JsonObject input, {
    String? id,
    required void Function() checkOwner,
    required void Function(BoundServer) invalidate,
  }) async {
    final prior = id == null ? null : server(id);
    final expected = number(input, 'revision', min: 1);
    if (prior != null && prior.revision != expected) throw ApiError.conflict;
    if (prior == null && expected != null) throw ApiError.invalid;
    final result = await _bounded(() => _verify(input, prior, test: false));
    return _writes.run(() async {
      checkOwner();
      if (prior != null) checkCurrent(prior);
      if (prior == null && _servers.length >= 128) {
        throw const ApiError(429, 'rateLimited');
      }
      final profile = result.profile;
      final stable =
          result.identityPreserving &&
          prior != null &&
          prior.userId == result.boundUserId &&
          prior.profile.remoteServerId == profile.remoteServerId &&
          prior.profile.baseUrl == profile.baseUrl;
      final bound = BoundServer(
        profile,
        result.boundUserId,
        (prior?.revision ?? 0) + 1,
        stable ? prior.progressId : newToken(),
        result.users
                .where((u) => u.id == result.boundUserId)
                .firstOrNull
                ?.name ??
            '',
      );
      await _store.save('servers', bound.id, bound.toStorage());
      _servers[bound.id] = bound;
      if (prior != null) {
        _browsers.remove(prior.id)?.close();
        invalidate(prior);
      }
      return bound;
    });
  }

  Uint8List exportConfig({required bool includeCredentials}) =>
      ServerConfig.encode(
        [for (final server in _servers.values) server.profile],
        includeCredentials: includeCredentials,
      );

  Future<({int added, int skipped})> importConfig(
    Uint8List bytes, {
    required void Function() checkOwner,
  }) async {
    final List<ServerProfile> incoming;
    try {
      incoming = ServerConfig.decode(bytes);
    } on FormatException {
      throw ApiError.invalid;
    }
    return _writes.run(() async {
      checkOwner();
      final preview = previewServerConfigMerge(
        [for (final server in _servers.values) server.profile],
        incoming,
      );
      if (preview.added.isEmpty) {
        return (added: 0, skipped: preview.skipped.length);
      }
      if (_servers.length + preview.added.length > 128) {
        throw const ApiError(429, 'rateLimited');
      }
      final prepared = <BoundServer>[];
      for (final raw in preview.added) {
        if (raw.directoryLibraries.length > _maxDirectoryLibraries) {
          throw ApiError.invalid;
        }
        final baseUrl = _baseUrl(raw.baseUrl, raw.type);
        if (raw.type == MediaServerType.local) {
          _localMediaPolicy.resolveMountRoot(baseUrl);
        } else {
          _policy.requireAllowed(Uri.parse(baseUrl));
        }
        final id = newToken();
        final deviceId = raw.deviceId.isNotEmpty ? raw.deviceId : newToken();
        final String profileUserId;
        final String boundUserId;
        switch (raw.type) {
          case MediaServerType.local:
            profileUserId = 'local';
            boundUserId = 'local';
          case MediaServerType.webdav:
            profileUserId = 'webdav';
            boundUserId = 'webdav';
          case MediaServerType.openlist:
            if (raw.usesAccount) {
              profileUserId = raw.userId.isNotEmpty
                  ? identifier(raw.userId)
                  : (raw.username.isEmpty ? 'openlist' : '');
              boundUserId = (raw.username.isEmpty || raw.accessToken.isNotEmpty)
                  ? profileUserId
                  : '';
            } else {
              profileUserId = '';
              boundUserId = raw.apiKey.isNotEmpty ? 'openlist' : '';
            }
          case MediaServerType.fnmovie:
            if (raw.accessToken.isNotEmpty) {
              profileUserId = id;
              boundUserId = id;
            } else {
              profileUserId = '';
              boundUserId = '';
            }
          case MediaServerType.jellyfin:
          case MediaServerType.emby:
          case MediaServerType.ugreen:
            if (raw.usesAccount) {
              profileUserId = raw.userId.isNotEmpty
                  ? identifier(raw.userId)
                  : '';
              boundUserId = raw.accessToken.isNotEmpty ? profileUserId : '';
            } else {
              profileUserId = '';
              boundUserId = '';
            }
        }
        final profile = raw.copyWith(
          id: id,
          baseUrl: baseUrl,
          userId: profileUserId,
          deviceId: deviceId,
        );
        prepared.add(BoundServer(profile, boundUserId, 1, newToken(), ''));
      }
      for (final bound in prepared) {
        await _store.save('servers', bound.id, bound.toStorage());
        _servers[bound.id] = bound;
      }
      return (added: prepared.length, skipped: preview.skipped.length);
    });
  }

  Future<void> remove(
    String id,
    int expected, {
    required void Function() checkOwner,
    required void Function(BoundServer) invalidate,
  }) => _writes.run(() async {
    checkOwner();
    final prior = server(id);
    if (prior.revision != expected) throw ApiError.conflict;
    await _store.delete('servers', id);
    _servers.remove(id);
    _browsers.remove(id)?.close();
    invalidate(prior);
  });

  /// Inserts or updates a server entry from a native sync exchange without
  /// issuing upstream network probes. Preserves existing server IDs,
  /// `progressId`s, and credentials when [applyCredentials] is false.
  Future<BoundServer> syncUpsert(
    SyncServerPayload payload, {
    required bool applyCredentials,
    required void Function(BoundServer) invalidate,
  }) => _writes.run(() async {
    if (payload.directoryLibraries.length > _maxDirectoryLibraries) {
      throw ApiError.invalid;
    }
    final targetKey = computeServerSyncKey(
      payload.toServerProfile(id: 'check', applyCredentials: false),
    );
    final prior = findBySyncKey(targetKey);
    if (prior == null && _servers.length >= 128) {
      throw const ApiError(429, 'rateLimited');
    }
    final id = prior?.id ?? newToken();
    final baseUrl = _baseUrl(payload.baseUrl, payload.type);
    final normalizedPayload = SyncServerPayload(
      name: payload.name,
      type: payload.type,
      baseUrl: baseUrl,
      usesAccount: payload.usesAccount,
      username: payload.username,
      userId: payload.userId,
      apiKey: payload.apiKey,
      accessToken: payload.accessToken,
      deviceId: payload.deviceId,
      remoteServerId: payload.remoteServerId,
      certificateFingerprint: payload.certificateFingerprint,
      webDavMetadataMode: payload.webDavMetadataMode,
      directoryLibraries: payload.directoryLibraries,
    );
    final rawProfile = normalizedPayload.toServerProfile(
      id: id,
      existing: prior?.profile,
      applyCredentials: applyCredentials,
    );
    final deviceId = rawProfile.deviceId.isNotEmpty
        ? rawProfile.deviceId
        : (prior?.profile.deviceId.isNotEmpty == true
              ? prior!.profile.deviceId
              : newToken());
    final String profileUserId;
    final String boundUserId;
    switch (rawProfile.type) {
      case MediaServerType.local:
        throw ApiError.unsupported;
      case MediaServerType.webdav:
        profileUserId = rawProfile.userId.isNotEmpty
            ? rawProfile.userId
            : 'webdav';
        boundUserId = profileUserId;
      case MediaServerType.openlist:
        if (rawProfile.usesAccount) {
          profileUserId = rawProfile.userId.isNotEmpty
              ? identifier(rawProfile.userId)
              : (rawProfile.username.isEmpty ? 'openlist' : '');
          boundUserId =
              (rawProfile.username.isEmpty || rawProfile.accessToken.isNotEmpty)
              ? (profileUserId.isNotEmpty ? profileUserId : 'openlist')
              : '';
        } else {
          profileUserId = '';
          boundUserId = rawProfile.apiKey.isNotEmpty ? 'openlist' : '';
        }
      case MediaServerType.fnmovie:
        if (rawProfile.accessToken.isNotEmpty) {
          profileUserId = id;
          boundUserId = id;
        } else {
          profileUserId = '';
          boundUserId = '';
        }
      case MediaServerType.jellyfin:
      case MediaServerType.emby:
      case MediaServerType.ugreen:
        if (rawProfile.usesAccount) {
          profileUserId = rawProfile.userId.isNotEmpty
              ? identifier(rawProfile.userId)
              : '';
          boundUserId = rawProfile.accessToken.isNotEmpty
              ? profileUserId
              : (prior?.userId ?? '');
        } else {
          profileUserId = '';
          boundUserId = prior?.userId ?? '';
        }
    }
    final profile = rawProfile.copyWith(
      id: id,
      baseUrl: baseUrl,
      userId: profileUserId,
      deviceId: deviceId,
    );
    final bound = BoundServer(
      profile,
      boundUserId,
      (prior?.revision ?? 0) + 1,
      prior?.progressId ?? newToken(),
      prior?.userDisplayName ?? '',
    );
    await _store.save('servers', bound.id, bound.toStorage());
    _servers[bound.id] = bound;
    if (prior != null) {
      _browsers.remove(prior.id)?.close();
      invalidate(prior);
    }
    return bound;
  });

  /// Removes a server identified by [syncKey] during native sync.
  Future<BoundServer?> syncRemoveBySyncKey(
    String syncKey, {
    required void Function(BoundServer) invalidate,
  }) => _writes.run(() async {
    final prior = findBySyncKey(syncKey);
    if (prior == null) return null;
    await _store.delete('servers', prior.id);
    _servers.remove(prior.id);
    _browsers.remove(prior.id)?.close();
    invalidate(prior);
    return prior;
  });

  Future<
    ({
      ServerProfile profile,
      String boundUserId,
      List<MediaUser> users,
      bool identityPreserving,
    })
  >
  _verify(JsonObject input, BoundServer? prior, {required bool test}) async {
    final previous = prior?.profile;
    final type = _serverType(str(input, 'type') ?? previous?.type.name);
    final baseUrl = _baseUrl(
      str(input, 'baseUrl', max: 2048) ?? previous?.baseUrl ?? '',
      type,
    );
    if (type == MediaServerType.local) {
      _localMediaPolicy.resolveMountRoot(baseUrl);
    } else {
      _policy.requireAllowed(Uri.parse(baseUrl));
    }
    final name = (str(input, 'name') ?? previous?.name ?? '').trim();
    if (name.isEmpty && !test) throw ApiError.invalid;
    final mode = str(input, 'authMode') ?? prior?.authMode ?? 'account';
    if (mode != 'account' && mode != 'apiKey' ||
        mode == 'apiKey' && !type.supportsApiKeyAuth) {
      throw ApiError.invalid;
    }
    final account = mode == 'account';
    final username = account
        ? (str(input, 'username') ?? previous?.username ?? '').trim()
        : '';
    final password = str(input, 'password', max: 4096);
    final key = (str(input, 'apiKey', max: 4096) ?? '').trim();
    final requestedUser = account
        ? ''
        : (str(input, 'userId') ??
                  (prior?.authMode == mode ? prior?.userId : null) ??
                  '')
              .trim();
    if (requestedUser.isNotEmpty) identifier(requestedUser);
    if (account &&
            ((username.isEmpty && !type.allowsAnonymousAccount) ||
                key.isNotEmpty) ||
        !account && password?.isNotEmpty == true) {
      throw ApiError.invalid;
    }
    final pinInput = str(input, 'certificateFingerprint');
    final pin = type == MediaServerType.ugreen
        ? normalizeUgreenFingerprint(
            pinInput ??
                (previous?.type == type
                    ? previous?.certificateFingerprint
                    : null) ??
                '',
          )
        : '';
    if (type != MediaServerType.ugreen && pinInput?.isNotEmpty == true)
      throw ApiError.invalid;
    final metaModeRaw = str(input, 'webDavMetadataMode', max: 32);
    WebDavMetadataMode metaMode = WebDavMetadataMode.off;
    if (type.supportsDirectoryMetadata) {
      if (metaModeRaw != null) {
        final parsedMode = WebDavMetadataMode.values
            .where((m) => m.name == metaModeRaw)
            .firstOrNull;
        if (parsedMode == null) throw ApiError.invalid;
        metaMode = parsedMode;
      } else if (previous?.type.supportsDirectoryMetadata == true) {
        metaMode = previous!.webDavMetadataMode;
      }
    }
    var directoryLibraries = const <DirectoryLibrary>[];
    if (type.supportsDirectoryBrowsing) {
      if (input.containsKey('directoryLibraries')) {
        directoryLibraries = _parseDirectoryLibraries(
          input['directoryLibraries'],
        );
      } else if (previous?.type.supportsDirectoryBrowsing == true) {
        directoryLibraries = previous!.directoryLibraries;
      }
    } else if (input['directoryLibraries'] case final List list
        when list.isNotEmpty) {
      throw ApiError.invalid;
    }
    final same =
        prior != null &&
        previous != null &&
        previous.type == type &&
        previous.baseUrl == baseUrl &&
        prior.authMode == mode &&
        previous.certificateFingerprint == pin &&
        (account
            ? previous.username == username
            : (type == MediaServerType.openlist ||
                  prior.userId.isEmpty ||
                  prior.userId == requestedUser));
    var profile = ServerProfile(
      id: prior?.id ?? newToken(),
      name: name,
      baseUrl: baseUrl,
      type: type,
      username: username,
      certificateFingerprint: pin,
      webDavMetadataMode: metaMode,
      directoryLibraries: directoryLibraries,
      deviceId: same ? previous.deviceId : newToken(),
      apiKey: account
          ? ''
          : (key.isNotEmpty ? key : (same ? previous.apiKey : '')),
      accessToken: type == MediaServerType.webdav
          ? (password ?? (same ? previous.accessToken : ''))
          : (account && same ? previous.accessToken : ''),
      userId: type == MediaServerType.local
          ? 'local'
          : type == MediaServerType.webdav
          ? 'webdav'
          : (type == MediaServerType.openlist && account && username.isEmpty)
          ? (same && previous.userId.isNotEmpty ? previous.userId : 'openlist')
          : (account && same ? previous.userId : ''),
      remoteServerId: same ? previous.remoteServerId : '',
    );
    if (type == MediaServerType.local) {
      // Verified below via LocalMediaServerClient.users() within allowed roots.
    } else if (type == MediaServerType.webdav) {
      // Verified below via WebDavClient.users() -> PROPFIND probe.
    } else if (type == MediaServerType.openlist &&
        account &&
        username.isEmpty) {
      // Guest / anonymous OpenList mode: verified below via /api/me + root list.
    } else if (account && password != null) {
      profile = await _login(profile, password);
    } else if (account ? profile.accessToken.isEmpty : profile.apiKey.isEmpty) {
      throw ApiError.invalid;
    }
    if (!account &&
        type == MediaServerType.jellyfin &&
        requestedUser.isEmpty &&
        !test) {
      throw ApiError.invalid;
    }
    // Only probe the configured service with the credentials intended for it;
    // using a public System/Info endpoint would not verify the binding.
    final scoped = _openAdapter(profile);
    try {
      final users = await scoped.client.users();
      if (users.isEmpty) {
        throw const ApiError(403, 'auth');
      }
      final id = switch (type) {
        MediaServerType.openlist when !account => users.first.id,
        MediaServerType.openlist when account && username.isEmpty =>
          users.first.id,
        _ => account ? profile.userId : requestedUser,
      };
      if (type == MediaServerType.openlist &&
          account &&
          username.isEmpty &&
          profile.userId != id) {
        profile = profile.copyWith(userId: identifier(id));
      }
      if (id.isNotEmpty && !users.any((u) => u.id == id)) {
        throw const ApiError(403, 'auth');
      }
      if (id.isNotEmpty) {
        identifier(id);
        await scoped.client.views(id);
      }
      return (
        profile: profile,
        boundUserId: id,
        users: users,
        identityPreserving: same,
      );
    } finally {
      scoped.close();
    }
  }

  Future<ServerProfile> _login(ServerProfile profile, String password) async {
    final dio = _dio(profile);
    try {
      if (profile.type == MediaServerType.fnmovie) {
        final auth = await FnMovieAuthService(dio: dio).authenticate(
          baseUrl: profile.baseUrl,
          username: profile.username,
          password: password,
        );
        final base = _baseUrl(auth.baseUrl, profile.type);
        _policy.requireAllowed(
          Uri.parse(base),
          origin: Uri.parse(profile.baseUrl),
        );
        // fnOS binds a token to the verified login but has no separate user GUID.
        return profile.copyWith(
          baseUrl: base,
          accessToken: auth.accessToken,
          userId: profile.id,
        );
      }
      if (profile.type == MediaServerType.openlist) {
        final auth = await OpenListAuthService(dio: dio).authenticate(
          baseUrl: profile.baseUrl,
          username: profile.username,
          password: password,
        );
        return profile.copyWith(
          accessToken: auth.accessToken,
          userId: identifier(auth.userId),
          username: auth.username,
          remoteServerId: auth.remoteServerId,
        );
      }
      final result = await switch (profile.type) {
        MediaServerType.jellyfin => JellyfinAuthService(dio: dio).authenticate(
          baseUrl: profile.baseUrl,
          username: profile.username,
          password: password,
          deviceId: profile.deviceId,
        ),
        MediaServerType.emby => EmbyAuthService(dio: dio).authenticate(
          baseUrl: profile.baseUrl,
          username: profile.username,
          password: password,
          deviceId: profile.deviceId,
        ),
        MediaServerType.ugreen => UgreenAuthService(dio: dio).authenticate(
          baseUrl: profile.baseUrl,
          username: profile.username,
          password: password,
          deviceId: profile.deviceId,
          fingerprint: profile.certificateFingerprint,
        ),
        MediaServerType.fnmovie ||
        MediaServerType.webdav ||
        MediaServerType.openlist ||
        MediaServerType.local => throw StateError('unreachable'),
      };
      return profile.copyWith(
        accessToken: result.accessToken,
        userId: identifier(result.userId),
        username: result.username,
        remoteServerId: result.remoteServerId,
      );
    } finally {
      dio.close(force: true);
    }
  }

  static const _maxDirectoryLibraries = 32;

  static List<DirectoryLibrary> _parseDirectoryLibraries(Object? raw) {
    if (raw == null) return const [];
    if (raw is! List || raw.length > _maxDirectoryLibraries) {
      throw ApiError.invalid;
    }
    final parsed = <DirectoryLibrary>[];
    for (final item in raw) {
      if (item is! Map<String, dynamic>) throw ApiError.invalid;
      final rawPath = str(item, 'path', max: 1024);
      if (rawPath == null || rawPath.trim().isEmpty) throw ApiError.invalid;
      final rawName = str(item, 'name', max: 128) ?? '';
      parsed.add(
        DirectoryLibrary(
          path: DirectoryLibrary.normalizeDirectoryPath(rawPath),
          name: rawName.trim(),
        ),
      );
    }
    return DirectoryLibrary.normalizeList(parsed);
  }

  static MediaServerType _serverType(String? name) =>
      MediaServerType.values.where((type) => type.name == name).firstOrNull ??
      (throw ApiError.invalid);

  static String _baseUrl(String raw, MediaServerType type) {
    if (type == MediaServerType.local) {
      try {
        return normalizeLocalMountPath(raw);
      } on FormatException {
        throw ApiError.invalid;
      }
    }
    if (type == MediaServerType.ugreen) return normalizeUgreenBaseUrl(raw);
    final url = Uri.parse(normalizeBaseUrl(raw));
    if (url.authority.contains('@') ||
        url.hasQuery ||
        url.hasFragment ||
        url.port < 1 ||
        url.port > 65535) {
      throw ApiError.invalid;
    }
    return url.toString().replaceFirst(RegExp(r'/+$'), '');
  }

  Future<void> close() async {
    await _writes.idle;
    for (final client in _browsers.values) {
      client.close();
    }
    _browsers.clear();
  }
}
