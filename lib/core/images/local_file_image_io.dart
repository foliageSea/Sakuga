import 'dart:io';

import 'package:flutter/widgets.dart';

ImageProvider? localFileImageProvider(String url) {
  if (!url.startsWith('file://')) return null;
  try {
    return FileImage(File.fromUri(Uri.parse(url)));
  } catch (_) {
    return null;
  }
}
