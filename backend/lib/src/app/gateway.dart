import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:logging/logging.dart';
import 'package:sakuga_media/data/directory_media/directory_media_client.dart';
import 'package:sakuga_media/data/local/local_media_client.dart';
import 'package:sakuga_media/data/media_server/media_models.dart';
import 'package:sakuga_media/data/media_server/server_config.dart';
import 'package:sakuga_media/data/media_server/server_profile.dart';
import 'package:sakuga_media/data/sync/gateway_discovery_models.dart';
import 'package:sakuga_media/data/sync/sync_models.dart';
import 'package:sakuga_media/gateway_codec.dart';
import 'package:shelf/shelf.dart';

import '../core/http/api_error.dart';
import '../core/logging.dart' show backendApiLoggerName;
import '../core/security/security.dart';
import '../features/cast/cast_service.dart';
import '../features/media/resources.dart';
import '../features/metadata/metadata_service.dart';
import '../features/playback/playback.dart';
import '../features/playback/progress_store.dart';
import '../features/playback/skip_rule_store.dart';
import '../features/servers/server_directory.dart';
import '../features/sync/sync_service.dart';

part 'gateway_rest.dart';

/// REST and media dispatch for the same-origin web service. Packaged assets
/// are served separately by WebHost, never interpreted by this API.
class Gateway {
  Gateway._(
    this._auth,
    this._directory,
    this._progress,
    this._skipRules,
    this._resources,
    this._playback,
    this._metadata,
    this._sync,
    this._cast,
    this._instanceId,
    this._displayName,
  );

  static const _gatewayKvNamespace = 'gateway';
  static const _instanceIdKey = 'instance_id';
  static final _idRandom = Random.secure();
  static final _instanceIdPattern = RegExp(r'^[a-f0-9]{32}$');

  static Future<String> _loadOrCreateInstanceId(EncryptedStore store) async {
    final existing = await store.load(_gatewayKvNamespace, _instanceIdKey);
    if (existing != null && _instanceIdPattern.hasMatch(existing)) {
      return existing;
    }
    final bytes = List<int>.generate(16, (_) => _idRandom.nextInt(256));
    final generated = [
      for (final b in bytes) b.toRadixString(16).padLeft(2, '0'),
    ].join();
    await store.save(_gatewayKvNamespace, _instanceIdKey, generated);
    return generated;
  }

  static Future<Gateway> open({
    required SiteAuth auth,
    required EncryptedStore store,
    required OutboundPolicy policy,
    List<String> localMediaRoots = const [],
    String? metadataDatabasePath,
    String metadataProxyUrl = '',
    MetadataService? metadataService,
    GatewayCastService? castService,
    String? displayName,
    Duration playbackTtl = const Duration(minutes: 30),
    Duration sweepInterval = const Duration(minutes: 1),
    DateTime Function()? clock,
  }) async {
    if (playbackTtl <= Duration.zero || sweepInterval <= Duration.zero) {
      throw ArgumentError('Playback timeouts must be positive');
    }
    final instanceId = await _loadOrCreateInstanceId(store);
    final sanitizedName = sanitizeGatewayDisplayName(displayName);
    final localPolicy = LocalMediaAccessPolicy(
      allowedRoots: List.unmodifiable(localMediaRoots),
    );
    final metadata =
        metadataService ??
        await MetadataService.open(
          encryptedStore: store,
          databasePath: metadataDatabasePath,
          defaultProxyUrl: metadataProxyUrl,
        );
    final resources = ResourceService(
      policy: policy,
      localPolicy: localPolicy,
      metadataImagePolicy: metadata.imagePolicyFor,
    );
    final progress = ProgressStore(store);
    final directory = await ServerDirectory.open(
      store,
      policy,
      resources,
      localMediaPolicy: localPolicy,
      metadataStore: metadata.store,
      metadataLanguage: () => metadata.config.language,
      loadPlayedItemIds: (bound) async {
        final entries = await progress.entries(bound);
        return {
          for (final entry in entries.entries)
            if (entry.value.completed) entry.key,
        };
      },
    );
    final skipRules = SkipRuleStore(store);
    final sync = await SyncService.open(
      store: store,
      directory: directory,
      progress: progress,
      skipRules: skipRules,
      metadata: metadata,
      gatewayInstanceId: instanceId,
      clock: clock,
    );
    progress.onSaved = sync.recordProgressSaved;
    skipRules.onSaved = sync.recordSkipRuleSaved;
    skipRules.onDeleted = sync.recordSkipRuleDeleted;
    final playback = PlaybackManager(
      directory: directory,
      progress: progress,
      resources: resources,
      ownerIsActive: (owner) => owner.startsWith('sync:')
          ? sync.isTokenIdActive(owner.substring(5))
          : auth.isSessionActive(owner),
      leaseTtl: playbackTtl,
      sweepInterval: sweepInterval,
      now: clock ?? DateTime.now,
    );
    final cast =
        castService ??
        GatewayCastService(
          directory: directory,
          progress: progress,
          resources: resources,
        );
    return Gateway._(
      auth,
      directory,
      progress,
      skipRules,
      resources,
      playback,
      metadata,
      sync,
      cast,
      instanceId,
      sanitizedName,
    );
  }

  final SiteAuth _auth;
  final ServerDirectory _directory;
  final ProgressStore _progress;
  final SkipRuleStore _skipRules;
  final ResourceService _resources;
  final PlaybackManager _playback;
  final MetadataService _metadata;
  final SyncService _sync;
  final GatewayCastService _cast;
  final String _instanceId;
  final String? _displayName;
  final _requests = <Future<void>>{};
  bool _closed = false;

  String get instanceId => _instanceId;
  String? get displayName => _displayName;

  Future<void> handle(HttpRequest request) {
    final future = _handle(request);
    _requests.add(future);
    return future.whenComplete(() => _requests.remove(future));
  }

  late final Handler _rest = const Pipeline()
      .addMiddleware(_restAccessLog)
      .addMiddleware(_restErrors)
      .addHandler(_api);

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      if (!_closed) {
        response.headers.set('X-Content-Type-Options', 'nosniff');
        response.headers.set('Referrer-Policy', 'no-referrer');
      }
      final rawPath = request.uri.path;
      if (rawPath.startsWith('/media/')) {
        if (_closed) throw const ApiError(503, 'server');
        final authResult = await _authenticateRequest(request);
        if (await _resources.handle(request, owner: authResult.owner)) return;
        throw ApiError.notFound;
      }
      List<String>? segments;
      try {
        segments = request.uri.pathSegments;
      } on FormatException {
        // Shelf cannot represent this path. The API handler still maps it to
        // invalidData (or the closed response), with no raw path in its log.
        if (rawPath.startsWith('/api/v1/')) {
          await _serveRest(request, _rest, malformedPath: true);
          return;
        }
        if (_closed) throw const ApiError(503, 'server');
        rethrow;
      }
      if (segments.length >= 3 && segments[0] == 'api' && segments[1] == 'v1') {
        await _serveRest(request, _rest);
        return;
      }
      // Preserve the direct listener's native fallback when WebHost is absent.
      if (_closed) throw const ApiError(503, 'server');
      throw ApiError.notFound;
    } catch (error) {
      final api = ApiError.from(error);
      try {
        response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
        if (request.contentLength != 0 && api.status < 500) {
          response.persistentConnection = false;
        }
        await _respond(response, api.status, {'error': api.code});
      } catch (_) {
        // A native stream may have committed its headers, or the peer left.
        await _closeResponse(response);
      }
    }
  }

  Future<Response> _api(Request shelfRequest) async {
    if (_closed) throw const ApiError(503, 'server');
    final path = _restPath(shelfRequest);
    if (path == null) throw ApiError.invalid;
    final request = _nativeRequest(shelfRequest);
    final method = shelfRequest.method;
    if (path case ['health'] when method == 'GET') {
      return _restResponse(200, {
        'ok': true,
        'service': gatewayDiscoveryServiceName,
        'protocolVersion': gatewayDiscoveryProtocolVersion,
        'id': _instanceId,
        if (_displayName != null) 'name': _displayName,
      });
    }
    if (path case ['auth', 'session'] when method == 'GET') {
      return _restResponse(200, {
        'authenticated': _auth.isAuthenticated(request),
      });
    }
    if (path case ['auth', 'login'] when method == 'POST') {
      final checkPassword = _auth.startLogin(request);
      final owner = _auth.sessionId(request);
      final body = await _readRestJson(shelfRequest);
      final password = str(body, 'password', max: 4096);
      if (password == null) throw ApiError.invalid;
      if (!checkPassword(password)) throw ApiError.siteAuth;
      if (owner != null) _playback.revokeOwner(owner);
      return _restResponse(200, {'authenticated': true});
    }
    if (path case ['auth', 'logout'] when method == 'POST') {
      _auth.validateOrigin(request);
      final owner = _auth.sessionId(request);
      _auth.logout(request);
      if (owner != null) _playback.revokeOwner(owner);
      return _restResponse(204);
    }
    if (path.isNotEmpty && path.first == 'sync') {
      return _handleSync(path, method, request, shelfRequest);
    }
    final allowBearer =
        (path.length >= 3 && path[0] == 'servers') ||
        (path.length >= 2 && path[0] == 'playback');
    final authResult = allowBearer
        ? await _authenticateRequest(request)
        : _authenticateWebOnly(request);
    final owner = authResult.owner;
    final isBearer = authResult.isBearer;
    void checkOwner() {
      if (isBearer) {
        if (!_sync.isTokenIdActive(owner.substring(5))) throw ApiError.siteAuth;
      } else {
        if (!_auth.isSessionActive(owner)) throw ApiError.siteAuth;
      }
    }

    final query = _Query(request.uri.queryParametersAll);
    switch (path) {
      case ['local-roots'] when method == 'GET':
        return _restResponse(200, {
          'enabled': _directory.localMediaEnabled,
          'roots': _directory.allowedLocalRoots,
        });
      case ['servers'] when method == 'GET':
        return _restResponse(
          200,
          _directory.servers
              .map(
                (v) => v.toPublicJson(
                  needsOriginAuthorization: _directory.needsOriginAuthorization(
                    v,
                  ),
                ),
              )
              .toList(),
        );
      case ['servers'] when method == 'POST':
        final saved = await _directory.save(
          await _readRestJson(shelfRequest),
          checkOwner: checkOwner,
          invalidate: _playback.revokeServer,
        );
        await _sync.recordServerSaved(saved);
        return _restResponse(201, saved.toPublicJson());
      case ['servers', 'authorize'] when method == 'POST':
        final origin = await _directory.authorizeOrigin(
          await _readRestJson(shelfRequest),
          checkOwner: checkOwner,
        );
        return _restResponse(200, {'origin': origin});
      case ['servers', 'test'] when method == 'POST':
        final users = await _directory.test(
          await _readRestJson(shelfRequest),
          checkOwner: checkOwner,
        );
        return _restResponse(200, {
          'users': users.map(GatewayCodec.encodeUser).toList(),
        });
      case ['servers', 'directories'] when method == 'POST':
        final listed = await _directory.listDirectories(
          await _readRestJson(shelfRequest),
          checkOwner: checkOwner,
        );
        return _restResponse(200, {
          'path': listed.path,
          'entries': [
            for (final entry in listed.entries)
              {'name': entry.name, 'path': entry.path},
          ],
        });
      case ['servers', 'fingerprint'] when method == 'POST':
        final fingerprint = await _directory.fingerprint(
          await _readRestJson(shelfRequest),
        );
        checkOwner();
        return _restResponse(200, {'fingerprint': fingerprint});
      case ['servers', 'export'] when method == 'POST':
        final includeCredentials = flag(
          await _readRestJson(shelfRequest),
          'includeCredentials',
        );
        if (includeCredentials == null) throw ApiError.invalid;
        checkOwner();
        return _restBytesResponse(
          200,
          _directory.exportConfig(includeCredentials: includeCredentials),
        );
      case ['servers', 'import'] when method == 'POST':
        final bytes = await _readRestBytes(
          shelfRequest,
          maximum: serverConfigMaxBytes,
        );
        final result = await _directory.importConfig(
          bytes,
          checkOwner: checkOwner,
        );
        if (result.added > 0) {
          await _sync.recordImportedServers();
        }
        return _restResponse(200, {
          'added': result.added,
          'skipped': result.skipped,
        });
      case ['servers', final id] when method == 'PATCH':
        final saved = await _directory.save(
          await _readRestJson(shelfRequest),
          id: identifier(id),
          checkOwner: checkOwner,
          invalidate: _playback.revokeServer,
        );
        await _sync.recordServerSaved(saved);
        return _restResponse(200, saved.toPublicJson());
      case ['servers', final id] when method == 'DELETE':
        final revision = query.integer('revision', min: 1);
        if (revision == null) throw ApiError.conflict;
        final serverId = identifier(id);
        final prior = _directory.server(serverId);
        await _directory.remove(
          serverId,
          revision,
          checkOwner: checkOwner,
          invalidate: _playback.revokeServer,
        );
        _metadata.clearServerCache(serverId);
        await _sync.recordServerRemoved(prior);
        return _restResponse(204);
      case ['metadata', 'settings'] when method == 'GET':
        return _restResponse(200, _metadata.publicSettings());
      case ['metadata', 'settings'] when method == 'PUT':
        final body = await _readRestJson(shelfRequest);
        checkOwner();
        final updated = await _metadata.updateSettings(body);
        return _restResponse(200, updated);
      case ['metadata', 'test'] when method == 'POST':
        final body = await _readRestJson(shelfRequest);
        checkOwner();
        final result = await _metadata.testConnection(body);
        checkOwner();
        return _restResponse(200, result);
      case ['metadata', 'cache'] when method == 'DELETE':
        checkOwner();
        final preserveManual = query.boolean('preserveManual') ?? false;
        _metadata.clearCache(preserveManual: preserveManual);
        return _restResponse(204);
      case ['cast', 'discover'] when method == 'POST':
        checkOwner();
        final devices = await _cast.discover();
        checkOwner();
        return _restResponse(200, {'devices': devices});
      case ['cast', 'session'] when method == 'GET':
        checkOwner();
        return _restResponse(200, await _cast.sessionSnapshot(owner: owner));
      case ['cast', 'session'] when method == 'POST':
        final body = await _readRestJson(shelfRequest);
        checkOwner();
        final serverId = identifier(str(body, 'serverId') ?? '');
        final itemId = identifier(str(body, 'itemId', max: 2048) ?? '');
        final deviceUdn = str(body, 'deviceUdn', max: 512);
        if (deviceUdn == null || deviceUdn.isEmpty) throw ApiError.invalid;
        final startMs = number(body, 'startPositionMs', min: 0) ?? 0;
        final seriesId = str(body, 'seriesId', max: 2048);
        final server = _directory.server(serverId);
        _directory.checkCurrent(server);
        if (!server.configured) throw const ApiError(403, 'auth');
        return _restResponse(
          200,
          await _cast.startSession(
            owner: owner,
            server: server,
            itemId: itemId,
            deviceUdn: deviceUdn,
            autoNext: flag(body, 'autoNext') ?? true,
            allowTranscode: flag(body, 'allowTranscode') ?? true,
            startPosition: Duration(milliseconds: startMs),
            seriesId: seriesId,
          ),
        );
      case ['cast', 'session', 'control'] when method == 'POST':
        final body = await _readRestJson(shelfRequest);
        checkOwner();
        final action = str(body, 'action', max: 64);
        if (action == null || action.isEmpty) throw ApiError.invalid;
        final positionMs = number(body, 'positionMs', min: 0);
        final volume = number(body, 'volume', min: 0, max: 100);
        final muted = flag(body, 'muted');
        final deviceUdn = str(body, 'deviceUdn', max: 512);
        final episodeId = str(body, 'episodeId', max: 2048);
        final audioStreamIndex = number(body, 'audioStreamIndex', min: 0);
        final subtitleIndex = number(body, 'subtitleIndex', min: 0);
        final clearSubtitle = flag(body, 'clearSubtitle') ?? false;
        return _restResponse(
          200,
          await _cast.control(
            owner: owner,
            action: action,
            positionMs: positionMs,
            volume: volume,
            muted: muted,
            deviceUdn: deviceUdn,
            episodeId: episodeId,
            audioStreamIndex: audioStreamIndex,
            subtitleIndex: subtitleIndex,
            clearSubtitle: clearSubtitle,
          ),
        );
      case ['cast', 'session'] when method == 'DELETE':
        checkOwner();
        await _cast.stopSession();
        return _restResponse(204);
      case ['servers', final id, ...final subpath] when subpath.isNotEmpty:
        final server = _directory.server(identifier(id));
        if (isBearer && server.profile.type != MediaServerType.local) {
          throw ApiError.siteAuth;
        }
        if (subpath case ['metadata', 'search'] when method == 'POST') {
          if (!server.profile.type.supportsDirectoryMetadata) {
            throw ApiError.unsupported;
          }
          final body = await _readRestJson(shelfRequest);
          checkOwner();
          final results = await _metadata.search(
            server.id,
            body,
            registerPreviewImage: (url) => _resources.registerExternalImage(
              owner: owner,
              url: url,
              scopeId: server.id,
            ),
          );
          checkOwner();
          return _restResponse(200, results);
        }
        if (subpath case ['metadata', 'binding'] when method == 'PUT') {
          if (!server.profile.type.supportsDirectoryMetadata) {
            throw ApiError.unsupported;
          }
          final body = await _readRestJson(shelfRequest);
          checkOwner();
          final normalizedPath = await _metadata.setManualBinding(
            server.id,
            body,
          );
          await _sync.recordManualBindingSaved(server, normalizedPath);
          return _restResponse(204);
        }
        if (subpath case ['metadata', 'binding'] when method == 'DELETE') {
          if (!server.profile.type.supportsDirectoryMetadata) {
            throw ApiError.unsupported;
          }
          final rawPath = query.string('path');
          if (rawPath == null || rawPath.isEmpty) throw ApiError.invalid;
          checkOwner();
          final normalizedPath = _metadata.clearBinding(server.id, rawPath);
          await _sync.recordManualBindingCleared(server, normalizedPath);
          return _restResponse(204);
        }
        if (subpath case ['metadata', 'cache'] when method == 'DELETE') {
          if (!server.profile.type.supportsDirectoryMetadata) {
            throw ApiError.unsupported;
          }
          checkOwner();
          final preserveManual = query.boolean('preserveManual') ?? false;
          _metadata.clearServerCache(
            server.id,
            preserveManual: preserveManual,
          );
          return _restResponse(204);
        }
        if (subpath case ['metadata', 'scrape'] when method == 'POST') {
          if (!server.profile.type.supportsDirectoryMetadata) {
            throw ApiError.unsupported;
          }
          final body = await _readRestJson(shelfRequest);
          checkOwner();
          _directory.checkCurrent(server);
          if (!server.configured) throw const ApiError(403, 'auth');
          final client = _directory.browser(server).client;
          if (client is! DirectoryMediaClient) throw ApiError.unsupported;
          final libraryId = str(body, 'libraryId', max: 2048);
          final forceRefresh = flag(body, 'forceRefresh') ?? false;
          final progress = _metadata.startBatchScrape(
            serverId: server.id,
            client: client,
            userId: server.userId,
            libraryId: libraryId,
            serverMode: server.profile.webDavMetadataMode,
            forceRefresh: forceRefresh,
          );
          return _restResponse(200, progress.toJson());
        }
        if (subpath case ['metadata', 'scrape'] when method == 'GET') {
          if (!server.profile.type.supportsDirectoryMetadata) {
            throw ApiError.unsupported;
          }
          return _restResponse(
            200,
            _metadata.batchScrapeStatus(server.id).toJson(),
          );
        }
        if (subpath case ['metadata', 'scrape'] when method == 'DELETE') {
          if (!server.profile.type.supportsDirectoryMetadata) {
            throw ApiError.unsupported;
          }
          checkOwner();
          _metadata.cancelBatchScrape(server.id);
          return _restResponse(204);
        }
        if (subpath case ['skip-rules', final seriesId] when method == 'GET') {
          final id = identifier(seriesId);
          final rule = await _skipRules.get(server, id);
          checkOwner();
          if (rule == null) return _restResponse(204);
          return _restResponse(200, {
            'seriesId': rule.seriesId,
            if (rule.hasIntro) 'introSeconds': rule.introSeconds,
            if (rule.hasOutro) 'outroSeconds': rule.outroSeconds,
            'updatedAtMs': rule.updatedAtMs,
          });
        }
        if (subpath case ['skip-rules', final seriesId] when method == 'PUT') {
          final id = identifier(seriesId);
          final body = await _readRestJson(shelfRequest);
          final intro = number(body, 'introSeconds', min: 0);
          final outro = number(body, 'outroSeconds', min: 0);
          if ((intro != null && intro > SeriesSkipRule.maxSeconds) ||
              (outro != null && outro > SeriesSkipRule.maxSeconds)) {
            throw ApiError.invalid;
          }
          checkOwner();
          final nowMs = DateTime.now().toUtc().millisecondsSinceEpoch;
          final rule = SeriesSkipRule(
            serverId: server.id,
            seriesId: id,
            introSeconds: intro != null && intro > 0 ? intro : null,
            outroSeconds: outro != null && outro > 0 ? outro : null,
            updatedAtMs: nowMs,
          );
          if (rule.isEmpty) {
            await _skipRules.delete(server, id);
            return _restResponse(204);
          }
          await _skipRules.save(server, rule);
          return _restResponse(200, {
            'seriesId': rule.seriesId,
            if (rule.hasIntro) 'introSeconds': rule.introSeconds,
            if (rule.hasOutro) 'outroSeconds': rule.outroSeconds,
            'updatedAtMs': rule.updatedAtMs,
          });
        }
        if (subpath case ['skip-rules', final seriesId]
            when method == 'DELETE') {
          final id = identifier(seriesId);
          checkOwner();
          await _skipRules.delete(server, id);
          return _restResponse(204);
        }
        if (subpath case ['items', final itemId, 'playback']
            when method == 'POST') {
          final body = await _readRestJson(shelfRequest);
          checkOwner();
          _directory.checkCurrent(server);
          if (!server.configured) throw const ApiError(403, 'auth');
          return _restResponse(
            200,
            await _playback.create(server, owner, identifier(itemId), body),
          );
        }
        if (subpath case ['items', final itemId, 'played']
            when method == 'PUT') {
          final played = flag(await _readRestJson(shelfRequest), 'played');
          if (played == null) throw ApiError.invalid;
          final item = identifier(itemId);
          await _playback.withItem(server, item, () async {
            checkOwner();
            _directory.checkCurrent(server);
            if (!server.configured) throw const ApiError(403, 'auth');
            if (server.profile.type.supportsRemotePlayed) {
              await _directory
                  .browser(server)
                  .client
                  .setPlayed(server.userId, item, played: played);
              _directory.checkCurrent(server);
              await _progress.remove(server, item);
            } else {
              await _progress.save(
                server,
                item,
                ProgressEntry(Duration.zero, played, DateTime.now().toUtc()),
              );
            }
          });
          return _restResponse(204);
        }
        if (method != 'GET') throw ApiError.notFound;
        return _browse(server, owner, subpath, query, checkOwner);
      case ['playback', final id, 'events'] when method == 'POST':
        final body = await _readRestJson(shelfRequest);
        checkOwner();
        await _playback.event(identifier(id), owner, body);
        return _restResponse(204);
      case ['playback', final id] when method == 'DELETE':
        await _playback.remove(identifier(id), owner);
        return _restResponse(204);
      default:
        throw ApiError.notFound;
    }
  }

  Future<Response> _browse(
    BoundServer server,
    String owner,
    List<String> route,
    _Query query,
    void Function() checkOwner,
  ) async {
    if (!server.configured) throw const ApiError(403, 'auth');
    final client = _directory.browser(server).client;
    final user = server.userId;
    void fence() {
      checkOwner();
      _directory.checkCurrent(server);
    }

    String? artwork(MediaImageResource image, {int width = 600}) =>
        _resources.registerImage(
          owner: owner,
          profile: server.profile,
          image: image,
          width: width,
        );
    Object encode(MediaItem item, {bool banner = false}) =>
        GatewayCodec.encodeItem(
          item,
          artworkUrl: artwork,
          bannerArtworkUrl: banner
              ? (image) => artwork(image, width: 1920)
              : null,
        );
    Future<Response> multiple(
      List<MediaItem> items, {
      bool banner = false,
    }) async {
      final pending = items.isEmpty
          ? <String, ProgressEntry>{}
          : await _progress.entries(server);
      fence();
      return _restResponse(200, [
        for (final item in items)
          encode(pending[item.id]?.apply(item) ?? item, banner: banner),
      ]);
    }

    switch (route) {
      case ['users']:
        final users = await client.users();
        fence();
        return _restResponse(
          200,
          users
              .where((u) => u.id == user)
              .map(GatewayCodec.encodeUser)
              .toList(),
        );
      case ['libraries']:
        final views = await client.views(user);
        fence();
        return _restResponse(
          200,
          views.map(GatewayCodec.encodeLibrary).toList(),
        );
      case ['directories']:
        if (client is! DirectoryMediaClient) {
          throw ApiError.unsupported;
        }
        final rawPath = query.string('path') ?? '/';
        if (rawPath.length > 1024) throw ApiError.invalid;
        final path = DirectoryLibrary.normalizeDirectoryPath(rawPath);
        final listed = await client.listDirectory(path);
        fence();
        return _restResponse(200, {
          'path': path,
          'entries': [
            for (final entry in listed)
              if (entry.isDirectory)
                {'name': entry.name, 'path': entry.relativePath},
          ],
        });
      case ['libraries', final parentId, 'genres']:
        final genres = await client.genres(user, identifier(parentId));
        fence();
        return _restResponse(200, genres);
      case ['libraries', final parentId, 'years']:
        final years = await client.years(user, identifier(parentId));
        fence();
        return _restResponse(200, years);
      case ['libraries', final parentId, 'items']:
        const defaultTypes = {
          MediaType.movie,
          MediaType.series,
          MediaType.episode,
          MediaType.video,
          MediaType.musicVideo,
          MediaType.folder,
        };
        final types =
            query
                .multiple('types')
                ?.map(
                  (name) =>
                      MediaType.values
                          .where((v) => v.name == name)
                          .firstOrNull ??
                      (throw ApiError.invalid),
                )
                .toSet() ??
            defaultTypes;
        final sort = query.string('sort');
        final page = await client.items(
          user,
          identifier(parentId),
          startIndex: query.integer('startIndex', max: 0x7fffffff) ?? 0,
          limit: query.limit(60),
          types: types,
          sort: sort == null
              ? MediaSort.name
              : MediaSort.values.where((v) => v.name == sort).firstOrNull ??
                    (throw ApiError.invalid),
          genre: query.string('genre'),
          isPlayed: query.boolean('isPlayed'),
          year: query.integer('year', min: 1, max: 9999),
          descending: query.boolean('descending') ?? false,
        );
        final pending = page.items.isEmpty
            ? <String, ProgressEntry>{}
            : await _progress.entries(server);
        fence();
        return _restResponse(
          200,
          GatewayCodec.encodePage(
            MediaItemsPage(
              items: [
                for (final item in page.items)
                  pending[item.id]?.apply(item) ?? item,
              ],
              totalRecordCount: page.totalRecordCount,
              hasMore: page.hasMore,
              nextStartIndex: page.nextStartIndex,
            ),
            artworkUrl: artwork,
          ),
        );
      case ['items', final itemId]:
        final id = identifier(itemId);
        final item = await client.item(user, id);
        final pending = await _progress.entry(server, id);
        fence();
        return _restResponse(
          200,
          encode(pending?.apply(item) ?? item, banner: true),
        );
      case ['items', final itemId, 'segments']:
        final id = identifier(itemId);
        final segments = client is MediaSegmentsClient
            ? await (client as MediaSegmentsClient).mediaSegments(user, id)
            : const <MediaSegment>[];
        fence();
        return _restResponse(200, [
          for (final seg in segments) GatewayCodec.encodeSegment(seg),
        ]);
      case ['series', final id, 'seasons']:
        return multiple(await client.seasons(user, identifier(id)));
      case ['series', final id, 'episodes']:
        final season = query.string('seasonId');
        return multiple(
          await client.episodes(
            user,
            identifier(id),
            seasonId: season == null ? null : identifier(season),
          ),
        );
      case ['latest']:
        return multiple(await client.latest(user, limit: query.limit(12)));
      case ['random']:
        return multiple(
          await client.randomItems(user, limit: query.limit(8)),
          banner: true,
        );
      case ['search']:
        final term = query.string('term')?.trim();
        if (term == null || term.isEmpty) return _restResponse(200, []);
        return multiple(
          await client.search(user, term, limit: query.limit(60)),
        );
      case ['resume']:
        final limit = query.limit(12);
        final remote = await client.resume(user, limit: limit);
        fence();
        final merged = await _resume(server, remote, limit);
        fence();
        return _restResponse(200, merged.map(encode).toList());
      default:
        throw ApiError.notFound;
    }
  }

  Future<List<MediaItem>> _resume(
    BoundServer server,
    List<MediaItem> remote,
    int limit,
  ) async {
    final progress = await _progress.entries(server);
    final remoteById = {for (final item in remote) item.id: item};
    final client = _directory.browser(server).client;
    final pending =
        progress.entries
            .where(
              (v) => !v.value.completed && v.value.position > Duration.zero,
            )
            .toList()
          ..sort((a, b) => b.value.updatedAt.compareTo(a.value.updatedAt));
    final recent = await Future.wait(
      pending.take(limit).map((entry) async {
        try {
          final item =
              remoteById[entry.key] ??
              await client.item(server.userId, entry.key);
          return entry.value.apply(item);
        } catch (_) {
          // A saved row might refer to an item removed from the upstream library.
          return null;
        }
      }),
    );
    final remaining = remote.where((item) => !progress.containsKey(item.id));
    final result = [...recent.nonNulls, ...remaining];
    // Keep remote order for items without a last-played timestamp.
    final epoch = DateTime.fromMillisecondsSinceEpoch(0);
    final ranked = result.indexed.toList()
      ..sort((a, b) {
        final time = (b.$2.lastPlayedAt ?? epoch).compareTo(
          a.$2.lastPlayedAt ?? epoch,
        );
        return time == 0 ? a.$1.compareTo(b.$1) : time;
      });
    return ranked.take(limit).map((entry) => entry.$2).toList();
  }

  static Future<void> _respond(
    HttpResponse response,
    int status, [
    Object? value,
  ]) async {
    final body = value == null ? null : jsonEncode(value);
    response.statusCode = status;
    if (body != null) {
      response.headers.contentType = ContentType.json;
      response.write(body);
    }
    await response.close();
  }

  ({String owner, bool isBearer}) _authenticateWebOnly(HttpRequest request) {
    final owner = _auth.sessionId(request);
    if (owner == null) throw ApiError.siteAuth;
    _auth.validateOrigin(request);
    return (owner: owner, isBearer: false);
  }

  Future<({String owner, bool isBearer})> _authenticateRequest(
    HttpRequest request,
  ) async {
    final bearer = await _sync.authenticateBearer(request);
    if (bearer != null) {
      return (owner: 'sync:${bearer.id}', isBearer: true);
    }
    return _authenticateWebOnly(request);
  }

  Future<Response> _handleSync(
    List<String> path,
    String method,
    HttpRequest request,
    Request shelfRequest,
  ) async {
    switch (path) {
      case ['sync', 'tokens'] when method == 'POST':
        final webOwner = _auth.sessionId(request);
        if (webOwner != null) {
          _auth.validateOrigin(request);
          final body = await _readRestJson(shelfRequest);
          if (!_auth.isSessionActive(webOwner)) throw ApiError.siteAuth;
          final deviceName = str(body, 'deviceName', max: 128);
          if (deviceName == null || deviceName.trim().isEmpty) {
            throw ApiError.invalid;
          }
          final issued = await _sync.issueToken(deviceName);
          return _restResponse(201, {
            'device': issued.device.toJson(),
            'token': issued.token,
          });
        }
        final checkPassword = _auth.startSyncLogin(request);
        final body = await _readRestJson(shelfRequest);
        final password = str(body, 'password', max: 4096);
        final deviceName = str(body, 'deviceName', max: 128);
        if (password == null ||
            deviceName == null ||
            deviceName.trim().isEmpty) {
          throw ApiError.invalid;
        }
        if (!checkPassword(password)) throw ApiError.siteAuth;
        final issued = await _sync.issueToken(deviceName);
        return _restResponse(201, {
          'device': issued.device.toJson(),
          'token': issued.token,
        });
      case ['sync', 'tokens'] when method == 'GET':
        final bearer = await _sync.authenticateBearer(request);
        if (bearer != null) {
          return _restResponse(200, {
            'devices': [
              for (final d in _sync.listTokens(currentId: bearer.id))
                d.toJson(),
            ],
          });
        }
        final webOwner = _auth.sessionId(request);
        if (webOwner == null) throw ApiError.siteAuth;
        return _restResponse(200, {
          'devices': [for (final d in _sync.listTokens()) d.toJson()],
        });
      case ['sync', 'tokens', final tokenId] when method == 'DELETE':
        final bearer = await _sync.authenticateBearer(request);
        if (bearer == null) {
          final webOwner = _auth.sessionId(request);
          if (webOwner == null) throw ApiError.siteAuth;
          _auth.validateOrigin(request);
        }
        final id = identifier(tokenId);
        await _sync.revokeToken(id);
        final syncOwner = 'sync:$id';
        _playback.revokeOwner(syncOwner);
        _resources.revokeOwner(syncOwner);
        return _restResponse(204);
      case ['sync', 'status'] when method == 'GET':
        final bearer = await _sync.authenticateBearer(request);
        if (bearer == null) throw ApiError.siteAuth;
        return _restResponse(200, _sync.status(bearer).toJson());
      case ['sync', 'exchange'] when method == 'POST':
        final bearer = await _sync.authenticateBearer(request);
        if (bearer == null) throw ApiError.siteAuth;
        final bytes = await _readRestBytes(
          shelfRequest,
          maximum: syncExchangeMaxBytes,
        );
        final SyncExchangeRequest exchangeRequest;
        try {
          final decoded = jsonDecode(utf8.decode(bytes));
          if (decoded is! Map<String, dynamic>) throw const FormatException();
          exchangeRequest = SyncExchangeRequest.fromJson(decoded);
        } on FormatException {
          throw ApiError.invalid;
        }
        final result = await _sync.exchange(
          exchangeRequest,
          invalidateServer: _playback.revokeServer,
        );
        return _restResponse(
          200,
          result.toJson(includeCredentials: exchangeRequest.syncCredentials),
        );
      default:
        throw ApiError.notFound;
    }
  }

  Future<void> close() async {
    _closed = true;
    // Streaming detaches sockets to detect client disconnects. Revoke them
    // before waiting for active handlers (HttpServer.close cannot own them).
    _resources.close();
    await Future.wait(_requests.toList());
    await _cast.close();
    await _playback.close();
    await _sync.close();
    await _directory.close();
    _metadata.close();
  }
}

class _Query {
  const _Query(this._values);
  final Map<String, List<String>> _values;

  List<String>? multiple(String key) {
    final values = _values[key];
    if (values != null &&
        (values.length > 20 || values.any((v) => v.length > 512)))
      throw ApiError.invalid;
    return values;
  }

  String? string(String key) {
    final values = multiple(key);
    if (values == null) return null;
    if (values.length != 1) throw ApiError.invalid;
    return str({key: values.single}, key);
  }

  int? integer(String key, {int min = 0, int? max}) {
    final raw = string(key);
    if (raw == null) return null;
    final value = int.tryParse(raw);
    if (value == null) throw ApiError.invalid;
    return number({key: value}, key, min: min, max: max);
  }

  int limit(int fallback) => integer('limit', min: 1, max: 200) ?? fallback;

  bool? boolean(String key) => switch (string(key)) {
    null => null,
    'true' => true,
    'false' => false,
    _ => throw ApiError.invalid,
  };
}
