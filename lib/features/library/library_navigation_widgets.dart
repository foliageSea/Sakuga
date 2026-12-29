part of 'library_page.dart';

class _LibraryViewSwitcher extends StatelessWidget {
  const _LibraryViewSwitcher({
    required this.views,
    required this.selectedId,
    required this.onSelect,
  });

  final List<MediaLibrary> views;
  final String selectedId;
  final ValueChanged<String> onSelect;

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
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: LayoutBuilder(
        builder: (context, constraints) => Container(
          key: const ValueKey('library-view-switcher'),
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
                  for (final view in views)
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: math.max(0, constraints.maxWidth - 2 * inset),
                      ),
                      child: FButton(
                        key: ValueKey('library-view-${view.id}'),
                        builder: responsiveButtonContent,
                        mainAxisSize: MainAxisSize.min,
                        size: .sm,
                        variant: .ghost,
                        style: buttonStyle,
                        selected: view.id == selectedId,
                        semanticsLabel: view.name,
                        onPress: () => onSelect(view.id),
                        child: Text(
                          view.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: view.id == selectedId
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

class _FolderBreadcrumbs extends StatelessWidget {
  const _FolderBreadcrumbs({
    required this.stack,
    required this.onSelect,
    this.rootLabel,
  });

  final List<({String id, String name})> stack;
  final ValueChanged<int> onSelect;
  final String? rootLabel;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final rootText = (rootLabel != null && rootLabel!.trim().isNotEmpty)
        ? rootLabel!.trim()
        : l.webdavRootFolder;
    return SizedBox(
      key: const ValueKey('webdav-breadcrumbs'),
      height: 36,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (stack.isNotEmpty) ...[
              FButton.icon(
                key: const ValueKey('webdav-up'),
                variant: .ghost,
                size: .sm,
                semanticsLabel: l.webdavParentFolder,
                onPress: () => onSelect(stack.length - 2),
                child: const Icon(FLucideIcons.arrowUp, size: 16),
              ),
              const SizedBox(width: 4),
            ],
            FBreadcrumb(
              children: [
                FBreadcrumbItem(
                  key: const ValueKey('webdav-crumb-root'),
                  current: stack.isEmpty,
                  onPress: stack.isEmpty ? null : () => onSelect(-1),
                  child: Text(rootText),
                ),
                for (var i = 0; i < stack.length; i++)
                  FBreadcrumbItem(
                    key: ValueKey('webdav-crumb-$i'),
                    current: i == stack.length - 1,
                    onPress: i == stack.length - 1 ? null : () => onSelect(i),
                    child: Text(stack[i].name),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
