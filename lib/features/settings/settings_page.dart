import 'dart:async';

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
import '../../shared/app_toast.dart';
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
import '../update/update_dialog.dart';
import '../update/update_service.dart';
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

part 'settings_about_tab.dart';
part 'settings_appearance_tab.dart';
part 'settings_general_tab.dart';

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

abstract class _SettingsPageBase extends ConsumerState<SettingsPage> {
  Object? _error;
  bool _saving = false;
  bool _exportingLogs = false;
  bool _logExportFailed = false;
  LogExportResult? _logExportResult;
  FToasterEntry? _updateToast;
  int _settingsTab = 0;

  @override
  void dispose() {
    _updateToast?.dismiss();
    super.dispose();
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
}

class _SettingsPageState extends _SettingsPageBase
    with _SettingsGeneralTab, _SettingsAppearanceTab, _SettingsAboutTab {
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
                              builder: (buttonContext) => LoadingButton(
                                key: const ValueKey('export-logs'),
                                variant: .outline,
                                mainAxisSize: MainAxisSize.max,
                                loading: _exportingLogs,
                                prefix: const Icon(FLucideIcons.download),
                                onPress: () => _exportLogs(buttonContext),
                                child: Text(l.exportLogs),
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
    final disableSwipe = isDesktop || !isMobileLayout(context);
    return ScrollConfiguration(
      behavior: scrollBehavior.copyWith(
        dragDevices: {...scrollBehavior.dragDevices, PointerDeviceKind.mouse},
      ),
      child: FTabs(
        scrollable: true,
        expands: true,
        // Desktop and responsive wide layouts switch tabs by clicking only.
        contentPhysics: disableSwipe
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
