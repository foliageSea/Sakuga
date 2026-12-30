import '../media_server/media_models.dart';

export 'cast_session.dart';

enum CastPlaybackPolicy {
  native(Duration(seconds: 15)),
  gateway(Duration(seconds: 10));

  const CastPlaybackPolicy(this.saveInterval);
  final Duration saveInterval;

  bool isWatched(Duration position, Duration duration) =>
      this == native &&
      duration > const Duration(seconds: 30) &&
      position.inMilliseconds >= duration.inMilliseconds * 0.9;
}

extension CastEpisodes on List<MediaItem> {
  MediaItem? adjacentEpisode(String itemId, {bool previous = false}) {
    final index = indexWhere((item) => item.id == itemId);
    if (index < 0) return null;
    final target = previous ? index - 1 : index + 1;
    return target >= 0 && target < length ? this[target] : null;
  }
}
