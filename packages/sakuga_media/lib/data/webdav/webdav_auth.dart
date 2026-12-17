import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// Local-only metadata headers attached to WebDAV artwork resources so native
/// [ArtworkFileService] can authenticate (Basic or Digest) and isolate cache
/// entries without leaking credentials to third-party redirects.
const webDavArtworkProfileHeader = 'x-sakuga-webdav-profile';
const webDavArtworkOriginHeader = 'x-sakuga-webdav-origin';
const webDavArtworkUsernameHeader = 'x-sakuga-webdav-username';
const webDavArtworkPasswordHeader = 'x-sakuga-webdav-password';

enum WebDavAuthScheme { unknown, none, basic, digest }

bool webDavSameOrigin(Uri a, Uri b) =>
    a.scheme.toLowerCase() == b.scheme.toLowerCase() &&
    a.host.toLowerCase() == b.host.toLowerCase() &&
    a.port == b.port;

class WebDavDigestChallenge {
  const WebDavDigestChallenge({
    required this.realm,
    required this.nonce,
    this.qop,
    this.opaque,
    this.algorithm,
    this.stale = false,
  });

  final String realm;
  final String nonce;
  final String? qop;
  final String? opaque;
  final String? algorithm;
  final bool stale;

  bool get supportsQopAuth {
    final value = qop;
    if (value == null || value.isEmpty) return false;
    return value
        .split(',')
        .map((part) => part.trim().toLowerCase())
        .contains('auth');
  }

  static WebDavDigestChallenge? parse(String header) {
    final match = RegExp(
      r'(?:^|,\s*)Digest\s+(.+)$',
      caseSensitive: false,
    ).firstMatch(header.trim());
    if (match == null) return null;
    final body = match.group(1)!;
    final params = <String, String>{};
    final pattern = RegExp(
      r'''([a-zA-Z0-9_-]+)\s*=\s*(?:"((?:\\.|[^"\\])*)"|([^,\s]+))''',
    );
    for (final m in pattern.allMatches(body)) {
      final key = m.group(1)!.toLowerCase();
      final quoted = m.group(2);
      final raw = m.group(3);
      final value = quoted != null
          ? quoted.replaceAllMapped(RegExp(r'\\(.)'), (e) => e.group(1)!)
          : (raw ?? '');
      params[key] = value;
    }
    final realm = params['realm'];
    final nonce = params['nonce'];
    if (realm == null || nonce == null || nonce.isEmpty) return null;
    return WebDavDigestChallenge(
      realm: realm,
      nonce: nonce,
      qop: params['qop'],
      opaque: params['opaque'],
      algorithm: params['algorithm'],
      stale: params['stale']?.toLowerCase() == 'true',
    );
  }
}

/// Manages HTTP Anonymous, Basic, and Digest (RFC 7616 / RFC 2617)
/// authentication for a WebDAV server.
class WebDavAuthManager {
  WebDavAuthManager({
    required this.username,
    required this.password,
    Random? random,
  }) : _random = random ?? Random.secure();

  final String username;
  final String password;
  final Random _random;

  WebDavAuthScheme _scheme = WebDavAuthScheme.unknown;
  WebDavDigestChallenge? _digest;
  int _nc = 0;

  bool get hasCredentials => username.isNotEmpty || password.isNotEmpty;
  WebDavAuthScheme get scheme => _scheme;

  void markAnonymousSucceeded() {
    if (_scheme == WebDavAuthScheme.unknown) {
      _scheme = WebDavAuthScheme.none;
    }
  }

  /// Returns the `Authorization` header value for an outgoing request, or
  /// `null` if no header should be sent yet (anonymous or awaiting 401 probe).
  String? authorizationHeader(String method, Uri uri) {
    if (!hasCredentials) return null;
    switch (_scheme) {
      case WebDavAuthScheme.unknown:
      case WebDavAuthScheme.none:
        return null;
      case WebDavAuthScheme.basic:
        return _basicHeader();
      case WebDavAuthScheme.digest:
        final challenge = _digest;
        if (challenge == null) return null;
        return _digestHeader(method, uri, challenge);
    }
  }

  /// Processes a `401 Unauthorized` response's `WWW-Authenticate` headers.
  ///
  /// Returns the new `Authorization` header to retry the request with, or
  /// `null` if credentials are absent or have already been rejected.
  String? handleUnauthorized(
    String method,
    Uri uri,
    List<String> wwwAuthenticateHeaders, {
    required bool alreadyRetried,
  }) {
    if (!hasCredentials) return null;
    WebDavDigestChallenge? digestChallenge;
    var hasBasic = false;
    for (final raw in wwwAuthenticateHeaders) {
      final parsed = WebDavDigestChallenge.parse(raw);
      if (parsed != null) {
        digestChallenge ??= parsed;
      }
      if (RegExp(r'(?:^|,\s*)Basic\b', caseSensitive: false).hasMatch(raw)) {
        hasBasic = true;
      }
    }

    if (digestChallenge != null) {
      final previous = _digest;
      if (alreadyRetried && !digestChallenge.stale) return null;
      if (previous != null &&
          previous.nonce == digestChallenge.nonce &&
          !digestChallenge.stale) {
        return null;
      }
      _scheme = WebDavAuthScheme.digest;
      _digest = digestChallenge;
      _nc = 0;
      return _digestHeader(method, uri, digestChallenge);
    }

    if (alreadyRetried) return null;
    if (hasBasic || _scheme == WebDavAuthScheme.unknown) {
      if (_scheme == WebDavAuthScheme.basic) return null;
      _scheme = WebDavAuthScheme.basic;
      return _basicHeader();
    }
    return null;
  }

  String _basicHeader() =>
      'Basic ${base64Encode(utf8.encode('$username:$password'))}';

  String _digestHeader(
    String method,
    Uri uri,
    WebDavDigestChallenge challenge,
  ) {
    final requestUri = _requestUri(uri);
    final rawAlgo = (challenge.algorithm ?? 'MD5').trim();
    final algoUpper = rawAlgo.toUpperCase();
    final isSha256 = algoUpper.startsWith('SHA-256');
    final isSess = algoUpper.endsWith('-SESS');
    String hash(String input) => (isSha256 ? sha256 : md5)
        .convert(utf8.encode(input))
        .toString();

    final cnonce = _generateCnonce();
    var ha1 = hash('$username:${challenge.realm}:$password');
    if (isSess) {
      ha1 = hash('$ha1:${challenge.nonce}:$cnonce');
    }
    final ha2 = hash('${method.toUpperCase()}:$requestUri');

    final parts = <String>[
      'username="${_escape(username)}"',
      'realm="${_escape(challenge.realm)}"',
      'nonce="${_escape(challenge.nonce)}"',
      'uri="${_escape(requestUri)}"',
    ];

    final String response;
    if (challenge.supportsQopAuth) {
      final ncHex = (++_nc).toRadixString(16).padLeft(8, '0');
      response = hash('$ha1:${challenge.nonce}:$ncHex:$cnonce:auth:$ha2');
      parts.addAll([
        'qop=auth',
        'nc=$ncHex',
        'cnonce="$cnonce"',
        'response="$response"',
      ]);
    } else {
      response = hash('$ha1:${challenge.nonce}:$ha2');
      parts.add('response="$response"');
    }

    if (challenge.algorithm != null && challenge.algorithm!.isNotEmpty) {
      parts.add('algorithm=$rawAlgo');
    }
    if (challenge.opaque != null && challenge.opaque!.isNotEmpty) {
      parts.add('opaque="${_escape(challenge.opaque!)}"');
    }
    return 'Digest ${parts.join(', ')}';
  }

  String _generateCnonce() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  static String _requestUri(Uri uri) {
    final path = uri.path.isEmpty ? '/' : uri.path;
    return uri.hasQuery ? '$path?${uri.query}' : path;
  }

  static String _escape(String value) =>
      value.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
}
