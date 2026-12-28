import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../core/images/artwork_cache.dart';
import '../core/images/local_file_image.dart';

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
    if (kIsWeb) {
      return Image.network(
        url,
        fit: fit,
        gaplessPlayback: true,
        frameBuilder: (_, child, frame, _) =>
            frame == null ? MediaPlaceholder(icon: icon) : child,
        errorBuilder: (_, _, _) => MediaPlaceholder(icon: icon),
      );
    }
    final localProvider = localFileImageProvider(url);
    if (localProvider != null) {
      return Image(
        image: localProvider,
        fit: fit,
        gaplessPlayback: true,
        frameBuilder: (_, child, frame, _) =>
            frame == null ? MediaPlaceholder(icon: icon) : child,
        errorBuilder: (_, _, _) => MediaPlaceholder(icon: icon),
      );
    }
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

/// Wide banner copy sits over the artwork's fade into the page background.
Color bannerTextColor(FColors colors) => colors.brightness == Brightness.dark
    ? const Color(0xE6FFFFFF)
    : Color.lerp(colors.foreground, colors.mutedForeground, 0.45)!;

TextStyle bannerSynopsisStyle(BuildContext context) {
  final theme = context.theme;
  return theme.typography.body.md.copyWith(
    color: bannerTextColor(theme.colors),
    height: 1.6,
  );
}

/// Lets the artwork dissolve into the page over its lower 45%, at any width.
class BannerBottomFade extends StatelessWidget {
  const BannerBottomFade({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Extend the shader beyond the banner and finish the fade just inside its
    // edge so fractional device pixels do not leave a dark seam.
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
              final height = bounds.height - overscan;
              final end = (height - overscan).clamp(0.0, height);
              final start = (height * 0.55).clamp(0.0, end);
              return LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: const [Color(0xFFFFFFFF), Color(0x00FFFFFF)],
                stops: [start / bounds.height, end / bounds.height],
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

/// A slim, determinate playback bar anchored along the bottom edge of artwork.
class MediaProgressBar extends StatelessWidget {
  const MediaProgressBar({required this.value, this.height = 4, super.key});

  final double value;
  final double height;

  @override
  Widget build(BuildContext context) {
    final progress = value.clamp(0.0, 1.0);
    return IgnorePointer(
      child: SizedBox(
        height: height,
        child: ColoredBox(
          color: const Color(0x80555555),
          child: Align(
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: progress,
              heightFactor: 1,
              child: ColoredBox(color: context.theme.colors.primary),
            ),
          ),
        ),
      ),
    );
  }
}
