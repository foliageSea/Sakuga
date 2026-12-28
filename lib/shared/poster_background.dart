import 'dart:async';
import 'dart:ui';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../core/images/artwork_cache.dart';
import '../core/images/local_file_image.dart';
import '../features/downloads/offline_poster_image_stub.dart'
    if (dart.library.io) '../features/downloads/offline_poster_image_io.dart'
    as offline_img;

/// Remote or local-file poster artwork used for the ambient window background
/// on home, library, downloads, and detail views.
@immutable
class PosterBackground {
  const PosterBackground({
    required this.url,
    required this.headers,
    this.filePath,
  });

  const PosterBackground.file(String path)
    : url = '',
      headers = const {},
      filePath = path;

  final String url;
  final Map<String, String> headers;
  final String? filePath;

  String get identity =>
      filePath != null && filePath!.isNotEmpty ? filePath! : url;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PosterBackground &&
          url == other.url &&
          filePath == other.filePath &&
          mapEquals(headers, other.headers);

  @override
  int get hashCode => Object.hash(
    url,
    filePath,
    Object.hashAllUnordered(
      headers.entries.map((entry) => Object.hash(entry.key, entry.value)),
    ),
  );
}

/// Marks a subtree whose ancestor window shell owns a [PosterWindowBackground],
/// and exposes whether an ambient poster background is currently active.
class WindowPosterBackgroundScope extends InheritedWidget {
  const WindowPosterBackgroundScope({
    required this.active,
    this.shellHosted = false,
    this.background,
    this.windowSize,
    this.chromeOffset = Offset.zero,
    this.sidebarBlurSigma = 64,
    required super.child,
    super.key,
  });

  final bool active;
  final bool shellHosted;
  final PosterBackground? background;
  final Size? windowSize;
  final Offset chromeOffset;
  final double sidebarBlurSigma;

  static WindowPosterBackgroundScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<WindowPosterBackgroundScope>();

  /// Whether an ancestor paints a [PosterWindowBackground].
  static bool hasHost(BuildContext context) => maybeOf(context) != null;

  /// Whether the enclosing [AppShell] owns the mobile header and window
  /// background.
  static bool hasShell(BuildContext context) =>
      maybeOf(context)?.shellHosted ?? false;

  /// Whether an ambient poster background is currently displayed.
  static bool isActive(BuildContext context) =>
      maybeOf(context)?.active ?? false;

  @override
  bool updateShouldNotify(WindowPosterBackgroundScope oldWidget) =>
      active != oldWidget.active ||
      shellHosted != oldWidget.shellHosted ||
      background != oldWidget.background ||
      windowSize != oldWidget.windowSize ||
      chromeOffset != oldWidget.chromeOffset ||
      sidebarBlurSigma != oldWidget.sidebarBlurSigma;
}

/// Vertical scrim painted over the blurred poster in both the window background
/// (including the sidebar) and scrolled immersive chrome bars.
LinearGradient posterWindowScrimGradient(FColors colors) {
  final dark = colors.brightness == Brightness.dark;
  return LinearGradient(
    begin: Alignment.topCenter,
    end: Alignment.bottomCenter,
    colors: [
      colors.background.withValues(alpha: dark ? 0.62 : 0.64),
      colors.background.withValues(alpha: 0.78),
    ],
  );
}

/// Full-window ambient background: renders [background] stretched across the
/// viewport behind a Gaussian blur scrim so foreground chrome and text stay
/// legible in both light and dark themes.
class PosterWindowBackground extends StatefulWidget {
  const PosterWindowBackground({
    required this.background,
    this.blurSigma = 20,
    this.sidebarBlurSigma = 64,
    this.sidebarWidth = 0,
    this.routeRadius = Radius.zero,
    this.fadeInDuration = const Duration(milliseconds: 300),
    this.fadeOutDuration = const Duration(milliseconds: 260),
    super.key,
  });

  final PosterBackground? background;

  /// Blur for the route and its integrated title bar, independent of the sidebar.
  final double blurSigma;
  final double sidebarBlurSigma;
  final double sidebarWidth;

  /// The route's top-left radius when a sidebar is present.
  final Radius routeRadius;
  final Duration fadeInDuration;
  final Duration fadeOutDuration;

  @override
  State<PosterWindowBackground> createState() => _PosterWindowBackgroundState();
}

class _PosterWindowBackgroundState extends State<PosterWindowBackground>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.fadeInDuration,
    reverseDuration: widget.fadeOutDuration,
    value: widget.background == null ? 0 : 1,
  )..addStatusListener(_handleStatus);

  late final CurvedAnimation _animation = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  late PosterBackground? _current = widget.background;
  PosterBackground? _outgoing;
  bool _currentReady = false;
  bool _reduceMotion = false;
  Timer? _outgoingReleaseTimer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  }

  @override
  void didUpdateWidget(covariant PosterWindowBackground oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fadeInDuration != widget.fadeInDuration) {
      _controller.duration = widget.fadeInDuration;
    }
    if (oldWidget.fadeOutDuration != widget.fadeOutDuration) {
      _controller.reverseDuration = widget.fadeOutDuration;
    }
    final next = widget.background;
    if (next == oldWidget.background) return;
    _outgoingReleaseTimer?.cancel();
    _outgoingReleaseTimer = null;

    if (next == null) {
      _outgoing = null;
      _currentReady = false;
      if (_reduceMotion || _current == null) {
        _current = null;
        _controller.value = 0;
      } else {
        _controller.reverse();
      }
      return;
    }

    if (_reduceMotion) {
      _outgoing = null;
      _current = next;
      _currentReady = true;
      _controller.value = 1;
    } else if (_current?.identity == next.identity) {
      _outgoing = null;
      _current = next;
      _controller.forward();
    } else {
      _outgoing = _controller.value > 0 ? _current : null;
      _current = next;
      _currentReady = false;
      _controller.forward(from: 0);
    }
  }

  void _markCurrentReady(String identity) {
    if (_current?.identity != identity || _currentReady) return;
    _currentReady = true;
    if (_outgoing == null || !_controller.isCompleted) return;
    _scheduleClearOutgoing();
  }

  void _scheduleClearOutgoing() {
    if (_outgoingReleaseTimer != null || _outgoing == null) return;
    if (_reduceMotion) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted && _outgoing != null) {
          setState(() => _outgoing = null);
        }
      });
      return;
    }
    // imageBuilder reports the first frame before the image's 200ms fade-in
    // finishes. Keep the previous artwork through that inner transition, even
    // when the outer animation has already completed.
    _outgoingReleaseTimer = Timer(const Duration(milliseconds: 220), () {
      _outgoingReleaseTimer = null;
      if (mounted && _outgoing != null) {
        setState(() => _outgoing = null);
      }
    });
  }

  void _handleStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && widget.background == null) {
      if (_current != null || _outgoing != null) {
        setState(() {
          _current = null;
          _outgoing = null;
          _currentReady = false;
        });
      }
    } else if (status == AnimationStatus.completed &&
        _outgoing != null &&
        _currentReady) {
      _scheduleClearOutgoing();
    }
  }

  @override
  void dispose() {
    _outgoingReleaseTimer?.cancel();
    _animation.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    final current = _current;
    if (current == null) {
      return ColoredBox(
        key: const ValueKey('window-poster-background'),
        color: colors.background,
      );
    }
    return RepaintBoundary(
      key: const ValueKey('window-poster-background'),
      child: ClipRect(
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: colors.background),
            if (_outgoing case final outgoing?)
              _PosterArtworkLayer(
                key: ValueKey(('outgoing', outgoing.identity)),
                background: outgoing,
              ),
            FadeTransition(
              opacity: _animation,
              child: _PosterArtworkLayer(
                key: ValueKey(current.identity),
                background: current,
                onSettled: () => _markCurrentReady(current.identity),
              ),
            ),
            LayoutBuilder(
              builder: (context, constraints) {
                final hasSidebar = widget.sidebarWidth > 0;
                final routeRect = Rect.fromLTRB(
                  hasSidebar ? widget.sidebarWidth : 0,
                  0,
                  constraints.maxWidth,
                  constraints.maxHeight,
                );
                // All regions sample the same artwork without compounding blur.
                return BackdropGroup(
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      for (final (region, sigma, key) in [
                        if (hasSidebar)
                          (
                            _PosterRegion.sidebar,
                            widget.sidebarBlurSigma,
                            'window-poster-sidebar-blur-mask',
                          ),
                        (
                          _PosterRegion.route,
                          widget.blurSigma,
                          'window-poster-blur-mask',
                        ),
                      ])
                        ClipPath(
                          clipper: _PosterRegionClipper(
                            region: region,
                            routeRect: routeRect,
                            radius: hasSidebar
                                ? widget.routeRadius
                                : Radius.zero,
                          ),
                          child: BackdropFilter.grouped(
                            key: ValueKey(key),
                            filter: ImageFilter.blur(
                              sigmaX: sigma,
                              sigmaY: sigma,
                              tileMode: TileMode.clamp,
                            ),
                            child: const SizedBox.expand(),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
            // Paint the scrim above all backdrop filters so the route blur
            // cannot sample the sidebar's scrim across the boundary.
            DecoratedBox(
              key: const ValueKey('window-poster-scrim'),
              decoration: BoxDecoration(
                gradient: posterWindowScrimGradient(colors),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Clipped slice of the sidebar's ambient poster backdrop aligned to the
/// enclosing window, so scrolled immersive title bars match the sidebar's
/// blur and darkening without double-scrimming.
class PosterChromeBackdrop extends StatefulWidget {
  const PosterChromeBackdrop({
    required this.background,
    required this.windowSize,
    this.offset = Offset.zero,
    this.blurSigma = 64,
    this.fadeInDuration = const Duration(milliseconds: 300),
    this.fadeOutDuration = const Duration(milliseconds: 260),
    super.key,
  });

  final PosterBackground background;
  final Size windowSize;
  final Offset offset;
  final double blurSigma;
  final Duration fadeInDuration;
  final Duration fadeOutDuration;

  @override
  State<PosterChromeBackdrop> createState() => _PosterChromeBackdropState();
}

class _PosterChromeBackdropState extends State<PosterChromeBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.fadeInDuration,
    reverseDuration: widget.fadeOutDuration,
    value: 1,
  )..addStatusListener(_handleStatus);

  late final CurvedAnimation _animation = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeInCubic,
  );

  late PosterBackground _current = widget.background;
  PosterBackground? _outgoing;
  bool _currentReady = false;
  bool _reduceMotion = false;
  Timer? _outgoingReleaseTimer;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  }

  @override
  void didUpdateWidget(covariant PosterChromeBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fadeInDuration != widget.fadeInDuration) {
      _controller.duration = widget.fadeInDuration;
    }
    if (oldWidget.fadeOutDuration != widget.fadeOutDuration) {
      _controller.reverseDuration = widget.fadeOutDuration;
    }
    final next = widget.background;
    if (next == oldWidget.background) return;
    _outgoingReleaseTimer?.cancel();
    _outgoingReleaseTimer = null;

    if (_reduceMotion) {
      _outgoing = null;
      _current = next;
      _currentReady = true;
      _controller.value = 1;
    } else if (_current.identity == next.identity) {
      _outgoing = null;
      _current = next;
      _controller.forward();
    } else {
      _outgoing = _controller.value > 0 ? _current : null;
      _current = next;
      _currentReady = false;
      _controller.forward(from: 0);
    }
  }

  void _markCurrentReady(String identity) {
    if (_current.identity != identity || _currentReady) return;
    _currentReady = true;
    if (_outgoing == null || !_controller.isCompleted) return;
    _scheduleClearOutgoing();
  }

  void _scheduleClearOutgoing() {
    if (_outgoingReleaseTimer != null || _outgoing == null) return;
    if (_reduceMotion) {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (mounted && _outgoing != null) {
          setState(() => _outgoing = null);
        }
      });
      return;
    }
    _outgoingReleaseTimer = Timer(const Duration(milliseconds: 220), () {
      _outgoingReleaseTimer = null;
      if (mounted && _outgoing != null) {
        setState(() => _outgoing = null);
      }
    });
  }

  void _handleStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed &&
        _outgoing != null &&
        _currentReady) {
      _scheduleClearOutgoing();
    }
  }

  @override
  void dispose() {
    _outgoingReleaseTimer?.cancel();
    _animation.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return OverflowBox(
      alignment: Alignment.topLeft,
      minWidth: widget.windowSize.width,
      maxWidth: widget.windowSize.width,
      minHeight: widget.windowSize.height,
      maxHeight: widget.windowSize.height,
      child: Transform.translate(
        offset: -widget.offset,
        child: SizedBox(
          width: widget.windowSize.width,
          height: widget.windowSize.height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              ImageFiltered(
                key: const ValueKey('immersive-chrome-poster-blur'),
                imageFilter: ImageFilter.blur(
                  sigmaX: widget.blurSigma,
                  sigmaY: widget.blurSigma,
                  tileMode: TileMode.clamp,
                ),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(color: colors.background),
                    if (_outgoing case final outgoing?)
                      _PosterArtworkLayer(
                        key: ValueKey(('chrome-outgoing', outgoing.identity)),
                        background: outgoing,
                      ),
                    FadeTransition(
                      opacity: _animation,
                      child: _PosterArtworkLayer(
                        key: ValueKey(('chrome', _current.identity)),
                        background: _current,
                        onSettled: () => _markCurrentReady(_current.identity),
                      ),
                    ),
                  ],
                ),
              ),
              DecoratedBox(
                key: const ValueKey('immersive-chrome-poster-scrim'),
                decoration: BoxDecoration(
                  gradient: posterWindowScrimGradient(colors),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

enum _PosterRegion { sidebar, route }

class _PosterRegionClipper extends CustomClipper<Path> {
  const _PosterRegionClipper({
    required this.region,
    required this.routeRect,
    required this.radius,
  });

  final _PosterRegion region;
  final Rect routeRect;
  final Radius radius;

  @override
  Path getClip(Size size) {
    final route = Path()
      ..addRRect(RRect.fromRectAndCorners(routeRect, topLeft: radius));
    return switch (region) {
      // Include the route's outer corner so no unfiltered artwork shows through.
      _PosterRegion.sidebar => Path.combine(
        PathOperation.difference,
        Path()..addRect(Offset.zero & size),
        route,
      ),
      _PosterRegion.route => route,
    };
  }

  @override
  bool shouldReclip(_PosterRegionClipper oldClipper) =>
      region != oldClipper.region ||
      routeRect != oldClipper.routeRect ||
      radius != oldClipper.radius;
}

class _PosterArtworkLayer extends StatelessWidget {
  const _PosterArtworkLayer({
    required this.background,
    this.onSettled,
    super.key,
  });

  final PosterBackground background;
  final VoidCallback? onSettled;

  @override
  Widget build(BuildContext context) => Transform.scale(
    scale: 1.1,
    child: background.filePath != null && background.filePath!.isNotEmpty
        ? offline_img.buildOfflinePosterImage(
            context,
            filePath: background.filePath,
            fallback: const SizedBox.expand(),
            onFrame: onSettled,
          )
        : kIsWeb
        ? Image.network(
            background.url,
            fit: BoxFit.cover,
            frameBuilder: (_, child, frame, _) {
              if (frame != null) onSettled?.call();
              return child;
            },
            errorBuilder: (_, _, _) {
              onSettled?.call();
              return const SizedBox.expand();
            },
          )
        : localFileImageProvider(background.url) != null
        ? Image(
            image: localFileImageProvider(background.url)!,
            fit: BoxFit.cover,
            frameBuilder: (_, child, frame, _) {
              if (frame != null) onSettled?.call();
              return child;
            },
            errorBuilder: (_, _, _) {
              onSettled?.call();
              return const SizedBox.expand();
            },
          )
        : CachedNetworkImage(
            imageUrl: background.url,
            httpHeaders: background.headers,
            cacheKey: artworkCacheKey(background.url, background.headers),
            cacheManager: ArtworkCacheManager.instance,
            fit: BoxFit.cover,
            useOldImageOnUrlChange: true,
            fadeInDuration: const Duration(milliseconds: 200),
            fadeOutDuration: Duration.zero,
            imageBuilder: (context, imageProvider) {
              onSettled?.call();
              return Image(image: imageProvider, fit: BoxFit.cover);
            },
            placeholder: (_, _) => const SizedBox.expand(),
            errorWidget: (_, _, _) {
              onSettled?.call();
              return const SizedBox.expand();
            },
          ),
  );
}
