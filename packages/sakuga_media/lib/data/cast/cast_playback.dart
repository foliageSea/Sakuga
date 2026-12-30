import '../dlna/dlna_models.dart';
import '../media_server/media_models.dart';

enum CastPollAction { none, saveProgress, stopped, completed }

/// Keep the existing completion thresholds separate from the threshold for
/// marking a native library item watched during playback.
enum CastPlaybackPolicy {
  native(saveInterval: Duration(seconds: 15), stoppedPolls: 2, maxErrors: 4),
  gateway(
    saveInterval: Duration(seconds: 10),
    stoppedPolls: 1,
    startupGrace: Duration(seconds: 5),
  );

  const CastPlaybackPolicy({
    required this.saveInterval,
    required this.stoppedPolls,
    this.maxErrors,
    this.startupGrace,
  });
  final Duration saveInterval;
  final int stoppedPolls;
  final int? maxErrors;
  final Duration? startupGrace;

  /// Receiver timestamps are relative to the current HLS stream, while saved
  /// positions and episode boundaries are always in the original timeline.
  ({Duration position, Duration duration}) timeline({
    required DlnaPositionInfo info,
    required DlnaTransportState state,
    required Duration position,
    required Duration duration,
    required Duration? transcodeOffset,
  }) {
    final remote = info.position + (transcodeOffset ?? Duration.zero);
    final reported = this == gateway ? remote : info.position;
    final useRemote =
        reported > Duration.zero || state == DlnaTransportState.playing;
    final useDuration =
        info.duration > Duration.zero &&
        (transcodeOffset == null ||
            (this == native && duration <= Duration.zero));
    return (
      position: useRemote ? remote : position,
      duration: useDuration ? info.duration : duration,
    );
  }

  bool isComplete(Duration position, Duration duration) => switch (this) {
    native =>
      duration > const Duration(seconds: 30) &&
          position.inMilliseconds >= duration.inMilliseconds * 0.94,
    gateway =>
      duration > Duration.zero &&
          position >= duration - const Duration(seconds: 15),
  };

  bool isWatched(Duration position, Duration duration) =>
      this == native &&
      duration > const Duration(seconds: 30) &&
      position.inMilliseconds >= duration.inMilliseconds * 0.9;
}

/// One monitor per playback. Callers own timers, transport and persistence.
class CastPlaybackMonitor {
  CastPlaybackMonitor(this.policy, DateTime startedAt)
    : _startedAt = startedAt,
      _lastSave = startedAt;

  final CastPlaybackPolicy policy;
  final DateTime _startedAt;
  DateTime _lastSave;
  bool _played = false;
  int _stops = 0;
  int _errors = 0;

  void resetPollCounts() {
    _stops = 0;
    _errors = 0;
  }

  bool recordFailure() {
    final limit = policy.maxErrors;
    return limit != null && ++_errors >= limit;
  }

  CastPollAction observe({
    required DateTime now,
    required DlnaTransportState state,
    required Duration position,
    required Duration duration,
    bool seeking = false,
  }) {
    _errors = 0;
    if (state == DlnaTransportState.playing) _played = true;
    final grace = policy.startupGrace;
    final stopped =
        state == DlnaTransportState.stopped ||
        state == DlnaTransportState.noMedia;
    if (!stopped) {
      _stops = 0;
    } else if (_played &&
        !seeking &&
        (grace == null || now.difference(_startedAt) > grace)) {
      if (policy.isComplete(position, duration)) {
        return CastPollAction.completed;
      }
      if (++_stops >= policy.stoppedPolls) return CastPollAction.stopped;
    }

    if ((policy == CastPlaybackPolicy.native || _played) &&
        now.difference(_lastSave) >= policy.saveInterval) {
      _lastSave = now;
      return CastPollAction.saveProgress;
    }
    return CastPollAction.none;
  }
}

extension CastEpisodes on List<MediaItem> {
  MediaItem? adjacentEpisode(String itemId, {bool previous = false}) {
    final index = indexWhere((item) => item.id == itemId);
    if (index < 0) return null;
    final target = previous ? index - 1 : index + 1;
    return target >= 0 && target < length ? this[target] : null;
  }
}
