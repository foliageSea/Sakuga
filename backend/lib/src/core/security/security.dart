import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:cryptography/cryptography.dart';
import 'package:sqlite3/open.dart' as sqlite_library;
import 'package:sqlite3/sqlite3.dart';

part 'security_outbound.dart';

/// Safe to expose to a caller: these messages never carry URI or secret data.
final class SecurityException implements Exception {
  const SecurityException(this.statusCode, this.message, {this.code});

  final int statusCode;
  final String message;
  final String? code;

  @override
  String toString() => message;
}

const _storageConfigurationError = SecurityException(
  HttpStatus.internalServerError,
  'Could not open encrypted storage; check the database and storage key file.',
);
const _storageError = SecurityException(
  HttpStatus.internalServerError,
  'Encrypted storage operation failed.',
);
const _originError = SecurityException(
  HttpStatus.forbidden,
  'Origin not allowed.',
  code: 'forbidden',
);

final Sqlite3 _nativeSqlite = _loadSqlite();

Sqlite3 _loadSqlite() {
  try {
    return sqlite3;
  } on ArgumentError {
    if (!Platform.isLinux) rethrow;
    // Runtime Linux packages ship the stable soname but often not the
    // unversioned development symlink expected by sqlite3 v2.
    sqlite_library.open.overrideFor(
      sqlite_library.OperatingSystem.linux,
      () => DynamicLibrary.open('libsqlite3.so.0'),
    );
    return sqlite3;
  }
}

final _random = Random.secure();
Uint8List _randomBytes(int length) =>
    Uint8List.fromList(List.generate(length, (_) => _random.nextInt(256)));

bool _fixedTimeEqual(List<int> left, List<int> right) {
  if (left.length != right.length) return false;
  var different = 0;
  for (var i = 0; i < left.length; i++) {
    different |= left[i] ^ right[i];
  }
  return different == 0;
}

Future<String> _readSecretLine(String path, int limit) async {
  final file = File(path);
  // Do not read devices, pipes, or arbitrarily large configuration files.
  if (await FileSystemEntity.type(path) != FileSystemEntityType.file ||
      await file.length() > limit) {
    throw const FormatException('Invalid secret file');
  }
  final bytes = BytesBuilder(copy: false);
  await for (final chunk in file.openRead(0, limit + 1)) {
    bytes.add(chunk);
    if (bytes.length > limit)
      throw const FormatException('Invalid secret file');
  }
  var value = utf8.decode(bytes.takeBytes());
  if (value.endsWith('\n')) {
    value = value.substring(0, value.length - 1);
    if (value.endsWith('\r')) value = value.substring(0, value.length - 1);
  }
  if (value.trim().isEmpty || RegExp(r'[\r\n\x00]').hasMatch(value)) {
    throw const FormatException('Invalid secret file');
  }
  return value;
}

/// Durable, encrypted KV store for server profiles, progress and other values.
///
/// Provision a separate file containing a standard Base64-encoded random
/// 32-byte key. For example: umask 077; openssl rand -base64 32 > storage.key
/// Keep it separate from the site password and SQLite database, and back it up
/// separately: losing it makes the database unreadable. Namespaces and record
/// keys are visible as SQLite metadata; store secrets only in record values.
final class EncryptedStore {
  EncryptedStore._(this._db, this._key);

  static final _cipher = AesGcm.with256bits();
  static const _nonceLength = 12;
  static const _tagLength = 16;
  static const _version = 1;
  static final _keyCheckAad = utf8.encode('sakuga-storage-key-v1');
  static const _keyCheckContent = 'sakuga-storage';

  final Database _db;
  final SecretKeyData _key;
  Future<void> _tail = Future<void>.value();
  Future<void>? _closing;

  static Future<EncryptedStore> open({
    required String databasePath,
    required String keyFile,
  }) async {
    Database? db;
    EncryptedStore? store;
    Uint8List? keyBytes;
    try {
      final encoded = await _readSecretLine(keyFile, 80);
      keyBytes = base64.decode(encoded);
      if (keyBytes.length != 32 || base64.encode(keyBytes) != encoded) {
        throw const FormatException('Invalid storage key');
      }
      db = _nativeSqlite.open(databasePath);
      store = EncryptedStore._(db, SecretKeyData(Uint8List.fromList(keyBytes)));
      await store._initialize();
      return store;
    } catch (_) {
      try {
        db?.dispose();
      } finally {
        store?._key.destroy();
        throw _storageConfigurationError;
      }
    } finally {
      if (keyBytes != null) keyBytes.fillRange(0, keyBytes.length, 0);
    }
  }

  Future<void> _initialize() async {
    _db.execute('PRAGMA busy_timeout = 5000');
    final mode = _db.select('PRAGMA journal_mode = WAL').single.values.single;
    if (mode != 'wal') throw _storageError;
    _db.execute('PRAGMA synchronous = FULL');
    // Generate the candidate ciphertext before locking SQLite. The key check
    // is installed atomically with schema creation on a new database.
    final candidate = await _seal(_keyCheckContent, _keyCheckAad);
    final check = _transaction(() {
      _db.execute('''
        CREATE TABLE IF NOT EXISTS security_kv (
          namespace TEXT NOT NULL,
          key TEXT NOT NULL,
          value BLOB NOT NULL,
          PRIMARY KEY (namespace, key)
        ) WITHOUT ROWID
      ''');
      _db.execute('''
        CREATE TABLE IF NOT EXISTS security_key_check (
          id INTEGER PRIMARY KEY CHECK (id = 1), value BLOB NOT NULL
        )
      ''');
      final checks = _db.select(
        'SELECT value FROM security_key_check WHERE id = 1',
      );
      if (checks.isNotEmpty) return checks.single['value'] as Uint8List;
      if (_db.select('SELECT 1 FROM security_kv LIMIT 1').isNotEmpty) {
        throw _storageError;
      }
      _db.execute('INSERT INTO security_key_check VALUES (1, ?)', [candidate]);
      return candidate;
    });
    if (await _unseal(check, _keyCheckAad) != _keyCheckContent) {
      throw _storageError;
    }
  }

  T _transaction<T>(T Function() action) {
    _db.execute('BEGIN IMMEDIATE');
    try {
      final result = action();
      _db.execute('COMMIT');
      return result;
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
  }

  List<int> _associatedData(String namespace, String key) =>
      utf8.encode(jsonEncode(['sakuga-kv-v1', namespace, key]));

  Future<Uint8List> _seal(String value, List<int> aad) async {
    final box = await _cipher.encrypt(
      utf8.encode(value),
      secretKey: _key,
      nonce: _randomBytes(_nonceLength),
      aad: aad,
    );
    return Uint8List.fromList([_version, ...box.concatenation()]);
  }

  Future<String> _unseal(Uint8List value, List<int> aad) async {
    if (value.length < 1 + _nonceLength + _tagLength ||
        value.first != _version) {
      throw _storageError;
    }
    final box = SecretBox.fromConcatenation(
      Uint8List.sublistView(value, 1),
      nonceLength: _nonceLength,
      macLength: _tagLength,
    );
    final cleartext = await _cipher.decrypt(box, secretKey: _key, aad: aad);
    return utf8.decode(cleartext);
  }

  // Preserve call ordering across asynchronous encryption and serialize close
  // with all accepted work. One failed operation must not poison the queue.
  Future<T> _run<T>(FutureOr<T> Function() operation) {
    if (_closing != null) return Future<T>.error(_storageError);
    final result = _tail.then((_) async {
      try {
        return await operation();
      } catch (_) {
        throw _storageError;
      }
    });
    _tail = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  Future<String?> load(String namespace, String key) => _run(() async {
    final rows = _db.select(
      'SELECT value FROM security_kv WHERE namespace = ? AND key = ?',
      [namespace, key],
    );
    if (rows.isEmpty) return null;
    return _unseal(
      rows.single['value'] as Uint8List,
      _associatedData(namespace, key),
    );
  });

  Future<Map<String, String>> loadAll(String namespace) => _run(() async {
    final rows = _db.select(
      'SELECT key, value FROM security_kv WHERE namespace = ? ORDER BY key',
      [namespace],
    );
    final values = <String, String>{};
    for (final row in rows) {
      final key = row['key'] as String;
      values[key] = await _unseal(
        row['value'] as Uint8List,
        _associatedData(namespace, key),
      );
    }
    return values;
  });

  /// On completion SQLite has durably committed the encrypted value (FULL WAL).
  Future<void> save(String namespace, String key, String value) =>
      _run(() async {
        final encrypted = await _seal(value, _associatedData(namespace, key));
        _transaction(
          () => _db.execute(
            '''
      INSERT INTO security_kv (namespace, key, value) VALUES (?, ?, ?)
      ON CONFLICT (namespace, key) DO UPDATE SET value = excluded.value
    ''',
            [namespace, key, encrypted],
          ),
        );
      });

  Future<void> delete(String namespace, String key) => _run(() {
    _transaction(
      () => _db.execute(
        'DELETE FROM security_kv WHERE namespace = ? AND key = ?',
        [namespace, key],
      ),
    );
  });

  Future<void> close() => _closing ??= _tail.then((_) {
    try {
      _db.dispose();
    } catch (_) {
      throw _storageError;
    } finally {
      _key.destroy();
    }
  });
}

/// Single-password site authentication with restart-local, non-sliding sessions.
/// Login limits use the connection's IP; forwarded addresses are never trusted.
final class SiteAuth {
  SiteAuth._(
    this._passwordMac,
    this._passwordMacKey,
    this._origin,
    this._sessionTtl,
    this._clock,
  );

  static const cookieName = 'sakuga_session';
  static const _attemptWindow = Duration(minutes: 1);
  static const _perIpLimit = 8;
  static const _globalLimit = 40;
  static const _sessionLimit = 1024;
  static final _sessionPattern = RegExp(r'^[A-Za-z0-9_-]{43}$');

  final List<int> _passwordMac;
  final crypto.Hmac _passwordMacKey;
  final Uri? _origin;
  final Duration _sessionTtl;
  final DateTime Function() _clock;
  final _sessions = <String, ({DateTime expires, Uri origin})>{};
  final _attempts = Queue<({String ip, DateTime time})>();
  final _attemptsPerIp = <String, int>{};

  static const _passwordLimit = 4096;
  static const _invalidConfiguration = SecurityException(
    HttpStatus.internalServerError,
    'Invalid site password, public origin, or session lifetime.',
  );

  static Future<SiteAuth> fromPasswordFile({
    required String passwordFile,
    required Uri? publicOrigin,
    Duration sessionTtl = const Duration(hours: 12),
    DateTime Function()? clockForTesting,
  }) async {
    final String password;
    try {
      password = await _readSecretLine(passwordFile, _passwordLimit);
    } catch (_) {
      throw _invalidConfiguration;
    }
    return fromPassword(
      password: password,
      publicOrigin: publicOrigin,
      sessionTtl: sessionTtl,
      clockForTesting: clockForTesting,
    );
  }

  static SiteAuth fromPassword({
    required String password,
    required Uri? publicOrigin,
    Duration sessionTtl = const Duration(hours: 12),
    DateTime Function()? clockForTesting,
  }) {
    try {
      final origin = publicOrigin == null
          ? null
          : _webOrigin(publicOrigin, originOnly: true);
      if (sessionTtl.inSeconds < 1 ||
          password.trim().isEmpty ||
          password.length > _passwordLimit ||
          utf8.encode(password).length > _passwordLimit ||
          RegExp(r'[\x00-\x1f\x7f]').hasMatch(password)) {
        throw _invalidConfiguration;
      }
      final mac = crypto.Hmac(crypto.sha256, _randomBytes(32));
      // Host clock changes must not lengthen a session or disrupt its limiter.
      final startedAt = DateTime.now().toUtc();
      final elapsed = Stopwatch()..start();
      return SiteAuth._(
        mac.convert(utf8.encode(password)).bytes,
        mac,
        origin,
        sessionTtl,
        clockForTesting ?? () => startedAt.add(elapsed.elapsed),
      );
    } catch (_) {
      throw _invalidConfiguration;
    }
  }

  void validateOrigin(HttpRequest request) {
    if (const {'GET', 'HEAD', 'OPTIONS'}.contains(request.method)) return;
    final origin = _requireSameOrigin(request);
    _requireSessionOrigin(request, origin);
  }

  Uri _requireSameOrigin(HttpRequest request) {
    final values = request.headers['origin'];
    if (values == null || values.length != 1) throw _originError;
    final value = values.single;
    final uri = Uri.tryParse(value);
    if (uri == null || uri.path.isNotEmpty || uri.toString() != value) {
      throw _originError;
    }
    final origin = _webOrigin(uri, originOnly: true);
    // The browser supplies its public scheme even when TLS terminates at a
    // proxy. Compare host and port independently and never trust Forwarded.
    final expected = _origin ?? _requestOrigin(request, origin.scheme);
    if (origin != expected) throw _originError;
    if (_origin == null) {
      final sites = request.headers['sec-fetch-site'];
      if (sites != null &&
          (sites.length != 1 || sites.single != 'same-origin')) {
        throw _originError;
      }
    }
    return expected;
  }

  void _requireSessionOrigin(HttpRequest request, Uri origin) {
    if (_origin != null) return;
    final session = _sessions[sessionId(request)];
    if (session != null && session.origin != origin) throw _originError;
  }

  Uri _requestOrigin(HttpRequest request, String scheme) {
    final hosts = request.headers[HttpHeaders.hostHeader];
    if (hosts == null ||
        hosts.length != 1 ||
        !_hostHeader.hasMatch(hosts.single)) {
      throw _originError;
    }
    final uri = Uri.tryParse('$scheme://${hosts.single}');
    if (uri == null) throw _originError;
    return _webOrigin(uri, originOnly: true);
  }

  bool isAuthenticated(HttpRequest request) => sessionId(request) != null;

  /// An opaque, server-side session identifier (not the bearer cookie).
  String? sessionId(HttpRequest request) {
    final id = _cookieId(request);
    if (id == null || !isSessionActive(id)) return null;
    if (_origin == null) {
      try {
        // Safe requests may omit Origin even behind a TLS-terminating proxy.
        // Bind to Host here; Secure cookies and the write check protect HTTPS.
        final origin = _sessions[id]!.origin;
        if (origin != _requestOrigin(request, origin.scheme)) return null;
      } on SecurityException {
        return null;
      }
    }
    return id;
  }

  bool isSessionActive(String id) {
    final session = _sessions[id];
    if (session == null) return false;
    if (!_clock().isBefore(session.expires)) {
      _sessions.remove(id);
      return false;
    }
    return true;
  }

  bool login(HttpRequest request, String password) =>
      startLogin(request)(password);

  /// Reserves a login attempt before reading the body, including requests whose
  /// body never parses. The returned password check can only be used once.
  bool Function(String) startLogin(HttpRequest request) {
    if (request.method != 'POST') {
      throw const SecurityException(
        HttpStatus.methodNotAllowed,
        'Method not allowed.',
      );
    }
    final origin = _requireSameOrigin(request);
    final attemptedAt = _clock();
    _takeAttempt(
      request.connectionInfo?.remoteAddress.address ?? 'unknown',
      attemptedAt,
    );
    var checked = false;
    return (password) {
      if (checked) return false;
      checked = true;
      final now = _clock();
      if (!now.isBefore(attemptedAt.add(_attemptWindow))) return false;
      return _checkPassword(request, password, now, origin);
    };
  }

  /// Reserves a native sync pairing attempt without requiring a browser Origin
  /// header or issuing a web session cookie. Shares the same rate limiter and
  /// constant-time password verification as browser login.
  bool Function(String) startSyncLogin(HttpRequest request) {
    if (request.method != 'POST') {
      throw const SecurityException(
        HttpStatus.methodNotAllowed,
        'Method not allowed.',
      );
    }
    final attemptedAt = _clock();
    _takeAttempt(
      request.connectionInfo?.remoteAddress.address ?? 'unknown',
      attemptedAt,
    );
    var checked = false;
    return (password) {
      if (checked) return false;
      checked = true;
      final now = _clock();
      if (!now.isBefore(attemptedAt.add(_attemptWindow))) return false;
      return password.length <= _passwordLimit &&
          _fixedTimeEqual(
            _passwordMac,
            _passwordMacKey.convert(utf8.encode(password)).bytes,
          );
    };
  }

  bool _checkPassword(
    HttpRequest request,
    String password,
    DateTime now,
    Uri origin,
  ) {
    if (password.length > 4096 ||
        !_fixedTimeEqual(
          _passwordMac,
          _passwordMacKey.convert(utf8.encode(password)).bytes,
        )) {
      return false;
    }
    _sessions.remove(sessionId(request));
    _sessions.removeWhere((_, session) => !now.isBefore(session.expires));
    if (_sessions.length >= _sessionLimit) {
      _sessions.remove(_sessions.keys.first);
    }
    final token = base64Url.encode(_randomBytes(32)).replaceAll('=', '');
    final expires = now.add(_sessionTtl);
    _sessions[_sessionId(token)] = (expires: expires, origin: origin);
    request.response.cookies.add(
      _cookie(token, _sessionTtl.inSeconds, expires, origin),
    );
    return true;
  }

  void logout(HttpRequest request) {
    if (request.method != 'POST') {
      throw const SecurityException(
        HttpStatus.methodNotAllowed,
        'Method not allowed.',
      );
    }
    final origin = _requireSameOrigin(request);
    _requireSessionOrigin(request, origin);
    _sessions.remove(sessionId(request));
    request.response.cookies.add(
      _cookie(
        '',
        0,
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        origin,
      ),
    );
  }

  void _takeAttempt(String ip, DateTime now) {
    final cutoff = now.subtract(_attemptWindow);
    while (_attempts.isNotEmpty && !_attempts.first.time.isAfter(cutoff)) {
      final old = _attempts.removeFirst().ip;
      final count = _attemptsPerIp[old]! - 1;
      if (count == 0) {
        _attemptsPerIp.remove(old);
      } else {
        _attemptsPerIp[old] = count;
      }
    }
    final ipCount = _attemptsPerIp[ip] ?? 0;
    if (_attempts.length >= _globalLimit || ipCount >= _perIpLimit) {
      throw const SecurityException(
        HttpStatus.tooManyRequests,
        'Too many login attempts. Try again later.',
      );
    }
    _attempts.add((ip: ip, time: now));
    _attemptsPerIp[ip] = ipCount + 1;
  }

  String? _cookieId(HttpRequest request) {
    try {
      String? token;
      for (final cookie in request.cookies) {
        if (cookie.name != cookieName) continue;
        if (token != null || !_sessionPattern.hasMatch(cookie.value)) {
          return null;
        }
        token = cookie.value;
      }
      return token == null ? null : _sessionId(token);
    } on FormatException {
      return null;
    }
  }

  String _sessionId(String token) =>
      crypto.sha256.convert(ascii.encode(token)).toString();

  Cookie _cookie(String token, int maxAge, DateTime expires, Uri origin) =>
      Cookie(cookieName, token)
        ..path = '/'
        ..httpOnly = true
        ..sameSite = SameSite.strict
        ..secure = origin.scheme == 'https'
        ..maxAge = maxAge
        ..expires = expires.toUtc();
}

final _hostHeader = RegExp(
  r'^(?:[a-zA-Z0-9.-]+|\[[a-fA-F0-9:.]+\])(?::[0-9]{1,5})?$',
);

final _dnsLabel = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');

Uri _webOrigin(Uri target, {bool originOnly = false}) {
  final host = target.host;
  final literal = InternetAddress.tryParse(host);
  if ((target.scheme != 'https' && target.scheme != 'http') ||
      !target.hasAuthority ||
      target.authority.contains('@') ||
      host.isEmpty ||
      host.contains('%') ||
      target.port < 1 ||
      target.port > 65535 ||
      target.hasFragment ||
      (originOnly &&
          ((target.path.isNotEmpty && target.path != '/') ||
              target.hasQuery)) ||
      (literal == null &&
          (host.length > 253 || !host.split('.').every(_dnsLabel.hasMatch)))) {
    throw _originError;
  }
  return Uri(scheme: target.scheme, host: host, port: target.port);
}
