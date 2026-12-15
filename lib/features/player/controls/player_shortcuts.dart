import 'dart:math' as math;

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';

import '../../../core/settings/settings.dart';
import '../../../shared/localization.dart';
import '../../../shared/widgets.dart';

Future<void> showPlayerShortcutDialog(BuildContext context) =>
    showFDialog<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      builder: (context, style, animation) => FDialog(
        constraints: const BoxConstraints.tightFor(width: 400),
        animation: animation,
        builder: (context, style) => const SingleChildScrollView(
          padding: EdgeInsets.all(20),
          child: PlayerShortcutSettings(),
        ),
      ),
    );

const _minSeconds = 1;
const _maxSeconds = 600;

class PlayerShortcutSettings extends ConsumerStatefulWidget {
  const PlayerShortcutSettings({super.key, this.compact = false});

  final bool compact;

  @override
  ConsumerState<PlayerShortcutSettings> createState() =>
      _PlayerShortcutSettingsState();
}

class _PlayerShortcutSettingsState
    extends ConsumerState<PlayerShortcutSettings> {
  Object? _error;

  Future<void> _step({required bool forward, required int delta}) async {
    int adjust(int value) => (value + delta).clamp(_minSeconds, _maxSeconds);
    try {
      await ref
          .read(settingsProvider.notifier)
          .update(
            (settings) => forward
                ? settings.copyWith(
                    seekForwardSeconds: adjust(settings.seekForwardSeconds),
                  )
                : settings.copyWith(
                    seekBackwardSeconds: adjust(settings.seekBackwardSeconds),
                  ),
          );
      if (mounted && _error != null) setState(() => _error = null);
    } catch (error) {
      if (mounted) setState(() => _error = error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final l = context.l10n;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          l.playbackShortcuts,
          style: context.theme.dialogStyle.titleTextStyle,
        ),
        const SizedBox(height: 20),
        _SeekSecondsStepper(
          key: const ValueKey('seek-backward-seconds'),
          compact: widget.compact,
          label: l.seekBackwardSeconds,
          value: settings.seekBackwardSeconds,
          onStep: (delta) => _step(forward: false, delta: delta),
        ),
        SizedBox(height: widget.compact ? 12 : 16),
        _SeekSecondsStepper(
          key: const ValueKey('seek-forward-seconds'),
          compact: widget.compact,
          label: l.seekForwardSeconds,
          value: settings.seekForwardSeconds,
          onStep: (delta) => _step(forward: true, delta: delta),
        ),
        if (_error != null) ...[
          const SizedBox(height: 16),
          ErrorNotice(_error!),
        ],
      ],
    );
  }
}

class _SeekSecondsStepper extends StatelessWidget {
  const _SeekSecondsStepper({
    super.key,
    required this.label,
    required this.value,
    required this.onStep,
    required this.compact,
  });

  final String label;
  final int value;
  final ValueChanged<int> onStep;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final platform = context.platformVariant;
    final mediumButton = theme.buttonStyles
        .resolve({FButtonVariant.ghost, platform})
        .resolve({FButtonSizeVariant.md, platform})
        .iconContentStyle
        .constraints;
    final buttonWidth = compact ? 34.0 : mediumButton.minWidth;
    final buttonHeight = compact ? 34.0 : mediumButton.minHeight;
    const labelGap = 16.0;
    final valuePadding = compact ? 6.0 : 8.0;
    final iconSize = compact ? 14.0 : null;
    final l = context.l10n;
    final border = BorderSide(color: theme.colors.border);
    final labelStyle = DefaultTextStyle.of(context).style;
    final valueStyle = labelStyle.copyWith(
      fontWeight: FontWeight.w600,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    Size measure(String text, TextStyle style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        textDirection: Directionality.of(context),
        textScaler: MediaQuery.textScalerOf(context),
        maxLines: 1,
      )..layout();
      final size = painter.size;
      painter.dispose();
      return size;
    }

    // Reserve room for three digits so the buttons don't move as values change.
    final valueSize = measure(l.seekStepperValue(_maxSeconds), valueStyle);
    final width =
        2 * buttonWidth +
        valueSize.width.ceil() +
        2 * (valuePadding + border.width);
    final height = math.max(buttonHeight, valueSize.height.ceilToDouble() + 12);
    final control = SizedBox(
      width: width,
      child: Container(
        decoration: BoxDecoration(
          border: Border.fromBorderSide(border),
          borderRadius: theme.style.borderRadius.md,
        ),
        child: SizedBox(
          height: height,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                width: buttonWidth,
                child: FButton.icon(
                  variant: .ghost,
                  size: .md,
                  semanticsLabel: '$label −1',
                  onPress: value > _minSeconds ? () => onStep(-1) : null,
                  child: Icon(FLucideIcons.minus, size: iconSize),
                ),
              ),
              Expanded(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border(left: border, right: border),
                  ),
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: valuePadding),
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Text(l.seekStepperValue(value), style: valueStyle),
                    ),
                  ),
                ),
              ),
              SizedBox(
                width: buttonWidth,
                child: FButton.icon(
                  variant: .ghost,
                  size: .md,
                  semanticsLabel: '$label +1',
                  onPress: value < _maxSeconds ? () => onStep(1) : null,
                  child: Icon(FLucideIcons.plus, size: iconSize),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final labelText = Text(label);
        if (measure(label, labelStyle).width + labelGap + width >
            constraints.maxWidth) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: 8,
            children: [labelText, control],
          );
        }
        return Row(
          spacing: labelGap,
          children: [
            Expanded(child: labelText),
            control,
          ],
        );
      },
    );
  }
}
