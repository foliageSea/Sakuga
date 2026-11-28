import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart'
    show CircularProgressIndicator, MaterialApp;
import 'package:sakuga/app/theme.dart';
import 'package:sakuga/core/settings/settings.dart';
import 'package:sakuga/data/media_server/media_models.dart';
import 'package:sakuga/shared/media_preview_card.dart';
import 'package:sakuga/shared/media_widgets.dart';

void main() {
  for (final reduceMotion in [false, true]) {
    testWidgets('hover zoom respects reduced motion: $reduceMotion', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(disableAnimations: reduceMotion),
            child: child!,
          ),
          home: FTheme(
            data: createAppTheme(
              const AppSettings(),
              brightness: Brightness.light,
              touch: false,
            ),
            child: Align(
              child: SizedBox(
                width: 220,
                child: MediaPreviewCard(
                  item: const MediaItem(
                    id: 'movie',
                    name: 'Movie',
                    type: MediaType.movie,
                    runtime: Duration(minutes: 90),
                  ),
                  zoomOnHover: true,
                  onTap: () {},
                ),
              ),
            ),
          ),
        ),
      );

      final image = find.byType(MediaImage);
      final frame = find.byType(AspectRatio);
      final title = find.text('Movie');
      final badge = find.text('01:30:00');
      final frameRect = tester.getRect(frame);
      final titleRect = tester.getRect(title);
      final badgeRect = tester.getRect(badge);
      expect(tester.getRect(image), frameRect);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(frameRect.center);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      final midWidth = tester.getRect(image).width;
      await tester.pumpAndSettle();

      if (reduceMotion) {
        expect(midWidth, frameRect.width);
        expect(tester.getRect(image), frameRect);
      } else {
        final zoomed = tester.getRect(image);
        expect(zoomed.width, greaterThan(midWidth));
        expect(midWidth, greaterThan(frameRect.width));
        expect(zoomed.center, frameRect.center);
      }
      expect(tester.getRect(frame), frameRect);
      expect(tester.getRect(title), titleRect);
      expect(tester.getRect(badge), badgeRect);

      await mouse.moveTo(Offset.zero);
      await tester.pumpAndSettle();
      expect(tester.getRect(image), frameRect);
    });
  }

  for (final (width, aspectRatio) in [(220.0, 16 / 9), (100.0, 2 / 3)]) {
    testWidgets('progress ring fits artwork and badges at width $width', (
      tester,
    ) async {
      const posterActionKey = ValueKey('poster-action');
      final hasPosterAction = width < 200;
      var activations = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: FTheme(
            data: createAppTheme(
              const AppSettings(),
              brightness: Brightness.dark,
              touch: width < 200,
            ),
            child: Align(
              child: SizedBox(
                width: width,
                child: MediaPreviewCard(
                  item: const MediaItem(
                    id: 'movie',
                    name: 'Movie',
                    type: MediaType.movie,
                    runtime: Duration(minutes: 90),
                    playbackPosition: Duration(minutes: 30),
                    communityRating: 8.4,
                  ),
                  aspectRatio: aspectRatio,
                  showRating: true,
                  posterAction: hasPosterAction
                      ? const SizedBox.square(
                          key: posterActionKey,
                          dimension: 24,
                        )
                      : null,
                  onTap: () => activations++,
                ),
              ),
            ),
          ),
        ),
      );

      final frame = tester.getRect(find.byType(AspectRatio));
      final ring = tester.getRect(find.byType(MediaProgressRing));
      final rating = tester.getRect(find.text('8.4'));
      final duration = tester.getRect(find.text('01:30:00'));
      expect(ring.size, const Size.square(24));
      expect(ring.right, frame.right - 8);
      expect(ring.bottom, frame.bottom - 8);
      expect(rating.center.dy, ring.center.dy);
      expect(rating.right, lessThan(ring.left));
      if (hasPosterAction) {
        final action = tester.getRect(find.byKey(posterActionKey));
        expect(action.right, lessThan(rating.left));
      } else {
        // The badge has 6 px of internal padding and an 8 px artwork inset.
        expect(rating.left, frame.left + 14);
      }
      expect(duration.bottom, lessThan(ring.top));
      expect(
        tester
            .widget<CircularProgressIndicator>(
              find.byType(CircularProgressIndicator),
            )
            .value,
        closeTo(1 / 3, 0.001),
      );
      await tester.tapAt(ring.center);
      expect(activations, 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('preview card can be reached and activated with a keyboard', (
    tester,
  ) async {
    var activations = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: FTheme(
          data: createAppTheme(
            const AppSettings(),
            brightness: Brightness.light,
            touch: false,
          ),
          child: Align(
            child: SizedBox(
              width: 220,
              child: MediaPreviewCard(
                item: const MediaItem(
                  id: 'movie',
                  name: 'Movie',
                  type: MediaType.movie,
                ),
                onTap: () => activations++,
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.byType(MediaProgressRing), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(activations, 1);
    expect(tester.takeException(), isNull);
  });
}
