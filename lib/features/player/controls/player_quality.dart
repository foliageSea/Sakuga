import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../../core/settings/settings.dart';
import '../../../shared/localization.dart';
import 'player_button_style.dart';
import 'player_style.dart';

/// A resolution and bitrate cap requested from the server.
class PlaybackQuality {
  const PlaybackQuality(this.height, this.bitrate);

  final int height;

  /// Bits per second.
  final int bitrate;

  String get shortLabel => '${height}p';

  String get label => '${height}p (${formatBitrate(bitrate)})';

  @override
  bool operator ==(Object other) =>
      other is PlaybackQuality &&
      other.height == height &&
      other.bitrate == bitrate;

  @override
  int get hashCode => Object.hash(height, bitrate);
}

/// Caps offered to the user. "Maximum" (null) keeps the default negotiation
/// limits and prefers direct play.
const playbackQualityPresets = <PlaybackQuality>[
  PlaybackQuality(1080, 20000000),
  PlaybackQuality(720, 8000000),
  PlaybackQuality(480, 3000000),
  PlaybackQuality(360, 1000000),
];

String formatBitrate(int bitsPerSecond) {
  if (bitsPerSecond >= 1000000) {
    final value = bitsPerSecond / 1000000;
    final text = value == value.roundToDouble()
        ? value.round().toString()
        : value.toStringAsFixed(1);
    return '$text Mbps';
  }
  return '${(bitsPerSecond / 1000).round()} kbps';
}

class PlayerQualityMenu extends StatelessWidget {
  const PlayerQualityMenu({
    required this.selected,
    required this.onChanged,
    this.enabled = true,
    this.style = PlayerControlStyle.classic,
    super.key,
  });

  /// Selected cap; null means maximum quality.
  final PlaybackQuality? selected;
  final Future<void> Function(PlaybackQuality? quality) onChanged;
  final bool enabled;
  final PlayerControlStyle style;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final choices = <PlaybackQuality?>[null, ...playbackQualityPresets];
    return PlayerPopoverHold(
      builder: (context, control) => FPopoverMenu(
        control: control,
        maxHeight: playerPopoverMenuMaxHeight(context),
      menuAnchor: .topRight,
      childAnchor: .bottomRight,
      menuBuilder: (context, controller, _) => [
        FItemGroup(
          children: [
            for (final choice in choices)
              FItem(
                key: ValueKey('quality-${choice?.height ?? 'max'}'),
                title: Text(choice?.label ?? l10n.playbackQualityMaximum),
                selected: choice == selected,
                suffix: choice == selected
                    ? const Icon(FLucideIcons.check, size: 16)
                    : null,
                onPress: () {
                  controller.hide();
                  if (choice != selected) unawaited(onChanged(choice));
                },
              ),
          ],
        ),
      ],
      builder: (context, controller, _) {
        final active = selected != null;
        final label = selected?.shortLabel ?? 'HD';
        final color = !enabled
            ? const Color(0x61FFFFFF)
            : active
            ? context.theme.colors.primary
            : const Color(0xFFFFFFFF);
        return FButton.icon(
          key: const ValueKey('quality-menu'),
          variant: .ghost,
          style: playerOverlayButtonStyleFor(style),
          size: .sm,
          onPress: enabled ? controller.toggle : null,
          semanticsLabel:
              '${l10n.playbackQuality} ${selected?.shortLabel ?? l10n.playbackQualityMaximum}',
          child: SizedBox(
            height: 18,
            child: Center(
              widthFactor: 1,
              child: Text(
                label,
                maxLines: 1,
                softWrap: false,
                style: context.theme.typography.body.md.copyWith(
                  fontSize: active ? 13 : 14,
                  height: 1.0,
                  fontWeight: FontWeight.w700,
                  letterSpacing: active ? -0.3 : -0.2,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: color,
                ),
              ),
            ),
          ),
        );
      },
    ),
    );
  }
}
