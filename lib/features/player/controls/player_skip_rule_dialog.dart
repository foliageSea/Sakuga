import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:forui/forui.dart';

import '../../../data/media_server/media_models.dart';
import '../../../shared/localization.dart';
import '../../../shared/responsive_button.dart';
import '../../../shared/widgets.dart';

/// Opens the per-series manual skip intro/outro timing dialog (L3).
Future<void> showSeriesSkipRuleDialog(
  BuildContext context, {
  required String? seriesTitle,
  required SeriesSkipRule? initialRule,
  required Duration currentPosition,
  required Duration totalDuration,
  required Future<void> Function(int? introSeconds, int? outroSeconds) onSave,
  required Future<void> Function() onClear,
}) => showFDialog<void>(
  context: context,
  useRootNavigator: true,
  useSafeArea: true,
  builder: (context, style, animation) => FDialog(
    constraints: const BoxConstraints(maxWidth: 420),
    animation: animation,
    builder: (context, style) => _SeriesSkipRuleDialogBody(
      seriesTitle: seriesTitle,
      initialRule: initialRule,
      currentPosition: currentPosition,
      totalDuration: totalDuration,
      onSave: onSave,
      onClear: onClear,
    ),
  ),
);

class _SeriesSkipRuleDialogBody extends StatefulWidget {
  const _SeriesSkipRuleDialogBody({
    required this.seriesTitle,
    required this.initialRule,
    required this.currentPosition,
    required this.totalDuration,
    required this.onSave,
    required this.onClear,
  });

  final String? seriesTitle;
  final SeriesSkipRule? initialRule;
  final Duration currentPosition;
  final Duration totalDuration;
  final Future<void> Function(int? introSeconds, int? outroSeconds) onSave;
  final Future<void> Function() onClear;

  @override
  State<_SeriesSkipRuleDialogBody> createState() =>
      _SeriesSkipRuleDialogBodyState();
}

class _SeriesSkipRuleDialogBodyState extends State<_SeriesSkipRuleDialogBody> {
  late final TextEditingController _introController;
  late final TextEditingController _outroController;
  bool _saving = false;
  Object? _error;

  static const _presets = <int>[85, 90, 120];

  @override
  void initState() {
    super.initState();
    final intro = widget.initialRule?.introSeconds;
    final outro = widget.initialRule?.outroSeconds;
    _introController = TextEditingController(
      text: intro != null && intro > 0 ? '$intro' : '',
    );
    _outroController = TextEditingController(
      text: outro != null && outro > 0 ? '$outro' : '',
    );
  }

  @override
  void dispose() {
    _introController.dispose();
    _outroController.dispose();
    super.dispose();
  }

  int? _parseSeconds(TextEditingController controller) {
    final text = controller.text.trim();
    if (text.isEmpty) return null;
    final parsed = int.tryParse(text);
    if (parsed == null || parsed <= 0) return null;
    return parsed.clamp(1, SeriesSkipRule.maxSeconds);
  }

  void _setIntroFromCurrent() {
    final secs = widget.currentPosition.inSeconds;
    if (secs <= 0) return;
    _introController.text = '${secs.clamp(1, SeriesSkipRule.maxSeconds)}';
  }

  void _setOutroFromCurrent() {
    if (widget.totalDuration <= Duration.zero) return;
    final remaining =
        (widget.totalDuration - widget.currentPosition).inSeconds;
    if (remaining <= 0) return;
    _outroController.text = '${remaining.clamp(1, SeriesSkipRule.maxSeconds)}';
  }

  Future<void> _submit() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final intro = _parseSeconds(_introController);
      final outro = _parseSeconds(_outroController);
      await widget.onSave(intro, outro);
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _clear() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onClear();
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) setState(() => _error = error);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final canUseCurrentIntro = widget.currentPosition.inSeconds > 0 &&
        widget.currentPosition.inSeconds <= SeriesSkipRule.maxSeconds;
    final remainingSecs =
        widget.totalDuration > Duration.zero
        ? (widget.totalDuration - widget.currentPosition).inSeconds
        : 0;
    final canUseCurrentOutro =
        remainingSecs > 0 && remainingSecs <= SeriesSkipRule.maxSeconds;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l.seriesSkipRuleTitle,
            style: theme.typography.body.lg.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          if (widget.seriesTitle != null &&
              widget.seriesTitle!.trim().isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              widget.seriesTitle!.trim(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.typography.body.sm.copyWith(
                color: theme.colors.mutedForeground,
              ),
            ),
          ],
          const SizedBox(height: 16),
          _SkipDurationField(
            fieldKey: const ValueKey('series-skip-intro-input'),
            label: l.seriesSkipIntroLabel,
            controller: _introController,
            enabled: !_saving,
            presets: _presets,
            useCurrentLabel: l.seriesSkipUseCurrent,
            onUseCurrent: canUseCurrentIntro ? _setIntroFromCurrent : null,
          ),
          const SizedBox(height: 16),
          _SkipDurationField(
            fieldKey: const ValueKey('series-skip-outro-input'),
            label: l.seriesSkipOutroLabel,
            controller: _outroController,
            enabled: !_saving,
            presets: _presets,
            useCurrentLabel: l.seriesSkipUseCurrent,
            onUseCurrent: canUseCurrentOutro ? _setOutroFromCurrent : null,
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            ErrorNotice(_error!),
          ],
          const SizedBox(height: 20),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            children: [
              if (widget.initialRule != null && !widget.initialRule!.isEmpty)
                FButton(
                  key: const ValueKey('series-skip-clear'),
                  variant: .destructive,
                  mainAxisSize: MainAxisSize.min,
                  builder: responsiveButtonContent,
                  onPress: _saving ? null : () => unawaited(_clear()),
                  child: Text(l.seriesSkipClear),
                ),
              FButton(
                variant: .ghost,
                mainAxisSize: MainAxisSize.min,
                builder: responsiveButtonContent,
                onPress: _saving ? null : () => Navigator.of(context).pop(),
                child: Text(l.cancel),
              ),
              LoadingButton(
                key: const ValueKey('series-skip-save'),
                loading: _saving,
                mainAxisSize: MainAxisSize.min,
                onPress: _submit,
                child: Text(l.save),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SkipDurationField extends StatelessWidget {
  const _SkipDurationField({
    required this.fieldKey,
    required this.label,
    required this.controller,
    required this.enabled,
    required this.presets,
    required this.useCurrentLabel,
    required this.onUseCurrent,
  });

  final Key fieldKey;
  final String label;
  final TextEditingController controller;
  final bool enabled;
  final List<int> presets;
  final String useCurrentLabel;
  final VoidCallback? onUseCurrent;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 8,
      children: [
        FTextField(
          key: fieldKey,
          label: Text(label),
          hint: '0',
          enabled: enabled,
          control: .managed(controller: controller),
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final preset in presets)
              FButton(
                variant: .outline,
                size: .xs,
                mainAxisSize: MainAxisSize.min,
                builder: responsiveButtonContent,
                onPress: enabled ? () => controller.text = '$preset' : null,
                child: Text('${preset}s'),
              ),
            if (onUseCurrent != null)
              FButton(
                variant: .secondary,
                size: .xs,
                mainAxisSize: MainAxisSize.min,
                builder: responsiveButtonContent,
                onPress: enabled ? onUseCurrent : null,
                child: Text(useCurrentLabel),
              ),
          ],
        ),
      ],
    );
  }
}
