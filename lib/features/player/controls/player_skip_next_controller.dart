import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/settings/settings.dart';
import '../../../data/media_server/media_models.dart';

/// Resolves the next episode to play after [currentItemId] in [episodes].
///
/// Regular episodes advance sequentially through regular seasons and skip
/// specials (`parentIndexNumber == 0`). When currently watching a special,
/// falls back to the immediately following entry in [episodes].
MediaItem? resolveNextUpEpisode(
  List<MediaItem> episodes,
  String? currentItemId,
) {
  if (episodes.isEmpty || currentItemId == null || currentItemId.isEmpty) {
    return null;
  }
  final index = episodes.indexWhere((e) => e.id == currentItemId);
  if (index < 0) return null;
  final current = episodes[index];
  final isCurrentSpecial = current.parentIndexNumber == 0;
  for (var i = index + 1; i < episodes.length; i++) {
    final candidate = episodes[i];
    if (!isCurrentSpecial && candidate.parentIndexNumber == 0) continue;
    return candidate;
  }
  return null;
}

class SkipUndoNotice {
  const SkipUndoNotice({
    required this.segment,
    required this.previousPosition,
  });

  final MediaSegment segment;
  final Duration previousPosition;
}

class PlayerSkipNextState {
  const PlayerSkipNextState({
    this.activeSkipSegment,
    this.undoNotice,
    this.nextUpEpisode,
    this.nextUpRemainingMs,
    this.nextUpTotalMs = PlayerSkipNextController.defaultCountdownMs,
  });

  final MediaSegment? activeSkipSegment;
  final SkipUndoNotice? undoNotice;
  final MediaItem? nextUpEpisode;
  final int? nextUpRemainingMs;
  final int nextUpTotalMs;

  bool get showNextUp => nextUpEpisode != null && nextUpRemainingMs != null;

  int get nextUpRemainingSeconds =>
      nextUpRemainingMs == null ? 0 : ((nextUpRemainingMs! + 999) ~/ 1000).clamp(0, 99);

  double get nextUpProgress =>
      nextUpRemainingMs == null || nextUpTotalMs <= 0
      ? 0.0
      : (1.0 - (nextUpRemainingMs! / nextUpTotalMs)).clamp(0.0, 1.0);

  bool get hasVisiblePrimaryAction => showNextUp || activeSkipSegment != null;
}

/// Manages intro/outro segment skipping, auto-skip undo toast, and Next Up
/// episode countdown across both native and web players.
class PlayerSkipNextController extends ChangeNotifier {
  PlayerSkipNextController({
    required this.onSeek,
    required this.onPlayNext,
    this.countdownDuration = const Duration(milliseconds: defaultCountdownMs),
    this.undoDuration = const Duration(milliseconds: 3800),
    this.endLeadThreshold = const Duration(seconds: 8),
  });

  static const int defaultCountdownMs = 5000;
  static const int _countdownTickMs = 100;

  final Future<void> Function(Duration target) onSeek;
  final Future<void> Function(MediaItem episode) onPlayNext;
  final Duration countdownDuration;
  final Duration undoDuration;
  final Duration endLeadThreshold;

  String? _itemId;
  bool _isEpisode = false;
  List<MediaSegment> _segments = const [];
  MediaItem? _nextEpisode;
  Duration _initialResumePosition = Duration.zero;
  Duration _lastPosition = Duration.zero;
  Duration _lastDuration = Duration.zero;
  bool _suppressAutoNextOnResume = false;
  bool _nextUpDismissed = false;
  bool _nextUpTriggered = false;
  bool _disposed = false;

  SkipSegmentBehavior _skipIntroBehavior = SkipSegmentBehavior.prompt;
  SkipSegmentBehavior _skipOutroBehavior = SkipSegmentBehavior.prompt;
  bool _autoPlayNext = true;

  /// Segments that must not auto-skip again for the current item (already
  /// auto-skipped once, undone, or user manually seeked back into them).
  final Set<MediaSegmentType> _suppressedAutoTypes = {};

  MediaSegment? _activeSkipSegment;
  SkipUndoNotice? _undoNotice;
  Timer? _undoTimer;
  Timer? _countdownTimer;
  int? _nextUpRemainingMs;

  PlayerSkipNextState get state => PlayerSkipNextState(
    activeSkipSegment: _activeSkipSegment,
    undoNotice: _undoNotice,
    nextUpEpisode: _nextEpisode,
    nextUpRemainingMs: _nextUpRemainingMs,
    nextUpTotalMs: countdownDuration.inMilliseconds,
  );

  bool get hasVisiblePrimaryAction => state.hasVisiblePrimaryAction;

  void updatePreferences({
    required SkipSegmentBehavior skipIntro,
    required SkipSegmentBehavior skipOutro,
    required bool autoPlayNext,
  }) {
    final changed =
        _skipIntroBehavior != skipIntro ||
        _skipOutroBehavior != skipOutro ||
        _autoPlayNext != autoPlayNext;
    if (!changed) return;
    _skipIntroBehavior = skipIntro;
    _skipOutroBehavior = skipOutro;
    _autoPlayNext = autoPlayNext;
    if (!_autoPlayNext) {
      _stopCountdown(notify: false);
    }
    _reevaluate(playing: false, completed: false);
  }

  /// Resets session state when opening a new media item or switching episodes.
  void resetForMedia({
    required String? itemId,
    required bool isEpisode,
    List<MediaSegment> segments = const [],
    MediaItem? nextEpisode,
    Duration initialResumePosition = Duration.zero,
    Duration? knownDuration,
  }) {
    _cancelTimers();
    _itemId = itemId;
    _isEpisode = isEpisode;
    _segments = List.unmodifiable(segments);
    _nextEpisode = nextEpisode;
    _initialResumePosition = initialResumePosition;
    _lastPosition = initialResumePosition;
    _lastDuration = knownDuration ?? Duration.zero;
    _suppressedAutoTypes.clear();
    _nextUpDismissed = false;
    _nextUpTriggered = false;
    _activeSkipSegment = null;
    _undoNotice = null;
    _nextUpRemainingMs = null;

    // If the user resumed an episode that was already near the very end
    // (e.g. >95% watched), don't immediately auto-jump to the next episode.
    _suppressAutoNextOnResume =
        knownDuration != null &&
        knownDuration > const Duration(seconds: 30) &&
        initialResumePosition >=
            knownDuration - const Duration(seconds: 15);

    // If starting directly inside a segment (e.g. resuming mid-OP), don't
    // surprise the user with an immediate auto-skip on frame 0.
    if (initialResumePosition > const Duration(seconds: 5)) {
      for (final seg in _segments) {
        if (seg.contains(initialResumePosition)) {
          _suppressedAutoTypes.add(seg.type);
        }
      }
    }
    if (!_disposed) notifyListeners();
  }

  /// Updates resolved segments asynchronously (e.g. after server segments,
  /// MKV chapters, or SQLite/gateway skip rules finish loading).
  void updateSegments(List<MediaSegment> segments) {
    if (listEquals(_segments, segments)) return;
    _segments = List.unmodifiable(segments);
    if (_initialResumePosition > const Duration(seconds: 5)) {
      for (final seg in _segments) {
        if (seg.contains(_initialResumePosition)) {
          _suppressedAutoTypes.add(seg.type);
        }
      }
    }
    _reevaluate(playing: false, completed: false);
  }

  void updateNextEpisode(MediaItem? episode) {
    if (_nextEpisode?.id == episode?.id) return;
    _nextEpisode = episode;
    if (episode == null) {
      _stopCountdown(notify: false);
    }
    if (!_disposed) notifyListeners();
  }

  /// Called when the user explicitly seeks via progress bar or keyboard.
  /// Seeking back into a segment suppresses auto-skip for that segment so
  /// users who want to rewatch the OP/ED aren't fought by the player.
  void onUserSeek(Duration target) {
    _lastPosition = target;
    _suppressAutoNextOnResume = false;
    var changed = false;
    for (final seg in _segments) {
      if (seg.contains(target)) {
        _suppressedAutoTypes.add(seg.type);
      }
    }
    // Seeking backwards out of the outro cancels any active countdown.
    if (_nextUpRemainingMs != null && !_isInEndZone(target, _lastDuration)) {
      _stopCountdown(notify: false);
      changed = true;
    }
    if (_undoNotice != null) {
      _clearUndo(notify: false);
      changed = true;
    }
    final nextActive = _computeActivePromptSegment(target, _lastDuration);
    if (nextActive != _activeSkipSegment) {
      _activeSkipSegment = nextActive;
      changed = true;
    }
    if (changed && !_disposed) notifyListeners();
  }

  /// Feeds playback progress updates into the state machine.
  void onProgress({
    required Duration position,
    required Duration duration,
    required bool playing,
    required bool completed,
  }) {
    if (_disposed || _itemId == null) return;
    _lastPosition = position;
    if (duration > Duration.zero) {
      _lastDuration = duration;
      if (_suppressAutoNextOnResume &&
          position < duration - const Duration(seconds: 20)) {
        _suppressAutoNextOnResume = false;
      }
    }
    if (!playing && !completed) {
      _countdownTimer?.cancel();
      _countdownTimer = null;
    }
    _reevaluate(playing: playing, completed: completed);
  }

  void _reevaluate({required bool playing, required bool completed}) {
    if (_disposed) return;
    final position = _lastPosition;
    final duration = _lastDuration;

    // 1. Check natural completion or outro / end-of-episode Next Up trigger.
    final next = _nextEpisode;
    final outroSegment = _segmentAt(position, const {
      MediaSegmentType.outro,
      MediaSegmentType.preview,
    });

    if (outroSegment != null &&
        _skipOutroBehavior == SkipSegmentBehavior.auto &&
        !_suppressedAutoTypes.contains(outroSegment.type) &&
        playing) {
      _suppressedAutoTypes.add(outroSegment.type);
      if (next != null && _autoPlayNext && !_nextUpDismissed && !_nextUpTriggered) {
        unawaited(playNextNow());
        return;
      }
      if (next == null || !_autoPlayNext) {
        final target = _clampedSkipTarget(outroSegment, duration);
        if (target != null) {
          _performAutoSkip(outroSegment, from: position, to: target);
          return;
        }
      }
    }

    final shouldShowNextUp =
        next != null &&
        _autoPlayNext &&
        !_nextUpDismissed &&
        !_nextUpTriggered &&
        !_suppressAutoNextOnResume &&
        (completed ||
            (outroSegment != null && playing) ||
            (outroSegment == null &&
                _isEpisode &&
                duration > const Duration(seconds: 45) &&
                position >= duration - endLeadThreshold &&
                playing));

    if (shouldShowNextUp) {
      _activeSkipSegment = null;
      _startCountdown();
      return;
    } else if (_nextUpRemainingMs != null &&
        !completed &&
        !_isInEndZone(position, duration)) {
      _stopCountdown(notify: false);
    }

    // 2. Check auto-skip for intro / recap segments.
    final introSegment = _segmentAt(position, const {
      MediaSegmentType.intro,
      MediaSegmentType.recap,
    });
    if (introSegment != null &&
        _skipIntroBehavior == SkipSegmentBehavior.auto &&
        !_suppressedAutoTypes.contains(introSegment.type) &&
        playing) {
      final target = _clampedSkipTarget(introSegment, duration);
      if (target != null) {
        _suppressedAutoTypes.add(introSegment.type);
        _performAutoSkip(introSegment, from: position, to: target);
        return;
      }
    }

    // 3. Otherwise evaluate whether a manual skip button should be visible.
    final prompt = _nextUpRemainingMs != null
        ? null
        : _computeActivePromptSegment(position, duration);
    if (prompt != _activeSkipSegment) {
      _activeSkipSegment = prompt;
      notifyListeners();
    }
  }

  MediaSegment? _segmentAt(Duration position, Set<MediaSegmentType> types) {
    for (final seg in _segments) {
      if (types.contains(seg.type) && seg.contains(position)) {
        return seg;
      }
    }
    return null;
  }

  bool _isInEndZone(Duration position, Duration duration) {
    if (_segmentAt(position, const {
          MediaSegmentType.outro,
          MediaSegmentType.preview,
        }) !=
        null) {
      return true;
    }
    return duration > const Duration(seconds: 45) &&
        position >= duration - endLeadThreshold;
  }

  MediaSegment? _computeActivePromptSegment(
    Duration position,
    Duration duration,
  ) {
    if (!_isEpisode &&
        !_segments.any((s) => s.source == MediaSegmentSource.server)) {
      return null;
    }
    for (final seg in _segments) {
      if (!seg.contains(position)) continue;
      final behavior = _behaviorFor(seg.type);
      if (behavior == SkipSegmentBehavior.off) continue;
      // If outro has autoPlayNext + nextEpisode and wasn't dismissed, Next Up
      // card handles it instead of a redundant skip-outro button.
      if ((seg.type == MediaSegmentType.outro ||
              seg.type == MediaSegmentType.preview) &&
          _nextEpisode != null &&
          _autoPlayNext &&
          !_nextUpDismissed) {
        continue;
      }
      if (behavior == SkipSegmentBehavior.prompt ||
          _suppressedAutoTypes.contains(seg.type)) {
        return seg;
      }
    }
    return null;
  }

  SkipSegmentBehavior _behaviorFor(MediaSegmentType type) => switch (type) {
    MediaSegmentType.intro || MediaSegmentType.recap => _skipIntroBehavior,
    MediaSegmentType.outro || MediaSegmentType.preview => _skipOutroBehavior,
  };

  Duration? _clampedSkipTarget(MediaSegment segment, Duration duration) {
    if (duration <= Duration.zero) return segment.end;
    final maxTarget = duration > const Duration(seconds: 2)
        ? duration - const Duration(seconds: 1)
        : duration;
    final target = segment.end > maxTarget ? maxTarget : segment.end;
    return target > segment.start ? target : null;
  }

  void _performAutoSkip(
    MediaSegment segment, {
    required Duration from,
    required Duration to,
  }) {
    _activeSkipSegment = null;
    _undoTimer?.cancel();
    _undoNotice = SkipUndoNotice(segment: segment, previousPosition: from);
    _undoTimer = Timer(undoDuration, () => _clearUndo(notify: true));
    notifyListeners();
    unawaited(onSeek(to));
  }

  Future<void> skipActiveSegment() async {
    final seg = _activeSkipSegment;
    if (seg == null || _disposed) return;
    _suppressedAutoTypes.add(seg.type);
    _activeSkipSegment = null;
    notifyListeners();
    if ((seg.type == MediaSegmentType.outro ||
            seg.type == MediaSegmentType.preview) &&
        _nextEpisode != null &&
        _autoPlayNext) {
      await playNextNow();
      return;
    }
    final target = _clampedSkipTarget(seg, _lastDuration);
    if (target != null) {
      await onSeek(target);
    }
  }

  Future<void> undoAutoSkip() async {
    final notice = _undoNotice;
    if (notice == null || _disposed) return;
    _suppressedAutoTypes.add(notice.segment.type);
    _clearUndo(notify: true);
    await onSeek(notice.previousPosition);
  }

  Future<void> playNextNow() async {
    final next = _nextEpisode;
    if (next == null || _nextUpTriggered || _disposed) return;
    _nextUpTriggered = true;
    _stopCountdown(notify: false);
    _activeSkipSegment = null;
    _clearUndo(notify: false);
    notifyListeners();
    await onPlayNext(next);
  }

  void cancelNextUp() {
    if (_disposed) return;
    _nextUpDismissed = true;
    _stopCountdown(notify: false);
    _activeSkipSegment = _computeActivePromptSegment(
      _lastPosition,
      _lastDuration,
    );
    notifyListeners();
  }

  void handlePrimaryShortcut() {
    if (state.showNextUp) {
      unawaited(playNextNow());
    } else if (_activeSkipSegment != null) {
      unawaited(skipActiveSegment());
    }
  }

  void _startCountdown() {
    if (_countdownTimer != null) return;
    _nextUpRemainingMs ??= countdownDuration.inMilliseconds;
    notifyListeners();
    _countdownTimer = Timer.periodic(
      const Duration(milliseconds: _countdownTickMs),
      (timer) {
        if (_disposed) {
          timer.cancel();
          return;
        }
        final remaining = (_nextUpRemainingMs ?? 0) - _countdownTickMs;
        if (remaining <= 0) {
          timer.cancel();
          _countdownTimer = null;
          _nextUpRemainingMs = 0;
          unawaited(playNextNow());
        } else {
          _nextUpRemainingMs = remaining;
          notifyListeners();
        }
      },
    );
  }

  void _stopCountdown({required bool notify}) {
    final had = _countdownTimer != null || _nextUpRemainingMs != null;
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _nextUpRemainingMs = null;
    if (had && notify && !_disposed) notifyListeners();
  }

  void _clearUndo({required bool notify}) {
    final had = _undoNotice != null || _undoTimer != null;
    _undoTimer?.cancel();
    _undoTimer = null;
    _undoNotice = null;
    if (had && notify && !_disposed) notifyListeners();
  }

  void _cancelTimers() {
    _undoTimer?.cancel();
    _undoTimer = null;
    _countdownTimer?.cancel();
    _countdownTimer = null;
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelTimers();
    super.dispose();
  }
}
