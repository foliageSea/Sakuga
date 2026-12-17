import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../../core/app_exception.dart';
import '../media_server/server_probe.dart';
import 'webdav_auth.dart';
import 'webdav_nfo.dart';
import 'webdav_protocol.dart';

const _propfindBody = '''<?xml version="1.0" encoding="utf-8"?>
<d:propfind xmlns:d="DAV:">
  <d:prop>
    <d:resourcetype/>
    <d:getcontentlength/>
    <d:getlastmodified/>
    <d:getcontenttype/>
    <d:displayname/>
  </d:prop>
</d:propfind>''';

class WebDavApi {
  WebDavApi({
    required String baseUrl,
    required this.username,
    required this.password,
    Dio? dio,
    Duration cacheTtl = const Duration(seconds: 30),
  }) : base = Uri.parse(normalizeBaseUrl(baseUrl)),
       _auth = WebDavAuthManager(username: username, password: password),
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
  final String username;
  final String password;
  final WebDavAuthManager _auth;
  final Dio _dio;
  final Duration _cacheTtl;

  final _dirCache = <String, ({DateTime fetchedAt, List<WebDavEntry> entries})>{};
  final _nfoCache = <String, ({DateTime fetchedAt, WebDavNfoMetadata? data})>{};

  void clearCache() {
    _dirCache.clear();
    _nfoCache.clear();
  }

  /// Probes connectivity and credentials against the WebDAV root.
  Future<ServerProbeResult> probe() async {
    try {
      final response = await _send(
        'PROPFIND',
        resolveWebDavUri(base, '/', trailingSlash: true),
        headers: const {
          'Depth': '0',
          'Content-Type': 'application/xml; charset=utf-8',
        },
        data: _propfindBody,
      );
      if (response.statusCode == 207 ||
          (response.statusCode != null &&
              response.statusCode! >= 200 &&
              response.statusCode! < 300)) {
        return _probeResult();
      }
      // Some WebDAV servers reject Depth: 0; fall back to Depth: 1.
      if (response.statusCode == 400 || response.statusCode == 403) {
        final fallback = await _send(
          'PROPFIND',
          resolveWebDavUri(base, '/', trailingSlash: true),
          headers: const {
            'Depth': '1',
            'Content-Type': 'application/xml; charset=utf-8',
          },
          data: _propfindBody,
        );
        if (fallback.statusCode == 207 ||
            (fallback.statusCode != null &&
                fallback.statusCode! >= 200 &&
                fallback.statusCode! < 300)) {
          return _probeResult();
        }
        throw _mapStatus(fallback.statusCode);
      }
      throw _mapStatus(response.statusCode);
    } on AppException {
      rethrow;
    } on DioException catch (e) {
      throw _mapDioError(e);
    } catch (_) {
      throw const AppException(FailureKind.network);
    }
  }

  ServerProbeResult _probeResult() {
    final hostLabel = base.host.isNotEmpty ? base.host : 'WebDAV';
    return ServerProbeResult(
      name: hostLabel,
      version: 'WebDAV',
      id: 'webdav:${base.toString()}',
    );
  }

  /// Lists immediate children of [relativePath] using `PROPFIND Depth: 1`.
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
    final uri = resolveWebDavUri(base, normalized, trailingSlash: true);
    final response = await _send(
      'PROPFIND',
      uri,
      headers: const {
        'Depth': '1',
        'Content-Type': 'application/xml; charset=utf-8',
      },
      data: _propfindBody,
    );
    final status = response.statusCode ?? 0;
    if (status != 207 && (status < 200 || status >= 300)) {
      throw _mapStatus(status);
    }
    final body = _decodeResponseText(response.data);
    final entries = parsePropfindXml(
      body,
      baseUri: base,
      requestedRelativePath: normalized,
    );
    _dirCache[normalized] = (fetchedAt: DateTime.now(), entries: entries);
    return entries;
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
      final response = await _send('GET', entry.uri, responseType: ResponseType.bytes);
      final status = response.statusCode ?? 0;
      if (status < 200 || status >= 300) return null;
      final raw = response.data;
      final bytes = raw is Uint8List
          ? raw
          : raw is List<int>
          ? Uint8List.fromList(raw)
          : null;
      if (bytes == null || bytes.length > webDavNfoMaxBytes) return null;
      final text = utf8.decode(bytes, allowMalformed: true);
      final parsed = parseWebDavNfo(text);
      _nfoCache[entry.relativePath] = (fetchedAt: DateTime.now(), data: parsed);
      return parsed;
    } catch (_) {
      return null;
    }
  }

  Future<Response<dynamic>> _send(
    String method,
    Uri initialUri, {
    Map<String, String> headers = const {},
    Object? data,
    ResponseType responseType = ResponseType.plain,
  }) async {
    var uri = initialUri;
    var retriedAuth = false;
    for (var hops = 0; hops <= 5; hops++) {
      final reqHeaders = <String, Object?>{...headers};
      if (webDavSameOrigin(base, uri)) {
        final authHeader = _auth.authorizationHeader(method, uri);
        if (authHeader != null) {
          reqHeaders['Authorization'] = authHeader;
        }
      }
      final Response<dynamic> response;
      try {
        response = await _dio.request<dynamic>(
          uri.toString(),
          data: data,
          options: Options(
            method: method,
            headers: reqHeaders,
            responseType: responseType,
            followRedirects: false,
            validateStatus: (_) => true,
          ),
        );
      } on DioException catch (e) {
        throw _mapDioError(e);
      }

      final status = response.statusCode ?? 0;
      if (status == 401 && webDavSameOrigin(base, uri)) {
        final wwwAuth = response.headers['www-authenticate'] ?? const <String>[];
        final nextAuth = _auth.handleUnauthorized(
          method,
          uri,
          wwwAuth,
          alreadyRetried: retriedAuth,
        );
        if (nextAuth != null) {
          retriedAuth = true;
          continue;
        }
        throw const AppException(FailureKind.auth);
      }

      if (status >= 300 && status < 400) {
        final location = response.headers.value('location');
        if (location != null && location.isNotEmpty) {
          uri = uri.resolve(location);
          continue;
        }
      }

      if (status >= 200 && status < 300) {
        _auth.markAnonymousSucceeded();
      }
      return response;
    }
    throw const AppException(FailureKind.network, 'Too many redirects');
  }

  String _decodeResponseText(Object? data) {
    if (data is String) return data;
    if (data is List<int>) return utf8.decode(data, allowMalformed: true);
    return '';
  }

  AppException _mapStatus(int? status) {
    if (status == 401 || status == 403) {
      return const AppException(FailureKind.auth);
    }
    if (status == 404) {
      return const AppException(FailureKind.invalidData, 'Not found');
    }
    if (status != null && status >= 500) {
      return AppException(FailureKind.server, 'HTTP $status');
    }
    return AppException(FailureKind.server, 'HTTP $status');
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
    if (status != null) return _mapStatus(status);
    return AppException(FailureKind.network, error.message);
  }
}

/// Probes a WebDAV server URL with optional username and password.
Future<ServerProbeResult> probeWebDav({
  required String baseUrl,
  String username = '',
  String password = '',
  Dio? dio,
}) {
  final api = WebDavApi(
    baseUrl: baseUrl,
    username: username,
    password: password,
    dio: dio,
  );
  return api.probe();
}

class WebDavProbe implements ServerProbe {
  WebDavProbe({Dio? dio}) : _dio = dio;
  final Dio? _dio;

  @override
  Future<ServerProbeResult> probe(String rawUrl, {String apiKey = ''}) =>
      probeWebDav(baseUrl: rawUrl, dio: _dio);
}
