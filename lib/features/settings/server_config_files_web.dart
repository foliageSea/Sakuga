import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';
import 'dart:ui';

import 'package:file_selector/file_selector.dart';
import 'package:web/web.dart' as web;

import '../../data/media_server/server_config.dart';
import 'server_config_files.dart';

ServerConfigFiles createPlatformServerConfigFiles() => WebServerConfigFiles();

class WebServerConfigFiles implements ServerConfigFiles {
  static const _fileName = 'sakuga-servers.json';
  static const _json = XTypeGroup(
    label: 'JSON',
    extensions: ['json'],
    mimeTypes: ['application/json'],
  );

  @override
  Future<Uint8List?> pick() async {
    final file = await openFile(acceptedTypeGroups: [_json]);
    if (file == null) return null;
    if (await file.length() > serverConfigMaxBytes) {
      throw const FormatException();
    }
    final bytes = await file.readAsBytes();
    if (bytes.length > serverConfigMaxBytes) {
      throw const FormatException();
    }
    return bytes;
  }

  @override
  Future<ServerConfigExportResult> export(
    Uint8List bytes, {
    Rect? sharePositionOrigin,
  }) async {
    final blob = web.Blob(
      <JSAny>[bytes.toJS].toJS,
      web.BlobPropertyBag(type: 'application/json;charset=utf-8'),
    );
    final url = web.URL.createObjectURL(blob);
    final link = web.HTMLAnchorElement()
      ..href = url
      ..download = _fileName;
    web.document.body!.appendChild(link);
    try {
      link.click();
    } finally {
      link.remove();
      unawaited(
        Future<void>.delayed(
          const Duration(seconds: 1),
          () => web.URL.revokeObjectURL(url),
        ),
      );
    }
    return ServerConfigExportResult.saved;
  }
}
