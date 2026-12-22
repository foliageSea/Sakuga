import '../media_server/media_models.dart';
import 'pinyin_matcher.dart';

typedef _IndexedItem = ({MediaItem item, PinyinSearchKey key});

typedef _CachedIndex = ({
  DateTime loadedAt,
  List<_IndexedItem> entries,
});

/// Lightweight per-user in-memory title index for fast Pinyin search on
/// server-side-search backends (Jellyfin, Emby, UGREEN, fnOS).
///
/// Built lazily on the first Pinyin query, coalescing concurrent builds and
/// expiring after [ttl].
class PinyinTitleIndex {
  PinyinTitleIndex({
    this.ttl = const Duration(minutes: 10),
    this.maxItems = 5000,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final Duration ttl;
  final int maxItems;
  final DateTime Function() _clock;

  final _cache = <String, _CachedIndex>{};
  final _inFlight = <String, Future<List<_IndexedItem>>>{};

  void invalidate([String? userId]) {
    if (userId == null) {
      _cache.clear();
    } else {
      _cache.remove(userId);
    }
  }

  Future<List<MediaItem>> search(
    String userId,
    String term, {
    required int limit,
    required Future<List<MediaItem>> Function() loader,
  }) async {
    if (limit <= 0 || term.trim().isEmpty) return const [];
    final entries = await _loadEntries(userId, loader);
    if (entries.isEmpty) return const [];

    final scored = <({MediaItem item, int score})>[];
    for (final entry in entries) {
      final s = PinyinMatcher.score(entry.key, term);
      if (s > 0) {
        scored.add((item: entry.item, score: s));
      }
    }
    if (scored.isEmpty) return const [];

    scored.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      if (byScore != 0) return byScore;
      return a.item.name.compareTo(b.item.name);
    });
    return scored.take(limit).map((e) => e.item).toList();
  }

  Future<List<_IndexedItem>> _loadEntries(
    String userId,
    Future<List<MediaItem>> Function() loader,
  ) {
    final now = _clock();
    final cached = _cache[userId];
    if (cached != null && now.difference(cached.loadedAt) < ttl) {
      return Future.value(cached.entries);
    }
    final existing = _inFlight[userId];
    if (existing != null) return existing;

    final future = () async {
      final rawItems = await loader();
      final seen = <String>{};
      final built = <_IndexedItem>[];
      for (final item in rawItems) {
        if (built.length >= maxItems) break;
        if (item.id.isEmpty || !seen.add(item.id)) continue;
        final key = PinyinSearchKey.fromText(item.name);
        built.add((item: item, key: key));
      }
      _cache[userId] = (loadedAt: _clock(), entries: built);
      return built;
    }().whenComplete(() {
      _inFlight.remove(userId);
    });

    _inFlight[userId] = future;
    return future;
  }
}

/// Merges [primary] (e.g. server-side search results) and [secondary] (e.g.
/// local Pinyin index hits) without duplicates, preserving order and capping at
/// [limit].
List<MediaItem> mergeSearchResults({
  required List<MediaItem> primary,
  required List<MediaItem> secondary,
  required int limit,
}) {
  if (limit <= 0) return const [];
  final seen = <String>{};
  final merged = <MediaItem>[];
  for (final item in primary) {
    if (merged.length >= limit) break;
    if (seen.add(item.id)) merged.add(item);
  }
  for (final item in secondary) {
    if (merged.length >= limit) break;
    if (seen.add(item.id)) merged.add(item);
  }
  return merged;
}
