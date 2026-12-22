import 'package:pinyin/pinyin.dart';

typedef _PinyinVariant = ({
  String full,
  String initials,
  Set<int> boundaries,
});

/// Precomputed searchable representation of a media title supporting raw text,
/// full Pinyin, Pinyin initials, and common polyphonic readings.
class PinyinSearchKey {
  PinyinSearchKey._({
    required this.normalized,
    required this.variants,
  });

  final String normalized;
  final List<_PinyinVariant> variants;

  static const _maxVariants = 8;

  factory PinyinSearchKey.fromText(String text) {
    final normalized = text.trim().toLowerCase();
    if (normalized.isEmpty) {
      return PinyinSearchKey._(normalized: '', variants: const []);
    }

    // Build a sequence of syllable-choice groups. Each group is a list of
    // alternative lowercase ASCII strings for that character/token.
    final groups = <List<String>>[];
    final asciiBuf = StringBuffer();

    void flushAscii() {
      if (asciiBuf.isEmpty) return;
      groups.add([asciiBuf.toString()]);
      asciiBuf.clear();
    }

    for (final rune in normalized.runes) {
      final ch = String.fromCharCode(rune);
      if (_isAsciiAlnum(rune)) {
        asciiBuf.write(ch);
        continue;
      }
      flushAscii();
      if (_isCjk(rune)) {
        final simplified = ChineseHelper.convertCharToSimplifiedChinese(ch);
        final rawReadings = PinyinHelper.convertToPinyinArray(
          simplified,
          PinyinFormat.WITHOUT_TONE,
        );
        final readings = <String>[];
        for (final r in rawReadings) {
          final clean = r.trim().toLowerCase().replaceAll('ü', 'v');
          if (clean.isNotEmpty && !readings.contains(clean)) {
            readings.add(clean);
          }
          // Also allow 'u' for 'ü' (e.g. 'lv' / 'lu' for 绿/旅).
          if (r.contains('ü')) {
            final uForm = r.trim().toLowerCase().replaceAll('ü', 'u');
            if (uForm.isNotEmpty && !readings.contains(uForm)) {
              readings.add(uForm);
            }
          }
        }
        if (readings.isNotEmpty) {
          groups.add(readings);
        }
      }
    }
    flushAscii();

    if (groups.isEmpty) {
      return PinyinSearchKey._(normalized: normalized, variants: const []);
    }

    // Expand polyphone combinations up to _maxVariants.
    var combos = <List<String>>[const []];
    for (final choices in groups) {
      if (choices.length == 1 || combos.length >= _maxVariants) {
        final first = choices.first;
        combos = [
          for (final combo in combos) [...combo, first],
        ];
      } else {
        final next = <List<String>>[];
        for (final combo in combos) {
          for (final choice in choices) {
            if (next.length >= _maxVariants) break;
            next.add([...combo, choice]);
          }
          if (next.length >= _maxVariants) break;
        }
        combos = next;
      }
    }

    final seen = <String>{};
    final variants = <_PinyinVariant>[];
    for (final combo in combos) {
      final fullBuf = StringBuffer();
      final initBuf = StringBuffer();
      final boundaries = <int>{};
      for (final token in combo) {
        if (token.isEmpty) continue;
        boundaries.add(fullBuf.length);
        fullBuf.write(token);
        initBuf.write(token[0]);
      }
      final full = fullBuf.toString();
      final initials = initBuf.toString();
      if (full.isNotEmpty && seen.add('$full|$initials')) {
        variants.add((full: full, initials: initials, boundaries: boundaries));
      }
    }

    return PinyinSearchKey._(normalized: normalized, variants: variants);
  }

  static bool _isAsciiAlnum(int rune) =>
      (rune >= 0x30 && rune <= 0x39) || // 0-9
      (rune >= 0x61 && rune <= 0x7A); // a-z (input already lowercased)

  static bool _isCjk(int rune) =>
      (rune >= 0x4E00 && rune <= 0x9FFF) ||
      (rune >= 0x3400 && rune <= 0x4DBF) ||
      (rune >= 0xF900 && rune <= 0xFAFF);
}

/// Fast Pinyin + raw text matcher with relevance scoring.
class PinyinMatcher {
  static final _asciiLetter = RegExp(r'[a-zA-Z]');
  static final _cjkChar = RegExp(r'[\u4E00-\u9FFF\u3400-\u4DBF\uF900-\uFAFF]');
  static final _whitespace = RegExp(r'\s+');
  static final _nonAlnum = RegExp(r'[^a-z0-9]');

  /// Returns true when [term] looks like a Pinyin / Latin-letter query (contains
  /// ASCII letters and no CJK characters).
  static bool isPinyinQuery(String term) {
    final trimmed = term.trim();
    if (trimmed.isEmpty) return false;
    return _asciiLetter.hasMatch(trimmed) && !_cjkChar.hasMatch(trimmed);
  }

  /// Scores how well [key] matches [query]. Returns `0` when there is no match.
  /// Higher scores indicate stronger matches.
  static int score(PinyinSearchKey key, String query) {
    final trimmed = query.trim().toLowerCase();
    if (trimmed.isEmpty || key.normalized.isEmpty) return 0;

    final tokens = trimmed
        .split(_whitespace)
        .where((t) => t.isNotEmpty)
        .toList();
    if (tokens.isEmpty) return 0;

    var totalScore = 0;
    for (final token in tokens) {
      final tokenScore = _scoreToken(key, token);
      if (tokenScore == 0) return 0;
      totalScore += tokenScore;
    }
    return totalScore;
  }

  /// Convenience one-off match check for ad-hoc strings (e.g. WebDAV entries).
  static bool matchesText(String text, String query) =>
      score(PinyinSearchKey.fromText(text), query) > 0;

  static int _scoreToken(PinyinSearchKey key, String token) {
    var best = 0;

    // 1. Raw text matching (highest priority).
    if (key.normalized == token) {
      return 1000;
    }
    if (key.normalized.startsWith(token)) {
      best = 800;
    } else if (key.normalized.contains(token)) {
      best = 600;
    }

    // 2. Pinyin matching (only for ASCII alphanumeric tokens).
    final clean = token.replaceAll(_nonAlnum, '');
    if (clean.isEmpty || key.variants.isEmpty) return best;

    for (final v in key.variants) {
      if (v.initials == clean) {
        if (550 > best) best = 550;
      } else if (v.initials.startsWith(clean)) {
        if (500 > best) best = 500;
      } else if (v.initials.contains(clean)) {
        if (400 > best) best = 400;
      }

      if (v.full.startsWith(clean)) {
        if (480 > best) best = 480;
      } else {
        var idx = v.full.indexOf(clean);
        while (idx >= 0) {
          if (v.boundaries.contains(idx)) {
            if (420 > best) best = 420;
            break;
          }
          if (250 > best) best = 250;
          idx = v.full.indexOf(clean, idx + 1);
        }
      }
    }
    return best;
  }
}
