import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

/// Custom vector "metadata scrape / library scan" icon drawn on a 24×24 Lucide
/// grid, matching `assets/icons/metadata/scrape.svg` (four rounded scan corners
/// framing a centered identification lens).
class MetadataScrapeIcon extends StatelessWidget {
  const MetadataScrapeIcon({this.size, this.color, super.key});

  final double? size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final iconTheme = IconTheme.of(context);
    final dimension = size ?? iconTheme.size ?? 18;
    final strokeColor =
        color ?? iconTheme.color ?? context.theme.colors.foreground;
    return SizedBox.square(
      dimension: dimension,
      child: CustomPaint(painter: _MetadataScrapeIconPainter(strokeColor)),
    );
  }
}

class _MetadataScrapeIconPainter extends CustomPainter {
  const _MetadataScrapeIconPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / 24;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.save();
    canvas.scale(scale, scale);

    // Top-left scan corner: M3 7 V5 a2 2 0 0 1 2-2 h2
    final topLeft = Path()
      ..moveTo(3, 7)
      ..lineTo(3, 5)
      ..arcToPoint(const Offset(5, 3), radius: const Radius.circular(2))
      ..lineTo(7, 3);
    canvas.drawPath(topLeft, paint);

    // Top-right scan corner: M17 3 h2 a2 2 0 0 1 2 2 v2
    final topRight = Path()
      ..moveTo(17, 3)
      ..lineTo(19, 3)
      ..arcToPoint(const Offset(21, 5), radius: const Radius.circular(2))
      ..lineTo(21, 7);
    canvas.drawPath(topRight, paint);

    // Bottom-right scan corner: M21 17 v2 a2 2 0 0 1-2 2 h-2
    final bottomRight = Path()
      ..moveTo(21, 17)
      ..lineTo(21, 19)
      ..arcToPoint(const Offset(19, 21), radius: const Radius.circular(2))
      ..lineTo(17, 21);
    canvas.drawPath(bottomRight, paint);

    // Bottom-left scan corner: M7 21 H5 a2 2 0 0 1-2-2 v-2
    final bottomLeft = Path()
      ..moveTo(7, 21)
      ..lineTo(5, 21)
      ..arcToPoint(const Offset(3, 19), radius: const Radius.circular(2))
      ..lineTo(3, 17);
    canvas.drawPath(bottomLeft, paint);

    // Centered identification magnifying glass.
    canvas.drawCircle(const Offset(11.5, 11.5), 3.5, paint);
    canvas.drawLine(const Offset(14.0, 14.0), const Offset(16.5, 16.5), paint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(_MetadataScrapeIconPainter oldDelegate) =>
      oldDelegate.color != color;
}
