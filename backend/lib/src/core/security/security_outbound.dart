part of 'security.dart';

const _outboundError = SecurityException(
  HttpStatus.badGateway,
  'Upstream destination not permitted.',
  code: 'forbidden',
);
const _connectionError = SecurityException(
  HttpStatus.badGateway,
  'Could not connect to the upstream server.',
  code: 'network',
);
const _certificateError = SecurityException(
  HttpStatus.badGateway,
  'Upstream TLS certificate verification failed.',
  code: 'certificate',
);

/// Exact configured outbound origins, with validated DNS answers and IP-pinned
/// connections. Private LAN unicast origins may be explicitly configured.
/// Production never enables loopback; the flag and resolver are test-only.
final class OutboundPolicy {
  OutboundPolicy({
    required Iterable<Uri> allowedOrigins,
    bool allowWebAuthorization = false,
    bool allowLoopbackForTesting = false,
    Uri? httpProxy,
    Future<List<InternetAddress>> Function(String host)? lookupForTesting,
  }) : _allowed = Set.unmodifiable(
         allowedOrigins.map((uri) => _webOrigin(uri, originOnly: true)),
       ),
       _allowWebAuthorization = allowWebAuthorization,
       _allowLoopback = allowLoopbackForTesting,
       _httpProxy = httpProxy,
       _lookup = lookupForTesting ?? InternetAddress.lookup;

  static const _dnsTimeout = Duration(seconds: 5);
  static const _connectTimeout = Duration(seconds: 10);
  static final _hexPin = RegExp(
    r'^(?:[a-fA-F0-9]{64}|(?:[a-fA-F0-9]{2}:){31}[a-fA-F0-9]{2})$',
  );
  static final _redirectWhitespace = RegExp(r'[\x00-\x20\x7f\\]');
  static const _blockedNames = {
    'localhost',
    'localhost.localdomain',
    'metadata',
    'metadata.google.internal',
    'metadata.goog',
    'instance-data',
    'instance-data.ec2.internal',
  };

  final Set<Uri> _allowed;
  final _webAuthorized = <Uri>{};
  final bool _allowWebAuthorization;
  final bool _allowLoopback;
  final Uri? _httpProxy;
  final Future<List<InternetAddress>> Function(String) _lookup;

  bool get webAuthorizationEnabled =>
      _allowWebAuthorization && _allowed.isEmpty;

  bool _contains(Uri origin) =>
      _allowed.contains(origin) ||
      (webAuthorizationEnabled && _webAuthorized.contains(origin));

  /// Returns the canonical origin that needs operator consent. Does not grant
  /// access, resolve DNS, or make a connection.
  Uri? originRequiringAuthorization(Uri target) {
    final actual = _validatedOrigin(target);
    if (_contains(actual)) return null;
    if (!webAuthorizationEnabled) throw _outboundError;
    return actual;
  }

  /// Check the destination after consent but before persisting the grant.
  /// This performs DNS resolution only; requests still check and pin each dial.
  Future<void> validateWebAuthorization(Uri origin) async {
    if (!webAuthorizationEnabled) throw _outboundError;
    await _resolveValidated(_validatedOrigin(origin, originOnly: true));
  }

  /// Only used for origins already committed to durable storage.
  void activateWebAuthorization(Uri origin) {
    if (!webAuthorizationEnabled) throw _outboundError;
    _webAuthorized.add(_validatedOrigin(origin, originOnly: true));
  }

  Uri _validatedOrigin(Uri target, {bool originOnly = false}) {
    try {
      final actual = _webOrigin(target, originOnly: originOnly);
      final literal = InternetAddress.tryParse(actual.host);
      if ((literal != null && !_allowedAddress(literal)) ||
          (_blockedNames.contains(actual.host) &&
              !(_allowLoopback && actual.host == 'localhost')) ||
          (actual.host.endsWith('.localhost') && !_allowLoopback)) {
        throw _outboundError;
      }
      return actual;
    } on SecurityException {
      throw _outboundError;
    }
  }

  Uri requireAllowed(Uri target, {Uri? origin}) {
    final actual = _validatedOrigin(target);
    if (!_contains(actual) ||
        (origin != null && actual != _validatedOrigin(origin))) {
      throw _outboundError;
    }
    return target;
  }

  Uri redirectTarget(Uri from, String location, {required Uri origin}) {
    requireAllowed(from, origin: origin);
    if (location.isEmpty || _redirectWhitespace.hasMatch(location)) {
      throw _outboundError;
    }
    try {
      return requireAllowed(from.resolve(location), origin: origin);
    } on FormatException {
      throw _outboundError;
    }
  }

  /// Resolves anew for each connection, rejects mixed safe/unsafe DNS replies,
  /// and returns the exact IP to dial (never re-resolve the hostname to connect).
  Future<InternetAddress> resolveAddress(Uri target, {Uri? origin}) async =>
      (await _resolve(target, origin: origin)).first;

  Future<List<InternetAddress>> _resolve(Uri target, {Uri? origin}) {
    requireAllowed(target, origin: origin);
    return _resolveValidated(target);
  }

  Future<List<InternetAddress>> _resolveValidated(Uri target) async {
    final literal = InternetAddress.tryParse(target.host);
    if (literal != null) return [literal];
    try {
      final addresses = await _lookup(target.host).timeout(_dnsTimeout);
      if (addresses.isEmpty ||
          addresses.length > 32 ||
          addresses.any((ip) => !_allowedAddress(ip, allowFakeIp: true))) {
        throw _outboundError;
      }
      return addresses.toList(growable: false);
    } catch (_) {
      throw _outboundError;
    }
  }

  bool _allowedAddress(InternetAddress address, {bool allowFakeIp = false}) {
    if (address.isLoopback) return _allowLoopback;
    final ip = address.rawAddress;
    if (address.type == InternetAddressType.IPv4) {
      final [a, b, c, d] = ip;
      return a != 0 &&
          a != 127 &&
          a < 224 &&
          !(a == 169 && b == 254) && // Link-local, including cloud metadata.
          !(a == 100 &&
              b >= 64 &&
              b <= 127) && // Shared space / cloud metadata.
          !(a == 168 && b == 63 && c == 129 && d == 16) && // Azure host agent.
          !(a == 192 && b == 0 && (c == 0 || c == 2)) &&
          !(a == 192 && b == 88 && c == 99) &&
          // Allow RFC 2544 (198.18.0.0/15) for DNS-resolved domains so TUN
          // fake-ip proxies (Clash/Mihomo/sing-box) work, while still rejecting
          // literal 198.18/15 URLs and TEST-NET-2 (198.51.100.0/24).
          !(a == 198 &&
              ((!allowFakeIp && (b == 18 || b == 19)) ||
                  (b == 51 && c == 100))) &&
          !(a == 203 && b == 0 && c == 113);
    }
    if (address.type != InternetAddressType.IPv6 ||
        address.address.contains('%')) {
      return false;
    }
    // Exclude link-local, all IPv4-mapped/compatible IPv6, transition and NAT64
    // prefixes, unspecified, multicast, etc. Allow ordinary global and ULA.
    if ((ip[0] & 0xfe) == 0xfc) {
      // IPv6 metadata endpoints for AWS (fd00:ec2::254) and Google Cloud.
      return !_hasPrefix(ip, [0xfd, 0, 0x0e, 0xc2]) &&
          !_hasPrefix(ip, [0xfd, 0x20, 0, 0xce]);
    }
    return (ip[0] & 0xe0) == 0x20 &&
        !_hasPrefix(ip, [0x20, 0x02]) && // 6to4.
        !(ip[0] == 0x20 &&
            ip[1] == 0x01 &&
            ip[2] < 2) && // IETF assignments including Teredo.
        !_hasPrefix(ip, [0x20, 0x01, 0x0d, 0xb8]) &&
        !(ip[0] == 0x3f && ip[1] == 0xff && (ip[2] & 0xf0) == 0);
  }

  /// Creates a direct, per-origin client. Automatic redirects are disabled;
  /// callers can validate and count manual hops with [redirectTarget].
  HttpClient createClient({required Uri origin, String? certificateSha256}) {
    requireAllowed(origin);
    final exact = _webOrigin(origin);
    final fingerprint = certificateSha256?.trim() ?? '';
    if (fingerprint.isNotEmpty &&
        (exact.scheme != 'https' || !_hexPin.hasMatch(fingerprint))) {
      throw const SecurityException(
        HttpStatus.badRequest,
        'Invalid upstream certificate fingerprint.',
        code: 'certificate',
      );
    }
    final pin = fingerprint.replaceAll(':', '').toLowerCase();
    final context = pin.isEmpty
        ? null
        : SecurityContext(withTrustedRoots: false);
    bool matches(X509Certificate? certificate) =>
        certificate != null &&
        crypto.sha256.convert(certificate.der).toString() == pin;

    final proxy = _httpProxy;
    if (proxy != null && pin.isEmpty) {
      final host = proxy.host.contains(':') && !proxy.host.startsWith('[')
          ? '[${proxy.host}]'
          : proxy.host;
      final client = HttpClient()
        ..connectionTimeout = _connectTimeout
        ..findProxy = (target) {
          requireAllowed(target, origin: exact);
          return 'PROXY $host:${proxy.port}';
        };
      if (proxy.userInfo.isNotEmpty) {
        final sep = proxy.userInfo.indexOf(':');
        final user = sep < 0
            ? Uri.decodeComponent(proxy.userInfo)
            : Uri.decodeComponent(proxy.userInfo.substring(0, sep));
        final pass = sep < 0
            ? ''
            : Uri.decodeComponent(proxy.userInfo.substring(sep + 1));
        client.addProxyCredentials(
          proxy.host,
          proxy.port,
          '',
          HttpClientBasicCredentials(user, pass),
        );
      }
      return client;
    }

    final client = HttpClient()
      ..connectionTimeout = _connectTimeout
      ..findProxy = (target) {
        requireAllowed(target, origin: exact);
        return 'DIRECT';
      }
      ..connectionFactory = (target, proxyHost, proxyPort) async {
        if (proxyHost != null || proxyPort != null) throw _outboundError;
        final addresses = await _resolve(target, origin: exact);
        return _connect(
          target,
          addresses,
          context,
          pin.isEmpty ? null : matches,
        );
      };
    return _GuardedHttpClient(client, this, exact);
  }

  ConnectionTask<Socket> _connect(
    Uri target,
    List<InternetAddress> addresses,
    SecurityContext? context,
    bool Function(X509Certificate?)? matches,
  ) {
    ConnectionTask<Socket>? current;
    Socket? connected;
    var cancelled = false;
    Future<Socket> connect() async {
      for (final address in addresses) {
        if (cancelled) break;
        try {
          // InternetAddress bypasses native DNS; verify the actual peer before
          // handing off the socket or sending application data.
          final task = current = await Socket.startConnect(
            address,
            target.port,
          );
          if (cancelled) task.cancel();
          final socket = connected = await task.socket;
          if (cancelled ||
              !_fixedTimeEqual(
                socket.remoteAddress.rawAddress,
                address.rawAddress,
              )) {
            throw _outboundError;
          }
          if (target.scheme != 'https') return socket;
          final secure = await SecureSocket.secure(
            socket,
            host: target.host,
            context: context,
            onBadCertificate: matches,
          );
          connected = secure;
          // Exact leaf verification before passing even a normally-trusted
          // connection to HttpClient. Pin mode explicitly replaces CA trust.
          if (cancelled) throw _connectionError;
          if (matches != null && !matches(secure.peerCertificate)) {
            throw _certificateError;
          }
          return secure;
        } on HandshakeException {
          connected?.destroy();
          throw _certificateError;
        } on SecurityException {
          connected?.destroy();
          rethrow;
        } catch (_) {
          connected?.destroy();
          connected = null;
        }
      }
      throw _connectionError;
    }

    return ConnectionTask.fromSocket(connect(), () {
      cancelled = true;
      current?.cancel();
      connected?.destroy();
    });
  }
}

bool _hasPrefix(Uint8List bytes, List<int> prefix) {
  for (var i = 0; i < prefix.length; i++) {
    if (bytes[i] != prefix[i]) return false;
  }
  return true;
}

/// Dart IO clients default to automatic redirects. Centralize that override,
/// defend every entry point, and disallow replacing the transport safeguards.
final class _GuardedHttpClient implements HttpClient {
  _GuardedHttpClient(this._inner, this._policy, this._origin);

  final HttpClient _inner;
  final OutboundPolicy _policy;
  final Uri _origin;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    _policy.requireAllowed(url, origin: _origin);
    if (method.toUpperCase() == 'CONNECT') throw _outboundError;
    try {
      return _NoRedirectRequest(await _inner.openUrl(method, url));
    } on SecurityException {
      rethrow;
    } catch (_) {
      throw _connectionError;
    }
  }

  @override
  Future<HttpClientRequest> open(
    String method,
    String host,
    int port,
    String path,
  ) async {
    if (!path.startsWith('/') || path.startsWith('//')) throw _outboundError;
    final base = _policy.requireAllowed(
      Uri(scheme: 'http', host: host, port: port),
      origin: _origin,
    );
    return openUrl(method, _policy.redirectTarget(base, path, origin: _origin));
  }

  @override
  Future<HttpClientRequest> getUrl(Uri url) => openUrl('GET', url);
  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);
  @override
  Future<HttpClientRequest> putUrl(Uri url) => openUrl('PUT', url);
  @override
  Future<HttpClientRequest> deleteUrl(Uri url) => openUrl('DELETE', url);
  @override
  Future<HttpClientRequest> patchUrl(Uri url) => openUrl('PATCH', url);
  @override
  Future<HttpClientRequest> headUrl(Uri url) => openUrl('HEAD', url);

  @override
  Future<HttpClientRequest> get(String host, int port, String path) =>
      open('GET', host, port, path);
  @override
  Future<HttpClientRequest> post(String host, int port, String path) =>
      open('POST', host, port, path);
  @override
  Future<HttpClientRequest> put(String host, int port, String path) =>
      open('PUT', host, port, path);
  @override
  Future<HttpClientRequest> delete(String host, int port, String path) =>
      open('DELETE', host, port, path);
  @override
  Future<HttpClientRequest> patch(String host, int port, String path) =>
      open('PATCH', host, port, path);
  @override
  Future<HttpClientRequest> head(String host, int port, String path) =>
      open('HEAD', host, port, path);

  @override
  void close({bool force = false}) => _inner.close(force: force);
  @override
  bool get autoUncompress => _inner.autoUncompress;
  @override
  set autoUncompress(bool value) => _inner.autoUncompress = value;
  @override
  Duration? get connectionTimeout => _inner.connectionTimeout;
  @override
  set connectionTimeout(Duration? value) => _inner.connectionTimeout =
      value != null &&
          value > Duration.zero &&
          value < OutboundPolicy._connectTimeout
      ? value
      : OutboundPolicy._connectTimeout;
  @override
  Duration get idleTimeout => _inner.idleTimeout;
  @override
  set idleTimeout(Duration value) => _inner.idleTimeout = value;
  @override
  int? get maxConnectionsPerHost => _inner.maxConnectionsPerHost;
  @override
  set maxConnectionsPerHost(int? value) => _inner.maxConnectionsPerHost = value;
  @override
  String? get userAgent => _inner.userAgent;
  @override
  set userAgent(String? value) => _inner.userAgent = value;

  @override
  void set authenticate(Future<bool> Function(Uri, String, String?)? f) =>
      _inner.authenticate = f;
  @override
  void addCredentials(
    Uri url,
    String realm,
    HttpClientCredentials credentials,
  ) => _inner.addCredentials(
    _policy.requireAllowed(url, origin: _origin),
    realm,
    credentials,
  );
  @override
  void set authenticateProxy(
    Future<bool> Function(String, int, String, String?)? f,
  ) => throw _outboundError;
  @override
  void addProxyCredentials(
    String host,
    int port,
    String realm,
    HttpClientCredentials credentials,
  ) => throw _outboundError;
  @override
  void set findProxy(String Function(Uri)? f) => throw _outboundError;
  @override
  void set connectionFactory(
    Future<ConnectionTask<Socket>> Function(Uri, String?, int?)? f,
  ) => throw _outboundError;
  @override
  void set badCertificateCallback(
    bool Function(X509Certificate, String, int)? f,
  ) => throw _outboundError;
  @override
  void set keyLog(void Function(String)? callback) => throw _outboundError;
}

// Adapters such as Dio set these properties on every request. Never allow
// them to silently restore automatic redirects, even within the same origin.
final class _NoRedirectRequest implements HttpClientRequest {
  _NoRedirectRequest(this._inner) {
    _inner.followRedirects = false;
    _inner.maxRedirects = 0;
  }

  final HttpClientRequest _inner;

  @override
  bool get followRedirects => false;
  @override
  set followRedirects(bool value) {}
  @override
  int get maxRedirects => 0;
  @override
  set maxRedirects(int value) {}
  @override
  bool get persistentConnection => _inner.persistentConnection;
  @override
  set persistentConnection(bool value) => _inner.persistentConnection = value;
  @override
  bool get bufferOutput => _inner.bufferOutput;
  @override
  set bufferOutput(bool value) => _inner.bufferOutput = value;
  @override
  int get contentLength => _inner.contentLength;
  @override
  set contentLength(int value) => _inner.contentLength = value;
  @override
  Encoding get encoding => _inner.encoding;
  @override
  set encoding(Encoding value) => _inner.encoding = value;
  @override
  String get method => _inner.method;
  @override
  Uri get uri => _inner.uri;
  @override
  HttpHeaders get headers => _inner.headers;
  @override
  List<Cookie> get cookies => _inner.cookies;
  @override
  HttpConnectionInfo? get connectionInfo => _inner.connectionInfo;
  @override
  Future<HttpClientResponse> get done => _inner.done;
  @override
  Future<HttpClientResponse> close() => _inner.close();
  @override
  void abort([Object? exception, StackTrace? stackTrace]) =>
      _inner.abort(exception, stackTrace);
  @override
  void add(List<int> data) => _inner.add(data);
  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      _inner.addError(error, stackTrace);
  @override
  Future<void> addStream(Stream<List<int>> stream) async =>
      _inner.addStream(stream);
  @override
  Future<void> flush() async => _inner.flush();
  @override
  void write(Object? object) => _inner.write(object);
  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) =>
      _inner.writeAll(objects, separator);
  @override
  void writeln([Object? object = '']) => _inner.writeln(object);
  @override
  void writeCharCode(int charCode) => _inner.writeCharCode(charCode);
}
