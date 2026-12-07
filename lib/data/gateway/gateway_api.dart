import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../../core/app_exception.dart';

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
  GatewayApi({required this.client, required this.origin});

  final http.Client client;
  final Uri origin;
  final _expired = StreamController<void>.broadcast(sync: true);
  Stream<void> get expired => _expired.stream;
  int _sessionRevision = 0;
  bool _closed = false;

  /// An older request must not invalidate a freshly established session.
  void sessionChanged() => _sessionRevision++;

  Future<Object?> request(
    String method,
    List<String> path, {
    Map<String, dynamic>? query,
    Map<String, Object?>? body,
  }) async {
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
      if (body != null) {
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
      Object? decoded;
      if (response.bodyBytes.isNotEmpty) {
        try {
          decoded = jsonDecode(utf8.decode(response.bodyBytes));
        } on FormatException {
          if (response.statusCode >= 200 && response.statusCode < 300) rethrow;
        }
      }
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return decoded;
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
