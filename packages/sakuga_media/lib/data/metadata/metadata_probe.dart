import 'package:dio/dio.dart';

import 'metadata_models.dart';

class MetadataConnectionTestResult {
  const MetadataConnectionTestResult({
    required this.bangumiOk,
    required this.latencyMs,
    this.tmdbOk,
  });

  final bool bangumiOk;
  final bool? tmdbOk;
  final int latencyMs;

  bool get ok => bangumiOk && (tmdbOk ?? true);

  Map<String, Object?> toJson() => {
    'ok': ok,
    'bangumiOk': bangumiOk,
    'tmdbOk': tmdbOk,
    'latencyMs': latencyMs,
  };

  factory MetadataConnectionTestResult.fromJson(Map<String, dynamic> json) =>
      MetadataConnectionTestResult(
        bangumiOk: json['bangumiOk'] == true,
        tmdbOk: json['tmdbOk'] is bool ? json['tmdbOk'] as bool : null,
        latencyMs: (json['latencyMs'] as num?)?.toInt() ?? 0,
      );
}

/// Runs a lightweight connectivity check against Bangumi (always) and TMDB
/// (when [tmdbReadAccessToken] is non-empty), using the supplied [Dio] clients
/// (which may be configured with an HTTP proxy or gateway outbound policy).
Future<MetadataConnectionTestResult> probeMetadataConnection({
  required Dio bangumiDio,
  Dio? tmdbDio,
  String bangumiAccessToken = '',
  String tmdbReadAccessToken = '',
  String tmdbApiBaseUrl = MetadataConfig.defaultTmdbApiBaseUrl,
  String userAgent = MetadataConfig.defaultUserAgent,
}) async {
  final sw = Stopwatch()..start();

  Future<bool> checkBangumi() async {
    try {
      final ua = userAgent.trim().isEmpty
          ? MetadataConfig.defaultUserAgent
          : userAgent.trim();
      final res = await bangumiDio.get<dynamic>(
        '${MetadataConfig.defaultBangumiApiBaseUrl}/v0/subjects/1',
        options: Options(
          headers: {
            'User-Agent': ua,
            'Accept': 'application/json',
            if (bangumiAccessToken.trim().isNotEmpty)
              'Authorization': 'Bearer ${bangumiAccessToken.trim()}',
          },
          validateStatus: (_) => true,
        ),
      );
      final code = res.statusCode ?? 0;
      return code >= 200 && code < 300;
    } catch (_) {
      return false;
    }
  }

  Future<bool?> checkTmdb() async {
    final token = tmdbReadAccessToken.trim();
    if (token.isEmpty) return null;
    final dio = tmdbDio ?? bangumiDio;
    try {
      var base = tmdbApiBaseUrl.trim().isEmpty
          ? MetadataConfig.defaultTmdbApiBaseUrl
          : tmdbApiBaseUrl.trim();
      if (base.endsWith('/')) base = base.substring(0, base.length - 1);
      final uri = Uri.tryParse(base);
      if (uri != null && (uri.path.isEmpty || uri.path == '/')) {
        base = '$base/3';
      }
      final isV4 = token.contains('.');
      final res = await dio.get<dynamic>(
        '$base/configuration',
        queryParameters: isV4 ? null : {'api_key': token},
        options: Options(
          headers: {
            'Accept': 'application/json',
            if (isV4) 'Authorization': 'Bearer $token',
          },
          validateStatus: (_) => true,
        ),
      );
      final code = res.statusCode ?? 0;
      return code >= 200 && code < 300;
    } catch (_) {
      return false;
    }
  }

  final results = await Future.wait<Object?>([checkBangumi(), checkTmdb()]);
  sw.stop();
  return MetadataConnectionTestResult(
    bangumiOk: results[0] == true,
    tmdbOk: results[1] as bool?,
    latencyMs: sw.elapsedMilliseconds,
  );
}
