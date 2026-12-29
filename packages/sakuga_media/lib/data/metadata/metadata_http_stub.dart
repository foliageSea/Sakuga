import 'package:dio/dio.dart';

Dio createMetadataDio({String proxyUrl = ''}) => Dio(
  BaseOptions(
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: const Duration(seconds: 15),
  ),
);
