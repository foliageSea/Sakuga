part of 'shell.dart';

class DesktopTitleBar extends StatelessWidget {
  const DesktopTitleBar({
    required this.controller,
    this.language = 'system',
    this.onLanguageChanged,
    this.onToggleTheme,
    this.libraryServerAction,
    this.libraryServerMaxWidth = 180,
    this.leading,
    this.pageActions = const [],
    this.showMacWindowControls = true,
    super.key,
  });

  static const height = 48.0;

  final DesktopWindowController controller;
  final bool showMacWindowControls;
  final Widget? leading;

  final List<Widget> pageActions;
  final String language;
  final Future<void> Function(String language)? onLanguageChanged;
  final Future<void> Function()? onToggleTheme;
  final Widget? libraryServerAction;
  final double libraryServerMaxWidth;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return SizedBox(
      height: height,
      child: Row(
        children: [
          if (controller.macOS && showMacWindowControls) ...[
            const SizedBox(width: 12),
            _MacWindowControls(controller: controller),
            const SizedBox(width: 12),
          ],
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  key: const ValueKey('window-drag-region'),
                  behavior: HitTestBehavior.opaque,
                  onPanStart: (_) => controller.drag(),
                  onDoubleTap: controller.toggleMaximize,
                ),
                // Page actions take precedence over window gestures.
                ?leading,
              ],
            ),
          ),
          for (final action in pageActions)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: action,
            ),
          if (libraryServerAction case final action?)
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: libraryServerMaxWidth),
              child: action,
            ),
          if (onLanguageChanged != null)
            _LanguageMenu(
              key: const ValueKey('language-menu'),
              label: l.language,
              language: language,
              onChanged: onLanguageChanged!,
            ),
          if (onToggleTheme != null)
            _TitleAction(
              key: const ValueKey('toggle-theme'),
              label: l.theme,
              icon: context.theme.colors.brightness == Brightness.dark
                  ? FLucideIcons.sun
                  : FLucideIcons.moon,
              callback: onToggleTheme!,
            ),
          if (!controller.macOS) ...[
            _WindowButton(l.minimize, FLucideIcons.minus, controller.minimize),
            _WindowButton(
              controller.maximized ? l.restore : l.maximize,
              controller.maximized ? FLucideIcons.copy : FLucideIcons.square,
              controller.toggleMaximize,
            ),
            _WindowButton(l.close, FLucideIcons.x, controller.close),
          ],
        ],
      ),
    );
  }
}

class _TitleAction extends StatelessWidget {
  const _TitleAction({
    required this.label,
    required this.icon,
    required this.callback,
    super.key,
  });
  final String label;
  final IconData icon;
  final Future<void> Function() callback;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: FButton.icon(
      variant: .ghost,
      size: .xs,
      semanticsLabel: label,
      onPress: callback,
      child: Icon(icon, size: 16),
    ),
  );
}

class _LanguageMenu extends StatelessWidget {
  const _LanguageMenu({
    required this.label,
    required this.language,
    required this.onChanged,
    super.key,
  });
  final String label;
  final String language;
  final Future<void> Function(String language) onChanged;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: FPopoverMenu(
      menuAnchor: Alignment.topRight,
      childAnchor: Alignment.bottomRight,
      menuBuilder: (context, controller, _) => [
        FItemGroup(
          children: [
            for (final (value, text) in languageOptions(context))
              FItem(
                key: ValueKey('language-option-$value'),
                title: Text(text),
                selected: language == value,
                suffix: language == value
                    ? const Icon(FLucideIcons.check, size: 16)
                    : null,
                onPress: () {
                  controller.hide();
                  onChanged(value);
                },
              ),
          ],
        ),
      ],
      builder: (context, controller, _) => FButton.icon(
        variant: .ghost,
        size: .xs,
        semanticsLabel: label,
        onPress: controller.toggle,
        child: const Icon(FLucideIcons.languages, size: 16),
      ),
    ),
  );
}

class _WindowButton extends StatelessWidget {
  const _WindowButton(this.label, this.icon, this.callback);
  final String label;
  final IconData icon;
  final Future<void> Function() callback;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(4),
    child: FButton.icon(
      variant: .ghost,
      semanticsLabel: label,
      onPress: () async {
        try {
          await callback();
        } catch (e) {
          if (context.mounted) notifyUser(context, failureMessage(context, e));
        }
      },
      child: Icon(icon, size: 16),
    ),
  );
}

class _MacWindowControls extends StatefulWidget {
  const _MacWindowControls({required this.controller});
  final DesktopWindowController controller;

  @override
  State<_MacWindowControls> createState() => _MacWindowControlsState();
}

class _MacWindowControlsState extends State<_MacWindowControls> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final controller = widget.controller;
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _MacWindowButton(
            key: const ValueKey('mac-close'),
            label: l.close,
            color: const Color(0xffff5f57),
            callback: controller.close,
            glyph: _MacWindowGlyph.close,
            hovered: _hovered,
          ),
          _MacWindowButton(
            key: const ValueKey('mac-minimize'),
            label: l.minimize,
            color: const Color(0xffffbd2e),
            callback: controller.minimize,
            glyph: _MacWindowGlyph.minimize,
            hovered: _hovered,
          ),
          _MacWindowButton(
            key: const ValueKey('mac-maximize'),
            label: controller.maximized ? l.restore : l.maximize,
            color: const Color(0xff28c840),
            callback: controller.toggleMaximize,
            glyph: _MacWindowGlyph.maximize,
            hovered: _hovered,
            maximized: controller.maximized,
          ),
        ],
      ),
    );
  }
}

enum _MacWindowGlyph { close, minimize, maximize }

class _MacWindowGlyphPainter extends CustomPainter {
  const _MacWindowGlyphPainter(this.glyph, this.maximized);
  final _MacWindowGlyph glyph;
  final bool maximized;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 12, size.height / 12);
    final paint = Paint()
      ..color = const Color(0x99000000)
      ..strokeWidth = 1.15
      ..strokeCap = StrokeCap.round;
    switch (glyph) {
      case _MacWindowGlyph.close:
        canvas.drawLine(const Offset(3.8, 3.8), const Offset(8.2, 8.2), paint);
        canvas.drawLine(const Offset(8.2, 3.8), const Offset(3.8, 8.2), paint);
      case _MacWindowGlyph.minimize:
        canvas.drawLine(const Offset(3, 6), const Offset(9, 6), paint);
      case _MacWindowGlyph.maximize:
        final path = Path();
        if (maximized) {
          path.moveTo(5, 5);
          path.lineTo(1.5, 5);
          path.lineTo(5, 1.5);
          path.close();
          path.moveTo(7, 7);
          path.lineTo(10.5, 7);
          path.lineTo(7, 10.5);
        } else {
          path.moveTo(3, 3);
          path.lineTo(7, 3);
          path.lineTo(3, 7);
          path.close();
          path.moveTo(9, 9);
          path.lineTo(5, 9);
          path.lineTo(9, 5);
        }
        path.close();
        canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_MacWindowGlyphPainter oldDelegate) =>
      glyph != oldDelegate.glyph || maximized != oldDelegate.maximized;
}

class _MacWindowButton extends StatelessWidget {
  const _MacWindowButton({
    required this.label,
    required this.color,
    required this.callback,
    required this.glyph,
    required this.hovered,
    this.maximized = false,
    super.key,
  });
  final String label;
  final Color color;
  final _MacWindowGlyph glyph;
  final bool hovered;
  final bool maximized;
  final Future<void> Function() callback;
  @override
  Widget build(BuildContext context) {
    void invoke() {
      callback().catchError((error) {
        if (context.mounted) {
          notifyUser(context, failureMessage(context, error));
        }
      });
    }

    return Semantics(
      button: true,
      label: label,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.basic,
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.enter): ActivateIntent(),
          SingleActivator(LogicalKeyboardKey.space): ActivateIntent(),
        },
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              invoke();
              return null;
            },
          ),
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: invoke,
          child: SizedBox(
            width: 20,
            height: 24,
            child: Center(
              child: DecoratedBox(
                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                child: SizedBox(
                  width: 12,
                  height: 12,
                  child: hovered
                      ? CustomPaint(
                          key: ValueKey('mac-glyph-${glyph.name}'),
                          painter: _MacWindowGlyphPainter(glyph, maximized),
                        )
                      : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
