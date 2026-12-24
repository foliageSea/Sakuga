import 'dart:async';
import 'dart:io';
import 'dart:ui' show ImageFilter, TileMode;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:forui/forui.dart';
import 'package:sakuga/shared/immersive.dart';
import 'package:sakuga/shared/poster_background.dart';

PosterBackground _poster(String name) => PosterBackground(
  url: 'https://poster-background.test/$name.jpg',
  headers: const {},
);

Future<void> _show(
  WidgetTester tester,
  PosterBackground? background, {
  bool disableAnimations = false,
  double sidebarWidth = 0,
  Radius routeRadius = Radius.zero,
}) => tester.pumpWidget(
  MediaQuery(
    data: MediaQueryData(disableAnimations: disableAnimations),
    child: Directionality(
      textDirection: TextDirection.ltr,
      child: FTheme(
        data: FTheme.neutral.light.touch,
        child: PosterWindowBackground(
          background: background,
          sidebarWidth: sidebarWidth,
          routeRadius: routeRadius,
          sidebarBlurSigma: 48,
        ),
      ),
    ),
  ),
);

Path _blurPath(WidgetTester tester, String key, double sigma) {
  final finder = find.byKey(ValueKey(key));
  final filter = tester.widget<BackdropFilter>(finder);
  expect(
    filter.filter,
    ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: TileMode.clamp),
  );
  final clip = tester.widget<ClipPath>(
    find.ancestor(of: finder, matching: find.byType(ClipPath)),
  );
  return clip.clipper!.getClip(tester.getSize(finder));
}

Finder _outgoing(PosterBackground background) =>
    find.byKey(ValueKey(('outgoing', background.url)));

double _opacity(WidgetTester tester, PosterBackground background) => tester
    .widget<FadeTransition>(
      find.ancestor(
        of: find.byKey(ValueKey(background.url)),
        matching: find.byType(FadeTransition),
      ),
    )
    .opacity
    .value;

VoidCallback _readyCallback(WidgetTester tester, PosterBackground background) {
  final image = find.descendant(
    of: find.byKey(ValueKey(background.url)),
    matching: find.byType(CachedNetworkImage),
  );
  final widget = tester.widget<CachedNetworkImage>(image);
  final context = tester.element(image);
  expect(widget.fadeInDuration, const Duration(milliseconds: 200));
  // Calling the real builder signals its first frame without loading an image.
  // The returned Image is deliberately not mounted.
  return () => widget.imageBuilder!(context, const AssetImage('unused'));
}

// Keep actual requests pending: Flutter's default HTTP 400 would otherwise mark
// artwork settled through errorWidget before the controlled ready callback.
class _PendingHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) => _PendingHttpClient();
}

class _PendingHttpClient implements HttpClient {
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _PendingHttpRequest();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _PendingHttpRequest implements HttpClientRequest {
  @override
  final HttpHeaders headers = _PendingHttpHeaders();

  @override
  Future<void> addStream(Stream<List<int>> stream) => stream.drain<void>();

  @override
  Future<HttpClientResponse> close() => Completer<HttpClientResponse>().future;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _PendingHttpHeaders implements HttpHeaders {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides? previousOverrides;

  setUp(() {
    previousOverrides = HttpOverrides.current;
    HttpOverrides.global = _PendingHttpOverrides();
  });

  tearDown(() {
    HttpOverrides.global = previousOverrides;
  });

  testWidgets('desktop sidebar and route each extend to the window top', (
    tester,
  ) async {
    final poster = _poster('regions');
    for (final width in [76.0, 200.0]) {
      await _show(
        tester,
        poster,
        sidebarWidth: width,
        routeRadius: const Radius.circular(12),
      );
      expect(find.byType(BackdropFilter), findsNWidgets(2));
      expect(
        find.descendant(
          of: find.byType(BackdropFilter),
          matching: find.byType(DecoratedBox),
        ),
        findsNothing,
      );
      expect(find.byKey(const ValueKey('window-poster-scrim')), findsOneWidget);
      final sidebar = _blurPath(tester, 'window-poster-sidebar-blur-mask', 48);
      final route = _blurPath(tester, 'window-poster-blur-mask', 20);
      final size = tester.getSize(find.byType(PosterWindowBackground));
      expect(
        route.getBounds(),
        Rect.fromLTRB(width, 0, size.width, size.height),
      );

      for (final (point, belongsToSidebar) in [
        (Offset(width - 1, 1), true),
        (Offset(width + 1, 1), true), // Outside the rounded route corner.
        (Offset(width + 30, 1), false), // Integrated title bar above the route.
        (Offset(width - 1, 100), true),
        (Offset(width + 1, 100), false),
        (Offset(1, size.height - 1), true),
        (Offset(size.width - 1, size.height - 1), false),
      ]) {
        final reason = 'Point $point at sidebar width $width';
        expect(sidebar.contains(point), belongsToSidebar, reason: reason);
        expect(route.contains(point), !belongsToSidebar, reason: reason);
      }
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('route blur covers the whole window without a sidebar', (
    tester,
  ) async {
    await _show(
      tester,
      _poster('no-sidebar'),
      routeRadius: const Radius.circular(12),
    );
    expect(find.byType(BackdropFilter), findsOneWidget);
    final route = _blurPath(tester, 'window-poster-blur-mask', 20);
    final size = tester.getSize(find.byType(PosterWindowBackground));
    expect(route.getBounds(), Offset.zero & size);
    for (final point in [
      const Offset(1, 1),
      Offset(size.width - 1, 1),
      Offset(1, size.height - 1),
      Offset(size.width - 1, size.height - 1),
    ]) {
      expect(route.contains(point), isTrue, reason: 'Point $point');
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'ready just before outer completion retains outgoing for inner fade',
    (tester) async {
      final a = _poster('before-a');
      final b = _poster('before-b');
      await _show(tester, a);
      _readyCallback(tester, a)();
      await _show(tester, b);
      await tester.pump(const Duration(milliseconds: 256));
      expect(_opacity(tester, b), allOf(greaterThan(0), lessThan(1)));
      final ready = _readyCallback(tester, b);
      ready();

      await tester.pump(const Duration(milliseconds: 45));
      expect(_opacity(tester, b), 1);
      // B's inner fade has run for only 45ms when the outer fade completes.
      expect(_outgoing(a), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 100));
      ready(); // Rebuilding an already ready image must not extend the timer.
      await _show(tester, b);
      await tester.pump(const Duration(milliseconds: 119));
      expect(_outgoing(a), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1));
      expect(_outgoing(a), findsNothing);
      expect(find.byKey(ValueKey(b.url)), findsOneWidget);
    },
  );

  testWidgets(
    'ready after outer completion starts a full protection interval',
    (tester) async {
      final a = _poster('after-a');
      final b = _poster('after-b');
      await _show(tester, a);
      await _show(tester, b);
      await tester.pump(const Duration(milliseconds: 600));
      expect(_opacity(tester, b), 1);
      expect(_outgoing(a), findsOneWidget);

      final ready = _readyCallback(tester, b);
      ready();
      await tester.pump(const Duration(milliseconds: 100));
      ready();
      await tester.pump(const Duration(milliseconds: 119));
      expect(_outgoing(a), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1));
      expect(_outgoing(a), findsNothing);
    },
  );

  testWidgets('A to B to C cancels B release and ignores stale B readiness', (
    tester,
  ) async {
    final a = _poster('rapid-a');
    final b = _poster('rapid-b');
    final c = _poster('rapid-c');
    await _show(tester, a);
    await _show(tester, b);
    await tester.pump(const Duration(milliseconds: 256));
    final readyB = _readyCallback(tester, b);
    readyB();
    await tester.pump(const Duration(milliseconds: 45));
    await tester.pump(const Duration(milliseconds: 100));
    await _show(tester, c);
    expect(_outgoing(a), findsNothing);
    expect(_outgoing(b), findsOneWidget);

    readyB();
    // This crosses the old t=520 release deadline while C is still fading.
    await tester.pump(const Duration(milliseconds: 120));
    expect(_opacity(tester, c), allOf(greaterThan(0), lessThan(1)));
    expect(_outgoing(b), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 181));
    expect(_opacity(tester, c), 1);
    expect(_outgoing(b), findsOneWidget);
    _readyCallback(tester, c)();
    await tester.pump(const Duration(milliseconds: 219));
    expect(_outgoing(b), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1));
    expect(_outgoing(b), findsNothing);
  });

  testWidgets(
    'clearing during protection cancels release and finishes fade out',
    (tester) async {
      final a = _poster('clear-a');
      final b = _poster('clear-b');
      await _show(tester, a);
      await _show(tester, b);
      _readyCallback(tester, b)();
      await tester.pump(const Duration(milliseconds: 301));
      await tester.pump(const Duration(milliseconds: 100));
      await _show(tester, null);
      expect(_outgoing(a), findsNothing);
      await tester.pump(const Duration(milliseconds: 120));
      expect(_opacity(tester, b), allOf(greaterThan(0), lessThan(1)));
      await tester.pump(const Duration(milliseconds: 141));
      expect(find.byType(CachedNetworkImage), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'disableAnimations switches and clears without outgoing or delay',
    (tester) async {
      final a = _poster('disabled-a');
      final b = _poster('disabled-b');
      await _show(tester, a, disableAnimations: true);
      await _show(tester, b, disableAnimations: true);
      expect(_outgoing(a), findsNothing);
      expect(_opacity(tester, b), 1);
      _readyCallback(tester, b)();
      await _show(tester, null, disableAnimations: true);
      expect(find.byType(CachedNetworkImage), findsNothing);
      await tester.pump(const Duration(milliseconds: 220));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('disposing during protection cancels the pending release', (
    tester,
  ) async {
    final a = _poster('dispose-a');
    final b = _poster('dispose-b');
    await _show(tester, a);
    await _show(tester, b);
    _readyCallback(tester, b)();
    await tester.pump(const Duration(milliseconds: 301));
    expect(_outgoing(a), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 220));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'scrolled immersive chrome matches sidebar blur and scrim when poster background is active',
    (tester) async {
      const windowSize = Size(1280, 720);
      const chromeOffset = Offset(76, 0);
      final poster = _poster('chrome-match');
      for (final theme in [
        FTheme.neutral.dark.desktop,
        FTheme.neutral.light.desktop,
      ]) {
        final container = ProviderContainer();
        addTearDown(container.dispose);

        await tester.pumpWidget(
          UncontrolledProviderScope(
            key: ValueKey(theme.colors.brightness),
            container: container,
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: FTheme(
                data: theme,
                child: WindowPosterBackgroundScope(
                  active: true,
                  shellHosted: true,
                  background: poster,
                  windowSize: windowSize,
                  chromeOffset: chromeOffset,
                  sidebarBlurSigma: 64,
                  child: Align(
                    alignment: Alignment.topLeft,
                    child: SizedBox(
                      width: windowSize.width - chromeOffset.dx,
                      height: 48,
                      child: ImmersiveChrome(
                        route: '/home',
                        overArtworkTheme: FTheme.neutral.dark.desktop,
                        child: const SizedBox.expand(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        container.read(immersiveScrolledProvider('/home').notifier).set(true);
        await tester.pumpAndSettle();

        final backdrop = tester.widget<PosterChromeBackdrop>(
          find.byType(PosterChromeBackdrop),
        );
        expect(backdrop.background, poster);
        expect(backdrop.windowSize, windowSize);
        expect(backdrop.offset, chromeOffset);
        expect(backdrop.blurSigma, 64);

        final blur = tester.widget<ImageFiltered>(
          find.byKey(const ValueKey('immersive-chrome-poster-blur')),
        );
        expect(
          blur.imageFilter,
          ImageFilter.blur(sigmaX: 64, sigmaY: 64, tileMode: TileMode.clamp),
        );

        final scrim = tester.widget<DecoratedBox>(
          find.byKey(const ValueKey('immersive-chrome-poster-scrim')),
        );
        final decoration = scrim.decoration as BoxDecoration;
        expect(decoration.gradient, posterWindowScrimGradient(theme.colors));
        expect(find.byType(BackdropFilter), findsNothing);
        expect(tester.takeException(), isNull);
      }
    },
  );

  testWidgets(
    'scrolled immersive chrome falls back to frosted backdrop without poster background',
    (tester) async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: FTheme(
              data: FTheme.neutral.dark.desktop,
              child: WindowPosterBackgroundScope(
                active: false,
                shellHosted: true,
                windowSize: const Size(1280, 720),
                child: SizedBox(
                  width: 1200,
                  height: 48,
                  child: ImmersiveChrome(
                    route: '/library/1',
                    overArtworkTheme: FTheme.neutral.dark.desktop,
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      container
          .read(immersiveScrolledProvider('/library/1').notifier)
          .set(true);
      await tester.pumpAndSettle();

      expect(find.byType(PosterChromeBackdrop), findsNothing);
      expect(find.byType(BackdropFilter), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
