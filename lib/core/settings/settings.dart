import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_exception.dart';
import '../logging.dart';

enum AppThemeColor { neutral, blue, green, violet, orange, rose }

enum PosterHoverEffect { none, zoom, lift, tilt, tiltGloss, glow }

enum PlayerControlStyle { classic, floatingGlass, cinema, studio, splitIsland }

enum SkipSegmentBehavior { prompt, auto, off }

/// Forward playback buffer presets in MiB. The first entry is the default and
/// matches the previous media_kit default.
const playbackBufferPresetsMiB = <int>[32, 128, 256];

/// Temporary speed presets for mobile long-press boost.
const longPressSpeedPresets = <double>[2, 3];

class AppSettings {
  const AppSettings({
    this.themeMode = ThemeMode.system,
    this.language = 'system',
    this.compactSidebar = true,
    this.showCastAvatars = false,
    this.themeColor = AppThemeColor.neutral,
    this.posterHoverEffect = PosterHoverEffect.glow,
    this.playerControlStyle = PlayerControlStyle.classic,
    this.radiusScale = 1,
    this.fontScale = 1,
    this.subtitleFontSize = 32,
    this.subtitleBackgroundOpacity = 2 / 3,
    this.subtitleVerticalPosition = 0.9,
    this.subtitleShadowStrength = 0.5,
    this.seekBackwardSeconds = 5,
    this.seekForwardSeconds = 5,
    this.playbackBufferMiB = 32,
    this.longPressSpeed = 2,
    this.downloadQuality = 'original',
    this.downloadWifiOnly = true,
    this.downloadMaxConcurrent = 2,
    this.downloadAutoClean = 'off',
    this.metadataScrapingEnabled = false,
    this.metadataSourceMode = 'auto',
    this.tmdbReadAccessToken = '',
    this.tmdbApiBaseUrl = '',
    this.tmdbImageBaseUrl = '',
    this.bangumiAccessToken = '',
    this.metadataProxyUrl = '',
    this.ffmpegPath = '',
    this.castLocalTranscodeEnabled = true,
    this.skipIntroBehavior = SkipSegmentBehavior.prompt,
    this.skipOutroBehavior = SkipSegmentBehavior.prompt,
    this.autoPlayNextEpisode = true,
  }) : assert(radiusScale >= 0 && radiusScale <= 2),
       assert(fontScale >= 0.8 && fontScale <= 1.2),
       assert(subtitleFontSize >= 16 && subtitleFontSize <= 64),
       assert(subtitleBackgroundOpacity >= 0 && subtitleBackgroundOpacity <= 1),
       assert(subtitleVerticalPosition >= 0 && subtitleVerticalPosition <= 1),
       assert(subtitleShadowStrength >= 0 && subtitleShadowStrength <= 1),
       assert(seekBackwardSeconds >= 1 && seekBackwardSeconds <= 600),
       assert(seekForwardSeconds >= 1 && seekForwardSeconds <= 600),
       assert(longPressSpeed == 2 || longPressSpeed == 3),
       assert(downloadMaxConcurrent >= 1 && downloadMaxConcurrent <= 3);
  final ThemeMode themeMode;
  final String language;
  final bool compactSidebar;
  final bool showCastAvatars;
  final AppThemeColor themeColor;
  final PosterHoverEffect posterHoverEffect;
  final PlayerControlStyle playerControlStyle;
  final double radiusScale;
  final double fontScale;
  final double subtitleFontSize;
  final double subtitleBackgroundOpacity;
  final double subtitleVerticalPosition;
  final double subtitleShadowStrength;
  final int seekBackwardSeconds;
  final int seekForwardSeconds;

  /// Forward demuxer buffer limit, one of [playbackBufferPresetsMiB].
  final int playbackBufferMiB;

  /// Default temporary playback speed for mobile long-press, one of
  /// [longPressSpeedPresets].
  final double longPressSpeed;
  final String downloadQuality;
  final bool downloadWifiOnly;
  final int downloadMaxConcurrent;
  final String downloadAutoClean;
  final bool metadataScrapingEnabled;
  final String metadataSourceMode;
  final String tmdbReadAccessToken;
  final String tmdbApiBaseUrl;
  final String tmdbImageBaseUrl;
  final String bangumiAccessToken;
  final String metadataProxyUrl;
  final String ffmpegPath;
  final bool castLocalTranscodeEnabled;
  final SkipSegmentBehavior skipIntroBehavior;
  final SkipSegmentBehavior skipOutroBehavior;
  final bool autoPlayNextEpisode;
  Locale? get locale => language == 'system' ? null : Locale(language);
  AppSettings copyWith({
    ThemeMode? themeMode,
    String? language,
    bool? compactSidebar,
    bool? showCastAvatars,
    AppThemeColor? themeColor,
    PosterHoverEffect? posterHoverEffect,
    PlayerControlStyle? playerControlStyle,
    double? radiusScale,
    double? fontScale,
    double? subtitleFontSize,
    double? subtitleBackgroundOpacity,
    double? subtitleVerticalPosition,
    double? subtitleShadowStrength,
    int? seekBackwardSeconds,
    int? seekForwardSeconds,
    int? playbackBufferMiB,
    double? longPressSpeed,
    String? downloadQuality,
    bool? downloadWifiOnly,
    int? downloadMaxConcurrent,
    String? downloadAutoClean,
    bool? metadataScrapingEnabled,
    String? metadataSourceMode,
    String? tmdbReadAccessToken,
    String? tmdbApiBaseUrl,
    String? tmdbImageBaseUrl,
    String? bangumiAccessToken,
    String? metadataProxyUrl,
    String? ffmpegPath,
    bool? castLocalTranscodeEnabled,
    SkipSegmentBehavior? skipIntroBehavior,
    SkipSegmentBehavior? skipOutroBehavior,
    bool? autoPlayNextEpisode,
  }) => AppSettings(
    themeMode: themeMode ?? this.themeMode,
    language: language ?? this.language,
    compactSidebar: compactSidebar ?? this.compactSidebar,
    showCastAvatars: showCastAvatars ?? this.showCastAvatars,
    themeColor: themeColor ?? this.themeColor,
    posterHoverEffect: posterHoverEffect ?? this.posterHoverEffect,
    playerControlStyle: playerControlStyle ?? this.playerControlStyle,
    radiusScale: radiusScale ?? this.radiusScale,
    fontScale: fontScale ?? this.fontScale,
    subtitleFontSize: subtitleFontSize ?? this.subtitleFontSize,
    subtitleBackgroundOpacity:
        subtitleBackgroundOpacity ?? this.subtitleBackgroundOpacity,
    subtitleVerticalPosition:
        subtitleVerticalPosition ?? this.subtitleVerticalPosition,
    subtitleShadowStrength:
        subtitleShadowStrength ?? this.subtitleShadowStrength,
    seekBackwardSeconds: seekBackwardSeconds ?? this.seekBackwardSeconds,
    seekForwardSeconds: seekForwardSeconds ?? this.seekForwardSeconds,
    playbackBufferMiB: playbackBufferMiB ?? this.playbackBufferMiB,
    longPressSpeed: longPressSpeed ?? this.longPressSpeed,
    downloadQuality: downloadQuality ?? this.downloadQuality,
    downloadWifiOnly: downloadWifiOnly ?? this.downloadWifiOnly,
    downloadMaxConcurrent: downloadMaxConcurrent ?? this.downloadMaxConcurrent,
    downloadAutoClean: downloadAutoClean ?? this.downloadAutoClean,
    metadataScrapingEnabled:
        metadataScrapingEnabled ?? this.metadataScrapingEnabled,
    metadataSourceMode: metadataSourceMode ?? this.metadataSourceMode,
    tmdbReadAccessToken: tmdbReadAccessToken ?? this.tmdbReadAccessToken,
    tmdbApiBaseUrl: tmdbApiBaseUrl ?? this.tmdbApiBaseUrl,
    tmdbImageBaseUrl: tmdbImageBaseUrl ?? this.tmdbImageBaseUrl,
    bangumiAccessToken: bangumiAccessToken ?? this.bangumiAccessToken,
    metadataProxyUrl: metadataProxyUrl ?? this.metadataProxyUrl,
    ffmpegPath: ffmpegPath ?? this.ffmpegPath,
    castLocalTranscodeEnabled:
        castLocalTranscodeEnabled ?? this.castLocalTranscodeEnabled,
    skipIntroBehavior: skipIntroBehavior ?? this.skipIntroBehavior,
    skipOutroBehavior: skipOutroBehavior ?? this.skipOutroBehavior,
    autoPlayNextEpisode: autoPlayNextEpisode ?? this.autoPlayNextEpisode,
  );
  Map<String, Object> toJson() => {
    'theme': themeMode.name,
    'language': language,
    'compactSidebar': compactSidebar,
    'showCastAvatars': showCastAvatars,
    'themeColor': themeColor.name,
    'posterHoverEffect': posterHoverEffect.name,
    'playerControlStyle': playerControlStyle.name,
    'radiusScale': radiusScale,
    'fontScale': fontScale,
    'subtitleFontSize': subtitleFontSize,
    'subtitleBackgroundOpacity': subtitleBackgroundOpacity,
    'subtitleVerticalPosition': subtitleVerticalPosition,
    'subtitleShadowStrength': subtitleShadowStrength,
    'seekBackwardSeconds': seekBackwardSeconds,
    'seekForwardSeconds': seekForwardSeconds,
    'playbackBufferMiB': playbackBufferMiB,
    'longPressSpeed': longPressSpeed,
    'downloadQuality': downloadQuality,
    'downloadWifiOnly': downloadWifiOnly,
    'downloadMaxConcurrent': downloadMaxConcurrent,
    'downloadAutoClean': downloadAutoClean,
    'metadataScrapingEnabled': metadataScrapingEnabled,
    'metadataSourceMode': metadataSourceMode,
    'tmdbReadAccessToken': tmdbReadAccessToken,
    'tmdbApiBaseUrl': tmdbApiBaseUrl,
    'tmdbImageBaseUrl': tmdbImageBaseUrl,
    'bangumiAccessToken': bangumiAccessToken,
    'metadataProxyUrl': metadataProxyUrl,
    'ffmpegPath': ffmpegPath,
    'castLocalTranscodeEnabled': castLocalTranscodeEnabled,
    'skipIntroBehavior': skipIntroBehavior.name,
    'skipOutroBehavior': skipOutroBehavior.name,
    'autoPlayNextEpisode': autoPlayNextEpisode,
  };
  factory AppSettings.fromJson(Map<String, dynamic> json) => AppSettings(
    themeMode: ThemeMode.values.firstWhere(
      (v) => v.name == json['theme'],
      orElse: () => ThemeMode.system,
    ),
    language: ['zh', 'en'].contains(json['language'])
        ? json['language'] as String
        : 'system',
    compactSidebar: json['compactSidebar'] != false,
    showCastAvatars: json['showCastAvatars'] == true,
    themeColor: AppThemeColor.values.firstWhere(
      (value) => value.name == json['themeColor'],
      orElse: () => AppThemeColor.neutral,
    ),
    posterHoverEffect: PosterHoverEffect.values.firstWhere(
      (value) => value.name == json['posterHoverEffect'],
      orElse: () => PosterHoverEffect.glow,
    ),
    playerControlStyle: PlayerControlStyle.values.firstWhere(
      (value) => value.name == json['playerControlStyle'],
      orElse: () => PlayerControlStyle.classic,
    ),
    radiusScale: switch (json['radiusScale']) {
      num value when value.isFinite && value >= 0 && value <= 2 =>
        value.toDouble(),
      _ => 1,
    },
    fontScale: switch (json['fontScale']) {
      num value when value.isFinite && value >= 0.8 && value <= 1.2 =>
        value.toDouble(),
      _ => 1,
    },
    subtitleFontSize: switch (json['subtitleFontSize']) {
      num value when value.isFinite && value >= 16 && value <= 64 =>
        value.toDouble(),
      _ => 32,
    },
    subtitleBackgroundOpacity: switch (json['subtitleBackgroundOpacity']) {
      num value when value.isFinite && value >= 0 && value <= 1 =>
        value.toDouble(),
      _ => 2 / 3,
    },
    subtitleVerticalPosition: switch (json['subtitleVerticalPosition']) {
      num value when value.isFinite && value >= 0 && value <= 1 =>
        value.toDouble(),
      _ => 0.9,
    },
    subtitleShadowStrength: switch (json['subtitleShadowStrength']) {
      num value when value.isFinite && value >= 0 && value <= 1 =>
        value.toDouble(),
      _ => 0.5,
    },
    seekBackwardSeconds: switch (json['seekBackwardSeconds']) {
      int value when value >= 1 && value <= 600 => value,
      _ => 5,
    },
    seekForwardSeconds: switch (json['seekForwardSeconds']) {
      int value when value >= 1 && value <= 600 => value,
      _ => 5,
    },
    playbackBufferMiB: switch (json['playbackBufferMiB']) {
      int value when playbackBufferPresetsMiB.contains(value) => value,
      _ => playbackBufferPresetsMiB.first,
    },
    longPressSpeed: switch (json['longPressSpeed']) {
      num value when longPressSpeedPresets.contains(value.toDouble()) =>
        value.toDouble(),
      _ => longPressSpeedPresets.first,
    },
    downloadQuality:
        ['original', '1080p', '720p', '480p'].contains(json['downloadQuality'])
        ? json['downloadQuality'] as String
        : 'original',
    downloadWifiOnly: json['downloadWifiOnly'] != false,
    downloadMaxConcurrent: switch (json['downloadMaxConcurrent']) {
      int value when value >= 1 && value <= 3 => value,
      _ => 2,
    },
    downloadAutoClean:
        ['off', 'afterWatched', 'keepLatest3'].contains(
          json['downloadAutoClean'],
        )
        ? json['downloadAutoClean'] as String
        : 'off',
    metadataScrapingEnabled: json['metadataScrapingEnabled'] == true,
    metadataSourceMode:
        ['auto', 'bangumi', 'tmdb'].contains(json['metadataSourceMode'])
        ? json['metadataSourceMode'] as String
        : 'auto',
    tmdbReadAccessToken: json['tmdbReadAccessToken'] is String
        ? json['tmdbReadAccessToken'] as String
        : '',
    tmdbApiBaseUrl: json['tmdbApiBaseUrl'] is String
        ? json['tmdbApiBaseUrl'] as String
        : '',
    tmdbImageBaseUrl: json['tmdbImageBaseUrl'] is String
        ? json['tmdbImageBaseUrl'] as String
        : '',
    bangumiAccessToken: json['bangumiAccessToken'] is String
        ? json['bangumiAccessToken'] as String
        : '',
    metadataProxyUrl: json['metadataProxyUrl'] is String
        ? json['metadataProxyUrl'] as String
        : '',
    ffmpegPath: json['ffmpegPath'] is String ? json['ffmpegPath'] as String : '',
    castLocalTranscodeEnabled: json['castLocalTranscodeEnabled'] != false,
    skipIntroBehavior: SkipSegmentBehavior.values.firstWhere(
      (v) => v.name == json['skipIntroBehavior'],
      orElse: () => SkipSegmentBehavior.prompt,
    ),
    skipOutroBehavior: SkipSegmentBehavior.values.firstWhere(
      (v) => v.name == json['skipOutroBehavior'],
      orElse: () => SkipSegmentBehavior.prompt,
    ),
    autoPlayNextEpisode: json['autoPlayNextEpisode'] != false,
  );
}

abstract interface class SettingsRepository {
  Future<AppSettings> load();
  Future<void> save(AppSettings settings);
}

class PreferencesSettingsRepository implements SettingsRepository {
  PreferencesSettingsRepository(this.preferences);
  final SharedPreferencesAsync preferences;
  static const key = 'forui.settings.v1';
  @override
  Future<AppSettings> load() async {
    final raw = await preferences.getString(key);
    return raw == null
        ? const AppSettings()
        : AppSettings.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  @override
  Future<void> save(AppSettings settings) async {
    try {
      await preferences.setString(key, jsonEncode(settings.toJson()));
    } catch (e) {
      throw AppException(FailureKind.storage, e);
    }
  }
}

final preferencesProvider = Provider((ref) => SharedPreferencesAsync());
final settingsRepositoryProvider = Provider<SettingsRepository>(
  (ref) => PreferencesSettingsRepository(ref.watch(preferencesProvider)),
);
final initialSettingsProvider = Provider((ref) => const AppSettings());
final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(
  SettingsNotifier.new,
);

class SettingsNotifier extends Notifier<AppSettings> with LoggingMixin {
  Future<void> _pending = Future.value();
  @override
  AppSettings build() => ref.watch(initialSettingsProvider);
  Future<void> update(AppSettings Function(AppSettings) transform) {
    final next = _pending.then((_) async {
      final settings = transform(state);
      await ref.read(settingsRepositoryProvider).save(settings);
      state = settings;
    });
    _pending = next.catchError((Object e, StackTrace stack) {
      log.severe('Settings write failed', e, stack);
    });
    return next;
  }
}
