import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../core/settings/settings.dart';
import '../../shared/localization.dart';
import '../player/controls/player_style.dart';

class PlayerStyleChoices extends StatelessWidget {
  const PlayerStyleChoices({
    required this.selected,
    required this.onChange,
    super.key,
  });

  final PlayerControlStyle selected;
  final ValueChanged<PlayerControlStyle>? onChange;

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l.playerStyle),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            for (final style in PlayerControlStyle.values)
              _PlayerStyleCard(
                key: ValueKey('player-style-choice-${style.name}'),
                style: style,
                label: playerStyleLabel(l, style),
                selected: selected == style,
                onPress: onChange == null ? null : () => onChange!(style),
              ),
          ],
        ),
      ],
    );
  }
}

class _PlayerStyleCard extends StatefulWidget {
  const _PlayerStyleCard({
    required this.style,
    required this.label,
    required this.selected,
    required this.onPress,
    super.key,
  });

  final PlayerControlStyle style;
  final String label;
  final bool selected;
  final VoidCallback? onPress;

  @override
  State<_PlayerStyleCard> createState() => _PlayerStyleCardState();
}

class _PlayerStyleCardState extends State<_PlayerStyleCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final colors = theme.colors;
    final radius = theme.style.borderRadius.md;
    final borderColor = widget.selected
        ? colors.primary
        : _hovered
        ? colors.mutedForeground
        : colors.border;

    return Semantics(
      button: true,
      selected: widget.selected,
      enabled: widget.onPress != null,
      label: widget.label,
      child: MouseRegion(
        cursor: widget.onPress != null
            ? SystemMouseCursors.click
            : MouseCursor.defer,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onPress,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: 132,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: widget.selected
                  ? colors.primary.withValues(alpha: 0.08)
                  : colors.background,
              borderRadius: radius,
              border: Border.all(
                color: borderColor,
                width: widget.selected ? 1.5 : 1,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 8,
              children: [
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: CustomPaint(
                      painter: _PlayerStylePreviewPainter(
                        style: widget.style,
                        accent: colors.primary,
                      ),
                    ),
                  ),
                ),
                Row(
                  spacing: 4,
                  children: [
                    Expanded(
                      child: Text(
                        widget.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.typography.body.xs.copyWith(
                          fontWeight: widget.selected
                              ? FontWeight.w600
                              : FontWeight.w500,
                          color: colors.foreground,
                        ),
                      ),
                    ),
                    if (widget.selected)
                      Icon(
                        FLucideIcons.check,
                        size: 13,
                        color: colors.primary,
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _PlayerStylePreviewPainter extends CustomPainter {
  const _PlayerStylePreviewPainter({required this.style, required this.accent});

  final PlayerControlStyle style;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Dark twilight backdrop
    final bgPaint = Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [Color(0xFF10162E), Color(0xFF281F3E), Color(0xFF12131C)],
      ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, bgPaint);

    final trackBg = Paint()..color = const Color(0x3DFFFFFF);
    final trackFill = Paint()..color = accent;
    final whiteSoft = Paint()..color = const Color(0x99FFFFFF);
    final whiteMuted = Paint()..color = const Color(0x55FFFFFF);
    final surface = Paint()..color = const Color(0x30FFFFFF);
    final surfaceBorder = Paint()
      ..color = const Color(0x45FFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;

    void rrect(
      double l,
      double t,
      double rw,
      double rh,
      double r,
      Paint p, {
      Paint? border,
    }) {
      final rr = RRect.fromRectAndRadius(
        Rect.fromLTWH(l, t, rw, rh),
        Radius.circular(r),
      );
      canvas.drawRRect(rr, p);
      if (border != null) canvas.drawRRect(rr, border);
    }

    switch (style) {
      case PlayerControlStyle.classic:
        canvas.drawRect(
          Rect.fromLTWH(0, 0, w, h * 0.2),
          Paint()..color = const Color(0x44000000),
        );
        rrect(w * 0.06, h * 0.07, w * 0.28, 3, 1.5, whiteSoft);
        rrect(w * 0.72, h * 0.07, w * 0.22, 3, 1.5, whiteMuted);

        canvas.drawRect(
          Rect.fromLTWH(0, h * 0.68, w, h * 0.32),
          Paint()..color = const Color(0x66000000),
        );
        rrect(w * 0.06, h * 0.75, w * 0.88, 2.5, 1.2, trackBg);
        rrect(w * 0.06, h * 0.75, w * 0.46, 2.5, 1.2, trackFill);
        canvas.drawCircle(Offset(w * 0.52, h * 0.75 + 1.25), 2.8, trackFill);
        rrect(w * 0.06, h * 0.87, w * 0.24, 3, 1.5, whiteSoft);
        rrect(w * 0.70, h * 0.87, w * 0.24, 3, 1.5, whiteMuted);

      case PlayerControlStyle.floatingGlass:
        rrect(
          w * 0.06,
          h * 0.08,
          w * 0.36,
          h * 0.14,
          99,
          surface,
          border: surfaceBorder,
        );
        rrect(
          w * 0.66,
          h * 0.08,
          w * 0.28,
          h * 0.14,
          99,
          surface,
          border: surfaceBorder,
        );
        rrect(
          w * 0.14,
          h * 0.64,
          w * 0.72,
          h * 0.27,
          7,
          surface,
          border: surfaceBorder,
        );
        rrect(w * 0.20, h * 0.72, w * 0.60, 2.5, 1.2, trackBg);
        rrect(w * 0.20, h * 0.72, w * 0.32, 2.5, 1.2, trackFill);
        canvas.drawCircle(Offset(w * 0.52, h * 0.72 + 1.25), 2.8, trackFill);
        rrect(w * 0.20, h * 0.82, w * 0.22, 2.6, 1.3, whiteSoft);
        rrect(w * 0.60, h * 0.82, w * 0.20, 2.6, 1.3, whiteMuted);

      case PlayerControlStyle.cinema:
        rrect(w * 0.06, h * 0.09, w * 0.24, 2.5, 1.2, whiteMuted);
        canvas.drawCircle(Offset(w * 0.35, h * 0.47), 5, surface);
        canvas.drawCircle(Offset(w * 0.50, h * 0.47), 8, surface);
        canvas.drawCircle(Offset(w * 0.50, h * 0.47), 8, surfaceBorder);
        canvas.drawCircle(Offset(w * 0.65, h * 0.47), 5, surface);
        rrect(w * 0.08, h * 0.80, w * 0.84, 1.8, 0.9, trackBg);
        rrect(w * 0.08, h * 0.80, w * 0.46, 1.8, 0.9, trackFill);
        rrect(w * 0.08, h * 0.89, w * 0.16, 2.4, 1.2, whiteSoft);
        rrect(w * 0.78, h * 0.89, w * 0.14, 2.4, 1.2, whiteMuted);

      case PlayerControlStyle.studio:
        canvas.drawRect(
          Rect.fromLTWH(0, 0, w, h * 0.17),
          Paint()..color = const Color(0xBB0C0D10),
        );
        rrect(w * 0.05, h * 0.06, w * 0.26, 3, 1, whiteSoft);
        rrect(w * 0.68, h * 0.05, w * 0.12, 4, 1, trackFill);
        rrect(w * 0.83, h * 0.05, w * 0.12, 4, 1, surface);

        canvas.drawRect(
          Rect.fromLTWH(0, h * 0.77, w, h * 0.23),
          Paint()..color = const Color(0xCC0C0D10),
        );
        rrect(w * 0.05, h * 0.86, w * 0.12, 3, 1, whiteSoft);
        rrect(w * 0.22, h * 0.865, w * 0.50, 2.8, 1, trackBg);
        rrect(w * 0.22, h * 0.865, w * 0.26, 2.8, 1, trackFill);
        canvas.drawRect(
          Rect.fromLTWH(w * 0.48, h * 0.835, 2, 6.5),
          Paint()..color = const Color(0xFFFFFFFF),
        );
        rrect(w * 0.76, h * 0.86, w * 0.19, 3, 1, whiteMuted);

      case PlayerControlStyle.splitIsland:
        rrect(
          w * 0.06,
          h * 0.08,
          w * 0.34,
          h * 0.13,
          99,
          surface,
          border: surfaceBorder,
        );
        rrect(
          w * 0.68,
          h * 0.08,
          w * 0.26,
          h * 0.13,
          99,
          surface,
          border: surfaceBorder,
        );
        rrect(w * 0.06, h * 0.68, w * 0.88, 2.5, 1.2, trackBg);
        rrect(w * 0.06, h * 0.68, w * 0.48, 2.5, 1.2, trackFill);
        canvas.drawCircle(Offset(w * 0.54, h * 0.68 + 1.25), 2.8, trackFill);
        rrect(
          w * 0.06,
          h * 0.78,
          w * 0.30,
          h * 0.15,
          99,
          surface,
          border: surfaceBorder,
        );
        rrect(
          w * 0.64,
          h * 0.78,
          w * 0.30,
          h * 0.15,
          99,
          surface,
          border: surfaceBorder,
        );
    }
  }

  @override
  bool shouldRepaint(_PlayerStylePreviewPainter oldDelegate) =>
      style != oldDelegate.style || accent != oldDelegate.accent;
}
