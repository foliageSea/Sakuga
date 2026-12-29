import 'package:dio/dio.dart';

import 'metadata_http_stub.dart'
    if (dart.library.io) 'metadata_http_io.dart'
    as impl;

/// Creates a [Dio] instance for metadata scraping requests (TMDB / Bangumi),
/// configured with [proxyUrl] on IO platforms when non-empty.
Dio createMetadataDio({String proxyUrl = ''}) =>
    impl.createMetadataDio(proxyUrl: proxyUrl);
