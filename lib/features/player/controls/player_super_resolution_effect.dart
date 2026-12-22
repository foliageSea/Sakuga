import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import 'player_style.dart';

enum SuperResolutionTransitionKind { enabled, switched, disabled }

@immutable
class SuperResolutionTransitionEvent {
  const SuperResolutionTransitionEvent({
    required this.id,
    required this.kind,
    required this.title,
    this.subtitle,
  });

  final int id;
  final SuperResolutionTransitionKind kind;
  final String title;
  final String? subtitle;
}

/// Fullscreen radial-focus transition overlay rendered when video super
/// resolution is enabled, switched, or disabled.
class PlayerSuperResolutionOverlay extends StatefulWidget {
  const PlayerSuperResolutionOverlay({required this.effect, super.key});

  final ValueListenable<SuperResolutionTransitionEvent?> effect;

  @override
  State<PlayerSuperResolutionOverlay> createState() =>
      _PlayerSuperResolutionOverlayState();
}

class _PlayerSuperResolutionOverlayState
    extends State<PlayerSuperResolutionOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  SuperResolutionTransitionEvent? _activeEvent;
  int? _lastHandledId;

  static const _enableDuration = Duration(milliseconds: 1400);
  static const _switchDuration = Duration(milliseconds: 1280);
  static const _disableDuration = Duration(milliseconds: 820);
  static const _reducedMotionDuration = Duration(milliseconds: 700);

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: _enableDuration)
      ..addStatusListener(_onAnimationStatus);
    // Ignore any historical event already stored in the notifier when a new
    // overlay mounts (e.g. when media_kit_video builds its fullscreen route).
    _lastHandledId = widget.effect.value?.id;
    widget.effect.addListener(_onEffectChanged);
  }

  @override
  void didUpdateWidget(covariant PlayerSuperResolutionOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.effect != widget.effect) {
      oldWidget.effect.removeListener(_onEffectChanged);
      _lastHandledId = widget.effect.value?.id;
      widget.effect.addListener(_onEffectChanged);
    }
  }

  void _onEffectChanged() {
    final event = widget.effect.value;
    if (event == null || event.id == _lastHandledId) return;
    _lastHandledId = event.id;
    final reducedMotion = mounted && MediaQuery.disableAnimationsOf(context);
    _controller.duration = reducedMotion
        ? _reducedMotionDuration
        : switch (event.kind) {
            SuperResolutionTransitionKind.enabled => _enableDuration,
            SuperResolutionTransitionKind.switched => _switchDuration,
            SuperResolutionTransitionKind.disabled => _disableDuration,
          };
    setState(() => _activeEvent = event);
    _controller.forward(from: 0);
  }

  void _onAnimationStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted) {
      setState(() => _activeEvent = null);
    }
  }

  @override
  void dispose() {
    widget.effect.removeListener(_onEffectChanged);
    _controller.removeStatusListener(_onAnimationStatus);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final event = _activeEvent;
    if (event == null) return const SizedBox.shrink();

    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final isOff = event.kind == SuperResolutionTransitionKind.disabled;
    final primary = context.theme.colors.primary;
    final resolvedAccent = _resolveAccentColor(primary);
    final accent = isOff ? const Color(0xFFCBD5E1) : resolvedAccent;
    final glow = isOff
        ? const Color(0xFF94A3B8)
        : _resolveGlowColor(resolvedAccent);

    return IgnorePointer(
      child: RepaintBoundary(
        key: const ValueKey('super-resolution-effect-overlay'),
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            final p = _controller.value;
            return Stack(
              fit: StackFit.expand,
              children: [
                if (!reducedMotion)
                  CustomPaint(
                    key: const ValueKey('super-resolution-effect-wave'),
                    painter: _RadialFocusWavePainter(
                      progress: p,
                      kind: event.kind,
                      accent: accent,
                      glow: glow,
                    ),
                  ),
                Center(
                  child: _buildCenterBadge(
                    context,
                    event: event,
                    progress: p,
                    reducedMotion: reducedMotion,
                    accent: isOff ? const Color(0xFFA1A1AA) : resolvedAccent,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildCenterBadge(
    BuildContext context, {
    required SuperResolutionTransitionEvent event,
    required double progress,
    required bool reducedMotion,
    required Color accent,
  }) {
    final isOff = event.kind == SuperResolutionTransitionKind.disabled;
    final double alpha;
    final double scale;
    final double dy;
    if (progress < 0.16) {
      final t = Curves.easeOutCubic.transform((progress / 0.16).clamp(0.0, 1.0));
      alpha = t;
      scale = reducedMotion ? 1.0 : 0.93 + 0.07 * t;
      dy = reducedMotion ? 0.0 : (1.0 - t) * 6.0;
    } else if (progress < 0.72) {
      alpha = 1.0;
      scale = 1.0;
      dy = 0.0;
    } else {
      final t = Curves.easeInCubic.transform(
        ((progress - 0.72) / 0.28).clamp(0.0, 1.0),
      );
      alpha = 1.0 - t;
      scale = reducedMotion ? 1.0 : 1.0 - 0.03 * t;
      dy = reducedMotion ? 0.0 : -4.0 * t;
    }

    if (alpha <= 0.001) return const SizedBox.shrink();

    final subtitle = event.subtitle;
    return Opacity(
      opacity: alpha.clamp(0.0, 1.0),
      child: Transform.translate(
        offset: Offset(0, dy),
        child: Transform.scale(
          scale: scale,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: PlayerSurfaceContainer(
                key: const ValueKey('super-resolution-effect-badge'),
                borderRadius: BorderRadius.circular(16),
                blurSigma: 16,
                color: const Color(0xB80E1016),
                webFallbackColor: const Color(0xD90E1016),
                borderColor: isOff
                    ? const Color(0x24FFFFFF)
                    : accent.withValues(alpha: 0.42),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DecoratedBox(
                      decoration: BoxDecoration(
                        color: isOff
                            ? const Color(0x14FFFFFF)
                            : accent.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: SizedBox(
                        width: 32,
                        height: 32,
                        child: Center(
                          child: SuperResolutionIcon(
                            size: 18,
                            color: accent.withValues(alpha: isOff ? 0.65 : 1.0),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            event.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.theme.typography.body.sm.copyWith(
                              color: const Color(0xFFFFFFFF),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (subtitle != null && subtitle.isNotEmpty) ...[
                            const SizedBox(height: 2),
                            Text(
                              subtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.theme.typography.body.xs.copyWith(
                                color: const Color(0xB8FFFFFF),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static Color _resolveAccentColor(Color primary) {
    final hsl = HSLColor.fromColor(primary);
    // Neutral theme has near-black primary in light mode; keep the overlay
    // crisp on top of dark video frames.
    if (hsl.saturation < 0.12) {
      return hsl.lightness < 0.5 ? const Color(0xFFE2E8F0) : primary;
    }
    if (hsl.lightness < 0.55) {
      return hsl.withLightness(0.58).toColor();
    }
    return primary;
  }

  static Color _resolveGlowColor(Color accent) {
    final hsl = HSLColor.fromColor(accent);
    // For the neutral theme (near-white primary), add a crisp cool highlight so
    // enabling still reads distinctly against the greyscale disable state.
    if (hsl.saturation < 0.12) return const Color(0xFFBAE6FD);
    return Color.lerp(accent, const Color(0xFFFFFFFF), 0.32) ?? accent;
  }
}

class _RadialFocusWavePainter extends CustomPainter {
  const _RadialFocusWavePainter({
    required this.progress,
    required this.kind,
    required this.accent,
    required this.glow,
  });

  final double progress;
  final SuperResolutionTransitionKind kind;
  final Color accent;
  final Color glow;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    final isOff = kind == SuperResolutionTransitionKind.disabled;
    final isSwitch = kind == SuperResolutionTransitionKind.switched;
    final waveSpan = isOff ? 0.70 : 0.86;
    final rp = (progress / waveSpan).clamp(0.0, 1.0);
    final env = math.sin(rp * math.pi);
    if (env <= 0.002) return;

    final eased = switch (kind) {
      SuperResolutionTransitionKind.enabled ||
      SuperResolutionTransitionKind.switched => Curves.easeOutQuad.transform(
        rp,
      ),
      SuperResolutionTransitionKind.disabled => Curves.easeInOutQuart.transform(
        rp,
      ),
    };

    final halfW = size.width / 2;
    final halfH = size.height / 2;
    final center = Offset(halfW, halfH);
    final maxRadius = math.sqrt(halfW * halfW + halfH * halfH) * 1.08;
    if (maxRadius <= 0) return;

    final radius = isOff
        ? maxRadius * (1.0 - eased * 0.88)
        : maxRadius * (0.06 + eased * 0.96);

    // 1. Soft radial focus glow band
    final band = math.max(
      40.0,
      maxRadius * (isOff ? 0.12 : (isSwitch ? 0.14 : 0.18)),
    );
    final outerRadius = math.max(1.0, radius + band * 0.45);
    final innerStop = ((radius - band) / outerRadius).clamp(0.0, 0.94);
    final midStop = (innerStop + (1.0 - innerStop) * 0.62).clamp(0.0, 0.97);
    final peakStop = (innerStop + (1.0 - innerStop) * 0.76).clamp(0.0, 0.99);

    final bandAlpha = isOff ? 0.16 : (isSwitch ? 0.24 : 0.34);
    final peakAlpha = isOff ? 0.30 : (isSwitch ? 0.40 : 0.52);
    final peakColor = isOff ? const Color(0xFFFFFFFF) : glow;

    final glowPaint = Paint()
      ..shader = ui.Gradient.radial(
        center,
        outerRadius,
        [
          accent.withValues(alpha: 0),
          accent.withValues(alpha: bandAlpha * env),
          peakColor.withValues(alpha: peakAlpha * env),
          accent.withValues(alpha: 0),
        ],
        [innerStop, midStop, peakStop, 1.0],
      );
    canvas.drawRect(Offset.zero & size, glowPaint);

    // 2. Crisp primary ring stroke
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = isOff ? 1.5 : (isSwitch ? 1.8 : 2.2)
      ..color = peakColor.withValues(
        alpha: (isOff ? 0.50 : (isSwitch ? 0.78 : 0.90)) * env,
      );
    canvas.drawCircle(center, radius, ringPaint);

    // 3. Trailing echo ring on enable / switch
    if (!isOff && radius > 36) {
      final echoRadius = math.max(4.0, radius * (isSwitch ? 0.86 : 0.82));
      final echoPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = isSwitch ? 1.0 : 1.25
        ..color = accent.withValues(alpha: (isSwitch ? 0.42 : 0.56) * env);
      canvas.drawCircle(center, echoRadius, echoPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _RadialFocusWavePainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.kind != kind ||
      oldDelegate.accent != accent ||
      oldDelegate.glow != glow;
}

/// Custom vector super-resolution glyph drawn on a 24×24 Lucide grid:
/// a rounded 16:9 video frame containing crisp geometric "SR" lettering,
/// matching the visual weight of adjacent player top-bar badges.
class SuperResolutionIcon extends StatelessWidget {
  const SuperResolutionIcon({
    super.key,
    this.size = 18,
    required this.color,
  });

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CustomPaint(painter: _SuperResolutionIconPainter(color)),
  );
}

class _SuperResolutionIconPainter extends CustomPainter {
  const _SuperResolutionIconPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.shortestSide / 24;
    final framePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final letterPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.75
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    canvas.save();
    canvas.scale(scale, scale);

    // Outer 16:9 video badge frame (matches Lucide keyboard / stats weight).
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(2.5, 4.5, 19, 15),
        const Radius.circular(2.4),
      ),
      framePaint,
    );

    // Geometric "S" (x: 6.5..10.5, y: 8.6..15.4).
    final sPath = Path()
      ..moveTo(10.3, 9.6)
      ..cubicTo(10.0, 8.9, 9.3, 8.6, 8.4, 8.6)
      ..cubicTo(7.2, 8.6, 6.5, 9.2, 6.5, 10.2)
      ..cubicTo(6.5, 11.2, 7.2, 11.6, 8.5, 11.9)
      ..cubicTo(9.8, 12.2, 10.5, 12.7, 10.5, 13.7)
      ..cubicTo(10.5, 14.7, 9.7, 15.4, 8.4, 15.4)
      ..cubicTo(7.4, 15.4, 6.7, 15.0, 6.4, 14.3);
    canvas.drawPath(sPath, letterPaint);

    // Geometric "R" (x: 13.6..17.5, y: 8.6..15.4).
    final rPath = Path()
      ..moveTo(13.6, 15.4)
      ..lineTo(13.6, 8.6)
      ..lineTo(15.9, 8.6)
      ..cubicTo(17.1, 8.6, 17.5, 9.4, 17.5, 10.35)
      ..cubicTo(17.5, 11.3, 17.1, 12.1, 15.9, 12.1)
      ..lineTo(13.6, 12.1)
      ..moveTo(15.7, 12.1)
      ..lineTo(17.5, 15.4);
    canvas.drawPath(rPath, letterPaint);

    canvas.restore();
  }

  @override
  bool shouldRepaint(_SuperResolutionIconPainter oldDelegate) =>
      oldDelegate.color != color;
}
