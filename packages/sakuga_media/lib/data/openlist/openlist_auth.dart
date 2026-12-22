import 'dart:convert';

import 'package:dio/dio.dart';

import '../../core/app_exception.dart';
import '../media_server/server_probe.dart';
import 'openlist_api.dart';
import 'openlist_protocol.dart';

class OpenListAuthResult {
  const OpenListAuthResult({
    required this.accessToken,
    required this.userId,
    required this.username,
    required this.serverName,
    required this.version,
    required this.remoteServerId,
  });

  final String accessToken;
  final String userId;
  final String username;
  final String serverName;
  final String version;
  final String remoteServerId;
}

class OpenListAuthService {
  OpenListAuthService({Dio? dio})
    : _dio =
          dio ??
          Dio(
            BaseOptions(
              connectTimeout: const Duration(seconds: 12),
              receiveTimeout: const Duration(seconds: 25),
              sendTimeout: const Duration(seconds: 12),
            ),
          );

  final Dio _dio;

  /// Authenticates against OpenList / AList using one of:
  /// - static API token ([staticToken] non-empty)
  /// - account login ([username] non-empty, via `POST /api/auth/login`)
  /// - guest / anonymous mode ([username] and [staticToken] both empty)
  Future<OpenListAuthResult> authenticate({
    required String baseUrl,
    String username = '',
    String password = '',
    String staticToken = '',
  }) async {
    final normalizedBase = normalizeBaseUrl(baseUrl);
    final baseUri = Uri.parse(normalizedBase);
    final cleanToken = staticToken.trim();
    final cleanUsername = username.trim();

    String effectiveToken;
    if (cleanToken.isNotEmpty) {
      effectiveToken = cleanToken;
    } else if (cleanUsername.isNotEmpty) {
      effectiveToken = await _login(baseUri, cleanUsername, password);
    } else {
      effectiveToken = '';
    }

    final api = OpenListApi(
      baseUrl: normalizedBase,
      token: effectiveToken,
      dio: _dio,
    );
    final probed = await api.probeWithUser();
    final resolvedUsername = cleanToken.isNotEmpty
        ? ''
        : (cleanUsername.isNotEmpty ? cleanUsername : '');
    return OpenListAuthResult(
      accessToken: effectiveToken,
      userId: probed.user.sakugaUserId,
      username: resolvedUsername,
      serverName: probed.probe.name,
      version: probed.probe.version,
      remoteServerId: probed.probe.id,
    );
  }

  Future<String> _login(Uri baseUri, String username, String password) async {
    final uri = openListApiUri(baseUri, '/api/auth/login');
    final Response<dynamic> response;
    try {
      response = await _dio.request<dynamic>(
        uri.toString(),
        data: jsonEncode({'username': username, 'password': password}),
        options: Options(
          method: 'POST',
          headers: const {'Content-Type': 'application/json; charset=utf-8'},
          responseType: ResponseType.plain,
          followRedirects: false,
          validateStatus: (_) => true,
        ),
      );
    } on DioException catch (e) {
      if (e.type == DioExceptionType.connectionTimeout ||
          e.type == DioExceptionType.receiveTimeout ||
          e.type == DioExceptionType.sendTimeout) {
        throw const AppException(FailureKind.timeout);
      }
      if (e.type == DioExceptionType.cancel) {
        throw const AppException(FailureKind.cancelled);
      }
      final status = e.response?.statusCode;
      if (status == 401 || status == 403) {
        throw const AppException(FailureKind.auth);
      }
      throw AppException(FailureKind.network, e.message);
    } catch (_) {
      throw const AppException(FailureKind.network);
    }

    final data = parseOpenListEnvelope(
      response.data,
      httpStatus: response.statusCode,
    );
    if (data is Map && data['token'] is String) {
      final token = (data['token'] as String).trim();
      if (token.isNotEmpty) return token;
    }
    throw const AppException(FailureKind.auth, 'Missing login token');
  }
}

class OpenListProbe implements ServerProbe {
  OpenListProbe({Dio? dio}) : _dio = dio;
  final Dio? _dio;

  @override
  Future<ServerProbeResult> probe(String rawUrl, {String apiKey = ''}) async {
    final api = OpenListApi(
      baseUrl: rawUrl,
      token: apiKey.trim(),
      dio: _dio,
    );
    return api.probe();
  }
}
