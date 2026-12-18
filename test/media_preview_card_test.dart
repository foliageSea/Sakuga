import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart' show MaterialApp;
import 'package:sakuga/app/theme.dart';
import 'package:sakuga/core/settings/settings.dart';
import 'package:sakuga/data/media_server/media_models.dart';
import 'package:sakuga/shared/media_preview_card.dart';
import 'package:sakuga/shared/media_widgets.dart';
import 'package:sakuga/shared/poster_hover_frame.dart';

void main() {
  for (final reduceMotion in [false, true]) {
    testWidgets('3D hover tilt respects reduced motion: $reduceMotion', (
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
                  tiltOnHover: true,
                  hoverEffect: PosterHoverEffect.tilt,
                  playOnTap: true,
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
      final playIndicator = find.ancestor(
        of: find.byIcon(FLucideIcons.play),
        matching: find.byType(AnimatedOpacity),
      );
      expect(tester.widget<AnimatedOpacity>(playIndicator).opacity, 0);
      final frameRect = tester.getRect(frame);
      final titleRect = tester.getRect(title);
      final badgeRect = tester.getRect(badge);
      final halfWidth = frameRect.width / 2;
      final halfHeight = frameRect.height / 2;
      final top = Offset(halfWidth, 0);
      final bottom = Offset(halfWidth, frameRect.height);
      final left = Offset(0, halfHeight);
      final right = Offset(frameRect.width, halfHeight);
      Offset project(Offset point) =>
          tester.renderObject<RenderBox>(image).localToGlobal(point);

      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(frameRect.centerRight - const Offset(12, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 60));
      final midRight = project(right).dx;
      await tester.pumpAndSettle();

      expect(tester.widget<AnimatedOpacity>(playIndicator).opacity, 1);
      expect(
        tester.widget<AnimatedOpacity>(playIndicator).child,
        isA<Center>(),
      );

      if (reduceMotion) {
        expect(midRight, frameRect.right);
        expect(tester.getRect(image), frameRect);
        expect(tester.getRect(badge), badgeRect);
      } else {
        // The edge near the cursor comes forward; the other recedes.
        expect(project(right).dx, greaterThan(midRight));
        expect(midRight, greaterThan(frameRect.right));
        expect(project(left).dx, greaterThan(frameRect.left));
        expect(tester.getRect(badge), isNot(badgeRect));
      }
      expect(tester.getRect(frame), frameRect);
      expect(tester.getRect(title), titleRect);

      // Moving within the same card reverses the tilt along both axes.
      await mouse.moveTo(frameRect.topLeft + const Offset(12, 12));
      await tester.pumpAndSettle();
      if (reduceMotion) {
        expect(tester.getRect(image), frameRect);
      } else {
        expect(project(left).dx, lessThan(frameRect.left));
        expect(project(right).dx, lessThan(frameRect.right));
        expect(project(top).dy, lessThan(frameRect.top));
        expect(project(bottom).dy, lessThan(frameRect.bottom));
      }

      await mouse.moveTo(Offset.zero);
      await tester.pump();
      if (!reduceMotion) expect(tester.getRect(image), isNot(frameRect));
      await tester.pumpAndSettle();
      expect(tester.getRect(image), frameRect);
    });
  }

  for (final (width, aspectRatio) in [(220.0, 16 / 9), (100.0, 2 / 3)]) {
    testWidgets(
      'progress bar sits flush on the bottom edge below badges at width $width',
      (tester) async {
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
        final barFinder = find.byType(MediaProgressBar);
        final bar = tester.getRect(barFinder);
        final rating = tester.getRect(find.text('8.4'));
        final duration = tester.getRect(find.text('01:30:00'));
        expect(bar.left, frame.left);
        expect(bar.right, frame.right);
        expect(bar.bottom, frame.bottom);
        expect(bar.height, 4);
        expect(rating.bottom, lessThan(bar.top));
        if (hasPosterAction) {
          final action = tester.getRect(find.byKey(posterActionKey));
          expect(action.right, lessThan(rating.left));
          expect(action.bottom, lessThan(bar.top));
        } else {
          // The badge has 6 px of internal padding and an 8 px artwork inset.
          expect(rating.left, frame.left + 14);
        }
        expect(duration.bottom, lessThan(bar.top));
        expect(
          tester.widget<MediaProgressBar>(barFinder).value,
          closeTo(1 / 3, 0.001),
        );
        final fill = tester.widget<FractionallySizedBox>(
          find.descendant(
            of: barFinder,
            matching: find.byType(FractionallySizedBox),
          ),
        );
        expect(fill.widthFactor, closeTo(1 / 3, 0.001));
        await tester.tapAt(bar.center);
        expect(activations, 1);
        expect(tester.takeException(), isNull);
      },
    );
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
    expect(find.byType(MediaProgressBar), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(activations, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('poster hover effects respond to pointer hover as configured', (
    tester,
  ) async {
    Future<void> pumpCard(PosterHoverEffect effect) => tester.pumpWidget(
      MaterialApp(
        home: FTheme(
          data: createAppTheme(
            const AppSettings(),
            brightness: Brightness.dark,
            touch: false,
          ),
          child: PosterHoverEffectScope(
            effect: effect,
            child: Align(
              child: SizedBox(
                width: 200,
                child: MediaPreviewCard(
                  item: const MediaItem(
                    id: 'movie',
                    name: 'Movie',
                    type: MediaType.movie,
                    runtime: Duration(minutes: 90),
                  ),
                  tiltOnHover: true,
                  onTap: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);

    // None: no transform or overlay.
    await pumpCard(PosterHoverEffect.none);
    final frameRect = tester.getRect(find.byType(AspectRatio));
    await mouse.moveTo(frameRect.center);
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(MediaImage)), frameRect);
    expect(find.byKey(const ValueKey('poster-hover-gloss')), findsNothing);
    expect(find.byKey(const ValueKey('poster-hover-glow')), findsNothing);

    // Zoom: artwork scales while badge stays in place.
    await mouse.moveTo(Offset.zero);
    await pumpCard(PosterHoverEffect.zoom);
    final badgeBeforeZoom = tester.getRect(find.text('01:30:00'));
    await mouse.moveTo(frameRect.center);
    await tester.pumpAndSettle();
    expect(
      tester.widget<AnimatedScale>(find.byType(AnimatedScale)).scale,
      1.06,
    );
    expect(tester.getRect(find.text('01:30:00')), badgeBeforeZoom);

    // Lift: card lifts upward and scales slightly.
    await mouse.moveTo(Offset.zero);
    await pumpCard(PosterHoverEffect.lift);
    await mouse.moveTo(frameRect.center);
    await tester.pumpAndSettle();
    final liftedRect = tester.getRect(find.byType(MediaImage));
    expect(liftedRect.top, lessThan(frameRect.top));
    expect(liftedRect.width, greaterThan(frameRect.width));

    // Tilt: 3D tilt without gloss overlay.
    await mouse.moveTo(Offset.zero);
    await pumpCard(PosterHoverEffect.tilt);
    await mouse.moveTo(frameRect.centerRight - const Offset(10, 0));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(MediaImage)), isNot(frameRect));
    expect(find.byKey(const ValueKey('poster-hover-gloss')), findsNothing);

    // TiltGloss: 3D tilt plus gloss overlay.
    await mouse.moveTo(Offset.zero);
    await pumpCard(PosterHoverEffect.tiltGloss);
    await mouse.moveTo(frameRect.centerRight - const Offset(10, 0));
    await tester.pumpAndSettle();
    final gloss = tester.widget<AnimatedOpacity>(
      find.byKey(const ValueKey('poster-hover-gloss')),
    );
    expect(gloss.opacity, 1);

    // Glow: primary border fades in without shifting the image.
    await mouse.moveTo(Offset.zero);
    await pumpCard(PosterHoverEffect.glow);
    await mouse.moveTo(frameRect.center);
    await tester.pumpAndSettle();
    expect(tester.getRect(find.byType(MediaImage)), frameRect);
    final glowBox = tester.widget<AnimatedContainer>(
      find.byKey(const ValueKey('poster-hover-glow')),
    );
    final glowBorder = (glowBox.decoration! as BoxDecoration).border! as Border;
    expect(glowBorder.top.color.a, greaterThan(0.5));
  });
}
