import 'package:media_kit/media_kit.dart';
import 'package:sakuga_media/data/media_server/subtitle_language.dart';

export 'package:sakuga_media/data/media_server/subtitle_language.dart';

/// Returns the preferred Chinese subtitle, or null when none is identifiable.
///
/// Simplified (including bilingual) > unspecified Chinese > traditional.
/// Within each language tier ASS/SSA wins; otherwise input order is preserved.
/// Explicit language scripts/regions take precedence over title hints. Titles
/// may refine generic Chinese or identify mislabeled bilingual subtitles, but a
/// generic Chinese title never overrides an explicitly non-Chinese language.
SubtitleTrack? preferredChineseSubtitle(Iterable<SubtitleTrack> tracks) {
  SubtitleTrack? preferred;
  var bestRank = -1;
  for (final track in tracks) {
    if (track.id == 'auto' || track.id == 'no') continue;
    final tier = chineseSubtitleTier(
      language: track.language,
      title: track.title,
    );
    if (tier == null) continue;
    final codec = track.codec?.trim().toLowerCase();
    final rank = tier * 2 + (codec == 'ass' || codec == 'ssa' ? 1 : 0);
    if (rank > bestRank) {
      preferred = track;
      bestRank = rank;
    }
  }
  return preferred;
}
