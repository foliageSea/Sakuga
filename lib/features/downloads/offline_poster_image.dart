import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import 'offline_poster_image_stub.dart'
    if (dart.library.io) 'offline_poster_image_io.dart' as impl;

class OfflinePosterImage extends StatelessWidget {
  const OfflinePosterImage({
    required this.filePath,
    this.width,
    this.height,
    this.borderRadius,
    super.key,
  });

  final String? filePath;
  final double? width;
  final double? height;
  final BorderRadius? borderRadius;

  @override
  Widget build(BuildContext context) {
    final radius = borderRadius ?? context.theme.style.borderRadius.md;
    return ClipRRect(
      borderRadius: radius,
      child: SizedBox(
        width: width,
        height: height,
        child: impl.buildOfflinePosterImage(
          context,
          filePath: filePath,
          fallback: ColoredBox(
            color: context.theme.colors.muted,
            child: Center(
              child: Icon(
                FLucideIcons.film,
                size: 20,
                color: context.theme.colors.mutedForeground,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
