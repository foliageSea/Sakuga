part of 'settings_page.dart';

mixin _SettingsGeneralTab on _SettingsPageBase {
  Widget _generalSettings(BuildContext context, AppSettings settings) {
    final l = context.l10n;
    final options = languageOptions(context);
    return Align(
      alignment: AlignmentDirectional.topStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1000),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide =
                constraints.maxWidth >=
                760 * MediaQuery.textScalerOf(context).scale(14) / 14;
            final padding = constraints.maxWidth < 480 ? 16.0 : 24.0;
            final language = Surface(
              padding: padding,
              child: FSelect<String>.rich(
                key: const ValueKey('language-select'),
                label: Text(l.language),
                enabled: !_saving,
                format: (value) =>
                    options.firstWhere((option) => option.$1 == value).$2,
                control: .lifted(
                  value: settings.language,
                  onChange: (value) {
                    if (value != null && value != settings.language) {
                      _update((s) => s.copyWith(language: value));
                    }
                  },
                ),
                children: [
                  for (final (value, label) in options)
                    FSelectItem(title: Text(label), value: value),
                ],
              ),
            );
            final avatars = Surface(
              padding: padding,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: _saving
                    ? null
                    : () => _update(
                        (s) => s.copyWith(showCastAvatars: !s.showCastAvatars),
                      ),
                child: Row(
                  spacing: 12,
                  children: [
                    Expanded(
                      child: ExcludeSemantics(
                        child: Text(
                          l.showCastAvatars,
                          style: context.theme.typography.body.sm,
                        ),
                      ),
                    ),
                    Transform.scale(
                      scale: 0.75,
                      alignment: AlignmentDirectional.centerEnd,
                      child: FSwitch(
                        key: const ValueKey('show-cast-avatars'),
                        semanticsLabel: l.showCastAvatars,
                        value: settings.showCastAvatars,
                        enabled: !_saving,
                        onChange: (value) =>
                            _update((s) => s.copyWith(showCastAvatars: value)),
                      ),
                    ),
                  ],
                ),
              ),
            );
            final playback = Surface(
              padding: padding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!kIsWeb) ...[
                    FSelect<int>.rich(
                      key: const ValueKey('playback-buffer-select'),
                      label: Text(l.playbackBuffer),
                      enabled: !_saving,
                      format: (mib) => playbackBufferLabel(l, mib),
                      control: .lifted(
                        value: settings.playbackBufferMiB,
                        onChange: (value) {
                          if (value != null &&
                              value != settings.playbackBufferMiB) {
                            _update(
                              (s) => s.copyWith(playbackBufferMiB: value),
                            );
                          }
                        },
                      ),
                      children: [
                        for (final mib in playbackBufferPresetsMiB)
                          FSelectItem(
                            key: ValueKey('playback-buffer-$mib'),
                            title: Text(playbackBufferLabel(l, mib)),
                            value: mib,
                          ),
                      ],
                    ),
                    const Divider(height: 32),
                  ],
                  if (defaultTargetPlatform == TargetPlatform.android ||
                      defaultTargetPlatform == TargetPlatform.iOS) ...[
                    FSelect<double>.rich(
                      key: const ValueKey('long-press-speed-select'),
                      label: Text(l.longPressSpeed),
                      enabled: !_saving,
                      format: formatPlaybackRate,
                      control: .lifted(
                        value: settings.longPressSpeed,
                        onChange: (value) {
                          if (value != null &&
                              value != settings.longPressSpeed) {
                            _update((s) => s.copyWith(longPressSpeed: value));
                          }
                        },
                      ),
                      children: [
                        for (final preset in longPressSpeedPresets)
                          FSelectItem(
                            key: ValueKey(
                              'long-press-speed-${preset.round()}',
                            ),
                            title: Text(formatPlaybackRate(preset)),
                            value: preset,
                          ),
                      ],
                    ),
                    const Divider(height: 32),
                  ],
                  FSelect<SkipSegmentBehavior>.rich(
                    key: const ValueKey('skip-intro-behavior-select'),
                    label: Text(l.skipIntroSetting),
                    enabled: !_saving,
                    format: (value) => switch (value) {
                      SkipSegmentBehavior.prompt => l.skipBehaviorPrompt,
                      SkipSegmentBehavior.auto => l.skipBehaviorAuto,
                      SkipSegmentBehavior.off => l.skipBehaviorOff,
                    },
                    control: .lifted(
                      value: settings.skipIntroBehavior,
                      onChange: (value) {
                        if (value != null &&
                            value != settings.skipIntroBehavior) {
                          _update((s) => s.copyWith(skipIntroBehavior: value));
                        }
                      },
                    ),
                    children: [
                      for (final behavior in SkipSegmentBehavior.values)
                        FSelectItem(
                          key: ValueKey('skip-intro-${behavior.name}'),
                          title: Text(switch (behavior) {
                            SkipSegmentBehavior.prompt => l.skipBehaviorPrompt,
                            SkipSegmentBehavior.auto => l.skipBehaviorAuto,
                            SkipSegmentBehavior.off => l.skipBehaviorOff,
                          }),
                          value: behavior,
                        ),
                    ],
                  ),
                  const Divider(height: 24),
                  FSelect<SkipSegmentBehavior>.rich(
                    key: const ValueKey('skip-outro-behavior-select'),
                    label: Text(l.skipOutroSetting),
                    enabled: !_saving,
                    format: (value) => switch (value) {
                      SkipSegmentBehavior.prompt => l.skipBehaviorPrompt,
                      SkipSegmentBehavior.auto => l.skipBehaviorAuto,
                      SkipSegmentBehavior.off => l.skipBehaviorOff,
                    },
                    control: .lifted(
                      value: settings.skipOutroBehavior,
                      onChange: (value) {
                        if (value != null &&
                            value != settings.skipOutroBehavior) {
                          _update((s) => s.copyWith(skipOutroBehavior: value));
                        }
                      },
                    ),
                    children: [
                      for (final behavior in SkipSegmentBehavior.values)
                        FSelectItem(
                          key: ValueKey('skip-outro-${behavior.name}'),
                          title: Text(switch (behavior) {
                            SkipSegmentBehavior.prompt => l.skipBehaviorPrompt,
                            SkipSegmentBehavior.auto => l.skipBehaviorAuto,
                            SkipSegmentBehavior.off => l.skipBehaviorOff,
                          }),
                          value: behavior,
                        ),
                    ],
                  ),
                  const Divider(height: 24),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    onTap: _saving
                        ? null
                        : () => _update(
                            (s) => s.copyWith(
                              autoPlayNextEpisode: !s.autoPlayNextEpisode,
                            ),
                          ),
                    child: Row(
                      spacing: 12,
                      children: [
                        Expanded(
                          child: ExcludeSemantics(
                            child: Text(
                              l.autoPlayNextEpisode,
                              style: context.theme.typography.body.sm,
                            ),
                          ),
                        ),
                        Transform.scale(
                          scale: 0.75,
                          alignment: AlignmentDirectional.centerEnd,
                          child: FSwitch(
                            key: const ValueKey('auto-play-next-switch'),
                            semanticsLabel: l.autoPlayNextEpisode,
                            value: settings.autoPlayNextEpisode,
                            enabled: !_saving,
                            onChange: (value) => _update(
                              (s) => s.copyWith(autoPlayNextEpisode: value),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 32),
                  const PlayerShortcutSettings(compact: true),
                ],
              ),
            );
            final downloads = isOfflineDownloadsSupported
                ? _downloadsSettings(context, settings, padding)
                : null;
            final castTranscode = desktop_ffmpeg.isLocalFfmpegSupported
                ? CastTranscodeSection(
                    settings: settings,
                    padding: padding,
                    saving: _saving,
                    onUpdate: _update,
                  )
                : null;
            final metadata = MetadataSettingsSection(
              settings: settings,
              padding: padding,
              saving: _saving,
              onUpdate: _update,
            );
            final gatewaySync = GatewaySyncSection(
              padding: padding,
              disabled: _saving,
            );
            if (wide) {
              return Row(
                spacing: 16,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      spacing: 12,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [language, avatars, ?downloads, ?castTranscode],
                    ),
                  ),
                  Expanded(
                    child: Column(
                      spacing: 12,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [playback, metadata, gatewaySync],
                    ),
                  ),
                ],
              );
            }
            return Column(
              spacing: 12,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                language,
                avatars,
                ?downloads,
                ?castTranscode,
                playback,
                metadata,
                gatewaySync,
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _downloadsSettings(
    BuildContext context,
    AppSettings settings,
    double padding,
  ) {
    final l = context.l10n;
    final usedBytes = ref.watch(
      downloadManagerProvider.select((s) => s.totalUsedBytes),
    );
    String autoCleanLabel(String mode) => switch (mode) {
      'afterWatched' => l.downloadAutoCleanAfterWatched,
      'keepLatest3' => l.downloadAutoCleanKeepLatest3,
      _ => l.downloadAutoCleanOff,
    };
    return Surface(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l.downloadSettingsTitle,
            style: context.theme.typography.body.md.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 12),
          FSelect<String>.rich(
            key: const ValueKey('download-default-quality-select'),
            label: Text(l.downloadDefaultQuality),
            enabled: !_saving,
            format: (id) =>
                downloadQualityLabel(context, DownloadQuality.fromId(id)),
            control: .lifted(
              value: settings.downloadQuality,
              onChange: (value) {
                if (value != null && value != settings.downloadQuality) {
                  _update((s) => s.copyWith(downloadQuality: value));
                }
              },
            ),
            children: [
              for (final q in DownloadQuality.values)
                FSelectItem(
                  key: ValueKey('download-quality-${q.id}'),
                  title: Text(downloadQualityLabel(context, q)),
                  value: q.id,
                ),
            ],
          ),
          if (isMobileDownloadPlatform) ...[
            const Divider(height: 24),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: _saving
                  ? null
                  : () => _update(
                      (s) => s.copyWith(downloadWifiOnly: !s.downloadWifiOnly),
                    ),
              child: Row(
                spacing: 12,
                children: [
                  Expanded(
                    child: ExcludeSemantics(
                      child: Text(
                        l.downloadWifiOnly,
                        style: context.theme.typography.body.sm,
                      ),
                    ),
                  ),
                  Transform.scale(
                    scale: 0.75,
                    alignment: AlignmentDirectional.centerEnd,
                    child: FSwitch(
                      key: const ValueKey('download-wifi-only-switch'),
                      semanticsLabel: l.downloadWifiOnly,
                      enabled: !_saving,
                      value: settings.downloadWifiOnly,
                      onChange: (value) =>
                          _update((s) => s.copyWith(downloadWifiOnly: value)),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const Divider(height: 24),
          FSelect<int>.rich(
            key: const ValueKey('download-max-concurrent-select'),
            label: Text(l.downloadMaxConcurrent),
            enabled: !_saving,
            format: (v) => '$v',
            control: .lifted(
              value: settings.downloadMaxConcurrent,
              onChange: (value) {
                if (value != null && value != settings.downloadMaxConcurrent) {
                  _update((s) => s.copyWith(downloadMaxConcurrent: value));
                }
              },
            ),
            children: [
              for (final n in const [1, 2, 3])
                FSelectItem(
                  key: ValueKey('download-concurrent-$n'),
                  title: Text('$n'),
                  value: n,
                ),
            ],
          ),
          const Divider(height: 24),
          FSelect<String>.rich(
            key: const ValueKey('download-auto-clean-select'),
            label: Text(l.downloadAutoClean),
            enabled: !_saving,
            format: autoCleanLabel,
            control: .lifted(
              value: settings.downloadAutoClean,
              onChange: (value) {
                if (value != null && value != settings.downloadAutoClean) {
                  _update((s) => s.copyWith(downloadAutoClean: value));
                }
              },
            ),
            children: [
              for (final mode in const ['off', 'afterWatched', 'keepLatest3'])
                FSelectItem(
                  key: ValueKey('download-autoclean-$mode'),
                  title: Text(autoCleanLabel(mode)),
                  value: mode,
                ),
            ],
          ),
          const Divider(height: 24),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                l.downloadUsedSpace(formatByteSize(usedBytes)),
                style: context.theme.typography.body.sm.copyWith(
                  color: context.theme.colors.mutedForeground,
                ),
              ),
              FButton(
                key: const ValueKey('download-clear-all-button'),
                builder: responsiveButtonContent,
                size: .sm,
                variant: .destructive,
                mainAxisSize: MainAxisSize.min,
                onPress: usedBytes == 0
                    ? null
                    : () async {
                        final confirmed = await showFDialog<bool>(
                          context: context,
                          useRootNavigator: true,
                          useSafeArea: true,
                          builder: (context, style, animation) => FDialog(
                            constraints: const BoxConstraints(maxWidth: 400),
                            animation: animation,
                            builder: (context, style) => Padding(
                              padding: const EdgeInsets.all(20),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Text(
                                    l.downloadClearAll,
                                    style: context.theme.typography.body.lg
                                        .copyWith(fontWeight: FontWeight.w600),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(l.downloadClearAllConfirm),
                                  const SizedBox(height: 20),
                                  Row(
                                    mainAxisAlignment: MainAxisAlignment.end,
                                    children: [
                                      FButton(
                                        variant: .ghost,
                                        mainAxisSize: MainAxisSize.min,
                                        onPress: () =>
                                            Navigator.of(context).pop(false),
                                        child: Text(l.cancel),
                                      ),
                                      const SizedBox(width: 8),
                                      FButton(
                                        variant: .destructive,
                                        mainAxisSize: MainAxisSize.min,
                                        onPress: () =>
                                            Navigator.of(context).pop(true),
                                        child: Text(l.delete),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                        if (confirmed == true) {
                          await ref
                              .read(downloadManagerProvider.notifier)
                              .clearAll();
                        }
                      },
                child: Text(l.downloadClearAll),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
