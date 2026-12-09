import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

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

  @override
  State<PlayerSeekBar> createState() => _PlayerSeekBarState();
}

class _PlayerSeekBarState extends State<PlayerSeekBar> {
  static const _inset = 6.0;
  static const _height = 44.0;
  // Keep the track visually tight above the button row while extending the
  // touch hit target upward into the bottom gradient.
  static const _trackCenterY = _height - 10.0;
  int? _pointer;
  double? _hoverValue;
  bool _focused = false;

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
              final thumbSize = preview != null || _focused ? 14.0 : 12.0;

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
                        top: _trackCenterY - 2,
                        child: _track(const Color(0x33FFFFFF)),
                      ),
                      Positioned(
                        left: inset,
                        width: track * widget.bufferedValue.clamp(0.0, 1.0),
                        top: _trackCenterY - 2,
                        child: _track(
                          const Color(0x55FFFFFF),
                          key: const ValueKey('player-buffer'),
                        ),
                      ),
                      Positioned(
                        left: inset,
                        width: track * value,
                        top: _trackCenterY - 2,
                        child: _track(primary),
                      ),
                      if (widget.enabled)
                        Positioned(
                          left: x(value) - thumbSize / 2,
                          top: _trackCenterY - thumbSize / 2,
                          child: DecoratedBox(
                            key: const ValueKey('player-seek-thumb'),
                            decoration: BoxDecoration(
                              color: primary,
                              shape: BoxShape.circle,
                              border: _focused
                                  ? Border.all(
                                      color: theme.colors.primaryForeground,
                                    )
                                  : null,
                            ),
                            child: SizedBox.square(dimension: thumbSize),
                          ),
                        ),
                      if (preview != null)
                        Positioned(
                          left: 0,
                          right: 0,
                          top: _trackCenterY - 44,
                          height: 30,
                          child: IgnorePointer(
                            child: CustomSingleChildLayout(
                              delegate: _PreviewLayout(x(preview)),
                              child: DecoratedBox(
                                key: const ValueKey('player-seek-preview'),
                                decoration: BoxDecoration(
                                  color: const Color(0xE6000000),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  child: Text(
                                    widget.formatValue(preview),
                                    textDirection: TextDirection.ltr,
                                    maxLines: 1,
                                    style: theme.typography.body.xs.copyWith(
                                      color: const Color(0xFFFFFFFF),
                                    ),
                                  ),
                                ),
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

  Widget _track(Color color, {Key? key}) => Container(
    key: key,
    height: 4,
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(4),
    ),
  );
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
