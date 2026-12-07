import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:sakuga_media/data/media_server/media_models.dart';
import 'package:sakuga_media/data/media_server/server_profile.dart';
import 'package:sakuga_media/gateway_codec.dart';

import 'api_error.dart';
import 'playback.dart';
import 'progress_store.dart';
import 'resources.dart';
import 'security.dart';
import 'server_directory.dart';

/// REST and media dispatch for the same-origin web service. Packaged assets
/// are served separately by WebHost, never interpreted by this API.
class Gateway {
  Gateway._(
    this._auth,
    this._directory,
    this._progress,
    this._resources,
    this._playback,
  );

  static Future<Gateway> open({
    required SiteAuth auth,
    required EncryptedStore store,
    required OutboundPolicy policy,
    Duration playbackTtl = const Duration(minutes: 30),
    Duration sweepInterval = const Duration(minutes: 1),
    DateTime Function()? clock,
  }) async {
    if (playbackTtl <= Duration.zero || sweepInterval <= Duration.zero) {
      throw ArgumentError('Playback timeouts must be positive');
    }
    final resources = ResourceService(policy: policy);
    final directory = await ServerDirectory.open(store, policy, resources);
    final progress = ProgressStore(store);
    final playback = PlaybackManager(
      directory: directory,
      progress: progress,
      resources: resources,
      ownerIsActive: auth.isSessionActive,
      leaseTtl: playbackTtl,
      sweepInterval: sweepInterval,
      now: clock ?? DateTime.now,
    );
    return Gateway._(auth, directory, progress, resources, playback);
  }

  final SiteAuth _auth;
  final ServerDirectory _directory;
  final ProgressStore _progress;
  final ResourceService _resources;
  final PlaybackManager _playback;
  final _requests = <Future<void>>{};
  bool _closed = false;

  Future<void> handle(HttpRequest request) {
    final future = _handle(request);
    _requests.add(future);
    return future.whenComplete(() => _requests.remove(future));
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    try {
      if (_closed) throw const ApiError(503, 'server');
      response.headers.set('X-Content-Type-Options', 'nosniff');
      response.headers.set('Referrer-Policy', 'no-referrer');
      if (request.uri.path.startsWith('/media/')) {
        final owner = _auth.sessionId(request);
        if (owner == null) throw ApiError.siteAuth;
        _auth.validateOrigin(request);
        if (await _resources.handle(request, owner: owner)) return;
        throw ApiError.notFound;
      }
      response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
      final parts = request.uri.pathSegments;
      if (parts.length < 3 || parts[0] != 'api' || parts[1] != 'v1')
        throw ApiError.notFound;
      final result = await _api(request, parts.sublist(2));
      await _respond(response, result.code, result.object);
    } catch (error) {
      final api = ApiError.from(error);
      try {
        response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
        // Drain/close unread bodies instead of allowing them to poison a reused
        // connection after an oversized or otherwise invalid request.
        if (request.contentLength != 0 && api.status < 500)
          response.persistentConnection = false;
        await _respond(response, api.status, {'error': api.code});
      } catch (_) {
        // Resource streaming may already have committed its HTTP headers, and
        // disconnected browsers cannot receive a second response.
        try {
          await response.close();
        } catch (_) {}
      }
    }
  }

  Future<_Response> _api(HttpRequest request, List<String> path) async {
    final method = request.method;
    if (path case ['health'] when method == 'GET')
      return _Response.ok({'ok': true});
    if (path case ['auth', 'session'] when method == 'GET') {
      return _Response.ok({'authenticated': _auth.isAuthenticated(request)});
    }
    if (path case ['auth', 'login'] when method == 'POST') {
      final checkPassword = _auth.startLogin(request);
      final owner = _auth.sessionId(request);
      final body = await readJson(request);
      final password = str(body, 'password', max: 4096);
      if (password == null) throw ApiError.invalid;
      if (!checkPassword(password)) throw ApiError.siteAuth;
      if (owner != null) _playback.revokeOwner(owner);
      return _Response.ok({'authenticated': true});
    }
    if (path case ['auth', 'logout'] when method == 'POST') {
      _auth.validateOrigin(request);
      final owner = _auth.sessionId(request);
      _auth.logout(request);
      if (owner != null) _playback.revokeOwner(owner);
      return const _Response.empty();
    }
    final owner = _auth.sessionId(request);
    if (owner == null) throw ApiError.siteAuth;
    _auth.validateOrigin(request);
    void checkOwner() {
      if (!_auth.isSessionActive(owner)) throw ApiError.siteAuth;
    }

    final query = _Query(request.uri.queryParametersAll);
    switch (path) {
      case ['servers'] when method == 'GET':
        return _Response.ok(
          _directory.servers.map((v) => v.toPublicJson()).toList(),
        );
      case ['servers'] when method == 'POST':
        final saved = await _directory.save(
          await readJson(request),
          checkOwner: checkOwner,
          invalidate: _playback.revokeServer,
        );
        return _Response(201, saved.toPublicJson());
      case ['servers', 'test'] when method == 'POST':
        final users = await _directory.test(
          await readJson(request),
          checkOwner: checkOwner,
        );
        return _Response.ok({
          'users': users.map(GatewayCodec.encodeUser).toList(),
        });
      case ['servers', 'fingerprint'] when method == 'POST':
        final fingerprint = await _directory.fingerprint(
          await readJson(request),
        );
        checkOwner();
        return _Response.ok({'fingerprint': fingerprint});
      case ['servers', final id] when method == 'PATCH':
        final saved = await _directory.save(
          await readJson(request),
          id: identifier(id),
          checkOwner: checkOwner,
          invalidate: _playback.revokeServer,
        );
        return _Response.ok(saved.toPublicJson());
      case ['servers', final id] when method == 'DELETE':
        final revision = query.integer('revision', min: 1);
        if (revision == null) throw ApiError.conflict;
        await _directory.remove(
          identifier(id),
          revision,
          checkOwner: checkOwner,
          invalidate: _playback.revokeServer,
        );
        return const _Response.empty();
      case ['servers', final id, ...final subpath] when subpath.isNotEmpty:
        final server = _directory.server(identifier(id));
        if (subpath case ['items', final itemId, 'playback']
            when method == 'POST') {
          final body = await readJson(request);
          checkOwner();
          _directory.checkCurrent(server);
          return _Response.ok(
            await _playback.create(server, owner, identifier(itemId), body),
          );
        }
        if (subpath case ['items', final itemId, 'played']
            when method == 'PUT') {
          if (!server.profile.type.supportsManualPlayed)
            throw ApiError.unsupported;
          final played = flag(await readJson(request), 'played');
          if (played == null) throw ApiError.invalid;
          final item = identifier(itemId);
          await _playback.withItem(server, item, () async {
            checkOwner();
            _directory.checkCurrent(server);
            await _directory
                .browser(server)
                .client
                .setPlayed(server.userId, item, played: played);
            _directory.checkCurrent(server);
            await _progress.remove(server, item);
          });
          return const _Response.empty();
        }
        if (method != 'GET') throw ApiError.notFound;
        return _browse(server, owner, subpath, query, checkOwner);
      case ['playback', final id, 'events'] when method == 'POST':
        final body = await readJson(request);
        checkOwner();
        await _playback.event(identifier(id), owner, body);
        return const _Response.empty();
      case ['playback', final id] when method == 'DELETE':
        await _playback.remove(identifier(id), owner);
        return const _Response.empty();
      default:
        throw ApiError.notFound;
    }
  }

  Future<_Response> _browse(
    BoundServer server,
    String owner,
    List<String> route,
    _Query query,
    void Function() checkOwner,
  ) async {
    final client = _directory.browser(server).client;
    final user = server.userId;
    void fence() {
      checkOwner();
      _directory.checkCurrent(server);
    }

    String? artwork(MediaImageResource image) => _resources.registerImage(
      owner: owner,
      profile: server.profile,
      image: image,
    );
    Object encode(MediaItem item) =>
        GatewayCodec.encodeItem(item, artworkUrl: artwork);
    Future<_Response> multiple(List<MediaItem> items) async {
      final pending = items.isEmpty
          ? <String, ProgressEntry>{}
          : await _progress.entries(server);
      fence();
      return _Response.ok([
        for (final item in items) encode(pending[item.id]?.apply(item) ?? item),
      ]);
    }

    switch (route) {
      case ['users']:
        final users = await client.users();
        fence();
        return _Response.ok(
          users
              .where((u) => u.id == user)
              .map(GatewayCodec.encodeUser)
              .toList(),
        );
      case ['libraries']:
        final views = await client.views(user);
        fence();
        return _Response.ok(views.map(GatewayCodec.encodeLibrary).toList());
      case ['libraries', final parentId, 'genres']:
        final genres = await client.genres(user, identifier(parentId));
        fence();
        return _Response.ok(genres);
      case ['libraries', final parentId, 'years']:
        final years = await client.years(user, identifier(parentId));
        fence();
        return _Response.ok(years);
      case ['libraries', final parentId, 'items']:
        const defaultTypes = {
          MediaType.movie,
          MediaType.series,
          MediaType.episode,
          MediaType.video,
          MediaType.musicVideo,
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
        return _Response.ok(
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
        return _Response.ok(encode(pending?.apply(item) ?? item));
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
        return multiple(await client.randomItems(user, limit: query.limit(8)));
      case ['search']:
        final term = query.string('term')?.trim();
        if (term == null || term.isEmpty) return _Response.ok([]);
        return multiple(
          await client.search(user, term, limit: query.limit(60)),
        );
      case ['resume']:
        final limit = query.limit(12);
        final remote = await client.resume(user, limit: limit);
        fence();
        final merged = await _resume(server, remote, limit);
        fence();
        return _Response.ok(merged.map(encode).toList());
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

  Future<void> close() async {
    _closed = true;
    // Streaming detaches sockets to detect client disconnects. Revoke them
    // before waiting for active handlers (HttpServer.close cannot own them).
    _resources.close();
    await Future.wait(_requests.toList());
    await _playback.close();
    await _directory.close();
  }
}

class _Response {
  const _Response(this.code, this.object);
  const _Response.ok(Object value) : this(200, value);
  const _Response.empty() : this(204, null);
  final int code;
  final Object? object;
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
