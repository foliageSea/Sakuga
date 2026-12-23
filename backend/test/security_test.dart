import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:sakuga_backend/src/core/security/security.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:test/test.dart';

import 'security_tls_fixture.dart';

TypeMatcher<SecurityException> _status(int value) => isA<SecurityException>()
    .having((error) => error.statusCode, 'status', value);

void main() {
  group('encrypted store', () {
    late Directory dir;
    late String keyPath;
    late String dbPath;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('sakuga-security-test-');
      keyPath = '${dir.path}/key';
      dbPath = '${dir.path}/store.sqlite3';
      await File(keyPath)
          .writeAsString('${base64.encode(List.generate(32, (i) => i))}\n');
    });
    tearDown(() => dir.delete(recursive: true));

    test(
      'durable encrypted profiles and progress; ordering and deletion',
      () async {
        const secret =
            '{"password":"unique-test-password","token":"saved-token"}';
        var store = await EncryptedStore.open(
          databasePath: dbPath,
          keyFile: keyPath,
        );
        final operations = [
          store.save('profile', 'a', secret),
          store.save('profile', 'b', secret),
          store.save('progress', 'a', '12345'),
          store.save('progress', 'a', '12346'),
        ];
        final close = store.close();
        await Future.wait(operations);
        await close;

        final raw = sqlite3.open(dbPath);
        expect(raw.select('PRAGMA journal_mode').single.values.single, 'wal');
        final rows = raw.select(
          "SELECT value FROM security_kv WHERE namespace = 'profile' ORDER BY key",
        );
        final a = rows[0]['value'] as List<int>;
        final b = rows[1]['value'] as List<int>;
        expect(a.sublist(1, 13), isNot(b.sublist(1, 13)));
        expect(a, isNot(utf8.encode(secret)));
        raw.dispose();
        expect(
          latin1.decode(await File(dbPath).readAsBytes()),
          isNot(contains('unique-test-password')),
        );

        store = await EncryptedStore.open(
          databasePath: dbPath,
          keyFile: keyPath,
        );
        expect(await store.loadAll('profile'), {'a': secret, 'b': secret});
        expect(await store.load('progress', 'a'), '12346');
        await store.delete('profile', 'a');
        expect(await store.load('profile', 'a'), isNull);
        await store.close();
        await expectLater(store.load('profile', 'a'), throwsA(_status(500)));
      },
    );

    test('rejects wrong keys, changed ciphertext and moved rows', () async {
      var store = await EncryptedStore.open(
        databasePath: dbPath,
        keyFile: keyPath,
      );
      await store.save('profile', 'original', 'do not leak');
      await store.close();

      final wrongKey = await File('${dir.path}/wrong-key')
          .writeAsString(base64.encode(List.filled(32, 23)));
      await expectLater(
        EncryptedStore.open(databasePath: dbPath, keyFile: wrongKey.path),
        throwsA(_status(500)),
      );
      final raw = sqlite3.open(dbPath);
      final bytes =
          raw.select('SELECT value FROM security_kv').single['value']
              as List<int>;
      raw.execute('INSERT INTO security_kv VALUES (?, ?, ?)', [
        'progress',
        'copy',
        bytes,
      ]);
      final changed = bytes.toList()..[bytes.length - 1] ^= 1;
      raw.execute('UPDATE security_kv SET value = ? WHERE key = ?', [
        changed,
        'original',
      ]);
      raw.dispose();

      store = await EncryptedStore.open(databasePath: dbPath, keyFile: keyPath);
      await expectLater(store.load('progress', 'copy'), throwsA(_status(500)));
      await expectLater(
        store.load('profile', 'original'),
        throwsA(_status(500)),
      );
      await store.save('progress', 'ok', '42');
      expect(await store.load('progress', 'ok'), '42');
      await store.close();
    });

    test('rejects non-canonical, short or missing key files without creating storage', () async {
      await File(keyPath).writeAsString('not-a-storage-key\n');
      await expectLater(
        EncryptedStore.open(databasePath: dbPath, keyFile: keyPath),
        throwsA(_status(500)),
      );
      await expectLater(
        EncryptedStore.open(
          databasePath: dbPath,
          keyFile: '${dir.path}/missing',
        ),
        throwsA(_status(500)),
      );
      expect(await File(dbPath).exists(), isFalse);
    });
  });

  group('site authentication', () {
    late Directory dir;
    late String passwordPath;
    late DateTime now;
    late Uri origin;
    late SiteAuth auth;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp('sakuga-auth-test-');
      passwordPath = '${dir.path}/password';
      await File(passwordPath)
          .writeAsString('correct horse battery staple\r\n');
      now = DateTime.utc(2030, 1, 1);
      origin = Uri.parse('https://site.fixture.test:8443');
      auth = await SiteAuth.fromPasswordFile(
        passwordFile: passwordPath,
        publicOrigin: origin,
        sessionTtl: const Duration(minutes: 10),
        clockForTesting: () => now,
      );
    });
    tearDown(() => dir.delete(recursive: true));

    _Request request({String? cookie, String? ip, String method = 'POST'}) =>
        _Request(
          origins: [origin.toString()],
          cookie: cookie,
          ip: ip ?? '192.168.2.2',
          method: method,
        );

    test('accepts literal site passwords and rejects invalid values', () {
      const password = r' 测试 $literal # password ';
      final literal = SiteAuth.fromPassword(
        password: password,
        publicOrigin: origin,
      );
      expect(literal.startLogin(request())(password.trim()), isFalse);
      expect(literal.startLogin(request())(password), isTrue);
      for (final invalid in ['', '  ', 'a\nb', 'a\u0000b', '密' * 1366]) {
        expect(
          () => SiteAuth.fromPassword(password: invalid, publicOrigin: origin),
          throwsA(_status(500)),
        );
      }
    });

    test(
      'requires exact Origin on all unsafe methods, ignoring forwarded host',
      () {
        auth.validateOrigin(_Request(method: 'GET'));
        auth.validateOrigin(request(method: 'PATCH'));
        for (final origins in [
          <String>[],
          ['null'],
          ['https://wrong.fixture.test'],
          ['http://site.fixture.test:8443'],
          ['https://site.fixture.test'],
          ['$origin/'],
          ['$origin?'],
          ['$origin#'],
          ['$origin', '$origin'],
          ['$origin, $origin'],
        ]) {
          expect(
            () => auth.validateOrigin(
              _Request(origins: origins, method: 'DELETE'),
            ),
            throwsA(_status(403)),
          );
        }
        expect(
          () => auth.login(request(method: 'GET'), ''),
          throwsA(_status(405)),
        );
        expect(() => auth.login(_Request(), ''), throwsA(_status(403)));
      },
    );

    test(
      'issues host-only Strict HttpOnly cookie; rotates, expires and revokes',
      () {
        final rejected = request();
        expect(auth.login(rejected, 'wrong'), isFalse);
        expect(rejected.response.cookies, isEmpty);
        final login = request(cookie: 'a' * 43);
        expect(auth.login(login, 'correct horse battery staple'), isTrue);
        final first = login.response.cookies.single;
        expect(first.name, SiteAuth.cookieName);
        expect(first.path, '/');
        expect(first.domain, isNull);
        expect(first.maxAge, 600);
        expect(first.secure, isTrue);
        expect(first.httpOnly, isTrue);
        expect(first.sameSite, SameSite.strict);
        expect(first.value, hasLength(43));
        final firstSession = auth.sessionId(request(cookie: first.value));
        expect(firstSession, isNotNull);
        expect(firstSession, isNot(first.value));

        final relogin = request(cookie: first.value);
        expect(auth.login(relogin, 'correct horse battery staple'), isTrue);
        expect(auth.isSessionActive(firstSession!), isFalse);
        final current = relogin.response.cookies.single.value;
        expect(current, isNot(first.value));
        expect(auth.isAuthenticated(request(cookie: current)), isTrue);
        final logout = request(cookie: current);
        auth.logout(logout);
        expect(logout.response.cookies.single.maxAge, 0);
        expect(logout.response.cookies.single.secure, isTrue);
        expect(auth.isAuthenticated(request(cookie: current)), isFalse);

        final next = request();
        auth.login(next, 'correct horse battery staple');
        now = now.add(const Duration(minutes: 10));
        expect(
          auth.isAuthenticated(
            request(cookie: next.response.cookies.single.value),
          ),
          isFalse,
        );
      },
    );

    test(
      'public HTTP uses otherwise identical cookies without Secure',
      () async {
        origin = Uri.parse('http://localhost:8080');
        auth = await SiteAuth.fromPasswordFile(
          passwordFile: passwordPath,
          publicOrigin: origin,
        );
        final login = request();
        auth.login(login, 'correct horse battery staple');
        expect(login.response.cookies.single.secure, isFalse);
        expect(login.response.cookies.single.sameSite, SameSite.strict);
      },
    );

    test(
      'bounds login attempts per socket IP and globally; window recovers',
      () {
        for (var i = 0; i < 8; i++) {
          expect(auth.login(request(), 'wrong'), isFalse);
        }
        expect(
          () => auth.login(request(), 'correct horse battery staple'),
          throwsA(_status(429)),
        );
        for (var i = 0; i < 32; i++) {
          expect(
            auth.login(request(ip: '192.168.3.${i + 10}'), 'wrong'),
            isFalse,
          );
        }
        expect(
          () => auth.login(request(ip: '192.168.4.1'), ''),
          throwsA(_status(429)),
        );
        now = now.add(const Duration(minutes: 1));
        expect(auth.login(request(), 'correct horse battery staple'), isTrue);
      },
    );

    test(
      'counts unparsed login attempts and only permits one password check',
      () {
        final first = auth.startLogin(request());
        expect(first('wrong'), isFalse);
        expect(first('correct horse battery staple'), isFalse);
        final pending = [
          for (var i = 0; i < 7; i++) auth.startLogin(request()),
        ];
        expect(() => auth.startLogin(request()), throwsA(_status(429)));
        now = now.add(const Duration(minutes: 1));
        expect(pending.first('correct horse battery staple'), isFalse);
        expect(
          auth.startLogin(request())('correct horse battery staple'),
          isTrue,
        );
      },
    );
  });

  group('shared outbound policy', () {
    test(
      'allows only the exact origin and validates redirect destinations',
      () {
        final base = Uri.parse('https://nas.fixture.test:5001');
        final second = Uri.parse('https://other.fixture.test');
        final policy = OutboundPolicy(allowedOrigins: [base, second]);
        final from = base.resolve('/dir/path');
        expect(
          policy.redirectTarget(from, '../next?ok=1', origin: base),
          base.resolve('/next?ok=1'),
        );
        expect(
          policy.requireAllowed(base.resolve('/path?q=1')),
          base.resolve('/path?q=1'),
        );
        for (final target in [
          'http://nas.fixture.test:5001/path',
          'https://nas.fixture.test/path',
          'https://new.fixture.test',
          'https://user@nas.fixture.test:5001/',
          'https://nas.fixture.test:5001/#part',
          'https://nas.fixture.test.:5001/',
          'https://nas.fixture.test:0/',
        ]) {
          expect(
            () => policy.requireAllowed(Uri.parse(target)),
            throwsA(_status(502)),
          );
        }
        for (final location in [
          '$second/next',
          '//other.fixture.test/next',
          ' /next',
          '/foo\\bar',
          '',
        ]) {
          expect(
            () => policy.redirectTarget(from, location, origin: base),
            throwsA(_status(502)),
          );
        }
        expect(
          () => OutboundPolicy(allowedOrigins: []).requireAllowed(base),
          throwsA(_status(502)),
        );
      },
    );

    test(
      'protects local/broadcast/metadata targets despite explicit origins',
      () async {
        final denied = [
          'localhost',
          '127.0.0.1',
          '0.0.0.0',
          '224.1.1.1',
          '255.255.255.255',
          '169.254.169.254',
          '100.100.100.200',
          '168.63.129.16',
          'metadata.google.internal',
          '[::]',
          '[::1]',
          '[::ffff:127.0.0.1]',
          '[fe80::1]',
          '[ff02::1]',
          '[fd00:ec2::254]',
          '[64:ff9b::a9fe:a9fe]',
        ].map((host) => Uri.parse('http://$host')).toList();
        final lan = [
          Uri.parse('http://192.168.2.10:8096'),
          Uri.parse('https://[fd22::1]'),
        ];
        final policy = OutboundPolicy(allowedOrigins: [...denied, ...lan]);
        for (final origin in denied) {
          await expectLater(
            policy.resolveAddress(origin),
            throwsA(_status(502)),
          );
        }
        for (final origin in lan) {
          expect((await policy.resolveAddress(origin)).address, origin.host);
        }
      },
    );

    test(
      'DNS answers are rechecked; unsafe and mixed answers fail closed',
      () async {
        final base = Uri.parse('http://nas.fixture.test');
        var answer = [InternetAddress('192.168.2.1')];
        final policy = OutboundPolicy(
          allowedOrigins: [base],
          lookupForTesting: (host) async {
            expect(host, base.host);
            return answer;
          },
        );
        expect((await policy.resolveAddress(base)).address, '192.168.2.1');
        answer = [InternetAddress('192.168.2.1'), InternetAddress.loopbackIPv4];
        await expectLater(policy.resolveAddress(base), throwsA(_status(502)));
        answer = [InternetAddress('198.18.2.63')];
        expect((await policy.resolveAddress(base)).address, '198.18.2.63');
        await expectLater(
          OutboundPolicy(
            allowedOrigins: [Uri.parse('http://198.18.2.63')],
          ).resolveAddress(Uri.parse('http://198.18.2.63')),
          throwsA(_status(502)),
        );
        answer = [InternetAddress('169.254.169.254')];
        await expectLater(policy.resolveAddress(base), throwsA(_status(502)));
        answer = [];
        await expectLater(policy.resolveAddress(base), throwsA(_status(502)));
      },
    );

    test('dials resolved loopback only when explicitly injected; preserves Host and does not follow redirects', () async {
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => upstream.close(force: true));
      final requestedHosts = <String?>[];
      final requestedPaths = <String>[];
      upstream.listen((request) async {
        requestedHosts.add(request.headers.value(HttpHeaders.hostHeader));
        requestedPaths.add(request.uri.path);
        request.response.statusCode = HttpStatus.found;
        request.response.headers.set(HttpHeaders.locationHeader, '/second');
        await request.response.close();
      });
      final base = Uri.parse('http://media.fixture.test:${upstream.port}');
      var lookups = 0;
      var address = InternetAddress.loopbackIPv4;
      final policy = OutboundPolicy(
        allowedOrigins: [base],
        allowLoopbackForTesting: true,
        lookupForTesting: (_) async {
          lookups++;
          return [address];
        },
      );
      final client = policy.createClient(origin: base);
      addTearDown(() => client.close(force: true));
      final request = await client.getUrl(base.resolve('/first'));
      request
        ..persistentConnection = false
        ..followRedirects = true
        ..maxRedirects = 5;
      expect(request.followRedirects, isFalse);
      final response = await request.close();
      expect(response.statusCode, HttpStatus.found);
      await response.drain<void>();
      expect(requestedHosts, [base.authority]);
      expect(requestedPaths, ['/first']);
      expect(lookups, 1);
      address = InternetAddress('169.254.169.254');
      await expectLater(
        client.getUrl(base.resolve('/second')),
        throwsA(_status(502)),
      );
      expect(lookups, 2);
      await expectLater(
        client.getUrl(Uri.parse('http://127.0.0.1:${upstream.port}/first')),
        throwsA(_status(502)),
      );
    });

    test('exact TLS leaf pin replaces system trust without bypassing it for other clients', () async {
      final certBytes = utf8.encode(securityFixtureCertificate);
      final tls = SecurityContext()
        ..useCertificateChainBytes(certBytes)
        ..usePrivateKeyBytes(utf8.encode(securityFixturePrivateKey));
      final upstream = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        tls,
      );
      addTearDown(() => upstream.close(force: true));
      var requests = 0;
      upstream.listen((request) async {
        requests++;
        request.response.write(request.headers.value(HttpHeaders.hostHeader));
        await request.response.close();
      });
      final uri = Uri.parse('https://media.fixture.test:${upstream.port}');
      final differentHost = Uri.parse(
        'https://other.fixture.test:${upstream.port}',
      );
      final policy = OutboundPolicy(
        allowedOrigins: [uri, differentHost],
        allowLoopbackForTesting: true,
        lookupForTesting: (_) async => [InternetAddress.loopbackIPv4],
      );
      final der = base64.decode(
        securityFixtureCertificate
            .split('\n')
            .where((s) => s.isNotEmpty && !s.startsWith('-'))
            .join(),
      );
      final pin = sha256.convert(der).toString();
      final correct = policy.createClient(origin: uri, certificateSha256: pin);
      final wrong = policy.createClient(
        origin: uri,
        certificateSha256: '0' * 64,
      );
      final normal = policy.createClient(origin: uri);
      final hostMismatch = policy.createClient(origin: differentHost);
      addTearDown(() {
        for (final client in [correct, wrong, normal, hostMismatch]) {
          client.close(force: true);
        }
      });
      final certFailure = throwsA(
        _status(502).having((error) => error.code, 'code', 'certificate'),
      );
      await expectLater(normal.getUrl(uri), certFailure);
      await expectLater(wrong.getUrl(uri), certFailure);
      expect(requests, 0);
      final response = await (await correct.getUrl(uri)).close();
      expect(await utf8.decoder.bind(response).join(), uri.authority);
      expect(requests, 1);

      final trustedFixture = SecurityContext.defaultContext;
      trustedFixture.setTrustedCertificatesBytes(certBytes);
      final trusted = await (await normal.getUrl(uri)).close();
      expect(await utf8.decoder.bind(trusted).join(), uri.authority);
      await expectLater(hostMismatch.getUrl(differentHost), certFailure);
      await expectLater(wrong.getUrl(uri), certFailure);
      expect(requests, 2);
    });
  });
}

class _Request implements HttpRequest {
  _Request({
    this.method = 'POST',
    this.origins = const [],
    String? cookie,
    String ip = '192.168.1.1',
  }) : cookies = [if (cookie != null) Cookie(SiteAuth.cookieName, cookie)],
       connectionInfo = _ConnectionInfo(InternetAddress(ip));

  final List<String> origins;
  @override
  final String method;
  @override
  List<Cookie> cookies;
  @override
  final HttpConnectionInfo connectionInfo;
  @override
  HttpHeaders get headers => _Headers(origins);
  @override
  final HttpResponse response = _Response();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Headers implements HttpHeaders {
  _Headers(this._origins);
  final List<String> _origins;
  @override
  List<String>? operator [](String name) => switch (name) {
    'origin' => _origins.isEmpty ? null : _origins,
    'host' || 'x-forwarded-host' => ['site.fixture.test:8443'],
    'x-forwarded-for' => ['198.51.100.44'],
    _ => null,
  };
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _ConnectionInfo implements HttpConnectionInfo {
  _ConnectionInfo(this.remoteAddress);
  @override
  final InternetAddress remoteAddress;
  @override
  int get localPort => 8080;
  @override
  int get remotePort => 2000;
}

class _Response implements HttpResponse {
  @override
  final cookies = <Cookie>[];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
