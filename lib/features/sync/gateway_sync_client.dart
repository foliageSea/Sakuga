import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:sakuga_media/data/sync/sync_models.dart';

import 'sync_config.dart';

enum GatewaySyncErrorKind {
  invalidUrl,
  insecureHttp,
  auth,
  rateLimited,
  network,
  timeout,
  invalidData,
  server,
}

class GatewaySyncException implements Exception {
  const GatewaySyncException(this.kind, {this.code});

  final GatewaySyncErrorKind kind;
  final String? code;

  @override
  String toString() => 'GatewaySyncException(${kind.name}${code == null ? '' : ', $code'})';
}

/// HTTP client talking directly from a native Sakuga app to a self-hosted
/// Sakuga Docker Gateway's `/api/v1/sync/*` endpoints.
class GatewaySyncClient {
  GatewaySyncClient({http.Client? client})
    : _client = client ?? http.Client(),
      _ownsClient = client == null;

  final http.Client _client;
  final bool _ownsClient;

  static Uri _endpoint(String gatewayUrl, List<String> segments) {
    final validated = validateSyncGatewayUrl(gatewayUrl);
    if (validated.status == SyncGatewayUrlStatus.invalid ||
        validated.normalizedUrl == null) {
      throw const GatewaySyncException(GatewaySyncErrorKind.invalidUrl);
    }
    if (validated.status == SyncGatewayUrlStatus.insecurePublicHttp) {
      throw const GatewaySyncException(GatewaySyncErrorKind.insecureHttp);
    }
    final base = Uri.parse(validated.normalizedUrl!);
    final baseSegments = [
      for (final s in base.pathSegments)
        if (s.isNotEmpty) s,
    ];
    return base.replace(
      pathSegments: [...baseSegments, 'api', 'v1', 'sync', ...segments],
    );
  }

  Future<({SyncDeviceTokenInfo device, String token})> pair({
    required String gatewayUrl,
    required String password,
    required String deviceName,
  }) async {
    final decoded = await _sendJson(
      method: 'POST',
      uri: _endpoint(gatewayUrl, const ['tokens']),
      body: {'password': password, 'deviceName': deviceName.trim()},
    );
    if (decoded is! Map<String, dynamic>) {
      throw const GatewaySyncException(GatewaySyncErrorKind.invalidData);
    }
    final rawDevice = decoded['device'];
    final token = decoded['token'];
    if (rawDevice is! Map<String, dynamic> ||
        token is! String ||
        token.isEmpty) {
      throw const GatewaySyncException(GatewaySyncErrorKind.invalidData);
    }
    try {
      return (
        device: SyncDeviceTokenInfo.fromJson(rawDevice),
        token: token,
      );
    } on FormatException {
      throw const GatewaySyncException(GatewaySyncErrorKind.invalidData);
    }
  }

  Future<SyncStatusSummary> status({
    required String gatewayUrl,
    required String accessToken,
  }) async {
    final decoded = await _sendJson(
      method: 'GET',
      uri: _endpoint(gatewayUrl, const ['status']),
      accessToken: accessToken,
    );
    if (decoded is! Map<String, dynamic>) {
      throw const GatewaySyncException(GatewaySyncErrorKind.invalidData);
    }
    try {
      return SyncStatusSummary.fromJson(decoded);
    } on FormatException {
      throw const GatewaySyncException(GatewaySyncErrorKind.invalidData);
    }
  }

  Future<SyncExchangeResponse> exchange({
    required String gatewayUrl,
    required String accessToken,
    required SyncExchangeRequest request,
  }) async {
    final decoded = await _sendJson(
      method: 'POST',
      uri: _endpoint(gatewayUrl, const ['exchange']),
      accessToken: accessToken,
      body: request.toJson(),
      timeout: const Duration(seconds: 45),
    );
    if (decoded is! Map<String, dynamic>) {
      throw const GatewaySyncException(GatewaySyncErrorKind.invalidData);
    }
    try {
      return SyncExchangeResponse.fromJson(decoded);
    } on FormatException {
      throw const GatewaySyncException(GatewaySyncErrorKind.invalidData);
    }
  }

  Future<List<SyncDeviceTokenInfo>> listDevices({
    required String gatewayUrl,
    required String accessToken,
  }) async {
    final decoded = await _sendJson(
      method: 'GET',
      uri: _endpoint(gatewayUrl, const ['tokens']),
      accessToken: accessToken,
    );
    if (decoded is! Map<String, dynamic> || decoded['devices'] is! List) {
      throw const GatewaySyncException(GatewaySyncErrorKind.invalidData);
    }
    try {
      return [
        for (final entry in decoded['devices'] as List)
          if (entry is Map<String, dynamic>)
            SyncDeviceTokenInfo.fromJson(entry),
      ];
    } on FormatException {
      throw const GatewaySyncException(GatewaySyncErrorKind.invalidData);
    }
  }

  Future<void> revokeDevice({
    required String gatewayUrl,
    required String accessToken,
    required String tokenId,
  }) async {
    await _sendJson(
      method: 'DELETE',
      uri: _endpoint(gatewayUrl, ['tokens', tokenId]),
      accessToken: accessToken,
    );
  }

  Future<Object?> _sendJson({
    required String method,
    required Uri uri,
    String? accessToken,
    Map<String, Object?>? body,
    Duration timeout = const Duration(seconds: 20),
  }) async {
    final abort = Completer<void>();
    final request = http.AbortableRequest(
      method,
      uri,
      abortTrigger: abort.future,
    )
      ..followRedirects = false
      ..headers['Accept'] = 'application/json';
    if (accessToken != null && accessToken.isNotEmpty) {
      request.headers['Authorization'] = 'Bearer $accessToken';
    }
    if (body != null) {
      request.headers['Content-Type'] = 'application/json; charset=utf-8';
      request.body = jsonEncode(body);
    }

    try {
      final response = await _client
          .send(request)
          .then(http.Response.fromStream)
          .timeout(
            timeout,
            onTimeout: () {
              abort.complete();
              throw const GatewaySyncException(GatewaySyncErrorKind.timeout);
            },
          );
      if (response.statusCode >= 200 && response.statusCode < 300) {
        if (response.bodyBytes.isEmpty) return null;
        return jsonDecode(utf8.decode(response.bodyBytes));
      }

      String? errorCode;
      if (response.bodyBytes.isNotEmpty) {
        try {
          final parsed = jsonDecode(utf8.decode(response.bodyBytes));
          if (parsed is Map<String, dynamic> && parsed['error'] is String) {
            errorCode = parsed['error'] as String;
          }
        } catch (_) {}
      }

      if (response.statusCode == 401 ||
          response.statusCode == 403 ||
          errorCode == 'siteAuth' ||
          errorCode == 'auth') {
        throw GatewaySyncException(GatewaySyncErrorKind.auth, code: errorCode);
      }
      if (response.statusCode == 429 || errorCode == 'rateLimited') {
        throw GatewaySyncException(
          GatewaySyncErrorKind.rateLimited,
          code: errorCode,
        );
      }
      if (response.statusCode == 400 ||
          response.statusCode == 413 ||
          response.statusCode == 415 ||
          errorCode == 'invalidData') {
        throw GatewaySyncException(
          GatewaySyncErrorKind.invalidData,
          code: errorCode,
        );
      }
      throw GatewaySyncException(GatewaySyncErrorKind.server, code: errorCode);
    } on GatewaySyncException {
      rethrow;
    } on http.ClientException {
      throw const GatewaySyncException(GatewaySyncErrorKind.network);
    } on FormatException {
      throw const GatewaySyncException(GatewaySyncErrorKind.invalidData);
    }
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}
