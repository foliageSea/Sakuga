import 'filename_parser.dart';
import 'metadata_models.dart';

/// Abstraction over an online metadata provider (Bangumi, TMDB, etc.).
abstract interface class MetadataProvider {
  MetadataProviderKind get kind;

  Future<List<MetadataSearchCandidate>> search(
    String query, {
    required MetadataMediaKind kind,
    int? year,
    String language = 'zh-CN',
    int limit = 8,
  });

  Future<ScrapedEntity?> fetchEntity(
    String externalId, {
    required MetadataMediaKind kind,
    String language = 'zh-CN',
  });

  Future<List<ScrapedEpisode>> fetchEpisodes(
    String externalId, {
    required MetadataMediaKind kind,
    int? seasonNumber,
    String language = 'zh-CN',
  });
}

/// Computes a `[0.0, 1.0]` confidence score for [candidate] against [parsed].
double scoreMetadataCandidate({
  required ParsedMediaName parsed,
  required MetadataSearchCandidate candidate,
  required MetadataMediaKind targetKind,
}) {
  final queryNorm = normalizeMatchText(parsed.cleanTitle);
  if (queryNorm.isEmpty) return 0.0;

  final titleSim = _bestTitleSimilarity(
    queryNorm,
    [
      candidate.title,
      if (candidate.originalTitle != null) candidate.originalTitle!,
    ],
  );
  if (titleSim <= 0.05) return 0.0;

  var score = titleSim * 0.85;

  // Media kind bonus/penalty.
  if (candidate.mediaKind == targetKind) {
    score += 0.07;
  } else {
    score -= 0.08;
  }

  // Year alignment bonus/penalty when both sides have a year.
  final queryYear = parsed.year;
  final candYear = candidate.year;
  if (queryYear != null && candYear != null) {
    final diff = (queryYear - candYear).abs();
    if (diff == 0) {
      score += 0.12;
    } else if (diff == 1) {
      score += 0.05;
    } else if (diff >= 3) {
      score -= 0.15;
    }
  } else if (candYear != null) {
    // Slight preference for entries that actually have release metadata.
    score += 0.02;
  }

  return score.clamp(0.0, 1.0);
}

String normalizeMatchText(String input) {
  final lower = input.toLowerCase().trim();
  // Strip punctuation and spaces while keeping letters, digits, CJK, and kana.
  return lower.replaceAll(
    RegExp(r'[\s\p{P}\p{S}]+', unicode: true),
    '',
  );
}

double _bestTitleSimilarity(String queryNorm, List<String> candidates) {
  var best = 0.0;
  for (final raw in candidates) {
    final candNorm = normalizeMatchText(raw);
    if (candNorm.isEmpty) continue;
    final sim = _pairSimilarity(queryNorm, candNorm);
    if (sim > best) best = sim;
  }
  return best;
}

double _pairSimilarity(String a, String b) {
  if (a == b) return 1.0;
  if (a.isEmpty || b.isEmpty) return 0.0;

  // Strong containment score for localized titles with subtitles, e.g.
  // "葬送的芙莉莲" vs "葬送的芙莉莲 第二季".
  if (a.contains(b) || b.contains(a)) {
    final shorter = a.length < b.length ? a.length : b.length;
    final longer = a.length > b.length ? a.length : b.length;
    if (shorter >= 2) {
      return 0.72 + 0.25 * (shorter / longer);
    }
  }

  // Character bigram Dice coefficient works cleanly across CJK and Latin.
  if (a.length < 2 || b.length < 2) {
    return a == b ? 1.0 : 0.0;
  }
  final aGrams = _bigrams(a);
  final bGrams = _bigrams(b);
  var overlap = 0;
  for (final entry in aGrams.entries) {
    final other = bGrams[entry.key];
    if (other != null) {
      overlap += entry.value < other ? entry.value : other;
    }
  }
  final total = (a.length - 1) + (b.length - 1);
  return total == 0 ? 0.0 : (2.0 * overlap) / total;
}

Map<String, int> _bigrams(String s) {
  final counts = <String, int>{};
  for (var i = 0; i < s.length - 1; i++) {
    final gram = s.substring(i, i + 2);
    counts[gram] = (counts[gram] ?? 0) + 1;
  }
  return counts;
}
