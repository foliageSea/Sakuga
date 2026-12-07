import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:sakuga_media/core/app_exception.dart';

import 'security.dart';

class ApiError implements Exception {
  const ApiError(this.status, this.code);

  static const invalid = ApiError(400, 'invalidData');
  static const notFound = ApiError(404, 'notFound');
  static const conflict = ApiError(409, 'conflict');
  static const unsupported = ApiError(400, 'unsupported');
  static const siteAuth = ApiError(401, 'siteAuth');

  final int status;
  final String code;

  /// Do not render or log exception messages, request bodies, or upstream URLs.
  static ApiError from(Object error) {
    if (error is ApiError) return error;
    if (error is SecurityException) {
      return ApiError(
        error.statusCode,
        error.code ??
            switch (error.statusCode) {
              400 => 'invalidData',
              401 => 'siteAuth',
              403 => 'forbidden',
              429 => 'rateLimited',
              _ => 'storage',
            },
      );
    }
    if (error is AppException) {
      final cause = error.cause;
      if (cause is SecurityException ||
          cause is DioException ||
          cause is TlsException) {
        return from(cause!);
      }
      if (error.kind == FailureKind.auth || cause == 401 || cause == 403) {
        return const ApiError(403, 'auth');
      }
      if (cause == 404) return notFound;
      return ApiError(switch (error.kind) {
        FailureKind.timeout => 504,
        FailureKind.storage => 500,
        _ => 502,
      }, error.kind.name);
    }
    if (error is DioException) {
      if (error.error is SecurityException || error.error is TlsException) {
        return from(error.error!);
      }
      switch (error.response?.statusCode) {
        case 401:
        case 403:
          return const ApiError(403, 'auth');
        case 404:
          return notFound;
        case 429:
          return const ApiError(502, 'rateLimited');
      }
      return switch (error.type) {
        DioExceptionType.connectionTimeout ||
        DioExceptionType.receiveTimeout ||
        DioExceptionType.sendTimeout => const ApiError(504, 'timeout'),
        DioExceptionType.badCertificate => const ApiError(502, 'certificate'),
        DioExceptionType.badResponse => const ApiError(502, 'server'),
        DioExceptionType.cancel => const ApiError(502, 'cancelled'),
        _ => const ApiError(502, 'network'),
      };
    }
    return switch (error) {
      TlsException() => const ApiError(502, 'certificate'),
      TimeoutException() => const ApiError(504, 'timeout'),
      SocketException() || HttpException() => const ApiError(502, 'network'),
      UnsupportedError() => unsupported,
      FormatException() => invalid,
      _ => const ApiError(500, 'server'),
    };
  }
}

typedef JsonObject = Map<String, dynamic>;

Future<JsonObject> readJson(HttpRequest request) async {
  const maximum = 16 * 1024;
  if (request.contentLength > maximum) {
    throw const ApiError(413, 'invalidData');
  }
  if (request.headers.contentType?.mimeType != 'application/json') {
    throw const ApiError(415, 'invalidData');
  }
  final bytes = <int>[];
  await for (final block in request.timeout(const Duration(seconds: 10))) {
    if (bytes.length + block.length > maximum) {
      throw const ApiError(413, 'invalidData');
    }
    bytes.addAll(block);
  }
  final data = jsonDecode(utf8.decode(bytes));
  if (data is! JsonObject) throw ApiError.invalid;
  return data;
}

String? str(JsonObject body, String key, {int max = 512}) {
  final value = body[key];
  if (value == null && !body.containsKey(key)) return null;
  if (value is! String ||
      value.length > max ||
      value.contains(RegExp(r'[\x00-\x1f\x7f]'))) {
    throw ApiError.invalid;
  }
  return value;
}

int? number(JsonObject body, String key, {int min = 0, int? max}) {
  final value = body[key];
  if (value == null && !body.containsKey(key)) return null;
  if (value is! int || value < min || (max != null && value > max)) {
    throw ApiError.invalid;
  }
  return value;
}

bool? flag(JsonObject body, String key) {
  final value = body[key];
  if (value == null && !body.containsKey(key)) return null;
  if (value is! bool) throw ApiError.invalid;
  return value;
}

// IDs are interpolated into some legacy upstream routes without URI encoding.
// Permit opaque token characters including fnOS/UGREEN synthetic seasons.
String identifier(String id) {
  if (id.length > 512 ||
      id == '.' ||
      id == '..' ||
      !RegExp(r'^[A-Za-z0-9_.~:=+@-]+$').hasMatch(id)) {
    throw ApiError.invalid;
  }
  return id;
}

final _random = Random.secure();
String newToken() =>
    base64Url.encode(List.generate(24, (_) => _random.nextInt(256)));

class SerialQueue {
  Future<void> _tail = Future.value();

  Future<T> run<T>(Future<T> Function() action) {
    final next = _tail.then((_) => action());
    _tail = next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return next;
  }

  Future<void> get idle => _tail;
}
