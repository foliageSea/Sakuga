import '../dlna/lan_cast_types.dart';
import '../dlna/dlna_models.dart';

enum CastSessionPhase {
  preparing,
  connecting,
  buffering,
  playing,
  paused,
  seeking,
  switching,
  reconnecting,
  recovering,
  failed,
  ended;

  bool get blocked => this != playing && this != paused && this != seeking;
}

enum CastFailure {
  network,
  otherMedia,
  unverified,
  startup,
  incompatible,
  seek,
}

enum CastRoute {
  original,
  relay,
  remux,
  compatible,
  lowBitrate;

  bool get encodeVideo => this == compatible || this == lowBitrate;
  bool get needsFfmpeg => encodeVideo || this == remux;
  static CastRoute resolved(
    LanCastMediaTarget target,
    String? encoder,
    CastRoute requested,
  ) {
    if (encoder == 'copy') return remux;
    if (encoder != null) {
      return requested == lowBitrate ? lowBitrate : compatible;
    }
    return target.routeMode == LanCastRouteMode.relay ? relay : original;
  }
}

enum CastPollAction {
  none,
  saveProgress,
  stopped,
  completed,
  seek,
  fallback,
  failed,
  rediscover,
}

/// Mutable only within one cast. A new episode or explicit retry starts a new budget.
class CastSession {
  CastSession(this.confirmed, DateTime now) : _lastSave = now;
  CastSessionPhase phase = CastSessionPhase.preparing;
  CastFailure? failure;
  CastRoute route = CastRoute.original;
  Duration confirmed;
  Duration? requested;
  // While an HLS seek restarts FFmpeg, the receiver clock is relative to
  // the new segment. Keep the requested offset visible until it starts.
  Duration? _bufferingOffset;
  Duration get display => requested ?? _bufferingOffset ?? confirmed;
  int get attempts => _attempts;
  bool get hasPlayed => _played;
  bool get detached =>
      phase == CastSessionPhase.failed ||
      phase == CastSessionPhase.reconnecting;
  bool get canPoll =>
      phase != CastSessionPhase.failed && phase != CastSessionPhase.ended;
  DateTime _lastSave;
  DateTime? _started, _firstAttempt, _offline, _nextPoll, _seekUntil, _nextSeek;
  int _errors = 0, _stops = 0, _attempts = 0, _seeks = 0;
  bool _transcoding = false, _played = false, _initial = false;
  Uri? _uri;
  Duration? _lastSample;
  bool _advanced = false;
  int revision = 0;

  void prepare(DateTime now, {bool switching = false}) {
    revision++;
    _firstAttempt = null;
    _lastSave = now;
    _attempts = 0;
    _errors = 0;
    _offline = _nextPoll = null;
    failure = null;
    requested = null;
    phase = switching ? CastSessionPhase.switching : CastSessionPhase.preparing;
  }

  void connecting(Uri uri, CastRoute actual, DateTime now) {
    _uri = uri;
    route = actual;
    _firstAttempt ??= now;
    phase = CastSessionPhase.connecting;
  }

  void pushed(DateTime now, Duration start, {required bool transcoding}) {
    _started = now;
    _transcoding = transcoding;
    _bufferingOffset = transcoding ? start : null;
    _played = _advanced = false;
    _lastSample = null;
    _stops = _errors = 0;
    _offline = _nextPoll = null;
    failure = null;
    phase = CastSessionPhase.buffering;
    requested = null;
    if (!transcoding && start > const Duration(seconds: 2)) {
      seek(start, now, initial: true);
    }
  }

  void seek(Duration target, DateTime now, {bool initial = false}) {
    revision++;
    requested = target;
    failure = null;
    _initial = initial;
    _seeks = initial ? 0 : 1;
    _seekUntil = now.add(Duration(seconds: initial ? 30 : 8));
    _nextSeek = initial ? now : now.add(const Duration(seconds: 2));
    if (!initial) phase = CastSessionPhase.seeking;
  }

  CastPollAction fail(CastFailure reason) {
    failure = reason;
    phase = CastSessionPhase.failed;
    _bufferingOffset = null;
    requested = null;
    return CastPollAction.failed;
  }

  bool due(DateTime now) =>
      canPoll &&
      (_nextPoll == null || !now.isBefore(_nextPoll!) || expired(now));
  bool expired(DateTime now) =>
      _offline != null &&
      now.difference(_offline!) >= const Duration(seconds: 60);

  CastPollAction disconnected(DateTime now) {
    _offline ??= now;
    if (expired(now)) return fail(CastFailure.network);
    if (++_errors < 3) return CastPollAction.none;
    phase = CastSessionPhase.reconnecting;
    const delays = [1, 2, 3, 5, 8, 10];
    _nextPoll = now.add(
      Duration(seconds: delays[(_errors - 3).clamp(0, delays.length - 1)]),
    );
    return _errors == 3 || _errors == 8
        ? CastPollAction.rediscover
        : CastPollAction.none;
  }

  CastRoute? fallback(DateTime now, {required bool allowTranscode}) {
    if (_attempts >= 2 ||
        (_firstAttempt != null &&
            now.difference(_firstAttempt!) >= const Duration(seconds: 30))) {
      return null;
    }
    final next = switch (route) {
      CastRoute.original => CastRoute.relay,
      CastRoute.relay when allowTranscode && _attempts == 0 => CastRoute.remux,
      CastRoute.relay ||
      CastRoute.remux when allowTranscode => CastRoute.compatible,
      CastRoute.compatible when allowTranscode => CastRoute.lowBitrate,
      _ => null,
    };
    if (next != null) {
      revision++;
      _attempts++;
      phase = CastSessionPhase.recovering;
      route = next;
    }
    return next;
  }

  CastPollAction sample({
    required DateTime now,
    required DlnaTransportState state,
    required DlnaPositionInfo info,
    required Duration duration,
    required Duration offset,
    required Duration saveInterval,
    bool recentRequest = false,
  }) {
    if (!canPoll) return CastPollAction.none;
    final reconnect = phase == CastSessionPhase.reconnecting;
    if (expired(now)) return fail(CastFailure.network);
    final raw = info.trackUri;
    final uri = raw == null ? null : Uri.tryParse(raw);
    final known = uri != null && uri.hasScheme;
    final active =
        state == DlnaTransportState.playing ||
        state == DlnaTransportState.paused;
    if (known && _uri != null && uri != _uri) {
      return fail(CastFailure.otherMedia);
    }
    if (reconnect && (!known || _uri == null || !active)) {
      return fail(CastFailure.unverified);
    }
    _offline = _nextPoll = null;
    _errors = 0;
    final position = info.position + offset;
    final moving = _lastSample != null && info.position > _lastSample!;
    _lastSample = info.position;
    final stopped =
        state == DlnaTransportState.stopped ||
        state == DlnaTransportState.noMedia;
    // A receiver that returns a clock may stall at its initial sample.
    // Give it the same startup window as a receiver that never starts.
    if (_played &&
        !_advanced &&
        !moving &&
        !reconnect &&
        phase == CastSessionPhase.playing &&
        state == DlnaTransportState.playing &&
        requested == null &&
        !recentRequest &&
        _started != null &&
        now.difference(_started!) >= Duration(seconds: _transcoding ? 15 : 8)) {
      return CastPollAction.fallback;
    }
    if (!_played) {
      // Some receivers report PLAYING before opening the URL. A nonzero
      // clock or media GET corroborates playback. A pending initial seek
      // may proceed earlier once the renderer exposes a valid duration.
      if ((active &&
              (info.position > Duration.zero ||
                  recentRequest ||
                  (info.duration > Duration.zero &&
                      (requested != null ||
                          state == DlnaTransportState.paused)))) ||
          (moving && !stopped)) {
        _played = true;
        _bufferingOffset = null;
      } else {
        final elapsed = now.difference(_started ?? _lastSave);
        final limit = Duration(
          seconds: (_transcoding ? 15 : 8) + (recentRequest ? 10 : 0),
        );
        if (elapsed >= limit ||
            (_firstAttempt != null &&
                now.difference(_firstAttempt!) >=
                    const Duration(seconds: 30))) {
          return CastPollAction.fallback;
        }
        phase = CastSessionPhase.buffering;
        return CastPollAction.none;
      }
    }
    final target = requested;
    if (target != null) {
      final ready =
          active &&
          (info.position > Duration.zero || info.duration > Duration.zero);
      final reached =
          ready &&
          (position - target).abs() <= Duration(seconds: _initial ? 8 : 3) &&
          (info.position > Duration.zero ||
              target <= const Duration(seconds: 2));
      if (!reached && now.isBefore(_seekUntil!)) {
        phase = CastSessionPhase.seeking;
        if (ready && !now.isBefore(_nextSeek!) && _seeks < (_initial ? 6 : 3)) {
          _nextSeek = now.add(const Duration(seconds: 2));
          _seeks++;
          return CastPollAction.seek;
        }
        return CastPollAction.none;
      }
      requested = null;
      _started = now;
      _advanced = false;
      if (!reached) {
        failure = CastFailure.seek;
        phase = state == DlnaTransportState.paused
            ? CastSessionPhase.paused
            : CastSessionPhase.playing;
        return CastPollAction.none;
      }
    } else if (moving && state == DlnaTransportState.playing && !reconnect) {
      _advanced = true;
    }
    if (reconnect || state == DlnaTransportState.paused) _started = now;
    if (stopped) {
      if (++_stops < 2) return CastPollAction.none;
      phase = CastSessionPhase.ended;
      return _advanced && nearEnd(confirmed, duration)
          ? CastPollAction.completed
          : CastPollAction.stopped;
    }
    _stops = 0;
    if (failure == CastFailure.seek && moving) failure = null;
    if (active || moving) {
      if (info.position > Duration.zero ||
          (state == DlnaTransportState.playing &&
              (confirmed == Duration.zero || target != null || _transcoding))) {
        confirmed = position;
      }
      phase = state == DlnaTransportState.paused
          ? CastSessionPhase.paused
          : CastSessionPhase.playing;
    }
    if (now.difference(_lastSave) >= saveInterval) {
      _lastSave = now;
      return CastPollAction.saveProgress;
    }
    return CastPollAction.none;
  }

  static bool nearEnd(Duration position, Duration duration) =>
      duration > Duration.zero &&
      position >= duration - const Duration(seconds: 15) &&
      position.inMilliseconds >= duration.inMilliseconds * 0.9;
}

extension CastTransport on CastSession {
  Future<CastPollAction> poll({
    required DlnaTransportGateway transport,
    required DlnaDevice device,
    required bool Function() stale,
    required Duration saveInterval,
    required Duration duration,
    required Duration? offset,
    required LanCastMediaTarget? target,
    required void Function(Duration, DlnaTransportState) update,
  }) async {
    final now = DateTime.now();
    if (!due(now)) return CastPollAction.none;
    if (expired(now)) return fail(CastFailure.network);
    final token = revision;
    bool outdated() => stale() || revision != token;
    late DlnaPositionInfo info;
    late DlnaTransportState state;
    try {
      state = await transport.getTransportInfo(device);
      if (outdated()) return CastPollAction.none;
      info = await transport.getPositionInfo(device);
    } catch (_) {
      return outdated() ? CastPollAction.none : disconnected(DateTime.now());
    }
    if (outdated()) return CastPollAction.none;
    final at = DateTime.now();
    final last = target?.lastRequest?.call();
    final total = offset == null && info.duration > Duration.zero
        ? info.duration
        : duration;
    final action = sample(
      now: at,
      state: state,
      info: info,
      duration: total,
      offset: offset ?? Duration.zero,
      saveInterval: saveInterval,
      recentRequest:
          last != null && at.difference(last) < const Duration(seconds: 10),
    );
    if (action != CastPollAction.failed) update(total, state);
    if (action == CastPollAction.seek && !outdated()) {
      try {
        await transport.seek(device, requested!);
      } catch (_) {
        // The next sample verifies the result and bounds retries.
      }
    }
    return action;
  }

  Future<void> push({
    required CastRoute initial,
    required bool allowTranscode,
    required bool Function() stale,
    required Future<void> Function(CastRoute route) send,
  }) async {
    var next = initial;
    while (!stale()) {
      route = next;
      try {
        await send(next);
        return;
      } catch (error) {
        if (stale()) return;
        if (phase == CastSessionPhase.connecting && error is! DlnaException) {
          fail(CastFailure.network);
          rethrow;
        }
        if (phase != CastSessionPhase.connecting &&
            phase != CastSessionPhase.recovering) {
          rethrow;
        }
        final alternate = fallback(
          DateTime.now(),
          allowTranscode: allowTranscode,
        );
        if (alternate == null) {
          fail(
            error is DlnaException && error.faultCode == null
                ? CastFailure.network
                : CastFailure.incompatible,
          );
          rethrow;
        }
        next = alternate;
      }
    }
  }
}
