import 'package:flutter/widgets.dart';

Widget buildOfflinePosterImage(
  BuildContext context, {
  required String? filePath,
  required Widget fallback,
  VoidCallback? onFrame,
}) {
  onFrame?.call();
  return fallback;
}
