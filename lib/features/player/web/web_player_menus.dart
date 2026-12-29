part of 'web_player_page.dart';

class _WebSubtitleOverlay extends ConsumerWidget {
  const _WebSubtitleOverlay({required this.controller});

  final WebVideoController controller;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final style = ref.watch(settingsProvider.select(_subtitleStyle));
    return IgnorePointer(
      child: ValueListenableBuilder<String>(
        valueListenable: controller.subtitleText,
        builder: (context, text, _) => text.isEmpty
            ? const SizedBox.shrink()
            : LayoutBuilder(
                builder: (context, constraints) => SubtitlePlacement(
                  position: style.verticalPosition,
                  videoAspectRatio: controller.videoAspectRatio,
                  child: SubtitleCaption(
                    text: text,
                    fontSize: style.fontSize,
                    backgroundOpacity: style.backgroundOpacity,
                    shadowStrength: style.shadowStrength,
                    textScaler: TextScaler.linear(
                      subtitleTextScale(constraints),
                    ),
                  ),
                ),
              ),
      ),
    );
  }
}

class _WebTrackMenu extends StatelessWidget {
  const _WebTrackMenu({
    required this.controlKey,
    required this.label,
    required this.icon,
    required this.enabled,
    required this.choices,
    this.style = PlayerControlStyle.classic,
    this.showSubtitleStyle = false,
  });

  final Key controlKey;
  final String label;
  final IconData icon;
  final bool enabled;
  final List<_WebTrackChoice> choices;
  final PlayerControlStyle style;
  final bool showSubtitleStyle;

  @override
  Widget build(BuildContext context) {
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
        popoverBuilder: (context, controller) => ConstrainedBox(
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
                    children: [
                      for (final choice in choices)
                        FItem(
                          key: choice.key,
                          title: Text(
                            choice.label,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          selected: choice.selected,
                          suffix: choice.selected
                              ? const Icon(FLucideIcons.check, size: 16)
                              : null,
                          onPress: !enabled
                              ? null
                              : () {
                                  controller.hide();
                                  choice.onSelect();
                                },
                        ),
                    ],
                  ),
                ),
              ),
              if (showSubtitleStyle) ...[
                Container(height: 1, color: context.theme.colors.border),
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
        ),
        builder: (_, controller, _) => PlayerControlButton(
          key: controlKey,
          style: style,
          label: label,
          icon: icon,
          onPress: enabled ? controller.toggle : null,
        ),
      ),
    );
  }
}

class _WebTrackChoice {
  const _WebTrackChoice({
    required this.key,
    required this.label,
    required this.selected,
    required this.onSelect,
  });

  final Key key;
  final String label;
  final bool selected;
  final VoidCallback onSelect;
}

class _WebSuperResolutionMenu extends StatelessWidget {
  const _WebSuperResolutionMenu({
    required this.mode,
    required this.enabled,
    required this.onChanged,
  });

  final WebSuperResolutionMode mode;
  final bool enabled;
  final Future<void> Function(WebSuperResolutionMode mode) onChanged;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return PlayerPopoverHold(
      builder: (context, control) => FPopoverMenu(
        control: control,
        maxHeight: playerPopoverMenuMaxHeight(context, maxHeight: 320),
        menuAnchor: .topRight,
        childAnchor: .bottomRight,
        menuBuilder: (context, controller, _) => [
          FItemGroup(
            children: [
              for (final value in WebSuperResolutionMode.values)
                FItem(
                  key: ValueKey('web-super-resolution-${value.name}'),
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
          key: const ValueKey('web-super-resolution-menu'),
          variant: .ghost,
          style: playerOverlayButtonStyle,
          size: .sm,
          onPress: enabled ? controller.toggle : null,
          semanticsLabel: l.superResolution,
          mainAxisSize: MainAxisSize.min,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SuperResolutionIcon(
                size: 18,
                color: mode == WebSuperResolutionMode.off
                    ? const Color(0xFFFFFFFF)
                    : context.theme.colors.primary,
              ),
              if (mode != WebSuperResolutionMode.off) ...[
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
  }

  static String _label(
    BuildContext context,
    WebSuperResolutionMode mode,
  ) => switch (mode) {
    WebSuperResolutionMode.off => context.l10n.superResolutionOff,
    WebSuperResolutionMode.efficiency => context.l10n.superResolutionEfficiency,
    WebSuperResolutionMode.quality => context.l10n.superResolutionQuality,
  };

  static String? _subtitle(
    BuildContext context,
    WebSuperResolutionMode mode,
  ) => switch (mode) {
    WebSuperResolutionMode.off => null,
    WebSuperResolutionMode.efficiency =>
      context.l10n.superResolutionWebGpuEfficiencySubtitle,
    WebSuperResolutionMode.quality =>
      context.l10n.superResolutionWebGpuQualitySubtitle,
  };

  static String _activeLabel(
    BuildContext context,
    WebSuperResolutionMode mode,
  ) => switch (mode) {
    WebSuperResolutionMode.off => '',
    WebSuperResolutionMode.efficiency =>
      context.l10n.superResolutionEfficiencyActive,
    WebSuperResolutionMode.quality => context.l10n.superResolutionQualityActive,
  };
}
