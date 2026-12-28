part of 'downloads_page.dart';

class _ManageAnimatedSlot extends StatelessWidget {
  const _ManageAnimatedSlot({
    required this.visible,
    required this.alignment,
    required this.child,
  });

  final bool visible;
  final AlignmentGeometry alignment;
  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRect(
    child: AnimatedAlign(
      duration: _kManageTransitionDuration,
      curve: _kManageTransitionCurve,
      alignment: alignment,
      widthFactor: visible ? 1 : 0,
      child: AnimatedOpacity(
        duration: _kManageTransitionDuration,
        curve: _kManageTransitionCurve,
        opacity: visible ? 1 : 0,
        child: ExcludeSemantics(
          excluding: !visible,
          child: IgnorePointer(ignoring: !visible, child: child),
        ),
      ),
    ),
  );
}

class _SelectionIndicator extends StatelessWidget {
  const _SelectionIndicator({
    required this.visible,
    required this.selected,
  });

  final bool visible;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = context.theme.colors;
    return _ManageAnimatedSlot(
      visible: visible,
      alignment: Alignment.centerLeft,
      child: Padding(
        padding: const EdgeInsets.only(right: 10),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 150),
          transitionBuilder: (child, animation) =>
              ScaleTransition(scale: animation, child: child),
          child: Icon(
            selected ? FLucideIcons.circleCheck : FLucideIcons.circle,
            key: ValueKey(selected),
            size: 20,
            color: selected ? colors.primary : colors.mutedForeground,
          ),
        ),
      ),
    );
  }
}

class _DownloadsTabSwitcher extends StatelessWidget {
  const _DownloadsTabSwitcher({
    required this.selectedIndex,
    required this.completedLabel,
    required this.queueLabel,
    required this.onSelect,
  });

  final int selectedIndex;
  final String completedLabel;
  final String queueLabel;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    const radius = BorderRadius.all(Radius.circular(999));
    const shape = StadiumBorder();
    const inset = 4.0;
    final colors = context.theme.colors;
    final selectedColor = colors.brightness == Brightness.dark
        ? colors.hover(colors.secondary)
        : colors.background;
    final buttonStyle = FButtonStyleDelta.delta(
      contentStyle: const .delta(
        padding: .add(EdgeInsets.symmetric(horizontal: 8)),
      ),
      decoration: FVariants.from(
        const ShapeDecoration(shape: shape),
        variants: {
          [.hovered, .pressed]: .shapeDelta(color: colors.hover(colors.muted)),
          [.selected]: .shapeDelta(
            color: selectedColor,
            shape: StadiumBorder(side: BorderSide(color: colors.border)),
          ),
        },
      ),
      focusedOutlineStyle: const .delta(borderRadius: radius),
    );
    final scrollBehavior = ScrollConfiguration.of(context);
    final tabs = [
      (
        key: const ValueKey('downloads-tab-completed'),
        index: 0,
        label: completedLabel,
      ),
      (
        key: const ValueKey('downloads-tab-queue'),
        index: 1,
        label: queueLabel,
      ),
    ];
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: LayoutBuilder(
        builder: (context, constraints) => Container(
          key: const ValueKey('downloads-tab-switcher'),
          decoration: ShapeDecoration(
            shape: StadiumBorder(side: BorderSide(color: colors.border)),
          ),
          clipBehavior: Clip.antiAlias,
          child: ScrollConfiguration(
            behavior: scrollBehavior.copyWith(
              scrollbars: false,
              dragDevices: {
                ...scrollBehavior.dragDevices,
                PointerDeviceKind.mouse,
              },
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.all(inset),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: 2,
                children: [
                  for (final tab in tabs)
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: math.max(0, constraints.maxWidth - 2 * inset),
                      ),
                      child: FButton(
                        key: tab.key,
                        builder: responsiveButtonContent,
                        mainAxisSize: MainAxisSize.min,
                        size: .sm,
                        variant: .ghost,
                        style: buttonStyle,
                        selected: tab.index == selectedIndex,
                        semanticsLabel: tab.label,
                        onPress: () => onSelect(tab.index),
                        child: Text(
                          tab.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: tab.index == selectedIndex
                              ? const TextStyle(fontWeight: FontWeight.w600)
                              : null,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _OfflineMediaGrid extends StatelessWidget {
  const _OfflineMediaGrid({required this.cards});

  final List<Widget> cards;

  @override
  Widget build(BuildContext context) {
    final mobile = isMobileLayout(context);
    final spacing = mobile ? 12.0 : 20.0;
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final columns = mobile
            ? 2
            : ((constraints.crossAxisExtent + spacing) / 240).floor().clamp(
                2,
                6,
              );
        final rows = (cards.length / columns).ceil();
        return SliverList(
          delegate: SliverChildBuilderDelegate((context, row) {
            final start = row * columns;
            final end = math.min(start + columns, cards.length);
            return Padding(
              padding: EdgeInsets.only(bottom: mobile ? 12 : 24),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (var column = 0; column < columns; column++) ...[
                    if (column > 0) SizedBox(width: spacing),
                    Expanded(
                      child: start + column < end
                          ? cards[start + column]
                          : const SizedBox.shrink(),
                    ),
                  ],
                ],
              ),
            );
          }, childCount: rows),
        );
      },
    );
  }
}

class _OfflinePosterCard extends StatelessWidget {
  const _OfflinePosterCard({
    required this.posterPath,
    required this.title,
    required this.subtitle,
    required this.hasPendingSync,
    required this.managing,
    required this.selected,
    required this.onTap,
    this.onLongPress,
    this.heroTag,
    this.badgeText,
    this.progress,
    super.key,
  });

  final String? posterPath;
  final String title;
  final String subtitle;
  final bool hasPendingSync;
  final bool managing;
  final bool selected;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Object? heroTag;
  final String? badgeText;
  final double? progress;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final colors = theme.colors;
    final radius = theme.style.borderRadius.md;

    Widget posterFace(BuildContext context, Widget poster) => Stack(
      fit: StackFit.expand,
      children: [
        poster,
        AnimatedOpacity(
          duration: _kManageTransitionDuration,
          curve: _kManageTransitionCurve,
          opacity: managing && selected ? 1 : 0,
          child: const IgnorePointer(
            child: ColoredBox(color: Color(0x33000000)),
          ),
        ),
        if (badgeText != null && badgeText!.isNotEmpty)
          Positioned(
            top: 8,
            right: 8,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: const Color(0x99000000),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                child: Text(
                  badgeText!,
                  style: theme.typography.body.xs.copyWith(
                    color: const Color(0xFFFFFFFF),
                  ),
                ),
              ),
            ),
          ),
        if (hasPendingSync)
          Positioned(
            top: 8,
            left: 8,
            child: AnimatedOpacity(
              duration: _kManageTransitionDuration,
              curve: _kManageTransitionCurve,
              opacity: managing ? 0 : 1,
              child: Container(
                padding: const EdgeInsets.all(4),
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Color(0x99000000),
                ),
                child: const Icon(
                  FLucideIcons.cloudUpload,
                  size: 13,
                  color: Color(0xFFFFFFFF),
                ),
              ),
            ),
          ),
        Positioned(
          top: 8,
          left: 8,
          child: IgnorePointer(
            ignoring: !managing,
            child: AnimatedOpacity(
              duration: _kManageTransitionDuration,
              curve: _kManageTransitionCurve,
              opacity: managing ? 1 : 0,
              child: AnimatedScale(
                duration: _kManageTransitionDuration,
                curve: _kManageTransitionCurve,
                scale: managing ? 1 : 0.7,
                child: Container(
                  width: 24,
                  height: 24,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: selected ? colors.primary : const Color(0x99000000),
                    border: Border.all(
                      color: selected
                          ? colors.primary
                          : const Color(0xCCFFFFFF),
                      width: 1.5,
                    ),
                  ),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 150),
                    child: selected
                        ? Icon(
                            FLucideIcons.check,
                            key: const ValueKey(true),
                            size: 14,
                            color: colors.primaryForeground,
                          )
                        : const SizedBox.shrink(key: ValueKey(false)),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (progress != null && progress! > 0)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: MediaProgressBar(value: progress!),
          ),
        IgnorePointer(
          child: AnimatedContainer(
            duration: _kManageTransitionDuration,
            curve: _kManageTransitionCurve,
            decoration: BoxDecoration(
              borderRadius: radius,
              border: Border.all(
                color: managing && selected
                    ? colors.primary
                    : const Color(0x00000000),
                width: 2,
              ),
            ),
          ),
        ),
      ],
    );

    final thumbnail = AspectRatio(
      aspectRatio: 2 / 3,
      child: PosterHoverFrame(
        effect: managing
            ? PosterHoverEffect.none
            : PosterHoverEffectScope.of(context),
        borderRadius: radius,
        heroTag: heroTag,
        faceBuilder: posterFace,
        child: OfflinePosterImage(
          filePath: posterPath,
          borderRadius: BorderRadius.zero,
        ),
      ),
    );

    return Semantics(
      button: true,
      label: title,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          onLongPress: onLongPress,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              thumbnail,
              const SizedBox(height: 10),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.typography.body.md.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.typography.body.sm.copyWith(
                  color: colors.mutedForeground,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
