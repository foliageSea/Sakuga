import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../../core/settings/settings.dart';
import '../../../data/media_server/media_models.dart';
import 'player_style.dart';
import 'player_trickplay_preview.dart';

/// A playback timeline. Pointer previews never commit a seek until release.
class PlayerSeekBar extends StatefulWidget {
  const PlayerSeekBar({
    required this.value,
    required this.bufferedValue,
    required this.enabled,
    required this.semanticsLabel,
    required this.formatValue,
    required this.onStart,
    required this.onUpdate,
    required this.onCommit,
    required this.onCancel,
    this.style = PlayerControlStyle.classic,
    this.compact = false,
    this.duration = Duration.zero,
    this.chapters = const [],
    this.trickplay,
    this.trickplayImageBuilder,
    super.key,
  });

  final double value;
  final double bufferedValue;
  final bool enabled;
  final String semanticsLabel;
  final String Function(double) formatValue;
  final ValueChanged<double> onStart;
  final ValueChanged<double> onUpdate;
  final ValueChanged<double> onCommit;
  final VoidCallback onCancel;
  final PlayerControlStyle style;
  final bool compact;
  final Duration duration;
  final List<MediaChapter> chapters;
  final MediaTrickplayInfo? trickplay;
  final TrickplayImageProviderBuilder? trickplayImageBuilder;

  @override
  State<PlayerSeekBar> createState() => _PlayerSeekBarState();
}

class _PlayerSeekBarState extends State<PlayerSeekBar> {
  static const _inset = 6.0;
  static const _defaultHeight = 44.0;
  static const _compactHeight = 32.0;
  int? _pointer;
  double? _hoverValue;
  bool _focused = false;

  double get _height => widget.compact ? _compactHeight : _defaultHeight;
  // Keep the track visually tight above the button row while extending the
  // touch hit target upward into the bottom gradient; center vertically when
  // embedded inline inside a single-row dock.
  double get _trackCenterY =>
      widget.compact ? _compactHeight / 2 : _defaultHeight - 10.0;

  @override
  void didUpdateWidget(PlayerSeekBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) {
      _pointer = null;
      _hoverValue = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final primary = theme.colors.primary;
    final value = widget.value.clamp(0.0, 1.0);
    final increased = (value + 0.05).clamp(0.0, 1.0);
    final decreased = (value - 0.05).clamp(0.0, 1.0);
    final preview = !widget.enabled
        ? null
        : _pointer != null
        ? value
        : _hoverValue;
    return Focus(
      canRequestFocus: widget.enabled,
      includeSemantics: false,
      onFocusChange: (focused) {
        if (mounted) setState(() => _focused = focused);
      },
      onKeyEvent: (node, event) {
        if (!mounted ||
            !widget.enabled ||
            event is! KeyDownEvent ||
            _pointer != null) {
          return KeyEventResult.ignored;
        }
        if (event.logicalKey == LogicalKeyboardKey.home) {
          widget.onCommit(0);
        } else if (event.logicalKey == LogicalKeyboardKey.end) {
          widget.onCommit(1);
        } else {
          return KeyEventResult.ignored;
        }
        return KeyEventResult.handled;
      },
      child: Semantics(
        container: true,
        excludeSemantics: true,
        slider: true,
        focusable: widget.enabled,
        focused: widget.enabled && _focused,
        enabled: widget.enabled,
        label: widget.semanticsLabel,
        value: widget.formatValue(value),
        increasedValue: widget.enabled ? widget.formatValue(increased) : null,
        decreasedValue: widget.enabled ? widget.formatValue(decreased) : null,
        onIncrease: widget.enabled && _pointer == null && value < 1
            ? () => widget.onCommit(increased)
            : null,
        onDecrease: widget.enabled && _pointer == null && value > 0
            ? () => widget.onCommit(decreased)
            : null,
        child: SizedBox(
          height: _height,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final inset = math.min(_inset, width / 2);
              final track = width - 2 * inset;
              double fraction(double x) =>
                  track > 0 ? ((x - inset) / track).clamp(0.0, 1.0) : 0;
              double x(double fraction) => inset + track * fraction;
              final spec = PlayerStyleSpec.of(widget.style);
              final active = preview != null || _focused;
              final trackHeight = active
                  ? spec.seekHoverTrackHeight
                  : spec.seekTrackHeight;
              final trackRadius = spec.seekTrackRadius;
              final trackTop = _trackCenterY - trackHeight / 2;
              final (thumbWidth, thumbHeight) = switch (spec.seekThumbShape) {
                PlayerSeekThumbShape.bar => (4.0, active ? 16.0 : 14.0),
                PlayerSeekThumbShape.glowCircle ||
                PlayerSeekThumbShape.ringedCircle => (
                  active ? 15.0 : 13.0,
                  active ? 15.0 : 13.0,
                ),
                PlayerSeekThumbShape.circle => (
                  active ? 14.0 : 12.0,
                  active ? 14.0 : 12.0,
                ),
              };
              final showThumb = !spec.hideThumbWhenIdle || active;
              final durationMs = widget.duration.inMilliseconds;
              final previewPosition = preview != null && durationMs > 0
                  ? Duration(milliseconds: (durationMs * preview).round())
                  : Duration.zero;
              final previewChapterIndex =
                  preview != null && durationMs > 0 && widget.chapters.isNotEmpty
                  ? chapterIndexAt(widget.chapters, previewPosition)
                  : -1;
              final previewChapter = previewChapterIndex >= 0
                  ? widget.chapters[previewChapterIndex]
                  : null;
              final chapterNotches = <double>[
                if (durationMs > 0)
                  for (final chapter in widget.chapters)
                    if (chapter.startPosition > Duration.zero &&
                        chapter.startPosition.inMilliseconds < durationMs)
                      chapter.startPosition.inMilliseconds / durationMs,
              ];
              double? activeChapterStart;
              double? activeChapterEnd;
              if (previewChapterIndex >= 0 && durationMs > 0) {
                activeChapterStart =
                    (widget.chapters[previewChapterIndex]
                                .startPosition
                                .inMilliseconds /
                            durationMs)
                        .clamp(0.0, 1.0);
                activeChapterEnd =
                    previewChapterIndex + 1 < widget.chapters.length
                    ? (widget.chapters[previewChapterIndex + 1]
                                  .startPosition
                                  .inMilliseconds /
                              durationMs)
                          .clamp(activeChapterStart, 1.0)
                    : 1.0;
              }
              final previewWidth = width < 480 ? 136.0 : 160.0;

              return MouseRegion(
                cursor: widget.enabled
                    ? SystemMouseCursors.click
                    : MouseCursor.defer,
                onHover: (event) {
                  if (mounted && widget.enabled && _pointer == null) {
                    setState(
                      () => _hoverValue = fraction(event.localPosition.dx),
                    );
                  }
                },
                onExit: (_) {
                  if (mounted && _hoverValue != null) {
                    setState(() => _hoverValue = null);
                  }
                },
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (event) {
                    if (!mounted ||
                        !widget.enabled ||
                        _pointer != null ||
                        event.buttons != kPrimaryButton) {
                      return;
                    }
                    setState(() {
                      _pointer = event.pointer;
                      _hoverValue = null;
                    });
                    widget.onStart(fraction(event.localPosition.dx));
                  },
                  onPointerMove: (event) {
                    if (mounted &&
                        widget.enabled &&
                        event.pointer == _pointer) {
                      widget.onUpdate(fraction(event.localPosition.dx));
                    }
                  },
                  onPointerUp: (event) {
                    if (!mounted ||
                        !widget.enabled ||
                        event.pointer != _pointer) {
                      return;
                    }
                    setState(() => _pointer = null);
                    widget.onCommit(fraction(event.localPosition.dx));
                  },
                  onPointerCancel: (event) {
                    if (!mounted || event.pointer != _pointer) return;
                    setState(() => _pointer = null);
                    widget.onCancel();
                  },
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        left: inset,
                        width: track,
                        top: trackTop,
                        child: _track(
                          const Color(0x33FFFFFF),
                          height: trackHeight,
                          radius: trackRadius,
                        ),
                      ),
                      Positioned(
                        left: inset,
                        width: track * widget.bufferedValue.clamp(0.0, 1.0),
                        top: trackTop,
                        child: _track(
                          const Color(0x55FFFFFF),
                          height: trackHeight,
                          radius: trackRadius,
                          key: const ValueKey('player-buffer'),
                        ),
                      ),
                      Positioned(
                        left: inset,
                        width: track * value,
                        top: trackTop,
                        child: _track(
                          primary,
                          height: trackHeight,
                          radius: trackRadius,
                          glow:
                              spec.seekThumbShape ==
                              PlayerSeekThumbShape.glowCircle,
                        ),
                      ),
                      if (activeChapterStart != null &&
                          activeChapterEnd != null &&
                          activeChapterEnd > activeChapterStart)
                        Positioned(
                          left: inset + track * activeChapterStart,
                          width: track * (activeChapterEnd - activeChapterStart),
                          top: trackTop,
                          child: IgnorePointer(
                            child: DecoratedBox(
                              key: const ValueKey(
                                'player-chapter-active-segment',
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0x3DFFFFFF),
                                borderRadius: BorderRadius.circular(
                                  trackRadius,
                                ),
                              ),
                              child: SizedBox(height: trackHeight),
                            ),
                          ),
                        ),
                      for (var i = 0; i < chapterNotches.length; i++)
                        Positioned(
                          left: x(chapterNotches[i]) - 1,
                          top: trackTop,
                          child: IgnorePointer(
                            child: ColoredBox(
                              key: ValueKey('player-chapter-marker-$i'),
                              color: const Color(0xCC000000),
                              child: SizedBox(width: 2, height: trackHeight),
                            ),
                          ),
                        ),
                      if (widget.enabled)
                        Positioned(
                          left: x(value) - thumbWidth / 2,
                          top: _trackCenterY - thumbHeight / 2,
                          child: AnimatedOpacity(
                            opacity: showThumb ? 1 : 0,
                            duration: const Duration(milliseconds: 120),
                            child: _thumb(
                              spec: spec,
                              primary: primary,
                              focusColor: theme.colors.primaryForeground,
                              width: thumbWidth,
                              height: thumbHeight,
                            ),
                          ),
                        ),
                      if (preview != null)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: _height - _trackCenterY + 14,
                          height: 200,
                          child: IgnorePointer(
                            child: CustomSingleChildLayout(
                              delegate: _PreviewLayout(x(preview)),
                              child: PlayerSeekPreviewBubble(
                                position: previewPosition,
                                formattedTime: widget.formatValue(preview),
                                trickplay: widget.trickplay,
                                chapter: previewChapter,
                                previewWidth: previewWidth,
                                imageProviderBuilder:
                                    widget.trickplayImageBuilder,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _track(
    Color color, {
    required double height,
    required double radius,
    bool glow = false,
    Key? key,
  }) => AnimatedContainer(
    key: key,
    duration: const Duration(milliseconds: 120),
    height: height,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(radius),
      boxShadow: glow
          ? [BoxShadow(color: color.withValues(alpha: 0.55), blurRadius: 8)]
          : null,
    ),
  );

  Widget _thumb({
    required PlayerStyleSpec spec,
    required Color primary,
    required Color focusColor,
    required double width,
    required double height,
  }) {
    final BoxDecoration decoration = switch (spec.seekThumbShape) {
      PlayerSeekThumbShape.bar => BoxDecoration(
        color: const Color(0xFFFFFFFF),
        borderRadius: BorderRadius.circular(1.5),
        border: Border.all(
          color: _focused ? focusColor : const Color(0x80000000),
          width: _focused ? 1.5 : 0.75,
        ),
      ),
      PlayerSeekThumbShape.glowCircle => BoxDecoration(
        color: primary,
        shape: BoxShape.circle,
        border: _focused ? Border.all(color: focusColor) : null,
        boxShadow: const [BoxShadow(color: Color(0x38FFFFFF), spreadRadius: 3)],
      ),
      PlayerSeekThumbShape.ringedCircle => BoxDecoration(
        color: primary,
        shape: BoxShape.circle,
        border: Border.all(
          color: _focused ? focusColor : const Color(0xFFFFFFFF),
          width: 2,
        ),
      ),
      PlayerSeekThumbShape.circle => BoxDecoration(
        color: primary,
        shape: BoxShape.circle,
        border: _focused ? Border.all(color: focusColor) : null,
      ),
    };
    return DecoratedBox(
      key: const ValueKey('player-seek-thumb'),
      decoration: decoration,
      child: SizedBox(width: width, height: height),
    );
  }
}

class _PreviewLayout extends SingleChildLayoutDelegate {
  _PreviewLayout(this.anchor);

  final double anchor;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) =>
      BoxConstraints(maxWidth: constraints.maxWidth);

  @override
  Offset getPositionForChild(Size size, Size childSize) => Offset(
    (anchor - childSize.width / 2).clamp(0.0, size.width - childSize.width),
    size.height - childSize.height,
  );

  @override
  bool shouldRelayout(_PreviewLayout oldDelegate) =>
      anchor != oldDelegate.anchor;
}
