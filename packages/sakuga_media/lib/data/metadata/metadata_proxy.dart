/// Pure-Dart (Web-safe) HTTP/HTTPS proxy URL parser and validator for metadata
/// scraping requests (TMDB / Bangumi).
class ParsedHttpProxy {
  const ParsedHttpProxy({
    required this.uri,
    required this.host,
    required this.port,
    required this.normalizedUrl,
    this.username,
    this.password,
  });

  final Uri uri;
  final String host;
  final int port;
  final String normalizedUrl;
  final String? username;
  final String? password;

  bool get hasCredentials =>
      (username != null && username!.isNotEmpty) ||
      (password != null && password!.isNotEmpty);

  /// `HttpClient.findProxy` directive, e.g. `PROXY 127.0.0.1:7890` or
  /// `PROXY [::1]:7890`.
  String get findProxyDirective {
    final formattedHost = host.contains(':') && !host.startsWith('[')
        ? '[$host]'
        : host;
    return 'PROXY $formattedHost:$port';
  }
}

/// Parses an optional HTTP/HTTPS proxy URL such as `http://127.0.0.1:7890` or
/// `http://user:pass@192.168.1.2:7890` (bare `host:port` defaults to `http://`).
///
/// Returns `null` when [raw] is empty/whitespace.
/// Throws [FormatException] for unsupported schemes (e.g. `socks5://`), missing
/// host/port, path/query/fragment, or control characters.
ParsedHttpProxy? parseMetadataProxyUrl(String raw) {
  if (RegExp(r'[\r\n\x00-\x08\x0b\x0c\x0e-\x1f\x7f]').hasMatch(raw)) {
    throw const FormatException('Invalid characters in proxy URL');
  }
  final trimmed = raw.trim();
  if (trimmed.isEmpty) return null;
  if (RegExp(r'[\x00-\x20\x7f]').hasMatch(trimmed)) {
    throw const FormatException('Invalid characters in proxy URL');
  }

  final withScheme = trimmed.contains('://') ? trimmed : 'http://$trimmed';
  final uri = Uri.tryParse(withScheme);
  if (uri == null) {
    throw const FormatException('Invalid proxy URL');
  }
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'http' && scheme != 'https') {
    throw const FormatException('Only http:// and https:// proxies are supported');
  }
  if (uri.host.isEmpty ||
      !uri.hasPort ||
      uri.port < 1 ||
      uri.port > 65535 ||
      (uri.path.isNotEmpty && uri.path != '/') ||
      uri.hasQuery ||
      uri.hasFragment) {
    throw const FormatException('Proxy URL must be http(s)://host:port');
  }

  String? username;
  String? password;
  if (uri.userInfo.isNotEmpty) {
    final sep = uri.userInfo.indexOf(':');
    if (sep < 0) {
      username = Uri.decodeComponent(uri.userInfo);
      password = '';
    } else {
      username = Uri.decodeComponent(uri.userInfo.substring(0, sep));
      password = Uri.decodeComponent(uri.userInfo.substring(sep + 1));
    }
  }

  final normalizedUri = Uri(
    scheme: scheme,
    userInfo: uri.userInfo,
    host: uri.host,
    port: uri.port,
  );
  return ParsedHttpProxy(
    uri: normalizedUri,
    host: uri.host,
    port: uri.port,
    normalizedUrl: normalizedUri.toString(),
    username: username,
    password: password,
  );
}
