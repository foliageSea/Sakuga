import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';

import '../../data/media_server/server_profile.dart';

/// Whether the current platform supports offline downloads (all native
/// platforms: Android, iOS, macOS, Windows, Linux; disabled on Web).
bool get isOfflineDownloadsSupported => !kIsWeb;

/// Whether offline download actions should be shown for [server].
/// Device-local mounts are already on local storage, whereas gateway-hosted
/// local mounts stream over HTTP and support full offline caching.
bool supportsOfflineDownloadFor(ServerProfile? server) =>
    isOfflineDownloadsSupported &&
    server != null &&
    !server.isDeviceLocalMount;

/// Whether the current platform is Android (uses ForegroundService + StatFs).
bool get isAndroidDownloadPlatform =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Whether the current platform has mobile cellular networks (Android / iOS).
bool get isMobileDownloadPlatform =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

enum DownloadNetworkType { wifi, cellular, none, unknown }

enum DownloadNotificationAction { pauseAll, resumeAll, resumeCellular, cancelAll }

abstract interface class DownloadPlatformBridge {
  Future<DownloadNetworkType> currentNetworkType();
  Stream<DownloadNetworkType> get networkChanges;
  Stream<DownloadNotificationAction> get notificationActions;
  Future<int?> availableStorageBytes();

  Future<void> updateForegroundNotification({
    required String title,
    required String subtitle,
    required int progress,
    required int max,
    required bool indeterminate,
    required bool paused,
    bool waitingWifi = false,
  });

  Future<void> stopForegroundNotification();

  Future<void> showCompletedNotification({
    required String title,
    required String body,
  });

  void dispose();
}

DownloadPlatformBridge createDefaultDownloadPlatformBridge() =>
    isAndroidDownloadPlatform
        ? AndroidDownloadPlatformBridge()
        : const NoopDownloadPlatformBridge();

class AndroidDownloadPlatformBridge implements DownloadPlatformBridge {
  AndroidDownloadPlatformBridge() {
    _eventSubscription = _eventChannel.receiveBroadcastStream().listen(
      (event) {
        if (event is! Map) return;
        final kind = event['type'] as String?;
        if (kind == 'network') {
          _networkController.add(_parseNetwork(event['value'] as String?));
        } else if (kind == 'action') {
          final action = _parseAction(event['value'] as String?);
          if (action != null) _actionController.add(action);
        }
      },
      onError: (_) {},
    );
  }

  static const _methodChannel = MethodChannel('com.foliage.sakuga/downloads');
  static const _eventChannel =
      EventChannel('com.foliage.sakuga/downloads/events');

  final _networkController = StreamController<DownloadNetworkType>.broadcast();
  final _actionController =
      StreamController<DownloadNotificationAction>.broadcast();
  StreamSubscription<dynamic>? _eventSubscription;

  @override
  Stream<DownloadNetworkType> get networkChanges => _networkController.stream;

  @override
  Stream<DownloadNotificationAction> get notificationActions =>
      _actionController.stream;

  @override
  Future<DownloadNetworkType> currentNetworkType() async {
    try {
      final value =
          await _methodChannel.invokeMethod<String>('getNetworkType');
      return _parseNetwork(value);
    } catch (_) {
      return DownloadNetworkType.unknown;
    }
  }

  @override
  Future<int?> availableStorageBytes() async {
    try {
      return await _methodChannel.invokeMethod<int>('getAvailableStorageBytes');
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> updateForegroundNotification({
    required String title,
    required String subtitle,
    required int progress,
    required int max,
    required bool indeterminate,
    required bool paused,
    bool waitingWifi = false,
  }) async {
    try {
      await _methodChannel.invokeMethod<void>('updateForegroundNotification', {
        'title': title,
        'subtitle': subtitle,
        'progress': progress,
        'max': max,
        'indeterminate': indeterminate,
        'paused': paused,
        'waitingWifi': waitingWifi,
      });
    } catch (_) {}
  }

  @override
  Future<void> stopForegroundNotification() async {
    try {
      await _methodChannel.invokeMethod<void>('stopForegroundNotification');
    } catch (_) {}
  }

  @override
  Future<void> showCompletedNotification({
    required String title,
    required String body,
  }) async {
    try {
      await _methodChannel.invokeMethod<void>('showCompletedNotification', {
        'title': title,
        'body': body,
      });
    } catch (_) {}
  }

  @override
  void dispose() {
    _eventSubscription?.cancel();
    _networkController.close();
    _actionController.close();
  }

  static DownloadNetworkType _parseNetwork(String? raw) => switch (raw) {
        'wifi' => DownloadNetworkType.wifi,
        'cellular' => DownloadNetworkType.cellular,
        'none' => DownloadNetworkType.none,
        _ => DownloadNetworkType.unknown,
      };

  static DownloadNotificationAction? _parseAction(String? raw) => switch (raw) {
        'pause_all' => DownloadNotificationAction.pauseAll,
        'resume_all' => DownloadNotificationAction.resumeAll,
        'resume_cellular' => DownloadNotificationAction.resumeCellular,
        'cancel_all' => DownloadNotificationAction.cancelAll,
        _ => null,
      };
}

class NoopDownloadPlatformBridge implements DownloadPlatformBridge {
  const NoopDownloadPlatformBridge();

  @override
  Future<DownloadNetworkType> currentNetworkType() async =>
      DownloadNetworkType.wifi;

  @override
  Stream<DownloadNetworkType> get networkChanges => const Stream.empty();

  @override
  Stream<DownloadNotificationAction> get notificationActions =>
      const Stream.empty();

  @override
  Future<int?> availableStorageBytes() async => null;

  @override
  Future<void> updateForegroundNotification({
    required String title,
    required String subtitle,
    required int progress,
    required int max,
    required bool indeterminate,
    required bool paused,
    bool waitingWifi = false,
  }) async {}

  @override
  Future<void> stopForegroundNotification() async {}

  @override
  Future<void> showCompletedNotification({
    required String title,
    required String body,
  }) async {}

  @override
  void dispose() {}
}
