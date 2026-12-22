import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../data/media_server/server_profile.dart';
import '../../shared/localization.dart';
import '../../shared/responsive_button.dart';
import '../../shared/widgets.dart';

typedef DirectoryEntry = ({String name, String path});
typedef DirectoryLister = Future<List<DirectoryEntry>> Function(String path);

/// Reusable section for displaying, renaming, drag-reordering, and removing
/// selected WebDAV / OpenList media library directories.
class DirectoryLibrariesSection extends StatelessWidget {
  const DirectoryLibrariesSection({
    super.key,
    required this.libraries,
    required this.onChanged,
    this.onSelectDirectories,
    this.enabled = true,
    this.loading = false,
  });

  final List<DirectoryLibrary> libraries;
  final ValueChanged<List<DirectoryLibrary>> onChanged;
  final VoidCallback? onSelectDirectories;
  final bool enabled;
  final bool loading;

  void _reorder(int oldIndex, int newIndex) {
    if (!enabled) return;
    if (oldIndex == newIndex) return;
    final updated = List<DirectoryLibrary>.of(libraries);
    final moved = updated.removeAt(oldIndex);
    updated.insert(newIndex, moved);
    onChanged(updated);
  }

  Future<void> _rename(BuildContext context, int index) async {
    if (!enabled) return;
    final current = libraries[index];
    final renamed = await _showRenameDialog(context, current);
    if (renamed == null) return;
    final updated = List<DirectoryLibrary>.of(libraries);
    updated[index] = current.copyWith(name: renamed);
    onChanged(updated);
  }

  void _remove(int index) {
    if (!enabled) return;
    final updated = List<DirectoryLibrary>.of(libraries)..removeAt(index);
    onChanged(updated);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    final radius = theme.style.borderRadius.md;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          spacing: 8,
          children: [
            Expanded(
              child: Text(
                l.directoryLibraries,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.typography.body.sm.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            FButton(
              key: const ValueKey('directory-libraries-select'),
              builder: responsiveButtonContent,
              mainAxisSize: MainAxisSize.min,
              size: .sm,
              variant: .outline,
              prefix: loading
                  ? const SizedBox.square(
                      dimension: 14,
                      child: FCircularProgress(),
                    )
                  : const Icon(FLucideIcons.folderPlus, size: 15),
              onPress: enabled && !loading ? onSelectDirectories : null,
              child: Text(l.directoryLibrariesSelect),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (libraries.isEmpty)
          Text(
            l.directoryLibrariesHelp,
            style: theme.typography.body.sm.copyWith(
              color: colors.mutedForeground,
            ),
          )
        else
          DecoratedBox(
            decoration: BoxDecoration(
              border: Border.all(color: colors.border),
              borderRadius: radius,
            ),
            child: ClipRRect(
              borderRadius: radius,
              child: ReorderableList(
                key: const ValueKey('directory-libraries-list'),
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: libraries.length,
                onReorderItem: _reorder,
                proxyDecorator: (child, index, animation) => DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.background,
                    border: Border.all(color: colors.primary),
                    borderRadius: radius,
                    boxShadow: [
                      BoxShadow(
                        color: colors.foreground.withValues(alpha: 0.12),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: child,
                ),
                itemBuilder: (context, index) {
                  final lib = libraries[index];
                  return _DirectoryLibraryRow(
                    key: ValueKey('dir-lib-item-${lib.path}'),
                    index: index,
                    library: lib,
                    enabled: enabled,
                    showDivider: index < libraries.length - 1,
                    onRename: () => _rename(context, index),
                    onRemove: () => _remove(index),
                  );
                },
              ),
            ),
          ),
      ],
    );
  }
}

class _DirectoryLibraryRow extends StatelessWidget {
  const _DirectoryLibraryRow({
    super.key,
    required this.index,
    required this.library,
    required this.enabled,
    required this.showDivider,
    required this.onRename,
    required this.onRemove,
  });

  final int index;
  final DirectoryLibrary library;
  final bool enabled;
  final bool showDivider;
  final VoidCallback onRename;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    final title = library.displayName(rootFallback: l.webdavRootFolder);

    return DecoratedBox(
      decoration: BoxDecoration(
        border: showDivider
            ? Border(bottom: BorderSide(color: colors.border))
            : null,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            ReorderableDragStartListener(
              index: index,
              enabled: enabled,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                child: Semantics(
                  label: l.directoryLibrariesReorder,
                  child: Icon(
                    FLucideIcons.gripVertical,
                    size: 16,
                    color: colors.mutedForeground,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 4),
            Icon(FLucideIcons.folder, size: 16, color: colors.mutedForeground),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.body.sm.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  Text(
                    library.path,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.body.xs.copyWith(
                      color: colors.mutedForeground,
                    ),
                  ),
                ],
              ),
            ),
            FTooltip(
              tipBuilder: (_, _) => Text(l.directoryLibrariesRename),
              child: FButton.icon(
                key: ValueKey('dir-lib-rename-$index'),
                variant: .ghost,
                size: .xs,
                semanticsLabel: l.directoryLibrariesRename,
                onPress: enabled ? onRename : null,
                child: const Icon(FLucideIcons.pencil, size: 14),
              ),
            ),
            FTooltip(
              tipBuilder: (_, _) => Text(l.directoryLibrariesRemove),
              child: FButton.icon(
                key: ValueKey('dir-lib-remove-$index'),
                variant: .ghost,
                size: .xs,
                semanticsLabel: l.directoryLibrariesRemove,
                onPress: enabled ? onRemove : null,
                child: const Icon(FLucideIcons.x, size: 14),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<String?> _showRenameDialog(
  BuildContext context,
  DirectoryLibrary library,
) {
  return showFDialog<String>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    builder: (context, style, animation) => FDialog(
      animation: animation,
      builder: (context, style) => _RenameDirectoryDialog(library: library),
    ),
  );
}

class _RenameDirectoryDialog extends StatefulWidget {
  const _RenameDirectoryDialog({required this.library});
  final DirectoryLibrary library;

  @override
  State<_RenameDirectoryDialog> createState() => _RenameDirectoryDialogState();
}

class _RenameDirectoryDialogState extends State<_RenameDirectoryDialog> {
  late final _controller = TextEditingController(text: widget.library.name);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _confirm() => Navigator.of(context).pop(_controller.text.trim());

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l.directoryLibrariesRenameTitle,
            style: theme.typography.body.lg.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            widget.library.path,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.typography.body.xs.copyWith(
              color: theme.colors.mutedForeground,
            ),
          ),
          const SizedBox(height: 12),
          FTextField(
            key: const ValueKey('dir-lib-rename-input'),
            control: .managed(controller: _controller),
            hint: widget.library.defaultName,
            description: Text(l.directoryLibrariesRenameHint),
            autofocus: true,
            textInputAction: TextInputAction.done,
            onSubmit: (_) => _confirm(),
          ),
          const SizedBox(height: 20),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
              FButton(
                builder: responsiveButtonContent,
                mainAxisSize: MainAxisSize.min,
                variant: .ghost,
                onPress: () => Navigator.of(context).pop(),
                child: Text(l.cancel),
              ),
              FButton(
                key: const ValueKey('dir-lib-rename-confirm'),
                builder: responsiveButtonContent,
                mainAxisSize: MainAxisSize.min,
                onPress: _confirm,
                child: Text(l.directoryLibrariesConfirm),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Interactive multi-level directory browser dialog for selecting WebDAV /
/// OpenList folders as media library categories.
Future<List<DirectoryLibrary>?> showDirectoryPickerDialog(
  BuildContext context, {
  required List<DirectoryLibrary> initialSelection,
  required DirectoryLister listDirectory,
}) {
  return showFDialog<List<DirectoryLibrary>>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    builder: (context, style, animation) => FDialog(
      animation: animation,
      builder: (context, style) => _DirectoryPickerDialog(
        initialSelection: initialSelection,
        listDirectory: listDirectory,
      ),
    ),
  );
}

class _DirectoryPickerDialog extends StatefulWidget {
  const _DirectoryPickerDialog({
    required this.initialSelection,
    required this.listDirectory,
  });

  final List<DirectoryLibrary> initialSelection;
  final DirectoryLister listDirectory;

  @override
  State<_DirectoryPickerDialog> createState() => _DirectoryPickerDialogState();
}

class _DirectoryPickerDialogState extends State<_DirectoryPickerDialog> {
  final _cache = <String, List<DirectoryEntry>>{};
  final _stack = <DirectoryEntry>[];
  late final List<DirectoryLibrary> _selected = List<DirectoryLibrary>.of(
    DirectoryLibrary.normalizeList(widget.initialSelection),
  );
  late final Map<String, String> _customNames = {
    for (final item in _selected)
      if (item.name.isNotEmpty) item.path: item.name,
  };

  bool _loading = true;
  Object? _error;
  int _loadToken = 0;

  String get _currentPath => _stack.isEmpty ? '/' : _stack.last.path;

  @override
  void initState() {
    super.initState();
    _loadCurrent();
  }

  Future<void> _loadCurrent({bool forceRefresh = false}) async {
    final path = _currentPath;
    if (!forceRefresh && _cache.containsKey(path)) {
      setState(() {
        _loading = false;
        _error = null;
      });
      return;
    }
    final token = ++_loadToken;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final entries = await widget.listDirectory(path);
      if (!mounted || token != _loadToken) return;
      _cache[path] = entries;
      setState(() {
        _loading = false;
        _error = null;
      });
    } catch (error) {
      if (!mounted || token != _loadToken) return;
      setState(() {
        _loading = false;
        _error = error;
      });
    }
  }

  bool _isSelected(String path) {
    final normalized = DirectoryLibrary.normalizeDirectoryPath(path);
    return _selected.any((item) => item.path == normalized);
  }

  void _toggleSelection(DirectoryEntry entry) {
    final normalized = DirectoryLibrary.normalizeDirectoryPath(entry.path);
    setState(() {
      final idx = _selected.indexWhere((item) => item.path == normalized);
      if (idx >= 0) {
        _selected.removeAt(idx);
      } else {
        _selected.add(
          DirectoryLibrary(
            path: normalized,
            name: _customNames[normalized] ?? '',
          ),
        );
      }
    });
  }

  void _enter(DirectoryEntry entry) {
    setState(() => _stack.add(entry));
    _loadCurrent();
  }

  void _navigateTo(int index) {
    setState(() {
      if (index < 0) {
        _stack.clear();
      } else if (index + 1 < _stack.length) {
        _stack.removeRange(index + 1, _stack.length);
      }
    });
    _loadCurrent();
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    final entries = _cache[_currentPath] ?? const <DirectoryEntry>[];

    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 520),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 12, 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    l.directoryLibrariesPickerTitle,
                    style: theme.typography.body.lg.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                FButton.icon(
                  key: const ValueKey('dir-picker-refresh'),
                  variant: .ghost,
                  size: .sm,
                  semanticsLabel: l.refresh,
                  onPress: _loading
                      ? null
                      : () => _loadCurrent(forceRefresh: true),
                  child: const Icon(FLucideIcons.refreshCw, size: 16),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: SizedBox(
              height: 36,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_stack.isNotEmpty) ...[
                      FButton.icon(
                        key: const ValueKey('dir-picker-up'),
                        variant: .ghost,
                        size: .sm,
                        semanticsLabel: l.webdavParentFolder,
                        onPress: () => _navigateTo(_stack.length - 2),
                        child: const Icon(FLucideIcons.arrowUp, size: 16),
                      ),
                      const SizedBox(width: 4),
                    ],
                    FBreadcrumb(
                      children: [
                        FBreadcrumbItem(
                          key: const ValueKey('dir-picker-crumb-root'),
                          current: _stack.isEmpty,
                          onPress: _stack.isEmpty
                              ? null
                              : () => _navigateTo(-1),
                          child: Text(l.webdavRootFolder),
                        ),
                        for (var i = 0; i < _stack.length; i++)
                          FBreadcrumbItem(
                            key: ValueKey('dir-picker-crumb-$i'),
                            current: i == _stack.length - 1,
                            onPress: i == _stack.length - 1
                                ? null
                                : () => _navigateTo(i),
                            child: Text(_stack[i].name),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Flexible(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(color: colors.border),
                  borderRadius: theme.style.borderRadius.md,
                ),
                child: ClipRRect(
                  borderRadius: theme.style.borderRadius.md,
                  child: _loading
                      ? const SizedBox(height: 220, child: LoadingNotice())
                      : _error != null
                      ? SizedBox(
                          height: 220,
                          child: Center(
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.all(16),
                              child: ErrorNotice(
                                _error!,
                                onRetry: () => _loadCurrent(forceRefresh: true),
                              ),
                            ),
                          ),
                        )
                      : entries.isEmpty
                      ? SizedBox(
                          height: 180,
                          child: EmptyNotice(l.directoryLibrariesEmpty),
                        )
                      : ListView.separated(
                          key: const ValueKey('dir-picker-list'),
                          shrinkWrap: true,
                          itemCount: entries.length,
                          separatorBuilder: (_, _) => Container(
                            height: 1,
                            color: colors.border,
                          ),
                          itemBuilder: (context, index) {
                            final entry = entries[index];
                            final selected = _isSelected(entry.path);
                            return Row(
                              children: [
                                Padding(
                                  padding: const EdgeInsetsDirectional.only(
                                    start: 10,
                                  ),
                                  child: FCheckbox(
                                    key: ValueKey(
                                      'dir-picker-check-${entry.path}',
                                    ),
                                    value: selected,
                                    onChange: (_) => _toggleSelection(entry),
                                  ),
                                ),
                                Expanded(
                                  child: FTappable.static(
                                    key: ValueKey(
                                      'dir-picker-enter-${entry.path}',
                                    ),
                                    behavior: HitTestBehavior.opaque,
                                    onPress: () => _enter(entry),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 11,
                                      ),
                                      child: Row(
                                        children: [
                                          Icon(
                                            FLucideIcons.folder,
                                            size: 16,
                                            color: selected
                                                ? colors.primary
                                                : colors.mutedForeground,
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              entry.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: theme.typography.body.sm
                                                  .copyWith(
                                                    fontWeight: selected
                                                        ? FontWeight.w600
                                                        : FontWeight.normal,
                                                  ),
                                            ),
                                          ),
                                          Icon(
                                            FLucideIcons.chevronRight,
                                            size: 16,
                                            color: colors.mutedForeground,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    l.directoryLibrariesSelectedCount(_selected.length),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.typography.body.sm.copyWith(
                      color: colors.mutedForeground,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                FButton(
                  builder: responsiveButtonContent,
                  mainAxisSize: MainAxisSize.min,
                  variant: .ghost,
                  onPress: () => Navigator.of(context).pop(),
                  child: Text(l.cancel),
                ),
                const SizedBox(width: 8),
                FButton(
                  key: const ValueKey('dir-picker-confirm'),
                  builder: responsiveButtonContent,
                  mainAxisSize: MainAxisSize.min,
                  onPress: () => Navigator.of(context).pop(
                    List<DirectoryLibrary>.unmodifiable(_selected),
                  ),
                  child: Text(l.directoryLibrariesConfirm),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Quick-management dialog opened directly from the Library page to edit
/// media library directories without leaving the Library view.
Future<bool?> showManageDirectoryLibrariesDialog(
  BuildContext context, {
  required List<DirectoryLibrary> initialLibraries,
  required DirectoryLister listDirectory,
  required Future<void> Function(List<DirectoryLibrary> libraries) onSave,
}) {
  return showFDialog<bool>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    builder: (context, style, animation) => FDialog(
      animation: animation,
      builder: (context, style) => _ManageDirectoryLibrariesDialog(
        initialLibraries: initialLibraries,
        listDirectory: listDirectory,
        onSave: onSave,
      ),
    ),
  );
}

class _ManageDirectoryLibrariesDialog extends StatefulWidget {
  const _ManageDirectoryLibrariesDialog({
    required this.initialLibraries,
    required this.listDirectory,
    required this.onSave,
  });

  final List<DirectoryLibrary> initialLibraries;
  final DirectoryLister listDirectory;
  final Future<void> Function(List<DirectoryLibrary> libraries) onSave;

  @override
  State<_ManageDirectoryLibrariesDialog> createState() =>
      _ManageDirectoryLibrariesDialogState();
}

class _ManageDirectoryLibrariesDialogState
    extends State<_ManageDirectoryLibrariesDialog> {
  late List<DirectoryLibrary> _libraries = List<DirectoryLibrary>.of(
    DirectoryLibrary.normalizeList(widget.initialLibraries),
  );
  bool _saving = false;
  String? _error;

  Future<void> _pickDirectories() async {
    if (_saving) return;
    final selected = await showDirectoryPickerDialog(
      context,
      initialSelection: _libraries,
      listDirectory: widget.listDirectory,
    );
    if (!mounted || selected == null) return;
    setState(() {
      _libraries = selected;
      _error = null;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave(_libraries);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) {
        setState(() => _error = failureMessage(context, error));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 520),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
            child: Text(
              l.directoryLibrariesManage,
              style: theme.typography.body.lg.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: DirectoryLibrariesSection(
                libraries: _libraries,
                enabled: !_saving,
                onSelectDirectories: _pickDirectories,
                onChanged: (updated) => setState(() {
                  _libraries = updated;
                  _error = null;
                }),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_error != null) ...[
                  Text(
                    _error!,
                    style: theme.typography.body.sm.copyWith(
                      color: theme.colors.error,
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FButton(
                      builder: responsiveButtonContent,
                      mainAxisSize: MainAxisSize.min,
                      variant: .ghost,
                      onPress: _saving
                          ? null
                          : () => Navigator.of(context).pop(false),
                      child: Text(l.cancel),
                    ),
                    FButton(
                      key: const ValueKey('manage-dirs-save'),
                      builder: responsiveButtonContent,
                      mainAxisSize: MainAxisSize.min,
                      onPress: _saving ? null : _save,
                      child: Text(l.save),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
