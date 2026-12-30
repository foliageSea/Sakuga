import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';

import '../../core/logging.dart';
import '../../core/settings/settings.dart';
import 'app_version.dart';

/// Update checking against GitHub Releases is native-only; the self-hosted Web
/// edition runs behind a strict `default-src 'self'` CSP and updates with the
/// gateway deployment.
bool get isAppUpdateCheckSupported => !kIsWeb;

const githubReleasesLatestUrl =
    'https://api.github.com/repos/foliageSea/Sakuga/releases/latest';
const _allowedReleaseUrlPrefix = 'https://github.com/foliageSea/';

class ReleaseInfo {
  const ReleaseInfo({
    required this.tagName,
    required this.version,
    required this.name,
    required this.body,
    required this.htmlUrl,
    this.publishedAt,
  });

  final String tagName;
  final String version;
  final String name;
  final String body;
  final String htmlUrl;
  final DateTime? publishedAt;

  Map<String, dynamic> toJson() => {
    'tagName': tagName,
    'version': version,
    'name': name,
    'body': body,
    'htmlUrl': htmlUrl,
    if (publishedAt != null) 'publishedAt': publishedAt!.toUtc().toIso8601String(),
  };

  static ReleaseInfo? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final tagName = raw['tagName']?.toString().trim() ?? '';
    final version = raw['version']?.toString().trim() ?? '';
    final htmlUrl = raw['htmlUrl']?.toString().trim() ?? '';
    if (tagName.isEmpty || version.isEmpty || htmlUrl.isEmpty) return null;
    if (!_isAllowedReleaseUrl(htmlUrl)) return null;
    final publishedRaw = raw['publishedAt']?.toString();
    return ReleaseInfo(
      tagName: tagName,
      version: version,
      name: raw['name']?.toString().trim() ?? tagName,
      body: raw['body']?.toString() ?? '',
      htmlUrl: htmlUrl,
      publishedAt: publishedRaw == null ? null : DateTime.tryParse(publishedRaw),
    );
  }

  static ReleaseInfo? fromGithubPayload(Map<String, dynamic> json) {
    if (json['draft'] == true || json['prerelease'] == true) return null;
    final tagName = json['tag_name']?.toString().trim() ?? '';
    final parsed = AppVersion.tryParse(tagName);
    if (parsed == null) return null;
    final htmlUrl = json['html_url']?.toString().trim() ?? '';
    if (!_isAllowedReleaseUrl(htmlUrl)) return null;
    final title = json['name']?.toString().trim();
    final publishedRaw = json['published_at']?.toString();
    return ReleaseInfo(
      tagName: tagName,
      version: parsed.toString(),
      name: (title != null && title.isNotEmpty) ? title : tagName,
      body: (json['body']?.toString() ?? '').trim(),
      htmlUrl: htmlUrl,
      publishedAt: publishedRaw == null ? null : DateTime.tryParse(publishedRaw),
    );
  }

  static bool _isAllowedReleaseUrl(String url) =>
      url.toLowerCase().startsWith(_allowedReleaseUrlPrefix.toLowerCase());
}

enum UpdateCheckStatus { idle, checking, upToDate, available, error }

class UpdateCheckState {
  const UpdateCheckState({
    this.status = UpdateCheckStatus.idle,
    this.currentVersion,
    this.release,
    this.dismissedVersion,
    this.lastCheckedAt,
  });

  final UpdateCheckStatus status;
  final String? currentVersion;
  final ReleaseInfo? release;
  final String? dismissedVersion;
  final DateTime? lastCheckedAt;

  bool get isAvailable =>
      status == UpdateCheckStatus.available && release != null;

  bool get hasUnreadUpdate =>
      isAvailable && dismissedVersion != release!.version;

  UpdateCheckState copyWith({
    UpdateCheckStatus? status,
    String? currentVersion,
    ReleaseInfo? release,
    bool clearRelease = false,
    String? dismissedVersion,
    bool clearDismissedVersion = false,
    DateTime? lastCheckedAt,
  }) => UpdateCheckState(
    status: status ?? this.status,
    currentVersion: currentVersion ?? this.currentVersion,
    release: clearRelease ? null : (release ?? this.release),
    dismissedVersion: clearDismissedVersion
        ? null
        : (dismissedVersion ?? this.dismissedVersion),
    lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
  );
}

class ReleaseFetchResult {
  const ReleaseFetchResult({
    this.release,
    this.etag,
    this.notModified = false,
  });

  final ReleaseInfo? release;
  final String? etag;
  final bool notModified;
}

abstract interface class ReleaseFetcher {
  Future<ReleaseFetchResult> fetchLatest({
    required String currentVersion,
    String? etag,
  });
}

class GithubReleaseFetcher implements ReleaseFetcher {
  GithubReleaseFetcher({
    this.client,
    Uri? endpoint,
    this.timeout = const Duration(seconds: 10),
  }) : _endpoint = endpoint ?? Uri.parse(githubReleasesLatestUrl);

  final http.Client? client;
  final Uri _endpoint;
  final Duration timeout;

  @override
  Future<ReleaseFetchResult> fetchLatest({
    required String currentVersion,
    String? etag,
  }) async {
    final owned = client == null;
    final httpClient = client ?? http.Client();
    try {
      final headers = <String, String>{
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'Sakuga/$currentVersion',
        if (etag != null && etag.isNotEmpty) 'If-None-Match': etag,
      };
      final response = await httpClient
          .get(_endpoint, headers: headers)
          .timeout(timeout);
      if (response.statusCode == 304) {
        return ReleaseFetchResult(etag: etag, notModified: true);
      }
      if (response.statusCode != 200) {
        throw http.ClientException(
          'GitHub Releases returned HTTP ${response.statusCode}',
          _endpoint,
        );
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Unexpected GitHub Releases payload');
      }
      final release = ReleaseInfo.fromGithubPayload(decoded);
      final nextEtag = response.headers['etag'];
      return ReleaseFetchResult(release: release, etag: nextEtag);
    } finally {
      if (owned) httpClient.close();
    }
  }
}

final releaseFetcherProvider = Provider<ReleaseFetcher>(
  (ref) => GithubReleaseFetcher(),
);

final currentAppVersionProvider = FutureProvider<String>((ref) async {
  final info = await PackageInfo.fromPlatform();
  return info.version;
});

final updateControllerProvider =
    NotifierProvider<UpdateController, UpdateCheckState>(UpdateController.new);

final hasUnreadAppUpdateProvider = Provider<bool>((ref) {
  if (!isAppUpdateCheckSupported) return false;
  return ref.watch(updateControllerProvider.select((s) => s.hasUnreadUpdate));
});

class UpdateController extends Notifier<UpdateCheckState> with LoggingMixin {
  static const cacheKey = 'sakuga.update_check.v1';
  static const checkInterval = Duration(hours: 24);

  bool _startupScheduled = false;
  Future<UpdateCheckState>? _inFlight;
  String? _cachedEtag;
  ReleaseInfo? _cachedRelease;
  DateTime? _lastCheckedAt;
  String? _dismissedVersion;
  bool _cacheLoaded = false;

  @override
  UpdateCheckState build() => const UpdateCheckState();

  /// Idempotent startup hook called from [AppShell]. Performs a silent check
  /// respecting the 24-hour cooldown and never surfaces errors to the user.
  void scheduleStartupCheck() {
    if (!isAppUpdateCheckSupported || _startupScheduled) return;
    _startupScheduled = true;
    unawaited(checkIfNeeded());
  }

  Future<UpdateCheckState> checkIfNeeded({DateTime? now}) {
    if (!isAppUpdateCheckSupported) return Future.value(state);
    return _run(force: false, silent: true, now: now);
  }

  Future<UpdateCheckState> checkNow({DateTime? now}) {
    if (!isAppUpdateCheckSupported) return Future.value(state);
    return _run(force: true, silent: false, now: now);
  }

  Future<void> dismissRelease(String version) async {
    await _ensureCacheLoaded();
    _dismissedVersion = version;
    await _persistCache();
    if (!ref.mounted) return;
    state = state.copyWith(dismissedVersion: version);
  }

  Future<UpdateCheckState> _run({
    required bool force,
    required bool silent,
    DateTime? now,
  }) {
    final existing = _inFlight;
    if (existing != null) return existing;
    final task = _execute(
      force: force,
      silent: silent,
      now: (now ?? DateTime.now()).toUtc(),
    );
    _inFlight = task;
    task.whenComplete(() {
      if (identical(_inFlight, task)) _inFlight = null;
    });
    return task;
  }

  Future<UpdateCheckState> _execute({
    required bool force,
    required bool silent,
    required DateTime now,
  }) async {
    try {
      await _ensureCacheLoaded();
      final currentVersionStr = await ref.read(
        currentAppVersionProvider.future,
      );
      if (!ref.mounted) return state;

      final withinCooldown =
          !force &&
          _lastCheckedAt != null &&
          now.difference(_lastCheckedAt!) < checkInterval;
      if (withinCooldown) {
        final next = _evaluate(
          currentVersionStr: currentVersionStr,
          release: _cachedRelease,
          checkedAt: _lastCheckedAt,
        );
        state = next;
        return next;
      }

      if (!silent) {
        state = state.copyWith(
          status: UpdateCheckStatus.checking,
          currentVersion: currentVersionStr,
          dismissedVersion: _dismissedVersion,
        );
      }

      final fetcher = ref.read(releaseFetcherProvider);
      final result = await fetcher.fetchLatest(
        currentVersion: currentVersionStr,
        etag: _cachedEtag,
      );
      if (!ref.mounted) return state;

      final resolvedRelease = result.notModified
          ? _cachedRelease
          : result.release;
      _cachedRelease = resolvedRelease;
      if (result.etag != null && result.etag!.isNotEmpty) {
        _cachedEtag = result.etag;
      }
      _lastCheckedAt = now;
      await _persistCache();
      if (!ref.mounted) return state;

      final next = _evaluate(
        currentVersionStr: currentVersionStr,
        release: resolvedRelease,
        checkedAt: now,
      );
      state = next;
      return next;
    } catch (error, stack) {
      log.fine('Update check failed (silent=$silent)', error, stack);
      if (!ref.mounted) return state;
      if (silent) {
        // Silent checks never surface errors; fall back to cached evaluation if
        // we already have a release snapshot.
        final currentVersionStr = state.currentVersion;
        if (currentVersionStr != null && _cachedRelease != null) {
          final fallback = _evaluate(
            currentVersionStr: currentVersionStr,
            release: _cachedRelease,
            checkedAt: _lastCheckedAt,
          );
          state = fallback;
          return fallback;
        }
        return state;
      }
      final failed = state.copyWith(status: UpdateCheckStatus.error);
      state = failed;
      return failed;
    }
  }

  UpdateCheckState _evaluate({
    required String currentVersionStr,
    required ReleaseInfo? release,
    required DateTime? checkedAt,
  }) {
    final current = AppVersion.tryParse(currentVersionStr);
    final latest = release == null ? null : AppVersion.tryParse(release.version);
    final hasNewer =
        current != null && latest != null && latest > current;
    return UpdateCheckState(
      status: hasNewer
          ? UpdateCheckStatus.available
          : UpdateCheckStatus.upToDate,
      currentVersion: currentVersionStr,
      release: release,
      dismissedVersion: _dismissedVersion,
      lastCheckedAt: checkedAt,
    );
  }

  Future<void> _ensureCacheLoaded() async {
    if (_cacheLoaded) return;
    _cacheLoaded = true;
    try {
      final raw = await ref.read(preferencesProvider).getString(cacheKey);
      if (raw == null || raw.isEmpty) return;
      final map = jsonDecode(raw);
      if (map is! Map) return;
      final checkedRaw = map['lastCheckedAt']?.toString();
      _lastCheckedAt = checkedRaw == null
          ? null
          : DateTime.tryParse(checkedRaw)?.toUtc();
      _cachedEtag = map['etag']?.toString();
      _dismissedVersion = map['dismissedVersion']?.toString();
      _cachedRelease = ReleaseInfo.fromJson(map['release']);
    } catch (_) {
      // Ignore corrupt cache entries and proceed with a clean check.
    }
  }

  Future<void> _persistCache() async {
    try {
      final payload = <String, dynamic>{
        if (_lastCheckedAt != null)
          'lastCheckedAt': _lastCheckedAt!.toUtc().toIso8601String(),
        if (_cachedEtag != null && _cachedEtag!.isNotEmpty) 'etag': _cachedEtag,
        if (_dismissedVersion != null && _dismissedVersion!.isNotEmpty)
          'dismissedVersion': _dismissedVersion,
        if (_cachedRelease != null) 'release': _cachedRelease!.toJson(),
      };
      await ref
          .read(preferencesProvider)
          .setString(cacheKey, jsonEncode(payload));
    } catch (_) {
      // Non-fatal; next launch will simply re-check.
    }
  }
}
