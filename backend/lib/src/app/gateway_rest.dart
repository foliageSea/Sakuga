part of 'gateway.dart';

const _nativeRequestKey = 'sakuga.backend.nativeRequest';
const _malformedPathKey = 'sakuga.backend.malformedPath';
const _errorKey = 'sakuga.backend.error';
final _apiLog = Logger(backendApiLoggerName);

HttpRequest _nativeRequest(Request request) =>
    request.context[_nativeRequestKey]! as HttpRequest;

List<String>? _restPath(Request request) =>
    request.context.containsKey(_malformedPathKey)
    ? null
    : request.url.pathSegments.sublist(2);

/// Only REST uses Shelf. In particular, don't use shelf_io (its diagnostics
/// can print request URLs) or use the untrusted Host/forwarded metadata.
Future<void> _serveRest(
  HttpRequest native,
  Handler handler, {
  bool malformedPath = false,
}) async {
  final headers = <String, List<String>>{};
  native.headers.forEach((name, values) => headers[name] = values);
  // The native server has already decoded transfer framing.
  headers.remove(HttpHeaders.transferEncodingHeader);

  // Shelf validates both path and query in the Request constructor. Use only
  // the path here; the protected handler still parses the original query only
  // after authentication and Origin validation, just like the native API did.
  final uri = Uri(
    scheme: 'http',
    host: 'rest.invalid',
    path: malformedPath ? '/' : native.uri.path,
  );
  final response = await handler(
    Request(
      native.method,
      uri,
      protocolVersion: native.protocolVersion,
      headers: headers,
      body: native,
      context: {
        _nativeRequestKey: native,
        if (malformedPath) _malformedPathKey: true,
      },
    ),
  );

  final output = native.response;
  try {
    output.statusCode = response.statusCode;
    response.headersAll.forEach(
      (name, values) => output.headers.set(name, values),
    );
    // SiteAuth still uses native cookies on this very HttpResponse. Do not
    // clear or fold them into a single header.
    if (native.contentLength != 0 &&
        response.statusCode >= 400 &&
        response.statusCode < 500) {
      output.persistentConnection = false;
    }
    if (!response.isEmpty) await output.addStream(response.read());
    await output.close();
  } catch (_) {
    // The peer may have disconnected. Never render or log the I/O error.
    await _closeResponse(output);
  }
}

Future<void> _closeResponse(HttpResponse response) async {
  try {
    await response.close();
  } catch (_) {}
}

Response _restResponse(int status, [Object? value, ApiError? error]) =>
    Response(
      status,
      body: value == null ? null : utf8.encode(jsonEncode(value)),
      headers: {
        HttpHeaders.cacheControlHeader: 'no-store',
        if (value != null)
          HttpHeaders.contentTypeHeader: ContentType.json.toString(),
      },
      context: {if (error != null) _errorKey: error},
    );

Handler _restErrors(Handler inner) => (request) async {
  try {
    return await inner(request);
  } catch (error) {
    final api = ApiError.from(error);
    return _restResponse(api.status, {'error': api.code}, api);
  }
};

Handler _restAccessLog(Handler inner) => (request) {
  final route = _routeName(_restPath(request));
  final method = switch (request.method) {
    'GET' ||
    'HEAD' ||
    'OPTIONS' ||
    'POST' ||
    'PATCH' ||
    'PUT' ||
    'DELETE' => request.method,
    _ => 'OTHER',
  };
  // Shelf formats the request URI and may stringify uncaught errors before
  // invoking the callback. Give it only a safe request and a mapped response.
  // The real handler still receives the original request, body, and context.
  final safeRequest = Request(
    method,
    Uri(scheme: 'http', host: 'rest.invalid', path: '/$route'),
  );
  late Response result;
  final logged =
      logRequests(
        logger: (message, isError) {
          if (isError) {
            _apiLog.severe('REST access logging failed.');
            return;
          }
          final status = result.statusCode;
          if (route == 'health' && status >= 200 && status < 300) return;
          final error = result.context[_errorKey] as ApiError?;
          final level = switch ((status, error)) {
            (_, ApiError.unexpected) => Level.SEVERE,
            (429, _) || (>= 500, _) => Level.WARNING,
            _ => Level.FINE,
          };
          _apiLog.log(level, message);
        },
      )((_) async {
        try {
          return result = await inner(request);
        } catch (_) {
          // The inner error mapper should have handled this already. Never let
          // Shelf render an exception that escapes that boundary.
          return result = _restResponse(500, {
            'error': 'server',
          }, ApiError.unexpected);
        }
      });
  return logged(safeRequest);
};

// Only fixed route families may appear in logs, never path segments/IDs.
String _routeName(List<String>? path) => switch (path) {
  ['health'] => 'health',
  ['auth', 'session' || 'login' || 'logout'] => 'auth',
  ['servers'] || ['servers', _] => 'servers',
  ['servers', _, 'items', _, 'playback'] ||
  ['playback', _] ||
  ['playback', _, 'events'] => 'playback',
  [
    'servers',
    _,
    'users' || 'libraries' || 'latest' || 'random' || 'search' || 'resume',
  ] ||
  ['servers', _, 'libraries', _, 'genres' || 'years' || 'items'] ||
  ['servers', _, 'items', _] ||
  ['servers', _, 'items', _, 'played'] ||
  ['servers', _, 'series', _, 'seasons' || 'episodes'] => 'browse',
  _ => 'unknown',
};

Future<JsonObject> _readRestJson(Request request) async {
  const maximum = 16 * 1024;
  final native = _nativeRequest(request);
  if (native.contentLength > maximum) {
    throw const ApiError(413, 'invalidData');
  }
  // Keep dart:io's Content-Type parser and its existing first-value behavior.
  if (native.headers.contentType?.mimeType != 'application/json') {
    throw const ApiError(415, 'invalidData');
  }
  final bytes = <int>[];
  await for (final block in request.read().timeout(
    const Duration(seconds: 10),
  )) {
    if (bytes.length + block.length > maximum) {
      throw const ApiError(413, 'invalidData');
    }
    bytes.addAll(block);
  }
  final data = jsonDecode(utf8.decode(bytes));
  if (data is! JsonObject) throw ApiError.invalid;
  return data;
}
