part of 'cast_remote_page.dart';

class _WideEpisodeStrip extends StatefulWidget {
  const _WideEpisodeStrip({
    required this.episodes,
    required this.activeItemId,
    required this.title,
    required this.onOpenAll,
    required this.onSelectEpisode,
    this.enabled = true,
  });

  final List<MediaItem> episodes;
  final String activeItemId;
  final String title;
  final VoidCallback onOpenAll;
  final ValueChanged<MediaItem> onSelectEpisode;
  final bool enabled;

  @override
  State<_WideEpisodeStrip> createState() => _WideEpisodeStripState();
}

class _WideEpisodeStripState extends State<_WideEpisodeStrip> {
  static const _itemWidth = 216.0;
  static const _itemGap = 12.0;

  final ScrollController _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _scrollToActive(animate: false),
    );
  }

  @override
  void didUpdateWidget(covariant _WideEpisodeStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.activeItemId != widget.activeItemId ||
        oldWidget.episodes.length != widget.episodes.length) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _scrollToActive(animate: true),
      );
    }
  }

  void _scrollToActive({required bool animate}) {
    if (!mounted || !_scrollController.hasClients) return;
    final idx = widget.episodes.indexWhere((e) => e.id == widget.activeItemId);
    if (idx < 0) return;
    final position = _scrollController.position;
    final target = (idx * (_itemWidth + _itemGap) - _itemGap * 2).clamp(
      0.0,
      position.maxScrollExtent,
    );
    if (animate) {
      unawaited(
        _scrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
        ),
      );
    } else {
      _scrollController.jumpTo(target);
    }
  }

  void _page(int direction) {
    if (!_scrollController.hasClients) return;
    final position = _scrollController.position;
    final target =
        (position.pixels + direction * position.viewportDimension * 0.9).clamp(
          0.0,
          position.maxScrollExtent,
        );
    unawaited(
      _scrollController.animateTo(
        target,
        duration: const Duration(milliseconds: 320),
        curve: Curves.easeOutCubic,
      ),
    );
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    return Opacity(
      opacity: widget.enabled ? 1.0 : 0.55,
      child: IgnorePointer(
        ignoring: !widget.enabled,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        widget.title,
                        style: theme.typography.body.lg.copyWith(
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        l.libraryEpisodeCount(widget.episodes.length),
                        style: theme.typography.body.sm.copyWith(
                          color: theme.colors.mutedForeground,
                        ),
                      ),
                    ],
                  ),
                ),
                FButton.icon(
                  key: const ValueKey('cast-episodes-prev'),
                  variant: .ghost,
                  size: .sm,
                  semanticsLabel: l.back,
                  onPress: () => _page(-1),
                  child: const Icon(FLucideIcons.chevronLeft),
                ),
                const SizedBox(width: 2),
                FButton.icon(
                  key: const ValueKey('cast-episodes-next'),
                  variant: .ghost,
                  size: .sm,
                  semanticsLabel: l.nextEpisode,
                  onPress: () => _page(1),
                  child: const Icon(FLucideIcons.chevronRight),
                ),
                const SizedBox(width: 2),
                FButton.icon(
                  key: const ValueKey('cast-episodes-button'),
                  variant: .ghost,
                  size: .sm,
                  semanticsLabel: l.episodes,
                  onPress: widget.onOpenAll,
                  child: const Icon(FLucideIcons.listVideo),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ScrollConfiguration(
              behavior: ScrollConfiguration.of(
                context,
              ).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
              child: SingleChildScrollView(
                key: const ValueKey('cast-episodes-row'),
                controller: _scrollController,
                scrollDirection: Axis.horizontal,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (index, episode) in widget.episodes.indexed) ...[
                      if (index > 0) const SizedBox(width: _itemGap),
                      SizedBox(
                        width: _itemWidth,
                        child: MediaPreviewCard(
                          key: ValueKey('cast-episode-card-${episode.id}'),
                          item: episode,
                          title: episode.indexNumber == null
                              ? episode.name
                              : l.episodeTitle(
                                  episode.indexNumber!,
                                  episode.name,
                                ),
                          overview: '',
                          playOnTap: true,
                          highlighted: episode.id == widget.activeItemId,
                          highlightKey: ValueKey(
                            'cast-episode-active-${episode.id}',
                          ),
                          onTap: () => widget.onSelectEpisode(episode),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _OptionCardButton extends StatelessWidget {
  const _OptionCardButton({
    required this.icon,
    required this.label,
    required this.valueLabel,
    required this.onTap,
    this.enabled = true,
    super.key,
  });

  final IconData icon;
  final String label;
  final String valueLabel;
  final VoidCallback onTap;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return Semantics(
      button: true,
      enabled: enabled,
      label: '$label · $valueLabel',
      child: _HoverableTap(
        borderRadius: BorderRadius.circular(14),
        enabled: enabled,
        onTap: onTap,
        builder: (hovered) => Opacity(
          opacity: enabled ? 1.0 : 0.45,
          child: _TintedSurface(
            borderRadius: BorderRadius.circular(14),
            color: hovered ? const Color(0x2AFFFFFF) : const Color(0x18FFFFFF),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 17, color: const Color(0xE6FFFFFF)),
                const SizedBox(height: 5),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.typography.body.xs.copyWith(
                    color: const Color(0xF0FFFFFF),
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  valueLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.typography.body.xs.copyWith(
                    color: const Color(0x99FFFFFF),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionPillButton extends StatelessWidget {
  const _ActionPillButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.destructive = false,
    super.key,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final color = destructive
        ? const Color(0xFFFDA4AF)
        : const Color(0xF0FFFFFF);
    return Semantics(
      button: true,
      label: label,
      child: _HoverableTap(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        builder: (hovered) => _TintedSurface(
          borderRadius: BorderRadius.circular(14),
          color: destructive
              ? (hovered ? const Color(0x36FB7185) : const Color(0x22FB7185))
              : (hovered ? const Color(0x28FFFFFF) : const Color(0x16FFFFFF)),
          borderColor: destructive ? const Color(0x44FB7185) : null,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 16, color: color),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.theme.typography.body.xs.copyWith(
                    color: color,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _GlassIconCircle extends StatelessWidget {
  const _GlassIconCircle({
    required this.icon,
    required this.semanticsLabel,
    required this.onTap,
    this.size = 40,
    this.badge,
    this.iconColor,
    this.enabled = true,
    super.key,
  });

  final IconData icon;
  final String semanticsLabel;
  final VoidCallback onTap;
  final double size;
  final String? badge;
  final Color? iconColor;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: enabled,
    label: semanticsLabel,
    child: _HoverableTap(
      borderRadius: BorderRadius.circular(999),
      enabled: enabled,
      onTap: onTap,
      builder: (hovered) => Opacity(
        opacity: enabled ? 1.0 : 0.4,
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            color: hovered ? const Color(0x2EFFFFFF) : const Color(0x18FFFFFF),
            shape: BoxShape.circle,
            border: Border.all(color: const Color(0x20FFFFFF)),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: badge != null ? 15 : 18,
                color: iconColor ?? const Color(0xEBFFFFFF),
              ),
              if (badge != null)
                Text(
                  badge!,
                  style: const TextStyle(
                    fontSize: 9,
                    height: 1.0,
                    color: Color(0xB3FFFFFF),
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _HoverableTap extends StatefulWidget {
  const _HoverableTap({
    required this.builder,
    required this.onTap,
    this.borderRadius,
    this.enabled = true,
    super.key,
  });

  final Widget Function(bool hovered) builder;
  final VoidCallback onTap;
  final BorderRadius? borderRadius;
  final bool enabled;

  @override
  State<_HoverableTap> createState() => _HoverableTapState();
}

class _HoverableTapState extends State<_HoverableTap> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) {
      return widget.builder(false);
    }
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: widget.builder(_hovered),
      ),
    );
  }
}

class _TintedSurface extends StatelessWidget {
  const _TintedSurface({
    required this.child,
    required this.borderRadius,
    this.padding,
    this.color,
    this.borderColor,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final EdgeInsetsGeometry? padding;
  final Color? color;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: color ?? const Color(0x1AFFFFFF),
      borderRadius: borderRadius,
      border: Border.all(
        color: borderColor ?? const Color(0x1EFFFFFF),
      ),
    ),
    child: padding == null ? child : Padding(padding: padding!, child: child),
  );
}

class _SelectableOptionRow extends StatelessWidget {
  const _SelectableOptionRow({
    required this.title,
    required this.selected,
    required this.onTap,
    this.subtitle,
    super.key,
  });

  final String title;
  final String? subtitle;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final colors = theme.colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: selected
              ? colors.primary.withValues(alpha: 0.12)
              : colors.foreground.withValues(alpha: 0.04),
          borderRadius: theme.style.borderRadius.md,
          border: Border.all(
            color: selected ? colors.primary : colors.border,
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.typography.body.sm.copyWith(
                        fontWeight: FontWeight.w600,
                        color: selected ? colors.primary : colors.foreground,
                      ),
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.typography.body.xs.copyWith(
                          color: colors.mutedForeground,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (selected) ...[
                const SizedBox(width: 8),
                Icon(FLucideIcons.check, size: 16, color: colors.primary),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _DiagRow extends StatelessWidget {
  const _DiagRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 86,
          child: Text(
            label,
            style: theme.typography.body.xs.copyWith(
              color: theme.colors.mutedForeground,
            ),
          ),
        ),
        Expanded(
          child: Text(
            value,
            style: theme.typography.body.xs.copyWith(
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
      ],
    );
  }
}

String formatCastDuration(Duration d) {
  final totalSeconds = d.isNegative ? 0 : d.inSeconds;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;
  if (hours > 0) {
    return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }
  return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
}

String _audioTrackTitle(
  dynamic l,
  PlaybackAudioTrack track,
  int index,
) {
  final title = track.title?.trim();
  if (title != null && title.isNotEmpty) return title;
  final lang = track.language?.trim();
  if (lang != null && lang.isNotEmpty) return lang.toUpperCase();
  return '${l.audioTracks} ${index + 1}';
}

String _subtitleLabel(dynamic l, SubtitleSource sub, int index) {
  final title = sub.title?.trim();
  if (title != null && title.isNotEmpty) return title;
  final lang = sub.language?.trim();
  if (lang != null && lang.isNotEmpty) return lang.toUpperCase();
  return '${l.subtitles} ${index + 1}';
}

String? _subtitleFormatLabel(SubtitleSource sub) {
  final codec = sub.codec?.trim();
  if (codec != null && codec.isNotEmpty) {
    return switch (codec.toLowerCase()) {
      'subrip' || 'srt' => 'SRT',
      'webvtt' || 'vtt' => 'WebVTT',
      'hdmv_pgs_subtitle' || 'pgssub' || 'pgs' => 'PGS',
      'dvd_subtitle' || 'dvdsub' || 'vobsub' => 'VobSub',
      'dvb_subtitle' || 'dvbsub' => 'DVB',
      'mov_text' || 'tx3g' => 'TX3G',
      _ => codec.toUpperCase(),
    };
  }
  if (sub.url.isNotEmpty) {
    return inferSubtitleExtension(sub.url).toUpperCase();
  }
  return null;
}
