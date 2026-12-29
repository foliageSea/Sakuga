import 'media_models.dart';

enum MediaSegmentType { intro, outro, recap, preview }

enum MediaSegmentSource { server, chapter, manual }

class MediaSegment {
  const MediaSegment({
    required this.type,
    required this.start,
    required this.end,
    this.source = MediaSegmentSource.server,
  });

  final MediaSegmentType type;
  final Duration start;
  final Duration end;
  final MediaSegmentSource source;

  Duration get duration => end - start;

  bool get isValid =>
      start >= Duration.zero && end > start && duration >= const Duration(seconds: 3);

  bool contains(Duration position) => position >= start && position < end;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is MediaSegment &&
          type == other.type &&
          start == other.start &&
          end == other.end &&
          source == other.source;

  @override
  int get hashCode => Object.hash(type, start, end, source);
}

/// Per-series manual skip durations (L3 fallback for sources without server
/// segments or chapter markers).
///
/// [introSeconds] skips `[0, introSeconds]`.
/// [outroSeconds] marks the last [outroSeconds] of the episode as outro
/// (`[totalDuration - outroSeconds, totalDuration]`).
class SeriesSkipRule {
  const SeriesSkipRule({
    required this.serverId,
    required this.seriesId,
    this.introSeconds,
    this.outroSeconds,
    required this.updatedAtMs,
  });

  static const int maxSeconds = 600;

  final String serverId;
  final String seriesId;
  final int? introSeconds;
  final int? outroSeconds;
  final int updatedAtMs;

  bool get hasIntro => introSeconds != null && introSeconds! > 0;
  bool get hasOutro => outroSeconds != null && outroSeconds! > 0;
  bool get isEmpty => !hasIntro && !hasOutro;

  SeriesSkipRule copyWith({
    int? introSeconds,
    bool clearIntro = false,
    int? outroSeconds,
    bool clearOutro = false,
    int? updatedAtMs,
  }) => SeriesSkipRule(
    serverId: serverId,
    seriesId: seriesId,
    introSeconds: clearIntro ? null : (introSeconds ?? this.introSeconds),
    outroSeconds: clearOutro ? null : (outroSeconds ?? this.outroSeconds),
    updatedAtMs: updatedAtMs ?? this.updatedAtMs,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is SeriesSkipRule &&
          serverId == other.serverId &&
          seriesId == other.seriesId &&
          introSeconds == other.introSeconds &&
          outroSeconds == other.outroSeconds &&
          updatedAtMs == other.updatedAtMs;

  @override
  int get hashCode => Object.hash(
    serverId,
    seriesId,
    introSeconds,
    outroSeconds,
    updatedAtMs,
  );
}

/// Optional interface implemented by media server clients that can query
/// server-provided intro/outro segments (e.g. Jellyfin 10.10+ `/MediaSegments`
/// or the self-hosted gateway proxy).
abstract interface class MediaSegmentsClient {
  Future<List<MediaSegment>> mediaSegments(String userId, String itemId);
}

const _minInferredSegment = Duration(seconds: 10);
const _maxInferredSegment = Duration(minutes: 6);
const _maxInferredIntroStart = Duration(minutes: 15);

final _introChapterPattern = RegExp(
  r'^(?:op|op\s*\d+|opening(?:\s+(?:theme|credits|sequence|song))?|intro(?:duction)?(?:\s+title)?|title\s+sequence|main\s+title|片头(?:曲)?|op曲|オープニング)$',
  caseSensitive: false,
);

final _outroChapterPattern = RegExp(
  r'^(?:ed|ed\s*\d+|ending(?:\s+(?:theme|credits|sequence|song))?|outro|credits|end\s+credits|closing(?:\s+(?:theme|credits))?|片尾(?:曲)?|ed曲|エンディング)$',
  caseSensitive: false,
);

final _previewChapterPattern = RegExp(
  r'^(?:preview|next\s+episode(?:\s+preview)?|epilogue\s+preview|预告|下集预告|次回予告)$',
  caseSensitive: false,
);

final _recapChapterPattern = RegExp(
  r'^(?:recap|previously(?:\s+on)?|前情提要|上集回顾|前回)$',
  caseSensitive: false,
);

String _normalizeChapterLabel(String raw) {
  var text = raw.trim();
  // Strip common numbering prefixes like "01. ", "1 - ", "[OP]", "【片头】".
  text = text.replaceFirst(RegExp(r'^[\[\(【（]+'), '');
  text = text.replaceFirst(RegExp(r'[\]\)】）]+$'), '');
  text = text.replaceFirst(RegExp(r'^\d{1,2}\s*[\.\-:_、]\s*'), '');
  return text.trim();
}

/// Extracts L1 Emby `MarkerType` segments and L2 chapter-name heuristic
/// segments from [chapters].
List<MediaSegment> inferSegmentsFromChapters(
  List<MediaChapter> chapters, {
  Duration? totalDuration,
}) {
  if (chapters.isEmpty) return const [];
  final sorted = List<MediaChapter>.of(chapters)
    ..sort((a, b) => a.startPosition.compareTo(b.startPosition));

  final results = <MediaSegment>[];

  // L1: Emby Chapter MarkerType (IntroStart / IntroEnd / CreditsStart).
  Duration? embyIntroStart;
  for (var i = 0; i < sorted.length; i++) {
    final chapter = sorted[i];
    final marker = chapter.markerType?.trim().toLowerCase();
    if (marker == null || marker.isEmpty) continue;
    if (marker == 'introstart') {
      embyIntroStart = chapter.startPosition;
    } else if (marker == 'introend' && embyIntroStart != null) {
      final seg = MediaSegment(
        type: MediaSegmentType.intro,
        start: embyIntroStart,
        end: chapter.startPosition,
        source: MediaSegmentSource.server,
      );
      if (seg.isValid) results.add(seg);
      embyIntroStart = null;
    } else if (marker == 'creditsstart') {
      final nextStart = i + 1 < sorted.length
          ? sorted[i + 1].startPosition
          : totalDuration;
      if (nextStart != null && nextStart > chapter.startPosition) {
        final seg = MediaSegment(
          type: MediaSegmentType.outro,
          start: chapter.startPosition,
          end: nextStart,
          source: MediaSegmentSource.server,
        );
        if (seg.isValid) results.add(seg);
      }
    }
  }
  if (embyIntroStart != null) {
    final idx = sorted.indexWhere(
      (c) => c.startPosition == embyIntroStart &&
          c.markerType?.trim().toLowerCase() == 'introstart',
    );
    final fallbackEnd = idx >= 0 && idx + 1 < sorted.length
        ? sorted[idx + 1].startPosition
        : null;
    if (fallbackEnd != null && fallbackEnd > embyIntroStart) {
      final seg = MediaSegment(
        type: MediaSegmentType.intro,
        start: embyIntroStart,
        end: fallbackEnd,
        source: MediaSegmentSource.server,
      );
      if (seg.isValid) results.add(seg);
    }
  }

  final hasServerIntro = results.any((s) => s.type == MediaSegmentType.intro);
  final hasServerOutro = results.any((s) => s.type == MediaSegmentType.outro);

  // L2: Heuristic matching on chapter titles (MKV / BDRip / Jellyfin / Emby).
  for (var i = 0; i < sorted.length; i++) {
    final chapter = sorted[i];
    final label = _normalizeChapterLabel(chapter.name);
    if (label.isEmpty) continue;
    final start = chapter.startPosition;
    final end = i + 1 < sorted.length
        ? sorted[i + 1].startPosition
        : totalDuration;
    if (end == null || end <= start) continue;
    final span = end - start;
    if (span < _minInferredSegment || span > _maxInferredSegment) continue;

    MediaSegmentType? matchedType;
    if (!hasServerIntro &&
        _introChapterPattern.hasMatch(label) &&
        start <= _maxInferredIntroStart &&
        (totalDuration == null ||
            totalDuration <= Duration.zero ||
            start < Duration(milliseconds: (totalDuration.inMilliseconds * 0.5).round()))) {
      matchedType = MediaSegmentType.intro;
    } else if (!hasServerOutro &&
        _outroChapterPattern.hasMatch(label) &&
        (totalDuration == null ||
            totalDuration <= Duration.zero ||
            start >= Duration(milliseconds: (totalDuration.inMilliseconds * 0.5).round()))) {
      matchedType = MediaSegmentType.outro;
    } else if (_previewChapterPattern.hasMatch(label) &&
        (totalDuration == null ||
            totalDuration <= Duration.zero ||
            start >= Duration(milliseconds: (totalDuration.inMilliseconds * 0.5).round()))) {
      matchedType = MediaSegmentType.preview;
    } else if (_recapChapterPattern.hasMatch(label) &&
        start <= const Duration(minutes: 5)) {
      matchedType = MediaSegmentType.recap;
    }

    if (matchedType != null && !results.any((s) => s.type == matchedType)) {
      final seg = MediaSegment(
        type: matchedType,
        start: start,
        end: end,
        source: MediaSegmentSource.chapter,
      );
      if (seg.isValid) results.add(seg);
    }
  }

  results.sort((a, b) => a.start.compareTo(b.start));
  return results;
}

/// Resolves the final skip segments by merging L1 server segments, L2 chapter
/// segments, and L3 per-series manual skip rules with strict priority:
/// `server > chapter > manual` independently per segment type.
List<MediaSegment> resolveMediaSegments({
  List<MediaSegment> serverSegments = const [],
  List<MediaChapter> chapters = const [],
  SeriesSkipRule? manualRule,
  Duration? totalDuration,
}) {
  final validServer = [
    for (final s in serverSegments)
      if (s.isValid) s,
  ];
  final chapterSegments = inferSegmentsFromChapters(
    chapters,
    totalDuration: totalDuration,
  );

  // Separate L1 chapter markers (Emby MarkerType) from L2 heuristic chapters.
  final l1 = <MediaSegment>[
    ...validServer,
    for (final s in chapterSegments)
      if (s.source == MediaSegmentSource.server &&
          !validServer.any((v) => v.type == s.type))
        s,
  ];
  final l2 = <MediaSegment>[
    for (final s in chapterSegments)
      if (s.source == MediaSegmentSource.chapter) s,
  ];

  final merged = <MediaSegment>[...l1];
  for (final s in l2) {
    if (!merged.any((existing) => existing.type == s.type)) {
      merged.add(s);
    }
  }

  // L3: Per-series manual skip rule fills any missing intro/outro.
  if (manualRule != null && !manualRule.isEmpty) {
    if (manualRule.hasIntro &&
        !merged.any((s) => s.type == MediaSegmentType.intro)) {
      final introEnd = Duration(seconds: manualRule.introSeconds!);
      if (totalDuration == null ||
          totalDuration <= Duration.zero ||
          introEnd < totalDuration - const Duration(seconds: 5)) {
        final seg = MediaSegment(
          type: MediaSegmentType.intro,
          start: Duration.zero,
          end: introEnd,
          source: MediaSegmentSource.manual,
        );
        if (seg.isValid) merged.add(seg);
      }
    }
    if (manualRule.hasOutro &&
        totalDuration != null &&
        totalDuration > Duration.zero &&
        !merged.any((s) => s.type == MediaSegmentType.outro)) {
      final outroDuration = Duration(seconds: manualRule.outroSeconds!);
      final outroStart = totalDuration - outroDuration;
      if (outroStart > const Duration(seconds: 10)) {
        final seg = MediaSegment(
          type: MediaSegmentType.outro,
          start: outroStart,
          end: totalDuration,
          source: MediaSegmentSource.manual,
        );
        if (seg.isValid) merged.add(seg);
      }
    }
  }

  merged.sort((a, b) => a.start.compareTo(b.start));
  return merged;
}
