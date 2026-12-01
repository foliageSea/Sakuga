import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:material_ui/material_ui.dart' show CircularProgressIndicator;

import '../core/images/artwork_cache.dart';

/// A remote artwork frame: cached on disk, faded in, with a placeholder behind.
class MediaImage extends StatelessWidget {
  const MediaImage({
    required this.url,
    required this.headers,
    this.icon = FLucideIcons.film,
    this.fit = BoxFit.cover,
    super.key,
  });

  final String? url;
  final Map<String, String> headers;
  final IconData icon;
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    final url = this.url;
    if (url == null) return MediaPlaceholder(icon: icon);
    return CachedNetworkImage(
      imageUrl: url,
      httpHeaders: headers,
      cacheKey: artworkCacheKey(url, headers),
      cacheManager: ArtworkCacheManager.instance,
      fit: fit,
      useOldImageOnUrlChange: true,
      fadeInDuration: const Duration(milliseconds: 200),
      fadeOutDuration: Duration.zero,
      placeholder: (_, _) => MediaPlaceholder(icon: icon),
      errorWidget: (_, _, _) => MediaPlaceholder(icon: icon),
    );
  }
}

class MediaPlaceholder extends StatelessWidget {
  const MediaPlaceholder({this.icon = FLucideIcons.film, super.key});

  final IconData icon;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: context.theme.colors.muted,
    child: Center(
      child: Icon(icon, color: context.theme.colors.mutedForeground),
    ),
  );
}

/// Softens artwork behind the overlaid title bar without obscuring it.
class BannerChromeScrim extends StatelessWidget {
  const BannerChromeScrim({
    required this.inset,
    this.horizontalBleed = 0,
    super.key,
  });

  final double inset;
  final double horizontalBleed;

  @override
  Widget build(BuildContext context) => Positioned(
    top: 0,
    left: -horizontalBleed,
    right: -horizontalBleed,
    height: inset * 2.5,
    child: const IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x59000000), Color(0x00000000)],
          ),
        ),
      ),
    ),
  );
}

/// Fades a desktop banner into its ambient background without changing its
/// layout size or leaving a visible line at a fractional pixel boundary.
class BannerBottomFade extends StatelessWidget {
  const BannerBottomFade({required this.child, super.key});

  static const _fadeHeight = 24.0;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Extend the mask past the content so its last physical pixel is masked
    // even when the banner ends between device pixels.
    const overscan = 2.0;
    return Stack(
      alignment: Alignment.topLeft,
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        Positioned.fill(
          bottom: -overscan,
          child: ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (bounds) {
              final end = (bounds.height - 2 * overscan).clamp(
                0.0,
                double.infinity,
              );
              final start = (bounds.height - overscan - _fadeHeight).clamp(
                0.0,
                end,
              );
              // Ramp in and out gently so neither edge reads as a stripe.
              return LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: const [
                  Color(0xFFFFFFFF),
                  Color(0xD7FFFFFF),
                  Color(0x80FFFFFF),
                  Color(0x28FFFFFF),
                  Color(0x00FFFFFF),
                ],
                stops: [
                  for (final t in [0.0, 0.25, 0.5, 0.75, 1.0])
                    (start + (end - start) * t) / bounds.height,
                ],
              ).createShader(bounds);
            },
            child: Padding(
              padding: const EdgeInsets.only(bottom: overscan),
              child: child,
            ),
          ),
        ),
      ],
    );
  }
}

/// Builds the [Hero] tag shared between a library poster card and the detail
/// page's poster frame.
Object posterHeroTag(String itemId) => ('library-poster', itemId);

/// Wraps a poster frame so it flies between a library card and the detail
/// page when pushing or popping the detail route.
class PosterHero extends StatelessWidget {
  const PosterHero({
    required this.tag,
    required this.borderRadius,
    required this.child,
    this.inPlaceBuilder,
    super.key,
  });

  final Object? tag;
  final BorderRadius borderRadius;
  final Widget child;

  /// Adds decoration or transforms in place, without carrying them into flight.
  final Widget Function(Widget poster)? inPlaceBuilder;

  @override
  Widget build(BuildContext context) {
    final tag = this.tag;
    final framed = ClipRRect(
      key: tag == null ? null : ValueKey(('poster-hero-frame', tag)),
      borderRadius: borderRadius,
      child: child,
    );
    final inPlace = inPlaceBuilder?.call(framed) ?? framed;
    if (tag == null) return inPlace;
    return Hero(
      tag: tag,
      transitionOnUserGestures: true,
      flightShuttleBuilder: _flightShuttle,
      child: _PosterHeroContent(poster: framed, inPlace: inPlace),
    );
  }

  /// Reuse the departing poster without carrying its tilt or badges into flight.
  static Widget _flightShuttle(
    BuildContext flightContext,
    Animation<double> animation,
    HeroFlightDirection flightDirection,
    BuildContext fromHeroContext,
    BuildContext toHeroContext,
  ) {
    final child = (fromHeroContext.widget as Hero).child;
    return child is _PosterHeroContent ? child.poster : child;
  }
}

class _PosterHeroContent extends StatelessWidget {
  const _PosterHeroContent({required this.poster, required this.inPlace});

  final Widget poster;
  final Widget inPlace;

  @override
  Widget build(BuildContext context) => inPlace;
}

/// A compact, determinate playback indicator over card artwork.
class MediaProgressRing extends StatelessWidget {
  const MediaProgressRing({required this.value, super.key});

  final double value;

  @override
  Widget build(BuildContext context) => IgnorePointer(
    child: SizedBox.square(
      dimension: 24,
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: CircularProgressIndicator(
          value: value.clamp(0.0, 1.0),
          color: context.theme.colors.primary,
          backgroundColor: const Color(0x55FFFFFF),
          strokeWidth: 2.5,
          strokeAlign: CircularProgressIndicator.strokeAlignInside,
          strokeCap: StrokeCap.round,
          trackGap: 0,
          padding: EdgeInsets.zero,
        ),
      ),
    ),
  );
}
