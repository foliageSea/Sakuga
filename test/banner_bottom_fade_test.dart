import 'dart:ui' show ImageByteFormat;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sakuga/shared/media_widgets.dart';

void main() {
  for (final height in [440.25, 600.25]) {
    testWidgets('banner fades only in its last 24 dp at height $height', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const boundaryKey = ValueKey('banner-frame');
      await tester.pumpWidget(
        Center(
          child: RepaintBoundary(
            key: boundaryKey,
            child: SizedBox(
              width: 20,
              height: height + 4,
              child: ColoredBox(
                color: const Color(0xFFFFFFFF),
                child: Align(
                  alignment: Alignment.topCenter,
                  child: SizedBox(
                    height: height,
                    width: 20,
                    child: const BannerBottomFade(
                      child: ColoredBox(color: Color(0xFF000000)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(boundaryKey),
      );
      await tester.runAsync(() async {
        final image = await boundary.toImage(pixelRatio: 2);
        try {
          final pixels = (await image.toByteData(
            format: ImageByteFormat.rawRgba,
          ))!;
          final bottom = (height * 2).floor();
          int redAt(double fromBottom) {
            final row = bottom - (fromBottom * 2).round();
            return pixels.getUint8((row * image.width + 20) * 4);
          }

          expect(redAt(25), 0);
          expect(redAt(19), inInclusiveRange(25, 50));
          expect(redAt(13), inInclusiveRange(110, 145));
          expect(redAt(7), inInclusiveRange(205, 240));
          // The final interior pixel, fractional boundary and following row
          // all match the page instead of leaving a dark horizontal edge.
          expect([redAt(0.5), redAt(0), redAt(-0.5)], everyElement(255));
        } finally {
          image.dispose();
        }
      });
    });
  }
}
