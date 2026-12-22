import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../core/app_exception.dart';
import '../media_server/server_probe.dart';
import '../webdav/webdav_auth.dart';
import '../webdav/webdav_nfo.dart';
import '../webdav/webdav_protocol.dart';
import 'openlist_protocol.dart';

class OpenListApi {
  OpenListApi({
    required String baseUrl,
    this.token = '',
    this.preferSameOriginProxy = false,
    Dio? dio,
    Duration cacheTtl = const Duration(seconds: 30),
  }) : base = Uri.parse(normalizeBaseUrl(baseUrl)),
       _cacheTtl = cacheTtl,
       _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 12),
               receiveTimeout: const Duration(seconds: 25),
               sendTimeout: const Duration(seconds: 12),
             ),
           );

  final Uri base;
  final String token;
  final bool preferSameOriginProxy;
  final Dio _dio;
  final Duration _cacheTtl;

  static const _maxPaginationPages = 20;
  static const _maxPaginationEntries = 2000;

  final _dirCache =
      <String, ({DateTime fetchedAt, List<WebDavEntry> entries})>{};
  final _nfoCache =
      <String, ({DateTime fetchedAt, WebDavNfoMetadata? data})>{};

  void clearCache() {
    _dirCache.clear();
    _nfoCache.clear();
  }

  /// Fetches `/api/public/settings` (best-effort) for site title and version.
  Future<({String? siteTitle, String? version})> publicSettings() async {
    try {
      final data = await _requestJson('GET', '/api/public/settings');
      if (data is Map) {
        final title = data['site_title']?.toString().trim();
        final version = data['version']?.toString().trim();
        return (
          siteTitle: (title == null || title.isEmpty) ? null : title,
          version: (version == null || version.isEmpty) ? null : version,
        );
      }
    } catch (_) {}
    return (siteTitle: null, version: null);
  }

  /// Retrieves the current user profile from `GET /api/me`.
  Future<OpenListUser> me() async {
    final data = await _requestJson('GET', '/api/me');
    if (data is! Map) {
      throw const AppException(FailureKind.invalidData, 'Invalid /api/me data');
    }
    final user = OpenListUser.fromJson(
      data.map((k, v) => MapEntry(k.toString(), v)),
    );
    if (user.disabled) {
      throw const AppException(FailureKind.auth, 'Account disabled');
    }
    return user;
  }

  /// Probes connectivity, user session, and root listing access.
  Future<({ServerProbeResult probe, OpenListUser user})> probeWithUser() async {
    final user = await me();
    // Verify we can actually list the root directory with this token/guest.
    await _listPage('/', page: 1, perPage: 1, refresh: false);
    final settings = await publicSettings();
    final hostLabel = base.host.isNotEmpty ? base.host : 'OpenList';
    return (
      probe: ServerProbeResult(
        name: settings.siteTitle ?? hostLabel,
        version: settings.version ?? 'OpenList',
        id: 'openlist:${base.toString()}',
      ),
      user: user,
    );
  }

  Future<ServerProbeResult> probe() async => (await probeWithUser()).probe;

  /// Lists immediate children of [relativePath] via `POST /api/fs/list`.
  Future<List<WebDavEntry>> listDirectory(
    String relativePath, {
    bool forceRefresh = false,
  }) async {
    final normalized = WebDavPathCodec.normalizeRelativePath(relativePath);
    if (!forceRefresh) {
      final cached = _dirCache[normalized];
      if (cached != null &&
          DateTime.now().difference(cached.fetchedAt) <= _cacheTtl) {
        return cached.entries;
      }
    }

    final objects = <OpenListObject>[];
    final first = await _listPage(
      normalized,
      page: 1,
      perPage: 0,
      refresh: forceRefresh,
    );
    objects.addAll(first.content);

    // Some storage drivers or configurations paginate even when per_page=0.
    if (first.total > objects.length && first.content.isNotEmpty) {
      final pageSize = first.content.length;
      var page = 2;
      while (objects.length < first.total &&
          page <= _maxPaginationPages &&
          objects.length < _maxPaginationEntries) {
        final next = await _listPage(
          normalized,
          page: page,
          perPage: pageSize,
          refresh: false,
        );
        if (next.content.isEmpty) break;
        objects.addAll(next.content);
        page++;
      }
    }

    final entries = <WebDavEntry>[];
    final seen = <String>{};
    for (final obj in objects) {
      final entry = openListEntryFromObject(
        base,
        normalized,
        obj,
        preferSameOriginProxy: preferSameOriginProxy,
      );
      if (entry != null && seen.add(entry.relativePath)) {
        entries.add(entry);
      }
    }
    entries.sort(compareWebDavEntries);
    _dirCache[normalized] = (fetchedAt: DateTime.now(), entries: entries);
    return entries;
  }

  Future<({List<OpenListObject> content, int total})> _listPage(
    String normalizedPath, {
    required int page,
    required int perPage,
    required bool refresh,
  }) async {
    final data = await _requestJson(
      'POST',
      '/api/fs/list',
      body: {
        'path': normalizedPath,
        'password': '',
        'page': page,
        'per_page': perPage,
        'refresh': refresh,
      },
    );
    if (data is! Map) {
      throw const AppException(
        FailureKind.invalidData,
        'Invalid /api/fs/list data',
      );
    }
    final rawContent = data['content'];
    final list = <OpenListObject>[];
    if (rawContent is List) {
      for (final item in rawContent) {
        if (item is Map<String, dynamic>) {
          list.add(OpenListObject.fromJson(item));
        } else if (item is Map) {
          list.add(
            OpenListObject.fromJson(
              item.map((k, v) => MapEntry(k.toString(), v)),
            ),
          );
        }
      }
    }
    final total = data['total'] is int
        ? data['total'] as int
        : int.tryParse(data['total']?.toString() ?? '') ?? list.length;
    return (content: list, total: total);
  }

  /// Retrieves detailed metadata and direct URL for [relativePath] via
  /// `POST /api/fs/get`.
  Future<OpenListObject> getObject(String relativePath) async {
    final normalized = WebDavPathCodec.normalizeRelativePath(relativePath);
    final data = await _requestJson(
      'POST',
      '/api/fs/get',
      body: {'path': normalized, 'password': ''},
    );
    if (data is! Map) {
      throw const AppException(
        FailureKind.invalidData,
        'Invalid /api/fs/get data',
      );
    }
    return OpenListObject.fromJson(
      data.map((k, v) => MapEntry(k.toString(), v)),
    );
  }

  /// Queries `POST /api/fs/search`. Returns `null` when the server does not
  /// have search indexing enabled (so callers can fall back to directory BFS).
  Future<List<OpenListSearchHit>?> search(
    String keywords, {
    String parent = '/',
    int scope = 0,
    int page = 1,
    int perPage = 60,
  }) async {
    try {
      final data = await _requestJson(
        'POST',
        '/api/fs/search',
        body: {
          'parent': parent,
          'keywords': keywords,
          'scope': scope,
          'page': page,
          'per_page': perPage,
        },
      );
      if (data is! Map) return null;
      final rawContent = data['content'];
      if (rawContent is! List) return const [];
      final hits = <OpenListSearchHit>[];
      for (final item in rawContent) {
        if (item is Map<String, dynamic>) {
          final hit = OpenListSearchHit.fromJson(item);
          if (!isIgnoredOpenListName(hit.name)) hits.add(hit);
        } else if (item is Map) {
          final hit = OpenListSearchHit.fromJson(
            item.map((k, v) => MapEntry(k.toString(), v)),
          );
          if (!isIgnoredOpenListName(hit.name)) hits.add(hit);
        }
      }
      return hits;
    } on AppException catch (e) {
      if (e.kind == FailureKind.auth) rethrow;
      // Search index disabled or unsupported -> fall back to BFS.
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Fetches and parses a `.nfo` file. Returns `null` on missing/invalid NFO.
  Future<WebDavNfoMetadata?> fetchNfo(WebDavEntry entry) async {
    if (entry.size != null && entry.size! > webDavNfoMaxBytes) return null;
    final cached = _nfoCache[entry.relativePath];
    if (cached != null &&
        DateTime.now().difference(cached.fetchedAt) <= _cacheTtl) {
      return cached.data;
    }
    try {
      var bytes = await _downloadBytes(entry.uri);
      if (bytes == null && !preferSameOriginProxy) {
        final detail = await getObject(entry.relativePath);
        final rawUri = detail.rawUrl.isEmpty
            ? null
            : base.resolve(detail.rawUrl);
        if (rawUri != null &&
            (rawUri.scheme == 'http' || rawUri.scheme == 'https')) {
          bytes = await _downloadBytes(rawUri, extraHeaders: detail.headers);
        }
      }
      if (bytes == null || bytes.length > webDavNfoMaxBytes) return null;
      final text = utf8.decode(bytes, allowMalformed: true);
      final parsed = parseWebDavNfo(text);
      _nfoCache[entry.relativePath] = (fetchedAt: DateTime.now(), data: parsed);
      return parsed;
    } catch (_) {
      return null;
    }
  }

  Future<Uint8List?> _downloadBytes(
    Uri initialUri, {
    Map<String, String> extraHeaders = const {},
  }) async {
    var uri = initialUri;
    for (var hops = 0; hops <= 5; hops++) {
      final sameOrigin = webDavSameOrigin(base, uri);
      if (preferSameOriginProxy && !sameOrigin) return null;
      final reqHeaders = <String, Object?>{
        if (sameOrigin && token.isNotEmpty) 'Authorization': token,
        if (!sameOrigin) ...extraHeaders,
      };
      final response = await _dio.request<dynamic>(
        uri.toString(),
        options: Options(
          method: 'GET',
          headers: reqHeaders,
          responseType: ResponseType.bytes,
          followRedirects: false,
          validateStatus: (_) => true,
        ),
      );
      final status = response.statusCode ?? 0;
      if (status >= 300 && status < 400) {
        final location = response.headers.value('location');
        if (location == null || location.isEmpty) return null;
        uri = uri.resolve(location);
        continue;
      }
      if (status < 200 || status >= 300) return null;
      final raw = response.data;
      if (raw is Uint8List) return raw;
      if (raw is List<int>) return Uint8List.fromList(raw);
      return null;
    }
    return null;
  }

  Future<Object?> _requestJson(
    String method,
    String apiPath, {
    Map<String, Object?>? body,
  }) async {
    final uri = openListApiUri(base, apiPath);
    final headers = <String, Object?>{
      if (token.isNotEmpty) 'Authorization': token,
      if (body != null) 'Content-Type': 'application/json; charset=utf-8',
    };
    final Response<dynamic> response;
    try {
      response = await _dio.request<dynamic>(
        uri.toString(),
        data: body == null ? null : jsonEncode(body),
        options: Options(
          method: method,
          headers: headers,
          responseType: ResponseType.plain,
          followRedirects: false,
          validateStatus: (_) => true,
        ),
      );
    } on DioException catch (e) {
      throw _mapDioError(e);
    } catch (_) {
      throw const AppException(FailureKind.network);
    }
    return parseOpenListEnvelope(response.data, httpStatus: response.statusCode);
  }

  AppException _mapDioError(DioException error) {
    if (error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.sendTimeout) {
      return const AppException(FailureKind.timeout);
    }
    if (error.type == DioExceptionType.cancel) {
      return const AppException(FailureKind.cancelled);
    }
    final status = error.response?.statusCode;
    if (status == 401 || status == 403) {
      return const AppException(FailureKind.auth);
    }
    if (status == 404) {
      return const AppException(FailureKind.invalidData, 'Not found');
    }
    if (status != null && status >= 500) {
      return AppException(FailureKind.server, 'HTTP $status');
    }
    return AppException(FailureKind.network, error.message);
  }
}
