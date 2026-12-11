import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../core/settings/settings.dart';
import 'media_widgets.dart';

/// Propagates the configured [PosterHoverEffect] down the widget tree so poster
/// cards can read it without requiring a Riverpod scope in standalone tests.
class PosterHoverEffectScope extends InheritedWidget {
  const PosterHoverEffectScope({
    required this.effect,
    required super.child,
    super.key,
  });

  final PosterHoverEffect effect;

  static PosterHoverEffect of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<PosterHoverEffectScope>()
          ?.effect ??
      PosterHoverEffect.glow;

  @override
  bool updateShouldNotify(PosterHoverEffectScope oldWidget) =>
      oldWidget.effect != effect;
}

/// Applies the selected pointer hover effect to a poster frame while keeping
/// [PosterHero] flight shuttles free of hover transforms or overlays.
class PosterHoverFrame extends StatefulWidget {
  const PosterHoverFrame({
    required this.effect,
    required this.borderRadius,
    required this.child,
    this.faceBuilder,
    this.heroTag,
    super.key,
  });

  final PosterHoverEffect effect;
  final BorderRadius borderRadius;
  final Widget child;

  /// Builds overlays (badges, play indicators, focus borders) over the poster
  /// artwork inside the clipped card face.
  final Widget Function(BuildContext context, Widget poster)? faceBuilder;

  final Object? heroTag;

  @override
  State<PosterHoverFrame> createState() => _PosterHoverFrameState();
}

class _PosterHoverFrameState extends State<PosterHoverFrame> {
  final _pointer = ValueNotifier(Offset.zero);
  bool _hovered = false;

  @override
  void didUpdateWidget(covariant PosterHoverFrame oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.effect != widget.effect && !_usesPointerPosition) {
      _pointer.value = Offset.zero;
    }
    if (widget.effect == PosterHoverEffect.none && _hovered) {
      _hovered = false;
    }
  }

  @override
  void dispose() {
    _pointer.dispose();
    super.dispose();
  }

  bool get _usesPointerPosition =>
      widget.effect == PosterHoverEffect.tilt ||
      widget.effect == PosterHoverEffect.tiltGloss;

  Widget _buildFace(BuildContext context, Widget poster) =>
      widget.faceBuilder?.call(context, poster) ?? poster;

  Widget _clipFace(Widget child) =>
      ClipRRect(borderRadius: widget.borderRadius, child: child);

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final effect = reduceMotion ? PosterHoverEffect.none : widget.effect;
    final theme = context.theme;
    final isDark = theme.colors.brightness == Brightness.dark;
    final hoverDuration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 180);
    final tiltDuration = reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 160);

    final hero = PosterHero(
      tag: widget.heroTag,
      borderRadius: widget.borderRadius,
      inPlaceBuilder: (image) {
        switch (effect) {
          case PosterHoverEffect.none:
            return _clipFace(_buildFace(context, image));

          case PosterHoverEffect.zoom:
            final zoomed = AnimatedScale(
              scale: _hovered ? 1.06 : 1.0,
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              child: image,
            );
            return _clipFace(_buildFace(context, zoomed));

          case PosterHoverEffect.lift:
            final transform = Matrix4.identity();
            if (_hovered) {
              transform
                ..translateByDouble(0, -4, 0, 1)
                ..scaleByDouble(1.02, 1.02, 1, 1);
            }
            return AnimatedContainer(
              duration: hoverDuration,
              curve: Curves.easeOutCubic,
              transformAlignment: Alignment.center,
              transform: transform,
              decoration: BoxDecoration(
                borderRadius: widget.borderRadius,
                boxShadow: [
                  BoxShadow(
                    color: _hovered
                        ? (isDark
                              ? const Color(0x73000000)
                              : const Color(0x38000000))
                        : const Color(0x00000000),
                    blurRadius: _hovered ? 18 : 0,
                    spreadRadius: _hovered ? -2 : 0,
                    offset: _hovered ? const Offset(0, 10) : Offset.zero,
                  ),
                ],
              ),
              child: _clipFace(_buildFace(context, image)),
            );

          case PosterHoverEffect.glow:
            final primary = theme.colors.primary;
            return AnimatedContainer(
              duration: hoverDuration,
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                borderRadius: widget.borderRadius,
                boxShadow: [
                  BoxShadow(
                    color: primary.withValues(
                      alpha: _hovered ? (isDark ? 0.45 : 0.30) : 0.0,
                    ),
                    blurRadius: _hovered ? 16 : 0,
                    spreadRadius: _hovered ? 1 : 0,
                  ),
                ],
              ),
              child: _clipFace(
                Stack(
                  fit: StackFit.expand,
                  children: [
                    _buildFace(context, image),
                    IgnorePointer(
                      child: AnimatedContainer(
                        key: const ValueKey('poster-hover-glow'),
                        duration: hoverDuration,
                        curve: Curves.easeOutCubic,
                        decoration: BoxDecoration(
                          borderRadius: widget.borderRadius,
                          border: Border.all(
                            color: primary.withValues(
                              alpha: _hovered ? 0.9 : 0.0,
                            ),
                            width: 2,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );

          case PosterHoverEffect.tilt:
          case PosterHoverEffect.tiltGloss:
            final face = _clipFace(_buildFace(context, image));
            final showGloss = effect == PosterHoverEffect.tiltGloss;
            return ValueListenableBuilder<Offset>(
              valueListenable: _pointer,
              child: face,
              builder: (context, target, child) =>
                  TweenAnimationBuilder<Offset>(
                    tween: Tween(begin: Offset.zero, end: target),
                    duration: tiltDuration,
                    curve: Curves.easeOutCubic,
                    child: child,
                    builder: (context, tilt, child) {
                      const maxAngle = 0.16;
                      final transform = Matrix4.identity();
                      if (tilt != Offset.zero) {
                        transform
                          ..setEntry(3, 2, -0.0015)
                          ..rotateX(tilt.dy * maxAngle)
                          ..rotateY(-tilt.dx * maxAngle);
                      }
                      Widget content = child!;
                      if (showGloss) {
                        content = ClipRRect(
                          borderRadius: widget.borderRadius,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              content,
                              IgnorePointer(
                                child: AnimatedOpacity(
                                  key: const ValueKey('poster-hover-gloss'),
                                  opacity: _hovered ? 1 : 0,
                                  duration: tiltDuration,
                                  curve: Curves.easeOutCubic,
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      borderRadius: widget.borderRadius,
                                      border: Border.all(
                                        color: const Color(0x28FFFFFF),
                                      ),
                                      gradient: RadialGradient(
                                        center: Alignment(tilt.dx, tilt.dy),
                                        radius: 0.95,
                                        colors: [
                                          isDark
                                              ? const Color(0x42FFFFFF)
                                              : const Color(0x52FFFFFF),
                                          const Color(0x14FFFFFF),
                                          const Color(0x00FFFFFF),
                                        ],
                                        stops: const [0.0, 0.42, 1.0],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      }
                      return Transform(
                        alignment: Alignment.center,
                        transform: transform,
                        child: content,
                      );
                    },
                  ),
            );
        }
      },
      child: widget.child,
    );

    if (effect == PosterHoverEffect.none) return hero;

    if (!_usesPointerPosition) {
      return MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: hero,
      );
    }

    // Read pointer positions in the stable frame, not the tilted face.
    return LayoutBuilder(
      builder: (context, constraints) {
        void updatePointer(Offset position) {
          final size = constraints.biggest;
          if (size.isEmpty) return;
          _pointer.value = Offset(
            (2 * position.dx / size.width - 1).clamp(-1.0, 1.0),
            (2 * position.dy / size.height - 1).clamp(-1.0, 1.0),
          );
        }

        return MouseRegion(
          onEnter: (event) {
            setState(() => _hovered = true);
            updatePointer(event.localPosition);
          },
          onHover: (event) => updatePointer(event.localPosition),
          onExit: (_) {
            setState(() => _hovered = false);
            _pointer.value = Offset.zero;
          },
          child: hero,
        );
      },
    );
  }
}
