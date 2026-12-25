import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:forui/forui.dart';

import '../../core/settings/settings.dart';
import '../../shared/localization.dart';
import '../../shared/responsive_button.dart';
import '../../shared/widgets.dart';
import '../cast/cast_controller.dart';
import '../cast/desktop_ffmpeg_models.dart';
import '../cast/desktop_ffmpeg_service_stub.dart'
    if (dart.library.io) '../cast/desktop_ffmpeg_service_io.dart'
    as desktop_ffmpeg;

/// Native settings card for configuring local FFmpeg / FFprobe transcoding
/// used during DLNA casting of WebDAV, OpenList, and offline media.
class CastTranscodeSection extends ConsumerStatefulWidget {
  const CastTranscodeSection({
    required this.settings,
    required this.padding,
    required this.saving,
    required this.onUpdate,
    super.key,
  });

  final AppSettings settings;
  final double padding;
  final bool saving;
  final Future<void> Function(AppSettings Function(AppSettings) transform)
  onUpdate;

  @override
  ConsumerState<CastTranscodeSection> createState() =>
      _CastTranscodeSectionState();
}

class _CastTranscodeSectionState extends ConsumerState<CastTranscodeSection> {
  late final TextEditingController _pathController;
  DesktopFfmpegCapabilities? _caps;
  bool _checking = false;

  @override
  void initState() {
    super.initState();
    _pathController = TextEditingController(text: widget.settings.ffmpegPath);
    unawaited(_detect(forceRefresh: false));
  }

  @override
  void didUpdateWidget(covariant CastTranscodeSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.settings.ffmpegPath != widget.settings.ffmpegPath) {
      if (_pathController.text != widget.settings.ffmpegPath) {
        _pathController.text = widget.settings.ffmpegPath;
      }
      unawaited(_detect(forceRefresh: true));
    }
  }

  @override
  void dispose() {
    _pathController.dispose();
    super.dispose();
  }

  Future<void> _detect({required bool forceRefresh}) async {
    if (!desktop_ffmpeg.isLocalFfmpegSupported) return;
    setState(() => _checking = true);
    final nativeLibDir = await ref
        .read(castPlatformBridgeProvider)
        .getNativeLibraryDir();
    final caps = await desktop_ffmpeg.detectDesktopFfmpeg(
      customFfmpegPath: _pathController.text.trim(),
      androidNativeLibDir: nativeLibDir,
      forceRefresh: forceRefresh,
    );
    if (!mounted) return;
    setState(() {
      _caps = caps;
      _checking = false;
    });
  }

  Future<void> _savePath(String rawPath) async {
    final trimmed = rawPath.trim();
    await widget.onUpdate((s) => s.copyWith(ffmpegPath: trimmed));
    await _detect(forceRefresh: true);
  }

  Future<void> _browse() async {
    final file = await openFile();
    if (file == null || !mounted) return;
    _pathController.text = file.path;
    await _savePath(file.path);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final allowCustomPath = desktop_ffmpeg.isDesktopFfmpegSupported;
    final statusText = _checking
        ? l.castFfmpegStatusChecking
        : _caps != null
        ? l.castFfmpegStatusReady(
            _caps!.version ?? 'ffmpeg',
            _caps!.preferredVideoEncoder,
          )
        : l.castFfmpegStatusMissing;
    final statusColor = _checking
        ? theme.colors.mutedForeground
        : _caps != null
        ? const Color(0xFF16A34A)
        : theme.colors.mutedForeground;

    return Surface(
      padding: widget.padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  l.castFfmpegTitle,
                  style: theme.typography.body.md.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Transform.scale(
                scale: 0.75,
                alignment: AlignmentDirectional.centerEnd,
                child: FSwitch(
                  key: const ValueKey('settings-cast-local-transcode'),
                  semanticsLabel: l.castFfmpegEnable,
                  value: widget.settings.castLocalTranscodeEnabled,
                  enabled: !widget.saving,
                  onChange: (value) => unawaited(
                    widget.onUpdate(
                      (s) => s.copyWith(castLocalTranscodeEnabled: value),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            statusText,
            key: const ValueKey('settings-cast-ffmpeg-status'),
            style: theme.typography.body.xs.copyWith(
              color: statusColor,
              fontWeight: FontWeight.w500,
            ),
          ),
          if (allowCustomPath) ...[
            const SizedBox(height: 12),
            FTextField(
              key: const ValueKey('settings-cast-ffmpeg-path'),
              control: FTextFieldControl.managed(controller: _pathController),
              label: Text(l.castFfmpegPathLabel),
              hint: l.castFfmpegPathHint,
              enabled: !widget.saving,
              onSubmit: (value) => unawaited(_savePath(value)),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FButton(
                  key: const ValueKey('settings-cast-ffmpeg-browse'),
                  builder: responsiveButtonContent,
                  mainAxisSize: MainAxisSize.min,
                  variant: .outline,
                  size: .sm,
                  onPress: widget.saving ? null : () => unawaited(_browse()),
                  child: Text(l.castFfmpegBrowse),
                ),
                FButton(
                  key: const ValueKey('settings-cast-ffmpeg-detect'),
                  builder: responsiveButtonContent,
                  mainAxisSize: MainAxisSize.min,
                  variant: .outline,
                  size: .sm,
                  onPress: widget.saving || _checking
                      ? null
                      : () => unawaited(_savePath(_pathController.text)),
                  child: Text(l.castFfmpegRedetect),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
