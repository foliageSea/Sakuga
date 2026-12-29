import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';

import 'metadata_proxy.dart';

Dio createMetadataDio({String proxyUrl = ''}) {
  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 15),
    ),
  );
  final parsed = parseMetadataProxyUrl(proxyUrl);
  if (parsed != null) {
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () {
        final client = HttpClient()
          ..connectionTimeout = const Duration(seconds: 10)
          ..findProxy = (_) => parsed.findProxyDirective;
        if (parsed.hasCredentials) {
          client.addProxyCredentials(
            parsed.host,
            parsed.port,
            '',
            HttpClientBasicCredentials(
              parsed.username ?? '',
              parsed.password ?? '',
            ),
          );
        }
        return client;
      },
    );
  }
  return dio;
}
