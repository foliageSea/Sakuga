const _traditional = 0;
const _generic = 1;
const _simplified = 2;

/// Scores Chinese language metadata: simplified > generic > traditional.
int? chineseSubtitleTier({String? language, String? title}) {
  final normalized = language?.trim().toLowerCase().replaceAll('_', '-');
  final parts = normalized?.split('-') ?? const <String>[];
  final base = parts.isEmpty ? '' : parts.first;
  final isChinese = const {'zh', 'zho', 'chi', 'cmn'}.contains(base);

  if (base == 'chs') return _simplified;
  if (base == 'cht') return _traditional;
  if (isChinese) {
    // A script is more precise than a region, e.g. zh-Hant-CN.
    for (final part in parts.skip(1)) {
      if (part == 'hans') return _simplified;
      if (part == 'hant') return _traditional;
    }
    for (final part in parts.skip(1)) {
      if (part == 'cn' || part == 'sg') return _simplified;
      if (part == 'tw' || part == 'hk' || part == 'mo') {
        return _traditional;
      }
    }
  }

  final label = title ?? '';
  if (_simplifiedTitle.hasMatch(label)) return _simplified;
  if (_traditionalTitle.hasMatch(label)) return _traditional;
  if (isChinese) return _generic;

  final languageMissing = const {'', 'und', 'unknown', 'zxx'}.contains(base);
  if (languageMissing && _chineseTitle.hasMatch(label)) return _generic;
  return null;
}

// English tokens have word boundaries: "CHS" is a marker, "yachts" is not.
// Chinese markers deliberately allow adjacency, as in "简日双语字幕".
final _simplifiedTitle = RegExp(
  r'简体|简中|簡體|簡中|简日|简英|簡日|簡英|'
  r'\b(?:chs|gb(?:2312|18030)?|simplified[\s_-]+chinese|'
  r'chinese[\s_-]+simplified)\b',
  caseSensitive: false,
);
final _traditionalTitle = RegExp(
  r'繁体|繁中|繁體|繁日|繁英|'
  r'\b(?:cht|big5|traditional[\s_-]+chinese|'
  r'chinese[\s_-]+traditional)\b',
  caseSensitive: false,
);
final _chineseTitle = RegExp(
  r'中文|中日|中英|汉语|漢語|华语|華語|\bchinese\b',
  caseSensitive: false,
);
