import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';

/// DLNA LAN casting relies on UDP SSDP multicast and local sockets, so it is
/// enabled on native platforms (Android, macOS, Windows, Linux) and disabled
/// on Web.
bool get isDlnaCastSupported => !kIsWeb;

bool get isAndroidCastPlatform =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

enum CastNotificationAction { togglePlay, stop }

abstract interface class CastPlatformBridge {
  Stream<CastNotificationAction> get notificationActions;

  Future<void> acquireMulticastLock();
  Future<void> releaseMulticastLock();

  Future<void> updateForegroundNotification({
    required String title,
    required String subtitle,
    required bool playing,
  });

  Future<void> stopForegroundNotification();

  /// Returns `applicationInfo.nativeLibraryDir` on Android (where bundled
  /// `libffmpeg.so` / `libffprobe.so` are extracted), or `null` elsewhere.
  Future<String?> getNativeLibraryDir();

  void dispose();
}

CastPlatformBridge createDefaultCastPlatformBridge() =>
    isAndroidCastPlatform
        ? AndroidCastPlatformBridge()
        : const NoopCastPlatformBridge();

class AndroidCastPlatformBridge implements CastPlatformBridge {
  AndroidCastPlatformBridge() {
    _eventSubscription = _eventChannel.receiveBroadcastStream().listen(
      (event) {
        if (event is! Map) return;
        if (event['type'] != 'action') return;
        switch (event['value']) {
          case 'toggle_play':
            _actionController.add(CastNotificationAction.togglePlay);
          case 'stop':
            _actionController.add(CastNotificationAction.stop);
        }
      },
      onError: (_) {},
    );
  }

  static const _methodChannel = MethodChannel('com.foliage.sakuga/cast');
  static const _eventChannel = EventChannel('com.foliage.sakuga/cast/events');

  final _actionController =
      StreamController<CastNotificationAction>.broadcast();
  StreamSubscription<dynamic>? _eventSubscription;

  @override
  Stream<CastNotificationAction> get notificationActions =>
      _actionController.stream;

  @override
  Future<void> acquireMulticastLock() async {
    try {
      await _methodChannel.invokeMethod<void>('acquireMulticastLock');
    } catch (_) {}
  }

  @override
  Future<void> releaseMulticastLock() async {
    try {
      await _methodChannel.invokeMethod<void>('releaseMulticastLock');
    } catch (_) {}
  }

  @override
  Future<void> updateForegroundNotification({
    required String title,
    required String subtitle,
    required bool playing,
  }) async {
    try {
      await _methodChannel.invokeMethod<void>('updateForegroundNotification', {
        'title': title,
        'subtitle': subtitle,
        'playing': playing,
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
  Future<String?> getNativeLibraryDir() async {
    try {
      return await _methodChannel.invokeMethod<String>('getNativeLibraryDir');
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() {
    unawaited(_eventSubscription?.cancel());
    unawaited(_actionController.close());
  }
}

class NoopCastPlatformBridge implements CastPlatformBridge {
  const NoopCastPlatformBridge();

  @override
  Stream<CastNotificationAction> get notificationActions =>
      const Stream<CastNotificationAction>.empty();

  @override
  Future<void> acquireMulticastLock() async {}

  @override
  Future<void> releaseMulticastLock() async {}

  @override
  Future<void> updateForegroundNotification({
    required String title,
    required String subtitle,
    required bool playing,
  }) async {}

  @override
  Future<void> stopForegroundNotification() async {}

  @override
  Future<String?> getNativeLibraryDir() async => null;

  @override
  void dispose() {}
}
