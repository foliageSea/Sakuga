part of 'detail_page.dart';

class _Credits extends StatelessWidget {
  const _Credits({required this.item});

  final MediaItem item;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final sections = <List<Widget>>[
      if (item.people.isNotEmpty)
        [
          _SectionTitle(l.cast),
          const SizedBox(height: 12),
          _CastRow(people: item.people),
        ],
      if (item.studios.isNotEmpty)
        [
          _SectionTitle(l.studios),
          const SizedBox(height: 8),
          Text(
            item.studios.join(' · '),
            style: theme.typography.body.sm.copyWith(
              color: theme.colors.mutedForeground,
            ),
          ),
        ],
      if (item.externalLinks.isNotEmpty)
        [
          _SectionTitle(l.externalLinks),
          const SizedBox(height: 12),
          Wrap(
            key: const ValueKey('detail-external-links'),
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final link in item.externalLinks)
                _ExternalLinkTag(link: link),
            ],
          ),
        ],
    ];
    if (sections.isEmpty) return const SizedBox.shrink();
    return Padding(
      key: const ValueKey('detail-about'),
      padding: const EdgeInsets.only(top: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (index, section) in sections.indexed) ...[
            if (index > 0) const SizedBox(height: 24),
            ...section,
          ],
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: context.theme.typography.body.lg.copyWith(
      fontWeight: FontWeight.w600,
    ),
  );
}

/// A horizontally scrolling list of cast and crew.
class _CastRow extends ConsumerWidget {
  const _CastRow({required this.people});

  final List<MediaPerson> people;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final showAvatars = ref.watch(
      settingsProvider.select((settings) => settings.showCastAvatars),
    );
    final width = isMobileLayout(context) ? 84.0 : 104.0;
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context)
          .copyWith(dragDevices: PointerDeviceKind.values.toSet()),
      child: SingleChildScrollView(
        key: const ValueKey('detail-cast'),
        scrollDirection: Axis.horizontal,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final (index, person) in people.take(24).indexed) ...[
              if (index > 0) SizedBox(width: showAvatars ? 14 : 8),
              if (showAvatars)
                SizedBox(
                  width: width,
                  child: _PersonCard(person: person),
                )
              else
                _PersonTag(person: person),
            ],
          ],
        ),
      ),
    );
  }
}

class _PersonTag extends StatelessWidget {
  const _PersonTag({required this.person});

  final MediaPerson person;

  @override
  Widget build(BuildContext context) {
    final role = person.role.isNotEmpty ? person.role : person.type;
    return FBadge(
      variant: .secondary,
      child: Text.rich(
        TextSpan(
          text: person.name,
          children: [
            if (role.isNotEmpty)
              TextSpan(
                text: ' · $role',
                style: TextStyle(color: context.theme.colors.mutedForeground),
              ),
          ],
        ),
        maxLines: 1,
        softWrap: false,
      ),
    );
  }
}

class _PersonCard extends StatelessWidget {
  const _PersonCard({required this.person});

  final MediaPerson person;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final colors = theme.colors;
    final image = person.image;
    final role = person.role.isNotEmpty ? person.role : person.type;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AspectRatio(
          aspectRatio: 1,
          child: ClipRRect(
            borderRadius: theme.style.borderRadius.lg,
            child: MediaImage(
              url: image?.url(width: 240),
              headers: image?.headers ?? const {},
              icon: FLucideIcons.user,
            ),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          person.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: theme.typography.body.sm,
        ),
        if (role.isNotEmpty)
          Text(
            role,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: theme.typography.body.xs.copyWith(
              color: colors.mutedForeground,
            ),
          ),
      ],
    );
  }
}


class _ExternalLinkTag extends StatelessWidget {
  const _ExternalLinkTag({required this.link});

  final MediaExternalLink link;

  @override
  Widget build(BuildContext context) {
    final (assetPath, label) = switch (link.source) {
      MediaExternalLinkSource.tmdb => (
        'assets/icons/metadata/tmdb.png',
        'TMDB',
      ),
      MediaExternalLinkSource.bangumi => (
        'assets/icons/metadata/bangumi.png',
        'Bangumi',
      ),
    };
    return Semantics(
      link: true,
      label: label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: GestureDetector(
          key: ValueKey('detail-external-link-${link.source.name}'),
          behavior: HitTestBehavior.opaque,
          onTap: () => openDocumentation(context, link.url),
          child: FBadge(
            variant: .secondary,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              spacing: 6,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: Image.asset(
                    assetPath,
                    width: 14,
                    height: 14,
                    fit: BoxFit.cover,
                    filterQuality: FilterQuality.medium,
                  ),
                ),
                Text(label, maxLines: 1, softWrap: false),
                Icon(
                  FLucideIcons.externalLink,
                  size: 12,
                  color: context.theme.colors.mutedForeground,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

