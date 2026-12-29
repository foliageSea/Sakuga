import 'package:sakuga_media/data/metadata/metadata_http.dart';
import 'package:sakuga_media/data/metadata/metadata_proxy.dart';
import 'package:test/test.dart';

void main() {
  group('parseMetadataProxyUrl', () {
    test('returns null for empty or whitespace input', () {
      expect(parseMetadataProxyUrl(''), isNull);
      expect(parseMetadataProxyUrl('   '), isNull);
    });

    test('parses http, https, bare host:port, credentials, and IPv6', () {
      final p1 = parseMetadataProxyUrl('http://127.0.0.1:7890')!;
      expect(p1.host, '127.0.0.1');
      expect(p1.port, 7890);
      expect(p1.normalizedUrl, 'http://127.0.0.1:7890');
      expect(p1.findProxyDirective, 'PROXY 127.0.0.1:7890');
      expect(p1.hasCredentials, isFalse);

      final p2 = parseMetadataProxyUrl('192.168.1.2:7890')!;
      expect(p2.normalizedUrl, 'http://192.168.1.2:7890');
      expect(p2.findProxyDirective, 'PROXY 192.168.1.2:7890');

      final p3 = parseMetadataProxyUrl('http://alice:s%40cret@proxy.lan:8080')!;
      expect(p3.username, 'alice');
      expect(p3.password, 's@cret');
      expect(p3.hasCredentials, isTrue);
      expect(p3.findProxyDirective, 'PROXY proxy.lan:8080');

      final p4 = parseMetadataProxyUrl('http://[::1]:7890')!;
      expect(p4.findProxyDirective, 'PROXY [::1]:7890');
    });

    test('rejects unsupported schemes, missing port, paths, and whitespace', () {
      expect(() => parseMetadataProxyUrl('socks5://127.0.0.1:7890'), throwsFormatException);
      expect(() => parseMetadataProxyUrl('http://127.0.0.1'), throwsFormatException);
      expect(() => parseMetadataProxyUrl('http://127.0.0.1:7890/path'), throwsFormatException);
      expect(() => parseMetadataProxyUrl('http://127.0.0.1:7890?a=1'), throwsFormatException);
      expect(() => parseMetadataProxyUrl('http://127.0.0.1:99999'), throwsFormatException);
      expect(() => parseMetadataProxyUrl('http://127.0.0.1:7890\r\n'), throwsFormatException);
    });

    test('createMetadataDio builds cleanly with and without proxy', () {
      final d1 = createMetadataDio();
      final d2 = createMetadataDio(proxyUrl: 'http://127.0.0.1:7890');
      d1.close(force: true);
      d2.close(force: true);
    });
  });
}
