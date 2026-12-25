import '../../shared/responsive_button.dart';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:forui/forui.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../core/logging/log_export_service.dart';
import '../../core/window/desktop_window.dart' show isDesktop;
import '../../core/logging/runtime_environment_report.dart';
import '../../core/runtime_environment.dart';
import '../../core/settings/settings.dart';
import '../../app/text_scaler.dart';
import '../../shared/language_options.dart';
import '../../shared/localization.dart';
import '../../shared/poster_hover_frame.dart';
import '../../shared/widgets.dart';
import '../downloads/download_config_sheet.dart';
import '../downloads/download_manager.dart';
import '../downloads/download_models.dart';
import '../downloads/download_platform.dart';
import '../player/native/player_buffer.dart';
import '../player/controls/player_playback_speed.dart';
import '../player/controls/player_shortcuts.dart';
import 'player_style_choices.dart';
import 'runtime_environment_section.dart';
import '../cast/desktop_ffmpeg_service_stub.dart'
    if (dart.library.io) '../cast/desktop_ffmpeg_service_io.dart'
    as desktop_ffmpeg;
import 'cast_transcode_section.dart';
import 'gateway_sync_section.dart';
import 'live_logs_section.dart';
import 'metadata_settings_section.dart';
import 'servers_section.dart';
import 'theme_choices.dart';

const _misansLicenseUrl = 'https://hyperos.mi.com/font/download';
const _githubRepositoryUrl = 'https://github.com/foliageSea/sakuga';
const _githubIssuesUrl = 'https://github.com/foliageSea/sakuga/issues';
const _showDiagnosticsTabs = bool.fromEnvironment('SHOW_DIAGNOSTICS_TABS');

final packageInfoProvider = FutureProvider((ref) => PackageInfo.fromPlatform());

class SettingsPage extends ConsumerStatefulWidget {
  const SettingsPage({super.key});
  @override
  ConsumerState<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends ConsumerState<SettingsPage> {
  Object? _error;
  bool _saving = false;
  bool _exportingLogs = false;
  bool _logExportFailed = false;
  LogExportResult? _logExportResult;
  int _settingsTab = 0;

  Future<void> _showFontNotice(BuildContext context) {
    final l = context.l10n;
    return showFDialog<void>(
      context: context,
      useRootNavigator: true,
      useSafeArea: true,
      builder: (context, style, animation) => FDialog(
        animation: animation,
        builder: (context, style) => SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l.fonts,
                style: context.theme.typography.body.lg.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                l.fontNotice,
                style: context.theme.typography.body.sm.copyWith(
                  color: context.theme.colors.mutedForeground,
                ),
              ),
              const SizedBox(height: 8),
              FButton(
                key: const ValueKey('font-license-link'),
                builder: responsiveButtonContent,
                variant: .ghost,
                onPress: () => openDocumentation(context, _misansLicenseUrl),
                suffix: const Icon(FLucideIcons.externalLink),
                child: Text(_misansLicenseUrl),
              ),
              const SizedBox(height: 20),
              FButton(
                builder: responsiveButtonContent,
                variant: .outline,
                onPress: () => Navigator.of(context).pop(),
                child: Text(l.close),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _exportLogs(BuildContext buttonContext) async {
    if (_exportingLogs) return;
    final box = buttonContext.findRenderObject() as RenderBox?;
    final origin = box == null
        ? null
        : box.localToGlobal(Offset.zero) & box.size;
    setState(() {
      _exportingLogs = true;
      _logExportFailed = false;
      _logExportResult = null;
    });
    try {
      final exporter = ref.read(logExportServiceProvider);
      final report = await RuntimeEnvironmentReport.collect(
        environment: ref.read(runtimeEnvironmentProvider),
        windowSize: MediaQuery.sizeOf(context),
        devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
        appLocale: Localizations.localeOf(context).toLanguageTag(),
        packageInfo: () => ref.read(packageInfoProvider.future),
      );
      final result = await exporter.export(
        sharePositionOrigin: origin,
        environmentReport: report,
      );
      if (mounted) setState(() => _logExportResult = result);
    } catch (_) {
      if (mounted) setState(() => _logExportFailed = true);
    } finally {
      if (mounted) setState(() => _exportingLogs = false);
    }
  }

  Future<void> _update(AppSettings Function(AppSettings) change) async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(settingsProvider.notifier).update(change);
    } catch (e) {
      if (mounted) setState(() => _error = e);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _fillTab(Widget child) => LayoutBuilder(
    builder: (context, constraints) {
      final minHeight = MediaQuery.textScalerOf(context).scale(640);
      final bottomPadding =
          pagePadding(context) + PageBottomOverlay.insetOf(context);
      final availableHeight = constraints.maxHeight - bottomPadding;
      return SingleChildScrollView(
        padding: EdgeInsets.only(bottom: bottomPadding),
        child: SizedBox(
          height: availableHeight < minHeight ? minHeight : availableHeight,
          child: child,
        ),
      );
    },
  );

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
                  const PlayerShortcutSettings(compact: true),
                ],
              ),
            );
            final downloads = isOfflineDownloadsSupported
                ? _downloadsSettings(context, settings, padding)
                : null;
            final castTranscode = desktop_ffmpeg.isDesktopFfmpegSupported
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
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 2,
                        children: [
                          Text(
                            l.downloadWifiOnly,
                            style: context.theme.typography.body.sm,
                          ),
                          Text(
                            l.downloadWifiOnlyHelp,
                            style: context.theme.typography.body.xs.copyWith(
                              color: context.theme.colors.mutedForeground,
                            ),
                          ),
                        ],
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

  Widget _aboutSettings(BuildContext context) {
    final l = context.l10n;
    final theme = context.theme;
    final colors = theme.colors;
    final isDark = colors.brightness == Brightness.dark;
    final radius = theme.style.borderRadius.md;
    final packageInfo = ref.watch(packageInfoProvider);

    Widget pill(String text, {IconData? icon}) => DecoratedBox(
      decoration: BoxDecoration(
        color: colors.muted,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: colors.border),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          spacing: 5,
          children: [
            if (icon != null)
              Icon(icon, size: 12, color: colors.mutedForeground),
            Text(
              text,
              style: theme.typography.body.xs.copyWith(
                color: colors.mutedForeground,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );

    return Align(
      alignment: AlignmentDirectional.topStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1000),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final wide =
                constraints.maxWidth >=
                760 * MediaQuery.textScalerOf(context).scale(14) / 14;
            final compact = constraints.maxWidth < 480;
            final heroPadding = compact ? 16.0 : (wide ? 28.0 : 24.0);

            final iconBox = Container(
              width: wide ? 64 : 58,
              height: wide ? 64 : 58,
              padding: EdgeInsets.all(wide ? 11 : 10),
              decoration: BoxDecoration(
                color: colors.background,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: colors.border),
                boxShadow: [
                  BoxShadow(
                    color: isDark
                        ? const Color(0x40000000)
                        : const Color(0x14000000),
                    blurRadius: 12,
                    offset: const Offset(0, 4),
                  ),
                ],
              ),
              child: Image.asset(
                isDark
                    ? 'assets/icons/sakuga-dark.png'
                    : 'assets/icons/sakuga.png',
                semanticLabel: l.appTitle,
              ),
            );

            final titleBlock = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: 4,
              children: [
                Text(
                  l.appTitle,
                  style: theme.typography.display.sm.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  l.aboutTagline,
                  style: theme.typography.body.sm.copyWith(
                    color: colors.mutedForeground,
                  ),
                ),
              ],
            );

            final meta = packageInfo.when(
              data: (info) => Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  pill('${l.version} ${info.version} (${info.buildNumber})'),
                  pill('Apache-2.0', icon: FLucideIcons.scale),
                ],
              ),
              loading: () => Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  pill(l.loading),
                  pill('Apache-2.0', icon: FLucideIcons.scale),
                ],
              ),
              error: (e, _) => ErrorNotice(
                e,
                onRetry: () => ref.invalidate(packageInfoProvider),
              ),
            );

            final heroCard = Surface(
              key: const ValueKey('about-brand-card'),
              padding: 0,
              child: ClipRRect(
                borderRadius: radius,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        colors.primary.withValues(alpha: isDark ? 0.12 : 0.08),
                        colors.background.withValues(alpha: 0),
                      ],
                    ),
                  ),
                  child: Padding(
                    padding: EdgeInsets.all(heroPadding),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: wide ? 20 : 16,
                      children: [
                        if (wide) ...[
                          iconBox,
                          titleBlock,
                        ] else
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            spacing: 16,
                            children: [
                              iconBox,
                              Expanded(child: titleBlock),
                            ],
                          ),
                        meta,
                      ],
                    ),
                  ),
                ),
              ),
            );

            final actionsCard = Surface(
              key: const ValueKey('about-actions-card'),
              padding: 0,
              child: ClipRRect(
                borderRadius: radius,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _AboutActionRow(
                      key: const ValueKey('github-repository'),
                      icon: FLucideIcons.code,
                      title: l.githubRepository,
                      subtitle: 'github.com/foliageSea/sakuga',
                      trailing: FLucideIcons.externalLink,
                      compact: compact,
                      onTap: () =>
                          openDocumentation(context, _githubRepositoryUrl),
                    ),
                    Divider(height: 1, thickness: 1, color: colors.border),
                    _AboutActionRow(
                      key: const ValueKey('github-issues'),
                      icon: FLucideIcons.bug,
                      title: l.reportIssue,
                      subtitle: 'github.com/foliageSea/sakuga/issues',
                      trailing: FLucideIcons.externalLink,
                      compact: compact,
                      onTap: () => openDocumentation(context, _githubIssuesUrl),
                    ),
                    Divider(height: 1, thickness: 1, color: colors.border),
                    _AboutActionRow(
                      key: const ValueKey('font-notice'),
                      icon: FLucideIcons.type,
                      title: l.fonts,
                      subtitle: 'MiSans',
                      trailing: FLucideIcons.chevronRight,
                      compact: compact,
                      onTap: () => _showFontNotice(context),
                    ),
                    Divider(height: 1, thickness: 1, color: colors.border),
                    _AboutActionRow(
                      key: const ValueKey('open-source-licenses'),
                      icon: FLucideIcons.scrollText,
                      title: l.openSourceLicenses,
                      subtitle: l.openSourceLicensesSubtitle,
                      trailing: FLucideIcons.chevronRight,
                      compact: compact,
                      onTap: () => showLicensePage(
                        context: context,
                        applicationName: l.appTitle,
                        applicationVersion: packageInfo.asData?.value.version,
                      ),
                    ),
                  ],
                ),
              ),
            );

            if (wide) {
              return Row(
                spacing: 16,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 5, child: heroCard),
                  Expanded(flex: 7, child: actionsCard),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: [heroCard, actionsCard],
            );
          },
        ),
      ),
    );
  }

  Widget _appearanceSettings(BuildContext context, AppSettings settings) {
    final l = context.l10n;
    final fontPercent =
        (resolveFontScale(
                  settings.fontScale,
                  MediaQuery.devicePixelRatioOf(context),
                ) *
                100)
            .round();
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
            final themeCard = Surface(
              padding: padding,
              child: ThemeChoices(
                mode: settings.themeMode,
                color: settings.themeColor,
                onModeChange: _saving
                    ? null
                    : (value) => _update((s) => s.copyWith(themeMode: value)),
                onColorChange: _saving
                    ? null
                    : (value) => _update((s) => s.copyWith(themeColor: value)),
              ),
            );
            final playerStyleCard = Surface(
              padding: padding,
              child: PlayerStyleChoices(
                selected: settings.playerControlStyle,
                onChange: _saving
                    ? null
                    : (value) =>
                        _update((s) => s.copyWith(playerControlStyle: value)),
              ),
            );
            final radiusCard = Surface(
              padding: padding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(l.radiusScale),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final radius in [0.0, 0.5, 1.0, 1.5, 2.0])
                        FButton(
                          key: ValueKey('radius-scale-$radius'),
                          builder: responsiveButtonContent,
                          mainAxisSize: MainAxisSize.min,
                          variant: settings.radiusScale == radius
                              ? .primary
                              : .outline,
                          selected: settings.radiusScale == radius,
                          onPress: _saving
                              ? null
                              : () => _update(
                                  (s) => s.copyWith(radiusScale: radius),
                                ),
                          child: Text(
                            '${radius.toStringAsFixed(radius % 1 == 0 ? 0 : 1)}×',
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            );
            final posterHoverCard = (isDesktop || kIsWeb)
                ? Surface(
                    padding: padding,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text(l.posterHoverEffect),
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final (effect, label) in [
                              (
                                PosterHoverEffect.none,
                                l.posterHoverEffectNone,
                              ),
                              (
                                PosterHoverEffect.zoom,
                                l.posterHoverEffectZoom,
                              ),
                              (
                                PosterHoverEffect.lift,
                                l.posterHoverEffectLift,
                              ),
                              (
                                PosterHoverEffect.tilt,
                                l.posterHoverEffectTilt,
                              ),
                              (
                                PosterHoverEffect.tiltGloss,
                                l.posterHoverEffectTiltGloss,
                              ),
                              (
                                PosterHoverEffect.glow,
                                l.posterHoverEffectGlow,
                              ),
                            ])
                              FButton(
                                key: ValueKey(
                                  'poster-hover-effect-${effect.name}',
                                ),
                                builder: responsiveButtonContent,
                                mainAxisSize: MainAxisSize.min,
                                variant: settings.posterHoverEffect == effect
                                    ? .primary
                                    : .outline,
                                selected: settings.posterHoverEffect == effect,
                                onPress: _saving
                                    ? null
                                    : () => _update(
                                        (s) => s.copyWith(
                                          posterHoverEffect: effect,
                                        ),
                                      ),
                                child: Text(label),
                              ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        _PosterHoverPreview(
                          effect: settings.posterHoverEffect,
                          hint: l.posterHoverPreviewHint,
                        ),
                      ],
                    ),
                  )
                : null;
            final fontSizeCard = Surface(
              padding: padding,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(l.fontSize),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (scale, label) in [
                        (0.8, l.fontSizeSmall),
                        (1.0, l.fontSizeStandard),
                        (1.2, l.fontSizeLarge),
                      ])
                        FButton(
                          key: ValueKey('font-scale-$scale'),
                          builder: responsiveButtonContent,
                          mainAxisSize: MainAxisSize.min,
                          variant: settings.fontScale == scale
                              ? .primary
                              : .outline,
                          selected: settings.fontScale == scale,
                          onPress: _saving
                              ? null
                              : () => _update(
                                  (s) => s.copyWith(fontScale: scale),
                                ),
                          child: Text(label),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Container(
                    key: const ValueKey('font-size-preview'),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: context.theme.colors.muted,
                      borderRadius: context.theme.style.borderRadius.md,
                      border: Border.all(
                        color: context.theme.colors.border,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${l.fontSizePreview} ($fontPercent%)',
                          style: context.theme.typography.body.sm.copyWith(
                            color: context.theme.colors.mutedForeground,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          l.sampleText,
                          style: context.theme.typography.body.md,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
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
                      children: [themeCard, radiusCard, fontSizeCard],
                    ),
                  ),
                  Expanded(
                    child: Column(
                      spacing: 12,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [playerStyleCard, ?posterHoverCard],
                    ),
                  ),
                ],
              );
            }
            return Column(
              spacing: 12,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                themeCard,
                playerStyleCard,
                radiusCard,
                ?posterHoverCard,
                fontSizeCard,
              ],
            );
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final settings = ref.watch(settingsProvider);
    final bottomPadding =
        pagePadding(context) + PageBottomOverlay.insetOf(context);
    Widget tab(Widget child) => SingleChildScrollView(
      padding: EdgeInsets.only(bottom: bottomPadding),
      child: child,
    );
    return PageContent(
      fill: true,
      extendToBottom: true,
      children: [
        PageHeading(l.settings, hideTitleOnMobile: true),
        if (_error != null) ...[
          ErrorNotice(_error!),
          const SizedBox(height: 16),
        ],
        Expanded(
          child: _SettingsTabs(
            key: const ValueKey('settings-tabs'),
            control: FTabControl.lifted(
              index: _settingsTab,
              onChange: (index) => setState(() => _settingsTab = index),
            ),
            children: [
              FTabEntry(
                label: Text(l.servers),
                child: tab(const ServersSection()),
              ),
              FTabEntry(
                label: Text(l.general),
                child: tab(_generalSettings(context, settings)),
              ),
              FTabEntry(
                label: Text(l.appearance),
                child: tab(_appearanceSettings(context, settings)),
              ),
              if (_showDiagnosticsTabs) ...[
                FTabEntry(
                  label: Text(l.logs),
                  child: _fillTab(
                    Surface(
                      expand: true,
                      padding: MediaQuery.sizeOf(context).width < 480 ? 12 : 24,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (!kIsWeb) ...[
                            Builder(
                              builder: (buttonContext) => FButton(
                                key: const ValueKey('export-logs'),
                                builder: responsiveButtonContent,
                                variant: .outline,
                                prefix: const Icon(FLucideIcons.download),
                                onPress: _exportingLogs
                                    ? null
                                    : () => _exportLogs(buttonContext),
                                child: Text(
                                  _exportingLogs
                                      ? l.exportingLogs
                                      : l.exportLogs,
                                ),
                              ),
                            ),
                            if (_logExportFailed) ...[
                              const SizedBox(height: 16),
                              FAlert(
                                variant: .destructive,
                                title: Text(l.logExportError),
                              ),
                            ],
                            if (_logExportResult != null &&
                                _logExportResult !=
                                    LogExportResult.cancelled) ...[
                              const SizedBox(height: 16),
                              Text(switch (_logExportResult!) {
                                LogExportResult.empty => l.noLogsToExport,
                                LogExportResult.saved => l.logsExported,
                                LogExportResult.shared => l.logsShared,
                                LogExportResult.presented => l.logShareOpened,
                                LogExportResult.cancelled => '',
                              }),
                            ],
                          ],
                          const Expanded(child: LiveLogsSection(fill: true)),
                        ],
                      ),
                    ),
                  ),
                ),
                FTabEntry(
                  label: Text(l.runtimeEnvironment),
                  child: tab(const Surface(child: RuntimeEnvironmentSection())),
                ),
              ],
              FTabEntry(
                label: Text(l.about),
                child: tab(_aboutSettings(context)),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SettingsTabs extends StatelessWidget {
  const _SettingsTabs({
    required this.control,
    required this.children,
    super.key,
  });

  final FTabControl control;
  final List<FTabEntry> children;

  @override
  Widget build(BuildContext context) {
    final scrollBehavior = ScrollConfiguration.of(context);
    return ScrollConfiguration(
      behavior: scrollBehavior.copyWith(
        dragDevices: {...scrollBehavior.dragDevices, PointerDeviceKind.mouse},
      ),
      child: FTabs(
        scrollable: true,
        expands: true,
        // Desktop switches tabs by clicking only; no swipe or wheel paging.
        contentPhysics: isDesktop
            ? const NeverScrollableScrollPhysics()
            : const BouncingScrollPhysics(),
        control: control,
        children: [
          for (final entry in children)
            FTabEntry(
              label: entry.label,
              child: ScrollConfiguration(
                behavior: scrollBehavior,
                // Keep adjacent cards separated while the tab pages slide.
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: entry.child,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PosterHoverPreview extends StatelessWidget {
  const _PosterHoverPreview({required this.effect, required this.hint});

  final PosterHoverEffect effect;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final colors = theme.colors;
    final radius = theme.style.borderRadius.md;
    final isDark = colors.brightness == Brightness.dark;
    final topColor = Color.lerp(
      colors.primary,
      colors.background,
      isDark ? 0.55 : 0.35,
    )!;
    final bottomColor = Color.lerp(
      colors.foreground,
      colors.background,
      isDark ? 0.78 : 0.65,
    )!;
    return Container(
      key: const ValueKey('poster-hover-preview'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.muted,
        borderRadius: radius,
        border: Border.all(color: colors.border),
      ),
      child: Row(
        spacing: 20,
        children: [
          SizedBox(
            width: 96,
            child: AspectRatio(
              aspectRatio: 2 / 3,
              child: PosterHoverFrame(
                effect: effect,
                borderRadius: radius,
                faceBuilder: (context, poster) => Stack(
                  fit: StackFit.expand,
                  children: [
                    poster,
                    Positioned(
                      left: 6,
                      bottom: 6,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: const Color(0x99000000),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          child: Text(
                            '8.9',
                            style: theme.typography.body.xs.copyWith(
                              color: const Color(0xFFE2BB6A),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [topColor, bottomColor],
                    ),
                  ),
                  child: const Center(
                    child: Icon(
                      FLucideIcons.film,
                      size: 28,
                      color: Color(0xCCFFFFFF),
                    ),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: Text(
              hint,
              style: theme.typography.body.sm.copyWith(
                color: colors.mutedForeground,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _AboutActionRow extends StatefulWidget {
  const _AboutActionRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.trailing,
    required this.onTap,
    this.compact = false,
    super.key,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final IconData trailing;
  final VoidCallback onTap;
  final bool compact;

  @override
  State<_AboutActionRow> createState() => _AboutActionRowState();
}

class _AboutActionRowState extends State<_AboutActionRow> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final theme = context.theme;
    final colors = theme.colors;
    final highlighted = _hovered || _focused;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      button: true,
      label: widget.title,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.click,
        onShowFocusHighlight: (value) => setState(() => _focused = value),
        actions: {
          ActivateIntent: CallbackAction<ActivateIntent>(
            onInvoke: (_) {
              widget.onTap();
              return null;
            },
          ),
        },
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 140),
              color: highlighted
                  ? colors.muted.withValues(alpha: 0.7)
                  : colors.background.withValues(alpha: 0),
              padding: EdgeInsets.symmetric(
                horizontal: widget.compact ? 16 : 20,
                vertical: widget.compact ? 14 : 16,
              ),
              child: Row(
                spacing: 14,
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: colors.muted,
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: colors.border),
                    ),
                    child: Icon(
                      widget.icon,
                      size: 17,
                      color: colors.foreground,
                    ),
                  ),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      spacing: 2,
                      children: [
                        Text(
                          widget.title,
                          style: theme.typography.body.md.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        Text(
                          widget.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.typography.body.xs.copyWith(
                            color: colors.mutedForeground,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    widget.trailing,
                    size: 16,
                    color: highlighted
                        ? colors.foreground
                        : colors.mutedForeground,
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
