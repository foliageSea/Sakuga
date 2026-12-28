part of 'player_page.dart';

class PlayerSuperResolutionMenu extends StatelessWidget {
  const PlayerSuperResolutionMenu({
    required this.mode,
    required this.onChanged,
    this.enabled = true,
    this.style = PlayerControlStyle.classic,
    super.key,
  });

  final SuperResolutionMode mode;
  final bool enabled;
  final PlayerControlStyle style;
  final Future<void> Function(SuperResolutionMode mode) onChanged;

  static const _groups = <List<SuperResolutionMode>>[
    [SuperResolutionMode.off],
    [SuperResolutionMode.efficiency, SuperResolutionMode.quality],
    [SuperResolutionMode.artCnnEfficiency, SuperResolutionMode.artCnnQuality],
    [SuperResolutionMode.fsrcnnxEfficiency, SuperResolutionMode.fsrcnnxQuality],
  ];

  @override
  Widget build(BuildContext context) => PlayerPopoverHold(
    builder: (context, control) => FPopoverMenu(
      control: control,
      maxHeight: playerPopoverMenuMaxHeight(context),
    menuAnchor: .topRight,
    childAnchor: .bottomRight,
    menuBuilder: (context, controller, _) => [
      for (final group in _groups)
        FItemGroup(
          children: [
            for (final value in group)
              FItem(
                key: ValueKey('super-resolution-${value.name}'),
                title: Text(_label(context, value)),
                subtitle: switch (_subtitle(context, value)) {
                  final text? => Text(text),
                  null => null,
                },
                selected: mode == value,
                suffix: mode == value
                    ? const Icon(FLucideIcons.check, size: 16)
                    : null,
                onPress: () {
                  controller.hide();
                  unawaited(onChanged(value));
                },
              ),
          ],
        ),
    ],
    builder: (context, controller, _) => FButton(
      key: const ValueKey('super-resolution-menu'),
      variant: .ghost,
      style: playerOverlayButtonStyleFor(style),
      size: .sm,
      onPress: enabled ? controller.toggle : null,
      semanticsLabel: context.l10n.superResolution,
      mainAxisSize: MainAxisSize.min,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SuperResolutionIcon(
            size: 18,
            color: mode == SuperResolutionMode.off
                ? const Color(0xFFFFFFFF)
                : context.theme.colors.primary,
          ),
          if (mode != SuperResolutionMode.off) ...[
            const SizedBox(width: 6),
            Text(
              _activeLabel(context, mode),
              style: context.theme.typography.body.xs.copyWith(
                color: const Color(0xFFFFFFFF),
              ),
            ),
          ],
        ],
      ),
    ),
  ),
  );

  String _label(BuildContext context, SuperResolutionMode mode) =>
      switch (mode) {
        SuperResolutionMode.off => context.l10n.superResolutionOff,
        SuperResolutionMode.efficiency =>
          context.l10n.superResolutionEfficiency,
        SuperResolutionMode.quality => context.l10n.superResolutionQuality,
        SuperResolutionMode.artCnnEfficiency =>
          context.l10n.superResolutionArtCnnEfficiency,
        SuperResolutionMode.artCnnQuality =>
          context.l10n.superResolutionArtCnnQuality,
        SuperResolutionMode.fsrcnnxEfficiency =>
          context.l10n.superResolutionFsrcnnxEfficiency,
        SuperResolutionMode.fsrcnnxQuality =>
          context.l10n.superResolutionFsrcnnxQuality,
      };

  String? _subtitle(BuildContext context, SuperResolutionMode mode) =>
      switch (mode) {
        SuperResolutionMode.off => null,
        SuperResolutionMode.efficiency =>
          context.l10n.superResolutionAnime4kEfficiencySubtitle,
        SuperResolutionMode.quality =>
          context.l10n.superResolutionAnime4kQualitySubtitle,
        SuperResolutionMode.artCnnEfficiency =>
          context.l10n.superResolutionArtCnnEfficiencySubtitle,
        SuperResolutionMode.artCnnQuality =>
          context.l10n.superResolutionArtCnnQualitySubtitle,
        SuperResolutionMode.fsrcnnxEfficiency =>
          context.l10n.superResolutionFsrcnnxEfficiencySubtitle,
        SuperResolutionMode.fsrcnnxQuality =>
          context.l10n.superResolutionFsrcnnxQualitySubtitle,
      };

  String _activeLabel(BuildContext context, SuperResolutionMode mode) =>
      switch (mode) {
        SuperResolutionMode.off => '',
        SuperResolutionMode.efficiency =>
          context.l10n.superResolutionEfficiencyActive,
        SuperResolutionMode.quality =>
          context.l10n.superResolutionQualityActive,
        SuperResolutionMode.artCnnEfficiency =>
          context.l10n.superResolutionArtCnnEfficiencyActive,
        SuperResolutionMode.artCnnQuality =>
          context.l10n.superResolutionArtCnnQualityActive,
        SuperResolutionMode.fsrcnnxEfficiency =>
          context.l10n.superResolutionFsrcnnxEfficiencyActive,
        SuperResolutionMode.fsrcnnxQuality =>
          context.l10n.superResolutionFsrcnnxQualityActive,
      };
}

class _SubtitleMenu extends StatelessWidget {
  const _SubtitleMenu({
    required this.tracks,
    required this.selected,
    required this.onChanged,
    required this.showStyle,
    required this.style,
  });

  final bool showStyle;
  final PlayerControlStyle style;
  final List<SubtitleTrack> tracks;
  final SubtitleTrack selected;
  final Future<void> Function(SubtitleTrack track) onChanged;

  @override
  Widget build(BuildContext context) {
    final choices = <SubtitleTrack>[
      SubtitleTrack.no(),
      SubtitleTrack.auto(),
      ...tracks.where((track) => track.id != 'no' && track.id != 'auto'),
    ];
    final labels = [
      for (var index = 0; index < choices.length; index++)
        formatSubtitleTrack(context.l10n, choices[index], index - 1),
    ];
    final menuStyle = context.theme.popoverMenuStyle;
    final itemGroupStyle = menuStyle.itemGroupStyle;
    return PlayerPopoverHold(
      builder: (context, control) => FPopover(
        control: control,
        style: menuStyle,
      popoverClipBehavior: Clip.antiAlias,
      constraints: FPortalConstraints(
        minWidth: menuStyle.minWidth,
        maxWidth: menuStyle.maxWidth,
      ),
      popoverAnchor: .bottomRight,
      childAnchor: .topRight,
      popoverBuilder: (context, controller) {
        final trackItems = [
          for (var index = 0; index < choices.length; index++)
            FItem(
              key: ValueKey('subtitle-${choices[index].id}'),
              title: Text(
                labels[index].title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              subtitle: labels[index].details == null
                  ? null
                  : Text(labels[index].details!),
              selected: selected == choices[index],
              suffix: selected == choices[index]
                  ? const Icon(FLucideIcons.check, size: 16)
                  : null,
              onPress: () {
                controller.hide();
                unawaited(onChanged(choices[index]));
              },
            ),
        ];
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: playerPopoverMenuMaxHeight(context),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Flexible(
                child: SingleChildScrollView(
                  physics: const ClampingScrollPhysics(),
                  child: FItemGroup(
                    style: itemGroupStyle,
                    divider: FItemDivider.full,
                    children: trackItems,
                  ),
                ),
              ),
              if (showStyle) ...[
                Container(
                  height: 1,
                  color: context.theme.colors.border,
                ),
                FItemGroup(
                  style: itemGroupStyle,
                  children: [
                    FItem(
                      key: const ValueKey('subtitle-style'),
                      title: Text(context.l10n.subtitleStyle),
                      prefix: const Icon(
                        FLucideIcons.slidersHorizontal,
                        size: 16,
                      ),
                      onPress: () {
                        controller.hide();
                        unawaited(showSubtitleStyleDialog(context));
                      },
                    ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
      builder: (context, controller, _) => FButton.icon(
        key: const ValueKey('subtitle-menu'),
        variant: .ghost,
        style: playerOverlayButtonStyleFor(style),
        size: .sm,
        onPress: controller.toggle,
        semanticsLabel: context.l10n.subtitles,
        child: Icon(
          selected.id == 'no'
              ? FLucideIcons.captionsOff
              : FLucideIcons.captions,
          size: 18,
          color: const Color(0xFFFFFFFF),
        ),
      ),
    ),
    );
  }
}
