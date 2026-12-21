import 'dart:io';

import 'package:flutter/widgets.dart';

Widget buildOfflinePosterImage(
  BuildContext context, {
  required String? filePath,
  required Widget fallback,
}) {
  if (filePath == null || filePath.isEmpty) return fallback;
  final file = File(filePath);
  return Image.file(
    file,
    fit: BoxFit.cover,
    gaplessPlayback: true,
    errorBuilder: (_, _, _) => fallback,
  );
}
