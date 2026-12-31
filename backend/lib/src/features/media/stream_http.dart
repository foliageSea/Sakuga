part of 'resources.dart';

const _redirects = {301, 302, 303, 307, 308};
const _streamStatuses = {200, 206, 304, 416};
const _manifestTypes = {
  'application/vnd.apple.mpegurl',
  'application/x-mpegurl',
  'audio/mpegurl',
  'audio/x-mpegurl',
  'text/plain',
  'application/octet-stream',
};
const _subtitleTypes = {
  'text/vtt',
  'text/plain',
  'text/srt',
  'text/x-ssa',
  'text/x-ass',
  'text/ass',
  'text/ssa',
  'application/srt',
  'application/x-subrip',
  'application/x-ass',
  'application/x-ssa',
  'application/octet-stream',
};
const _audioVideoTypes = {
  'video/mp4',
  'video/webm',
  'video/quicktime',
  'video/x-matroska',
  'video/mp2t',
  'video/mpeg',
  'video/x-msvideo',
  'video/avi',
  'video/3gpp',
  'audio/mp4',
  'audio/aac',
  'audio/mpeg',
  'audio/webm',
  'audio/ogg',
  'video/ogg',
  'application/ogg',
  'audio/flac',
  'audio/x-flac',
  'audio/wav',
  'audio/x-wav',
  'audio/ac3',
  'audio/eac3',
};
const _imageTypes = {
  'image/jpeg',
  'image/png',
  'image/gif',
  'image/webp',
  'image/avif',
  'image/bmp',
  'image/tiff',
  'image/x-icon',
  'image/vnd.microsoft.icon',
};
const _responseTimeout = Duration(seconds: 20);
const _entityTag = HttpHeaders.etagHeader;

void _protect(HttpResponse response) {
  response.headers.set('x-content-type-options', 'nosniff');
  response.headers.set('cross-origin-resource-policy', 'same-origin');
  response.headers.set(
    'content-security-policy',
    "default-src 'none'; sandbox",
  );
  response.headers.set(HttpHeaders.cacheControlHeader, 'private, no-store');
  response.headers.set('referrer-policy', 'no-referrer');
}

enum _MediaPhase { open, validate, read, stream, write }

enum _MediaOutcome {
  upstream_failure,
  invalid_content,
  browser_disconnect,
  revoked,
}

class _Transfer {
  _Transfer(this.startedAt);

  final Duration startedAt;
  _MediaPhase phase = _MediaPhase.open;
  (_MediaPhase, _MediaOutcome)? event;
  HttpClient? client;
  _Upstream? upstream;
  Socket? downstream;
  bool cancelled = false;
  bool started = false;

  void record(_MediaOutcome outcome, {_MediaPhase? phase}) {
    event ??= (phase ?? this.phase, outcome);
  }

  void recordFailure() => record(switch (phase) {
    _MediaPhase.open ||
    _MediaPhase.read ||
    _MediaPhase.stream => _MediaOutcome.upstream_failure,
    _MediaPhase.validate => _MediaOutcome.invalid_content,
    _MediaPhase.write => _MediaOutcome.browser_disconnect,
  });

  void abort(_MediaOutcome outcome, {_MediaPhase? phase}) {
    // Teardown can itself trigger another socket callback. Record only the
    // cause that actually interrupted a live transfer, not that side effect.
    if (cancelled) return;
    record(outcome, phase: phase);
    cancel();
  }

  void cancel() {
    if (cancelled) return;
    cancelled = true;
    if (upstream case final active?) {
      unawaited(active.close().catchError((Object _, StackTrace _) {}));
    }
    client?.close(force: true);
    client = null;
    downstream?.destroy();
    downstream = null;
  }

  void check() {
    if (cancelled) throw const HttpException('Media transfer closed');
  }
}

class _Upstream {
  _Upstream(this.response, this.target);
  final HttpClientResponse response;
  final Uri target;
  late final bytes = StreamIterator<List<int>>(
    response.timeout(_responseTimeout),
  );

  Future<void> close() => bytes.cancel();
}

Future<_Upstream> _openResource(
  ResourceService service,
  HttpRequest incoming,
  _ResourceGroup group,
  _Transfer transfer,
  Uri initial,
  String method,
  _RequestedRange? range, {
  required bool transformed,
}) async {
  var target = initial;
  final client = transfer.client!;
  var retriedAuth = false;
  final activePolicy = group.policyOverride ?? service.policy;
  for (var hop = 0; hop <= 5; hop++) {
    transfer.check();
    activePolicy.requireAllowed(target, origin: group.origin);
    final upstream = await client.openUrl(method, target);
    try {
      transfer.check();
      upstream.followRedirects = false;
      upstream.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
      group.headers.forEach(upstream.headers.set);
      if (group.webDavAuth case final auth?) {
        final authHeader = auth.authorizationHeader(method, target);
        if (authHeader != null) {
          upstream.headers.set(HttpHeaders.authorizationHeader, authHeader);
        }
      }
      if (group.fnToken case final token?) {
        upstream.headers.set(
          HttpHeaders.userAgentHeader,
          fnMoviePlaybackUserAgent,
        );
        fnMovieHeaders(
          target,
          method,
          token: token,
        ).forEach(upstream.headers.set);
      }
      if (!transformed) {
        if (range != null) {
          upstream.headers.set(HttpHeaders.rangeHeader, range.value);
          _copyRequestHeader(incoming, upstream, HttpHeaders.ifRangeHeader);
        }
        _copyRequestHeader(incoming, upstream, HttpHeaders.ifNoneMatchHeader);
        _copyRequestHeader(
          incoming,
          upstream,
          HttpHeaders.ifModifiedSinceHeader,
        );
      }
      final response = await upstream.close().timeout(
        _responseTimeout,
        onTimeout: () {
          upstream.abort();
          throw const HttpException('Media origin timed out');
        },
      );
      if (response.statusCode == HttpStatus.unauthorized &&
          group.webDavAuth != null) {
        final wwwAuth =
            response.headers[HttpHeaders.wwwAuthenticateHeader] ??
            const <String>[];
        final nextAuth = group.webDavAuth!.handleUnauthorized(
          method,
          target,
          wwwAuth,
          alreadyRetried: retriedAuth,
        );
        if (nextAuth != null) {
          await response.listen((_) {}).cancel();
          retriedAuth = true;
          continue;
        }
      }
      if (response.statusCode >= 200 && response.statusCode < 300) {
        group.webDavAuth?.markAnonymousSucceeded();
      }
      if (!_redirects.contains(response.statusCode))
        return _Upstream(response, target);
      try {
        final location = response.headers.value(HttpHeaders.locationHeader);
        if (location == null || location.isEmpty)
          throw const FormatException('Missing redirect target');
        target = activePolicy.redirectTarget(
          target,
          location,
          origin: group.origin,
        );
      } finally {
        await response.listen((_) {}).cancel();
      }
    } catch (_) {
      upstream.abort();
      rethrow;
    }
  }
  throw const HttpException('Too many media redirects');
}

void _copyRequestHeader(
  HttpRequest request,
  HttpClientRequest upstream,
  String name,
) {
  final values = request.headers[name];
  if (values != null && values.join(',').length <= 4096)
    upstream.headers.set(name, values);
}

Future<void> _serveResource(
  ResourceService service,
  HttpRequest request,
  _Resource resource,
  _Transfer transfer,
) async {
  final group = resource.group;
  if (group.isLocalFile) {
    await _serveLocalFileResource(service, request, resource, transfer);
    return;
  }
  transfer.client =
      (group.policyOverride ?? service.policy).createClient(
          origin: group.origin,
          certificateSha256: group.pin,
        )
        ..autoUncompress = false
        ..connectionTimeout = const Duration(seconds: 10);
  final transformed = {
    _ResourceKind.manifest,
    _ResourceKind.subtitle,
    _ResourceKind.assSubtitle,
    _ResourceKind.key,
  }.contains(resource.kind);
  final range = transformed
      ? null
      : _RequestedRange.parse(request.headers[HttpHeaders.rangeHeader]);
  // A rewritten representation's length, type and validator are known only
  // after validating the bounded source body; HEAD must report the same values.
  final method = transformed ? 'GET' : request.method;
  var source = group.committedSource ?? resource.target;
  while (true) {
    transfer.check();
    _Upstream? open;
    Uri? retry;
    try {
      transfer.phase = _MediaPhase.open;
      open = await _openResource(
        service,
        request,
        group,
        transfer,
        source,
        method,
        range,
        transformed: transformed,
      );
      transfer.upstream = open;
      transfer.check();
      final incoming = open.response;
      final status = incoming.statusCode;
      if (!_streamStatuses.contains(status))
        throw const HttpException('Unexpected media status');
      if (group.fallback != null &&
          group.committedSource == null &&
          source != group.fallback &&
          (status == 416 ||
              (status == 200 &&
                  range != null &&
                  request.headers[HttpHeaders.ifRangeHeader] == null))) {
        throw const HttpException(
          'Direct link does not support the requested range',
        );
      }
      if (transformed && status != 200)
        throw const HttpException('Unexpected transformed media status');
      transfer.phase = _MediaPhase.validate;
      if (transformed) {
        _requireIdentity(incoming);
        await _serveTransformed(service, request, resource, open, transfer);
        return;
      }
      final contentRange = _verifiedContentRange(incoming, range);
      if (status == 304 || status == 416) {
        if (status == 304 &&
            request.headers[HttpHeaders.ifNoneMatchHeader] == null &&
            request.headers[HttpHeaders.ifModifiedSinceHeader] == null) {
          throw const HttpException('Unexpected upstream validator response');
        }
        final committed = group.committedSource;
        if (committed != null && committed != source) {
          source = committed;
          continue;
        }
        request.response.statusCode = status;
        _forwardValidators(incoming, request.response);
        if (contentRange != null)
          request.response.headers.set(
            HttpHeaders.contentRangeHeader,
            contentRange,
          );
        return;
      }
      _requireIdentity(incoming);
      final declared =
          incoming.headers.contentType?.mimeType.toLowerCase() ?? '';
      final path = open.target.path.toLowerCase();
      // Reject a known inappropriate MIME without waiting on an error body.
      _safeBinaryType(
        resource.kind,
        path,
        declared,
        const [],
        startsAtZero: false,
      );
      List<List<int>> chunks = const [];
      List<int> prefix = const [];
      final startsAtZero =
          status != 206 || contentRange!.startsWith('bytes 0-');
      if (method == 'GET') {
        final image =
            resource.kind == _ResourceKind.image ||
            _imageTypes.contains(declared);
        transfer.phase = _MediaPhase.read;
        (chunks, prefix) = await _readPrefix(open, image ? 12 : 8);
        transfer.check();
        transfer.phase = _MediaPhase.validate;
        if (prefix.isEmpty || (startsAtZero && _looksActive(prefix))) {
          throw const FormatException('Invalid media bytes');
        }
      }
      final mime = _safeBinaryType(
        resource.kind,
        path,
        declared,
        prefix,
        startsAtZero: startsAtZero,
      );
      final expected = status == 206
          ? _rangeLength(contentRange!)
          : incoming.contentLength;
      final maxBytes = mime.startsWith('text/vtt')
          ? service.subtitleLimit
          : null;
      if (maxBytes != null && expected > maxBytes) {
        throw const FormatException('Subtitle segment too large');
      }
      // Once a GET has delivered any representation, every concurrent or
      // later request must use that same representation (not just that MIME).
      if (group.fnToken != null) {
        if (method == 'GET') group.committedSource ??= source;
        final committed = group.committedSource;
        if (committed != null && committed != source) {
          retry = committed;
        }
      }
      if (retry == null) {
        final response = request.response;
        response.statusCode = status;
        response.headers.contentType = ContentType.parse(mime);
        _forwardValidators(incoming, response);
        if (contentRange != null)
          response.headers.set(HttpHeaders.contentRangeHeader, contentRange);
        if (incoming.headers.value(HttpHeaders.acceptRangesHeader) == 'bytes' ||
            status == 206) {
          response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        }
        if (expected >= 0) response.contentLength = expected;
        if (method == 'GET') {
          transfer.started = true;
          await _sendStream(
            request,
            _relay(open, chunks, transfer, expected, maxBytes),
            transfer,
          );
        }
        return;
      }
    } catch (_) {
      final committed = group.committedSource;
      final alternate = group.fallback;
      if (transfer.started ||
          transfer.cancelled ||
          (committed == source) ||
          (committed == null && (alternate == null || alternate == source))) {
        transfer.recordFailure();
        rethrow;
      }
      retry = committed ?? alternate;
    } finally {
      await open?.close();
      transfer.upstream = null;
    }
    source = retry!;
  }
}

Future<void> _serveLocalFileResource(
  ResourceService service,
  HttpRequest request,
  _Resource resource,
  _Transfer transfer,
) async {
  final group = resource.group;
  final rootPath = group.localRootPath;
  if (rootPath == null || resource.target.scheme != 'file') {
    throw const FormatException('Invalid local resource');
  }
  transfer.phase = _MediaPhase.open;
  final file = File.fromUri(resource.target);
  if (!await file.exists()) {
    request.response.statusCode = HttpStatus.notFound;
    return;
  }
  final canonical = await file.resolveSymbolicLinks();
  if (!LocalMediaAccessPolicy.isPathWithin(canonical, rootPath)) {
    throw const FormatException('Local file escapes mounted root');
  }
  if (service.localPolicy.isRestricted) {
    final roots = service.localPolicy.resolveAllowedRoots();
    if (!roots.any((r) => LocalMediaAccessPolicy.isPathWithin(canonical, r))) {
      throw const FormatException('Local file escapes allowed media roots');
    }
  }

  final stat = await file.stat();
  if (stat.type != FileSystemEntityType.file) {
    request.response.statusCode = HttpStatus.notFound;
    return;
  }

  final response = request.response;
  final etag = '"${stat.size}-${stat.modified.millisecondsSinceEpoch}"';
  final lastMod = stat.modified.toUtc();

  if (resource.kind == _ResourceKind.subtitle ||
      resource.kind == _ResourceKind.assSubtitle) {
    final isAss = resource.kind == _ResourceKind.assSubtitle;
    final limit = isAss
        ? service.effectiveAssSubtitleLimit
        : service.subtitleLimit;
    if (stat.size > limit) {
      throw const FormatException('Subtitle file too large');
    }
    transfer.phase = _MediaPhase.read;
    final bytes = await file.readAsBytes();
    transfer.phase = _MediaPhase.validate;
    final decoded = utf8
        .decode(bytes, allowMalformed: true)
        .replaceFirst('\ufeff', '');
    if (decoded.contains('\u0000')) {
      throw const FormatException('Invalid subtitle document');
    }
    final List<int> output;
    final String contentType;
    if (isAss) {
      output = utf8.encode(_validateAss(decoded));
      contentType = 'text/x-ssa; charset=utf-8';
    } else {
      output = utf8.encode(_asVtt(decoded));
      contentType = 'text/vtt; charset=utf-8';
    }
    response.statusCode = HttpStatus.ok;
    response.headers.set(HttpHeaders.contentTypeHeader, contentType);
    response.headers.set(_entityTag, etag);
    response.headers.set(
      HttpHeaders.lastModifiedHeader,
      HttpDate.format(lastMod),
    );
    response.contentLength = output.length;
    transfer.started = true;
    if (request.method != 'HEAD') {
      response.add(output);
    }
    return;
  }

  final total = stat.size;
  if (request.headers.value(HttpHeaders.ifNoneMatchHeader) == etag) {
    response.statusCode = HttpStatus.notModified;
    response.headers.set(_entityTag, etag);
    response.headers.set(HttpHeaders.lastModifiedHeader, HttpDate.format(lastMod));
    return;
  }

  final range = _RequestedRange.parse(request.headers[HttpHeaders.rangeHeader]);
  int start = 0;
  int end = total > 0 ? total - 1 : -1;
  var statusCode = HttpStatus.ok;

  if (range != null) {
    if (total == 0) {
      response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */0');
      return;
    }
    if (range.first != null) {
      start = range.first!;
      end = range.last != null ? min(range.last!, total - 1) : total - 1;
    } else if (range.last != null) {
      final suffix = range.last!;
      start = max(0, total - suffix);
      end = total - 1;
    }
    if (start < 0 || start >= total || end < start) {
      response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$total');
      return;
    }
    statusCode = HttpStatus.partialContent;
  }

  final length = total == 0 ? 0 : (end - start + 1);
  final mime = _localMimeForPath(canonical, resource.kind);
  response.statusCode = statusCode;
  response.headers.set(HttpHeaders.contentTypeHeader, mime);
  response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
  response.headers.set(_entityTag, etag);
  response.headers.set(HttpHeaders.lastModifiedHeader, HttpDate.format(lastMod));
  if (statusCode == HttpStatus.partialContent) {
    response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$total');
  }
  response.contentLength = length;
  transfer.started = true;
  if (request.method == 'HEAD' || length == 0) {
    return;
  }
  await _sendStream(request, file.openRead(start, end + 1), transfer);
}

String _localMimeForPath(String path, _ResourceKind kind) {
  final lower = path.toLowerCase();
  if (kind == _ResourceKind.image) {
    if (lower.endsWith('.jpg') || lower.endsWith('.jpeg')) return 'image/jpeg';
    if (lower.endsWith('.png')) return 'image/png';
    if (lower.endsWith('.webp')) return 'image/webp';
    if (lower.endsWith('.gif')) return 'image/gif';
    if (lower.endsWith('.avif')) return 'image/avif';
    if (lower.endsWith('.bmp')) return 'image/bmp';
    return 'application/octet-stream';
  }
  if (lower.endsWith('.mp4') || lower.endsWith('.m4v')) return 'video/mp4';
  if (lower.endsWith('.mkv')) return 'video/x-matroska';
  if (lower.endsWith('.webm')) return 'video/webm';
  if (lower.endsWith('.mov')) return 'video/quicktime';
  if (lower.endsWith('.ts') || lower.endsWith('.m2ts')) return 'video/mp2t';
  if (lower.endsWith('.avi')) return 'video/x-msvideo';
  if (lower.endsWith('.mpeg') || lower.endsWith('.mpg')) return 'video/mpeg';
  if (lower.endsWith('.ogv')) return 'video/ogg';
  if (lower.endsWith('.3gp')) return 'video/3gpp';
  return 'application/octet-stream';
}

/// dart:io pauses a server connection's read side while HttpResponse is open,
/// and its addStream() can wait on a stalled origin after the browser leaves.
/// Detach only for binary streaming responses; dart:io still writes the HTTP
/// headers. Bounded documents and HEAD keep the ordinary HttpResponse path.
Future<void> _sendStream(
  HttpRequest request,
  Stream<List<int>> stream,
  _Transfer transfer,
) async {
  final response = request.response;
  final chunked =
      response.contentLength < 0 && request.protocolVersion == '1.1';
  response.headers.chunkedTransferEncoding = chunked;
  response.persistentConnection = false;
  response.bufferOutput = false;
  transfer.phase = _MediaPhase.write;
  final socket = await response.detachSocket();
  if (transfer.cancelled) {
    socket.destroy();
    return;
  }
  transfer.downstream = socket;
  void browserDisconnected() => transfer.abort(
    _MediaOutcome.browser_disconnect,
    phase: _MediaPhase.write,
  );
  final disconnect = socket.listen(
    (_) {},
    onDone: browserDisconnected,
    onError: (Object _) => browserDisconnected(),
    cancelOnError: true,
  );
  unawaited(
    socket.done.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) => browserDisconnected(),
    ),
  );
  try {
    transfer.phase = _MediaPhase.stream;
    await for (final bytes in stream) {
      if (transfer.cancelled) return;
      if (bytes.isEmpty) continue;
      transfer.phase = _MediaPhase.write;
      if (chunked) socket.write('${bytes.length.toRadixString(16)}\r\n');
      socket.add(bytes);
      if (chunked) socket.add(const [13, 10]);
      // Respect downstream backpressure before pulling another origin chunk.
      await socket.flush();
      transfer.phase = _MediaPhase.stream;
    }
    if (chunked && !transfer.cancelled) {
      transfer.phase = _MediaPhase.write;
      socket.add(const [48, 13, 10, 13, 10]);
      await socket.flush();
    }
  } catch (_) {
    // The phase distinguishes a stream read error from a socket write/flush
    // error. Capture it before the finally block closes both sides.
    transfer.recordFailure();
    rethrow;
  } finally {
    transfer.cancel();
    await disconnect.cancel();
  }
}

Stream<List<int>> _relay(
  _Upstream upstream,
  List<List<int>> chunks,
  _Transfer transfer,
  int expected,
  int? maxBytes,
) async* {
  var read = 0;
  void check(List<int> chunk) {
    transfer.check();
    if (expected >= 0 && chunk.length > expected - read) {
      transfer.record(_MediaOutcome.invalid_content, phase: _MediaPhase.stream);
      throw const FormatException(
        'Media response exceeded its expected length',
      );
    }
    if (maxBytes != null && chunk.length > maxBytes - read) {
      transfer.record(_MediaOutcome.invalid_content, phase: _MediaPhase.stream);
      throw const FormatException('Subtitle segment too large');
    }
    read += chunk.length;
  }

  for (final chunk in chunks) {
    check(chunk);
    yield chunk;
  }
  while (await upstream.bytes.moveNext()) {
    final chunk = upstream.bytes.current;
    check(chunk);
    yield chunk;
  }
  if (!transfer.cancelled && expected >= 0 && read != expected) {
    transfer.record(_MediaOutcome.upstream_failure, phase: _MediaPhase.stream);
    throw const FormatException('Incomplete media response');
  }
}

Future<(List<List<int>>, List<int>)> _readPrefix(
  _Upstream upstream,
  int minimum,
) async {
  final chunks = <List<int>>[];
  final prefix = BytesBuilder(copy: false);
  // Start after the minimum signature length, not a fixed prefetch that
  // delays small streaming writes. Retain an at-most 256-byte sniff prefix.
  while (prefix.length < minimum && await upstream.bytes.moveNext()) {
    final chunk = upstream.bytes.current;
    if (chunk.isEmpty) continue;
    final take = min(chunk.length, 256 - prefix.length);
    chunks.add(chunk);
    prefix.add(take == chunk.length ? chunk : chunk.sublist(0, take));
  }
  return (chunks, prefix.takeBytes());
}

void _requireIdentity(HttpClientResponse response) {
  final encoding = response.headers.value(HttpHeaders.contentEncodingHeader);
  if (encoding != null && encoding.toLowerCase() != 'identity') {
    throw const FormatException('Unsupported media encoding');
  }
}

final _validEtag = RegExp(r'^(?:W/)?"[!\x23-\x7e]{0,512}"$');

void _forwardValidators(HttpClientResponse upstream, HttpResponse downstream) {
  final etag = upstream.headers.value(_entityTag);
  if (etag != null && _validEtag.hasMatch(etag))
    downstream.headers.set(_entityTag, etag);
  final lastModified = _date(
    upstream.headers.value(HttpHeaders.lastModifiedHeader),
  );
  if (lastModified != null) {
    downstream.headers.set(
      HttpHeaders.lastModifiedHeader,
      HttpDate.format(lastModified),
    );
  }
}

DateTime? _date(String? value) {
  if (value == null || value.length > 64) return null;
  try {
    return HttpDate.parse(value);
  } on FormatException {
    return null;
  }
}

class _RequestedRange {
  const _RequestedRange(this.value, this.first, this.last);
  final String value;
  final int? first, last;
  static final _syntax = RegExp(
    r'^bytes=(\d{0,19})-(\d{0,19})$',
    caseSensitive: false,
  );

  static _RequestedRange? parse(List<String>? values) {
    if (values == null || values.length != 1) return null;
    final match = _syntax.firstMatch(values.single.trim());
    if (match == null)
      return null; // Multi-range is intentionally not supported.
    final a = match[1]!, b = match[2]!;
    final first = int.tryParse(a), last = int.tryParse(b);
    if ((first == null && last == null) ||
        (first == null && a.isNotEmpty) ||
        (last == null && b.isNotEmpty) ||
        (first != null && last != null && first > last))
      return null;
    return _RequestedRange(values.single, first, last);
  }
}

final _contentRangeSyntax = RegExp(
  r'^bytes (\d{1,19})-(\d{1,19})/(\d{1,19}|\*)$',
);
final _unsatisfiedRangeSyntax = RegExp(r'^bytes \*/(\d{1,19})$');

String? _verifiedContentRange(
  HttpClientResponse response,
  _RequestedRange? requested,
) {
  final status = response.statusCode;
  if (status != 206 && status != 416) return null;
  final raw = response.headers.value(HttpHeaders.contentRangeHeader);
  if (raw == null || requested == null)
    throw const FormatException('Unexpected range response');
  if (status == 416) {
    final total = int.tryParse(
      _unsatisfiedRangeSyntax.firstMatch(raw)?[1] ?? '',
    );
    if (total == null) throw const FormatException('Invalid unsatisfied range');
    return raw;
  }
  final match = _contentRangeSyntax.firstMatch(raw);
  final start = int.tryParse(match?[1] ?? '');
  final end = int.tryParse(match?[2] ?? '');
  final total = int.tryParse(match?[3] ?? '');
  if (start == null ||
      end == null ||
      end < start ||
      end - start == 0x7fffffffffffffff ||
      (total == null && match?[3] != '*') ||
      (total != null && end >= total) ||
      (response.contentLength >= 0 &&
          response.contentLength - 1 != end - start)) {
    throw const FormatException('Invalid partial media response');
  }
  final first = requested.first, last = requested.last;
  if (first != null
      ? start != first || (last != null && end > last)
      : total == null || end != total - 1 || start != max(0, total - last!)) {
    throw const FormatException('Unexpected partial media coverage');
  }
  return raw;
}

int _rangeLength(String contentRange) {
  final match = _contentRangeSyntax.firstMatch(contentRange)!;
  return int.parse(match[2]!) - int.parse(match[1]!) + 1;
}

Future<void> _serveTransformed(
  ResourceService service,
  HttpRequest request,
  _Resource resource,
  _Upstream source,
  _Transfer transfer,
) async {
  final kind = resource.kind;
  final mime =
      source.response.headers.contentType?.mimeType.toLowerCase() ?? '';
  if (mime.isNotEmpty &&
      !(switch (kind) {
        _ResourceKind.manifest => _manifestTypes.contains(mime),
        _ResourceKind.subtitle ||
        _ResourceKind.assSubtitle => _subtitleTypes.contains(mime),
        _ResourceKind.key => mime == 'application/octet-stream',
        _ => false,
      })) {
    throw const FormatException('Unexpected transformed media type');
  }
  final limit = switch (kind) {
    _ResourceKind.manifest => service.manifestLimit,
    _ResourceKind.subtitle => service.subtitleLimit,
    _ResourceKind.assSubtitle => service.effectiveAssSubtitleLimit,
    _ => 16,
  };
  if (source.response.contentLength > limit)
    throw const FormatException('Media document too large');
  final data = BytesBuilder(copy: false);
  while (true) {
    transfer.phase = _MediaPhase.read;
    if (!await source.bytes.moveNext()) break;
    transfer.check();
    transfer.phase = _MediaPhase.validate;
    final chunk = source.bytes.current;
    if (chunk.length > limit - data.length)
      throw const FormatException('Media document too large');
    data.add(chunk);
  }
  transfer.check();
  transfer.phase = _MediaPhase.validate;
  final bytes = data.takeBytes();
  final String outputType;
  final List<int> output;
  if (kind == _ResourceKind.key) {
    if (bytes.length != 16 || _looksActive(bytes))
      throw const FormatException('Invalid HLS key');
    output = bytes;
    outputType = 'application/octet-stream';
  } else {
    final decoded = utf8.decode(bytes).replaceFirst('\ufeff', '');
    if (decoded.contains('\u0000'))
      throw const FormatException('Invalid media document');
    if (kind == _ResourceKind.manifest) {
      output = utf8.encode(
        _rewriteHls(service, resource, source.target, decoded),
      );
      outputType = 'application/vnd.apple.mpegurl';
    } else if (kind == _ResourceKind.assSubtitle) {
      output = utf8.encode(_validateAss(decoded));
      outputType = 'text/x-ssa; charset=utf-8';
    } else {
      output = utf8.encode(_asVtt(decoded));
      outputType = 'text/vtt; charset=utf-8';
    }
  }
  final response = request.response;
  final etag = '"${sha256.convert(output)}"';
  response.headers.set(_entityTag, etag);
  // Do not forward upstream validators for a changed representation. In
  // particular HLS references are local capabilities, not upstream bytes.
  final conditions = request.headers[HttpHeaders.ifNoneMatchHeader];
  if (conditions != null &&
      conditions.any(
        (line) => line.split(',').any((value) {
          final tag = value.trim();
          return tag == '*' || tag.replaceFirst(RegExp(r'^W/'), '') == etag;
        }),
      )) {
    response.statusCode = HttpStatus.notModified;
    return;
  }
  response.headers.contentType = ContentType.parse(outputType);
  response.contentLength = output.length;
  if (request.method == 'GET') {
    transfer.phase = _MediaPhase.write;
    response.add(output);
  }
}

String _asVtt(String text) {
  final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  if (RegExp(r'^WEBVTT(?:[ \t][^\n]*)?(?:\n|$)').hasMatch(normalized) &&
      !normalized.startsWith('WEBVTT -->')) {
    return normalized;
  }
  final blocks = normalized.trim().split(RegExp(r'\n[ \t]*\n'));
  final out = StringBuffer('WEBVTT\n\n');
  final time = RegExp(
    r'^(\d{2,}:[0-5]\d:[0-5]\d),(\d{3})[ \t]+-->[ \t]+(\d{2,}:[0-5]\d:[0-5]\d),(\d{3})(?:[ \t].*)?$',
  );
  for (final block in blocks) {
    final lines = block.split('\n');
    if (lines.isNotEmpty && RegExp(r'^\d+$').hasMatch(lines.first.trim()))
      lines.removeAt(0);
    final match = lines.isEmpty
        ? null
        : time.firstMatch(lines.removeAt(0).trim());
    if (match == null || lines.isEmpty)
      throw const FormatException('Invalid subtitle');
    out.writeln('${match[1]}.${match[2]} --> ${match[3]}.${match[4]}');
    out.writeln(lines.join('\n'));
    out.writeln();
  }
  return out.toString();
}

final _assSectionHeader = RegExp(
  r'^\s*\[(?:script info|v4\+ styles|v4 styles|events)\]\s*$',
  caseSensitive: false,
  multiLine: true,
);

String _validateAss(String text) {
  final trimmed = text.trimLeft();
  if (trimmed.isEmpty) {
    throw const FormatException('Empty ASS subtitle');
  }
  final lowerHead = trimmed
      .substring(0, min(trimmed.length, 256))
      .toLowerCase();
  if (lowerHead.startsWith('<') ||
      lowerHead.startsWith('#extm3u') ||
      lowerHead.startsWith('javascript:') ||
      lowerHead.startsWith('{"') ||
      lowerHead.startsWith('[{') ||
      lowerHead.startsWith('%pdf-')) {
    throw const FormatException('Invalid ASS subtitle');
  }
  if (!_assSectionHeader.hasMatch(text)) {
    throw const FormatException('Missing ASS/SSA section header');
  }
  return text;
}

bool _looksActive(List<int> bytes) {
  final text = utf8
      .decode(bytes.take(256).toList(), allowMalformed: true)
      .replaceFirst('\ufeff', '')
      .trimLeft()
      .toLowerCase();
  return text.startsWith('<') ||
      text.startsWith('#extm3u') ||
      text.startsWith('javascript:') ||
      text.startsWith('{"') ||
      text.startsWith('[{') ||
      text.startsWith('%pdf-');
}

String _safeBinaryType(
  _ResourceKind kind,
  String path,
  String declared,
  List<int> bytes, {
  required bool startsAtZero,
}) {
  final generic = declared.isEmpty || declared == 'application/octet-stream';
  if (kind == _ResourceKind.image ||
      (kind == _ResourceKind.segment && _imageTypes.contains(declared))) {
    if (!generic && !_imageTypes.contains(declared))
      throw const FormatException('Unsupported image type');
    final inferred = startsAtZero && bytes.isNotEmpty
        ? _imageSignature(bytes)
        : null;
    if (startsAtZero && bytes.isNotEmpty && inferred == null)
      throw const FormatException('Invalid image data');
    return inferred ?? (generic ? 'application/octet-stream' : declared);
  }
  if (kind == _ResourceKind.segment &&
      (declared == 'text/vtt' || (generic && path.endsWith('.vtt')))) {
    if (startsAtZero &&
        bytes.isNotEmpty &&
        !utf8
            .decode(bytes, allowMalformed: true)
            .replaceFirst('\ufeff', '')
            .startsWith('WEBVTT'))
      throw const FormatException('Invalid VTT segment');
    return 'text/vtt; charset=utf-8';
  }
  if (!generic && !_audioVideoTypes.contains(declared))
    throw const FormatException('Unsupported media type');
  if (!generic) return declared;
  final dot = path.lastIndexOf('.');
  final suffix = dot < 0 ? '' : path.substring(dot + 1);
  final inferred = switch (suffix) {
    'mp4' || 'm4v' || 'm4s' || 'cmfv' => 'video/mp4',
    'm4a' || 'cmfa' => 'audio/mp4',
    'ts' || 'm2ts' => 'video/mp2t',
    'mkv' => 'video/x-matroska',
    'webm' => 'video/webm',
    'avi' => 'video/x-msvideo',
    'mov' => 'video/quicktime',
    'aac' => 'audio/aac',
    'mp3' => 'audio/mpeg',
    _ => null,
  };
  if (inferred != null) return inferred;
  if (startsAtZero && _has(bytes, 4, const [102, 116, 121, 112]))
    return 'video/mp4';
  return 'application/octet-stream';
}

String? _imageSignature(List<int> b) {
  if (_has(b, 0, const [255, 216, 255])) return 'image/jpeg';
  if (_has(b, 0, const [137, 80, 78, 71, 13, 10, 26, 10])) return 'image/png';
  if (_has(b, 0, 'GIF87a'.codeUnits) || _has(b, 0, 'GIF89a'.codeUnits))
    return 'image/gif';
  if (_has(b, 0, 'RIFF'.codeUnits) && _has(b, 8, 'WEBP'.codeUnits))
    return 'image/webp';
  if (_has(b, 4, 'ftypavif'.codeUnits) || _has(b, 4, 'ftypavis'.codeUnits))
    return 'image/avif';
  if (_has(b, 0, 'BM'.codeUnits)) return 'image/bmp';
  if (_has(b, 0, const [73, 73, 42, 0]) || _has(b, 0, const [77, 77, 0, 42]))
    return 'image/tiff';
  if (_has(b, 0, const [0, 0, 1, 0])) return 'image/x-icon';
  return null;
}

bool _has(List<int> bytes, int at, List<int> signature) {
  if (bytes.length < at + signature.length) return false;
  for (var i = 0; i < signature.length; i++) {
    if (bytes[at + i] != signature[i]) return false;
  }
  return true;
}
