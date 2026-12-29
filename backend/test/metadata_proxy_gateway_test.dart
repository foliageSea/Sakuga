import 'dart:convert';
import 'dart:io';

import 'package:sakuga_backend/src/core/http/api_error.dart';
import 'package:sakuga_backend/src/core/security/security.dart';
import 'package:sakuga_backend/src/features/metadata/metadata_service.dart';
import 'package:test/test.dart';

void main() {
  test('MetadataService persists, validates, and defaults HTTP proxy URL', () async {
    final temp = await Directory.systemTemp.createTemp('sakuga_meta_proxy_');
    final keyFile = File('${temp.path}${Platform.pathSeparator}storage.key');
    await keyFile.writeAsString(base64Encode(List.filled(32, 3)));
    final store = await EncryptedStore.open(
      databasePath: '${temp.path}${Platform.pathSeparator}sakuga.sqlite3',
      keyFile: keyFile.path,
    );
    final service = await MetadataService.open(
      encryptedStore: store,
      databasePath: '${temp.path}${Platform.pathSeparator}metadata.sqlite3',
      defaultProxyUrl: 'http://127.0.0.1:7890',
    );
    try {
      final initial = service.publicSettings();
      expect(initial['proxyUrl'], '');
      expect(initial['envProxyConfigured'], isTrue);

      // Invalid scheme rejected
      await expectLater(
        service.updateSettings({'proxyUrl': 'socks5://127.0.0.1:7890'}),
        throwsA(isA<ApiError>()),
      );

      // Valid proxy normalized and persisted
      final updated = await service.updateSettings({'proxyUrl': '192.168.1.5:7890'});
      expect(updated['proxyUrl'], 'http://192.168.1.5:7890');

      // Clearing returns to empty (falls back to defaultProxyUrl)
      final cleared = await service.updateSettings({'proxyUrl': ''});
      expect(cleared['proxyUrl'], '');
    } finally {
      service.close();
      await store.close();
      if (await temp.exists()) await temp.delete(recursive: true);
    }
  });
}
