import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../core/app_exception.dart';
import '../../features/sync/gateway_sync_service.dart';

/// Error codes are a small gateway vocabulary, not raw upstream messages.
class GatewayFailure extends AppException {
  const GatewayFailure(this.code)
    : super(
        code == 'auth' || code == 'siteAuth' || code == 'forbidden'
            ? FailureKind.auth
            : code == 'timeout'
            ? FailureKind.timeout
            : code == 'storage'
            ? FailureKind.storage
            : code == 'invalidData' ||
                  code == 'notFound' ||
                  code == 'unsupported'
            ? FailureKind.invalidData
            : code == 'network' || code == 'certificate'
            ? FailureKind.network
            : code == 'cancelled'
            ? FailureKind.cancelled
            : FailureKind.server,
      );

  final String code;
}

class GatewayApi {
  GatewayApi({required this.client, required this.origin, this.bearerToken});

  final http.Client client;
  final Uri origin;
  final String? bearerToken;
  final _expired = StreamController<void>.broadcast(sync: true);
  Stream<void> get expired => _expired.stream;
  int _sessionRevision = 0;
  bool _closed = false;

  bool get usesBearerAuth => bearerToken != null && bearerToken!.isNotEmpty;

  Map<String, String> get authHeaders => usesBearerAuth
      ? {'Authorization': 'Bearer $bearerToken'}
      : const <String, String>{};

  /// Resolves a gateway-relative media path (e.g. `/media/...`) into a full
  /// URL for native clients (mpv / CachedNetworkImage / DownloadEngine), while
  /// preserving relative same-origin paths on Web.
  String resolveMediaUrl(String path) {
    if (!usesBearerAuth || path.isEmpty) return path;
    if (path.startsWith('http://') || path.startsWith('https://')) return path;
    return origin.resolve(path).toString();
  }

  /// An older request must not invalidate a freshly established session.
  void sessionChanged() => _sessionRevision++;

  Future<Object?> request(
    String method,
    List<String> path, {
    Map<String, dynamic>? query,
    Map<String, Object?>? body,
    Uint8List? rawBody,
  }) async {
    final response = await _send(
      method,
      path,
      query: query,
      body: body,
      rawBody: rawBody,
    );
    if (response.bodyBytes.isEmpty) return null;
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw const GatewayFailure('invalidData');
    }
  }

  Future<Uint8List> requestBytes(
    String method,
    List<String> path, {
    Map<String, dynamic>? query,
    Map<String, Object?>? body,
    Uint8List? rawBody,
  }) async {
    final response = await _send(
      method,
      path,
      query: query,
      body: body,
      rawBody: rawBody,
    );
    return response.bodyBytes;
  }

  Future<http.Response> _send(
    String method,
    List<String> path, {
    Map<String, dynamic>? query,
    Map<String, Object?>? body,
    Uint8List? rawBody,
  }) async {
    assert(body == null || rawBody == null);
    final revision = _sessionRevision;
    final uri = origin.replace(
      pathSegments: ['', 'api', 'v1', ...path],
      queryParameters: query,
    );
    try {
      final abort = Completer<void>();
      final request =
          http.AbortableRequest(method, uri, abortTrigger: abort.future)
            ..followRedirects = false
            ..headers['Accept'] = 'application/json';
      if (usesBearerAuth) {
        request.headers['Authorization'] = 'Bearer $bearerToken';
      }
      if (rawBody != null) {
        request.headers['Content-Type'] = 'application/json; charset=utf-8';
        request.bodyBytes = rawBody;
      } else if (body != null) {
        request.headers['Content-Type'] = 'application/json; charset=utf-8';
        request.body = jsonEncode(body);
      }
      final response = await client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(
            const Duration(seconds: 40),
            onTimeout: () {
              abort.complete();
              throw const GatewayFailure('timeout');
            },
          );
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return response;
      }
      Object? decoded;
      if (response.bodyBytes.isNotEmpty) {
        try {
          decoded = jsonDecode(utf8.decode(response.bodyBytes));
        } on FormatException {
          // Non-JSON error body; fall back to status code mapping below.
        }
      }
      final code = decoded is Map<String, dynamic> ? decoded['error'] : null;
      if (response.statusCode == 401 &&
          path.firstOrNull != 'auth' &&
          revision == _sessionRevision &&
          !_closed) {
        _expired.add(null);
      }
      throw GatewayFailure(switch (code) {
        'auth' ||
        'siteAuth' ||
        'forbidden' ||
        'timeout' ||
        'storage' ||
        'invalidData' ||
        'notFound' ||
        'unsupported' ||
        'network' ||
        'certificate' ||
        'cancelled' ||
        'conflict' ||
        'rateLimited' => code as String,
        _ => response.statusCode == 401 ? 'siteAuth' : 'server',
      });
    } on http.ClientException {
      throw const GatewayFailure('network');
    } on FormatException {
      throw const GatewayFailure('invalidData');
    }
  }

  void close() {
    _closed = true;
    client.close();
    unawaited(_expired.close());
  }
}

final gatewayApiProvider = Provider<GatewayApi>((ref) {
  final base = Uri.base;
  final api = GatewayApi(
    client: http.Client(),
    origin: Uri(
      scheme: base.scheme,
      host: base.host,
      port: base.hasPort ? base.port : null,
    ),
  );
  ref.onDispose(api.close);
  return api;
});

/// Native-side authenticated [GatewayApi] backed by the paired Gateway Sync
/// Bearer token. Returns `null` when Gateway Sync is not connected.
final nativeSyncGatewayApiProvider = Provider<GatewayApi?>((ref) {
  final syncConfig = ref.watch(gatewaySyncProvider.select((s) => s.config));
  if (!syncConfig.isConnected) return null;
  final origin = Uri.tryParse(syncConfig.gatewayUrl.trim());
  if (origin == null || !origin.hasScheme || origin.host.isEmpty) return null;
  final api = GatewayApi(
    client: http.Client(),
    origin: Uri(
      scheme: origin.scheme,
      host: origin.host,
      port: origin.hasPort ? origin.port : null,
    ),
    bearerToken: syncConfig.accessToken.trim(),
  );
  ref.onDispose(api.close);
  return api;
});
