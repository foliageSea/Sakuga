import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../../core/settings/settings.dart';
import 'player_style.dart';

// Player buttons sit on dark video overlays even when the app uses a light theme.
final playerOverlayButtonStyle = playerOverlayButtonStyleFor(
  PlayerControlStyle.classic,
);

FButtonStyleDelta playerOverlayButtonStyleFor(PlayerControlStyle style) {
  final radius = PlayerStyleSpec.of(style).buttonRadius;
  final shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(radius)),
  );
  return FButtonStyleDelta.delta(
    decoration: .delta([
      .base(
        .shapeDelta(
          color: const Color(0x00000000),
          shape: shape,
        ),
      ),
      .exact({
        .hovered,
        .pressed,
        .selected,
      }, .shapeDelta(color: const Color(0x26FFFFFF), shape: shape)),
      .exact({
        .disabled,
        .selected.and(.disabled),
      }, .shapeDelta(color: const Color(0x00000000), shape: shape)),
    ]),
  );
}
