import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';
import 'package:media_kit/media_kit.dart';

import '../../../core/settings/settings.dart';
import '../../../shared/localization.dart';
import 'player_button_style.dart';
import 'player_style.dart';
import 'player_track_format.dart';

class PlayerAudioMenu extends StatelessWidget {
  const PlayerAudioMenu({
    required this.tracks,
    required this.selected,
    required this.onChanged,
    this.enabled = true,
    this.style = PlayerControlStyle.classic,
    super.key,
  });

  final List<AudioTrack> tracks;
  final AudioTrack selected;
  final Future<void> Function(AudioTrack track) onChanged;
  final bool enabled;
  final PlayerControlStyle style;

  @override
  Widget build(BuildContext context) {
    final available = tracks
        .where((track) => track.id != 'no' && track.id != 'auto')
        .toList();
    final choices = <AudioTrack>[
      AudioTrack.auto(),
      AudioTrack.no(),
      ...available,
    ];
    final labels = [
      for (var index = 0; index < choices.length; index++)
        formatAudioTrack(context.l10n, choices[index], index - 1),
    ];
    return PlayerPopoverHold(
      builder: (context, control) => FPopoverMenu(
        control: control,
        maxHeight: playerPopoverMenuMaxHeight(context),
      menuAnchor: .bottomRight,
      childAnchor: .topRight,
      menuBuilder: (context, controller, _) => [
        FItemGroup(
          children: [
            for (var index = 0; index < choices.length; index++)
              FItem(
                key: ValueKey('audio-${choices[index].id}'),
                title: Text(
                  labels[index].title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: labels[index].details == null
                    ? null
                    : Text(labels[index].details!),
                selected: selected.id == choices[index].id,
                suffix: selected.id == choices[index].id
                    ? const Icon(FLucideIcons.check, size: 16)
                    : null,
                onPress: () {
                  controller.hide();
                  unawaited(onChanged(choices[index]));
                },
              ),
          ],
        ),
      ],
      builder: (context, controller, _) => FButton.icon(
        key: const ValueKey('audio-menu'),
        variant: .ghost,
        style: playerOverlayButtonStyleFor(style),
        size: .sm,
        onPress: enabled && available.isNotEmpty ? controller.toggle : null,
        semanticsLabel: available.isEmpty
            ? context.l10n.noAudioTracks
            : context.l10n.audioTracks,
        child: const Icon(
          FLucideIcons.audioLines,
          size: 18,
          color: Color(0xFFFFFFFF),
        ),
      ),
    ),
    );
  }
}
