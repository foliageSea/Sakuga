import 'dart:io';

import 'package:flutter/widgets.dart';

Widget buildOfflinePosterImage(
  BuildContext context, {
  required String? filePath,
  required Widget fallback,
  VoidCallback? onFrame,
}) {
  if (filePath == null || filePath.isEmpty) {
    onFrame?.call();
    return fallback;
  }
  final file = File(filePath);
  return Image.file(
    file,
    fit: BoxFit.cover,
    gaplessPlayback: true,
    frameBuilder: (_, child, frame, _) {
      if (frame != null) onFrame?.call();
      return child;
    },
    errorBuilder: (_, _, _) {
      onFrame?.call();
      return fallback;
    },
  );
}
