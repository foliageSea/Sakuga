import '../../shared/responsive_button.dart';

import 'package:flutter/foundation.dart' show kIsWeb;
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
import '../player/player_buffer.dart';
import '../player/player_shortcuts.dart';
import 'runtime_environment_section.dart';
import 'live_logs_section.dart';
import 'servers_section.dart';
import 'theme_choices.dart';

const _misansLicenseUrl = 'https://hyperos.mi.com/font/download';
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
      final bottomInset = PageBottomOverlay.insetOf(context);
      final availableHeight = constraints.maxHeight - bottomInset;
      return SingleChildScrollView(
        padding: EdgeInsets.only(bottom: bottomInset),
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
                  const PlayerShortcutSettings(compact: true),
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
                      children: [language, avatars],
                    ),
                  ),
                  Expanded(child: playback),
                ],
              );
            }
            return Column(
              spacing: 12,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [language, avatars, playback],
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
    final fontPercent =
        (resolveFontScale(
                  settings.fontScale,
                  MediaQuery.devicePixelRatioOf(context),
                ) *
                100)
            .round();
    final bottomInset = PageBottomOverlay.insetOf(context);
    Widget tab(Widget child) => SingleChildScrollView(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: child,
    );
    return PageContent(
      fill: true,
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
                child: tab(
                  Surface(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ThemeChoices(
                          mode: settings.themeMode,
                          color: settings.themeColor,
                          onModeChange: _saving
                              ? null
                              : (value) => _update(
                                  (s) => s.copyWith(themeMode: value),
                                ),
                          onColorChange: _saving
                              ? null
                              : (value) => _update(
                                  (s) => s.copyWith(themeColor: value),
                                ),
                        ),
                        const SizedBox(height: 28),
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
                        if (isDesktop || kIsWeb) ...[
                          const SizedBox(height: 28),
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
                                  selected:
                                      settings.posterHoverEffect == effect,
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
                        const SizedBox(height: 28),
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
                                style: context.theme.typography.body.sm
                                    .copyWith(
                                      color:
                                          context.theme.colors.mutedForeground,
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
                  ),
                ),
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
                child: tab(
                  Surface(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        ref
                            .watch(packageInfoProvider)
                            .when(
                              data: (info) => Text(
                                '${l.version} ${info.version} (${info.buildNumber})',
                              ),
                              loading: () => Text(l.loading),
                              error: (e, _) => ErrorNotice(
                                e,
                                onRetry: () =>
                                    ref.invalidate(packageInfoProvider),
                              ),
                            ),
                        const SizedBox(height: 16),
                        FButton(
                          key: const ValueKey('font-notice'),
                          builder: responsiveButtonContent,
                          variant: .outline,
                          prefix: const Icon(FLucideIcons.type),
                          onPress: () => _showFontNotice(context),
                          child: Text(l.fonts),
                        ),
                        const SizedBox(height: 12),
                        FButton(
                          key: const ValueKey('open-source-licenses'),
                          builder: responsiveButtonContent,
                          variant: .outline,
                          prefix: const Icon(FLucideIcons.scrollText),
                          onPress: () => showLicensePage(
                            context: context,
                            applicationName: l.appTitle,
                            applicationVersion: ref
                                .read(packageInfoProvider)
                                .asData
                                ?.value
                                .version,
                          ),
                          child: Text(l.openSourceLicenses),
                        ),
                      ],
                    ),
                  ),
                ),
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
