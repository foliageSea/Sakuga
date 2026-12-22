import '../webdav/webdav_protocol.dart';

class ParsedMediaName {
  const ParsedMediaName({
    required this.cleanTitle,
    required this.rawName,
    required this.animeScore,
    this.year,
    this.season,
    this.episode,
    this.isSpecial = false,
  });

  final String cleanTitle;
  final String rawName;
  final int? year;
  final int? season;
  final int? episode;
  final bool isSpecial;

  /// Heuristic likelihood `[0.0, 1.0]` that this path belongs to anime content.
  final double animeScore;

  bool get isLikelyAnime => animeScore >= 0.45;
}

final _leadingGroupTag = RegExp(r'^(?:\[[^\]]+\]|【[^】]+】)\s*');
final _bracketedNoise = RegExp(
  r'\[(?:[^\]]*(?:1080p|2160p|720p|480p|4k|x264|x265|hevc|avc|av1|10bit|8bit|aac|flac|opus|ddp|ac3|dts|web-?dl|webrip|bdrip|bluray|blu-?ray|remux|chs|cht|jpn|gb|big5|sub|srt|ass|v2|v3|baha|bilibili|cr|netflix|[0-9a-f]{8})[^\]]*)\]',
  caseSensitive: false,
);
final _parenNoise = RegExp(
  r'\((?:[^)]*(?:1080p|2160p|720p|480p|4k|x264|x265|hevc|avc|av1|10bit|8bit|aac|flac|web-?dl|webrip|bdrip|bluray|remux|chs|cht|jpn|sub)[^)]*)\)',
  caseSensitive: false,
);
final _crcTag = RegExp(r'\[[0-9A-Fa-f]{8}\]');
final _yearInBrackets = RegExp(r'[\(\[（]((?:19|20)\d{2})[\)\]）]');
final _trailingYear = RegExp(r'(?:^|[\s._-])((?:19|20)\d{2})(?=$|[\s._-])');
final _seasonEpisodeTag = RegExp(
  r'(?:^|[\s._\-\[\(])S(\d{1,2})\s*E(\d{1,4})(?=$|[\s._\-\]\)vV])',
  caseSensitive: false,
);
final _episodeOnlyTag = RegExp(
  r'(?:^|[\s._\-\[\(])(?:EP?|第)\s*(\d{1,4})\s*(?:话|話|集)?(?=$|[\s._\-\]\)vV])',
  caseSensitive: false,
);
final _bracketedEpisodeTag = RegExp(r'\[\s*(\d{1,3})(?:v\d)?\s*\]');
final _dashEpisodeTag = RegExp(r'\s+-\s+(\d{1,3})(?:v\d)?(?=$|\s|\[|\()');
final _seasonWordTag = RegExp(
  r'(?:^|[\s._-])(?:Season\s*(\d{1,2})|S(\d{1,2})|第\s*([0-9一二三四五六七八九十]+)\s*[季部期])(?=$|[\s._-])',
  caseSensitive: false,
);
final _specialTag = RegExp(
  r'(?:^|[\s._\-\[\(])(OVA|OAD|SP\d*|Specials?)(?=$|[\s._\-\]\)])',
  caseSensitive: false,
);
final _releaseTokens = RegExp(
  r'\b(?:2160p|1080p|720p|480p|4k|uhd|hdr10\+?|hdr|dv|dolby|vision|sdr|hevc|avc|av1|h\.?264|h\.?265|x264|x265|10bit|8bit|ma10p|hi10p|bdrip|bluray|blu-?ray|web-?dl|webrip|hdrip|dvdrip|remux|aac|flac|ac3|eac3|ddp\d(?:\.\d)?|dts(?:-?hd)?|truehd|opus|atmos|chs|cht|jpn|eng|gb|big5|简日|繁日|双语|雙語|内嵌|內嵌|内封|內封|简中|繁中|中字|完结|全集|合集)\b',
  caseSensitive: false,
);
final _cjkKana = RegExp(r'[\u3040-\u30ff]');
final _animePathHints = RegExp(
  r'(?:^|/)(?:anime|bangumi|donghua|cartoon|番剧|番劇|动画|動畫|新番|动漫|動漫)(?:/|$)',
  caseSensitive: false,
);
final _cjkEpisodeHint = RegExp(r'第\s*\d+\s*[话話]');
final _onlyNumbersAndPunct = RegExp(r'^[\s\d._\-vV\[\]\(\)]+$');

/// Parses a normalized WebDAV/SMB path into a cleaned search title, year,
/// season/episode numbers, and anime heuristic score.
ParsedMediaName parseMediaPath({
  required String normalizedPath,
  required bool isDirectory,
  String? displayName,
  List<String> childNames = const [],
}) {
  final norm = WebDavPathCodec.normalizeRelativePath(normalizedPath);
  final rawLeaf = displayName != null && displayName.trim().isNotEmpty
      ? displayName.trim()
      : WebDavPathCodec.fileNameOf(norm);
  final leafStem = isDirectory ? rawLeaf : fileStemOf(rawLeaf);

  int? season;
  int? episode;
  bool isSpecial = _specialTag.hasMatch(leafStem);

  final seMatch = _seasonEpisodeTag.firstMatch(leafStem);
  if (seMatch != null) {
    season = int.tryParse(seMatch.group(1)!);
    episode = int.tryParse(seMatch.group(2)!);
  } else {
    final epMatch = _episodeOnlyTag.firstMatch(leafStem);
    if (epMatch != null) {
      episode = int.tryParse(epMatch.group(1)!);
    } else {
      final dashMatch = _dashEpisodeTag.firstMatch(leafStem);
      if (dashMatch != null) {
        episode = int.tryParse(dashMatch.group(1)!);
      } else {
        final brMatch = _bracketedEpisodeTag.firstMatch(leafStem);
        if (brMatch != null) {
          episode = int.tryParse(brMatch.group(1)!);
        }
      }
    }
  }

  final parsedFromLeaf = _extractTitleAndYear(leafStem);
  season ??= parsedFromLeaf.season;

  var chosenTitle = parsedFromLeaf.title;
  var chosenYear = parsedFromLeaf.year;

  // Context backtracking: if a file (or a Season folder) yields no meaningful
  // title, walk up to parent (and grandparent if parent is a season directory).
  if (_isWeakTitle(chosenTitle) ||
      (isDirectory && parseSeasonNumberFromName(rawLeaf) != null)) {
    final parentPath = WebDavPathCodec.parentPathOf(norm);
    if (parentPath != '/') {
      final parentName = WebDavPathCodec.fileNameOf(parentPath);
      final parentSeason = parseSeasonNumberFromName(parentName);
      if (parentSeason != null) {
        season ??= parentSeason;
        if (parentSeason == 0) isSpecial = true;
        final grandPath = WebDavPathCodec.parentPathOf(parentPath);
        if (grandPath != '/') {
          final grand = _extractTitleAndYear(
            WebDavPathCodec.fileNameOf(grandPath),
          );
          if (!_isWeakTitle(grand.title)) {
            chosenTitle = grand.title;
            chosenYear ??= grand.year;
          }
        }
      } else {
        final parent = _extractTitleAndYear(parentName);
        if (!_isWeakTitle(parent.title)) {
          chosenTitle = parent.title;
          chosenYear ??= parent.year;
          season ??= parent.season;
        }
      }
    }
  }

  final animeScore = _computeAnimeScore(
    normalizedPath: norm,
    rawLeaf: rawLeaf,
    childNames: childNames,
    isSpecial: isSpecial,
  );

  return ParsedMediaName(
    cleanTitle: chosenTitle.isEmpty ? leafStem.trim() : chosenTitle,
    rawName: rawLeaf,
    year: chosenYear,
    season: season,
    episode: episode,
    isSpecial: isSpecial,
    animeScore: animeScore,
  );
}

bool _isWeakTitle(String title) {
  final trimmed = title.trim();
  if (trimmed.isEmpty) return true;
  if (_onlyNumbersAndPunct.hasMatch(trimmed)) return true;
  if (parseSeasonNumberFromName(trimmed) != null) return true;
  return false;
}

({String title, int? year, int? season}) _extractTitleAndYear(String raw) {
  var working = raw.trim();
  int? year;
  int? season;

  // Strip leading release group tags like `[ANi]` or `【幻樱字幕组】`.
  while (true) {
    final next = working.replaceFirst(_leadingGroupTag, '');
    if (next == working) break;
    working = next.trim();
  }

  // Extract explicit year in brackets first, e.g. `Frieren (2023)`.
  final bracketYear = _yearInBrackets.firstMatch(working);
  if (bracketYear != null) {
    year = int.tryParse(bracketYear.group(1)!);
    working = working.replaceRange(bracketYear.start, bracketYear.end, ' ');
  }

  // Strip noisy bracketed metadata and CRC hashes.
  working = working
      .replaceAll(_crcTag, ' ')
      .replaceAll(_bracketedNoise, ' ')
      .replaceAll(_parenNoise, ' ');

  // Remove S01E05 / EP05 / - 05 / [05] and everything trailing technical tags.
  final seMatch = _seasonEpisodeTag.firstMatch(working);
  if (seMatch != null) {
    season = int.tryParse(seMatch.group(1)!);
    working = working.substring(0, seMatch.start);
  } else {
    final dashMatch = _dashEpisodeTag.firstMatch(working);
    if (dashMatch != null && dashMatch.start >= 2) {
      working = working.substring(0, dashMatch.start);
    } else {
      final epMatch = _episodeOnlyTag.firstMatch(working);
      if (epMatch != null && epMatch.start >= 2) {
        working = working.substring(0, epMatch.start);
      } else {
        working = working.replaceAll(_bracketedEpisodeTag, ' ');
      }
    }
  }

  // Extract standalone season indicator (e.g. `Season 2`, `第二季`, `S02`).
  final seasonMatch = _seasonWordTag.firstMatch(working);
  if (seasonMatch != null) {
    final digits = seasonMatch.group(1) ?? seasonMatch.group(2);
    final chinese = seasonMatch.group(3);
    season ??= digits != null
        ? int.tryParse(digits)
        : (chinese != null ? _parseChineseSmallInt(chinese) : null);
    working = working.replaceRange(seasonMatch.start, seasonMatch.end, ' ');
  }

  // Strip special markers only if there is title text before them.
  final spMatch = _specialTag.firstMatch(working);
  if (spMatch != null && spMatch.start >= 2) {
    working = working.replaceRange(spMatch.start, spMatch.end, ' ');
  }

  // Strip remaining release tokens.
  final releaseMatch = _releaseTokens.firstMatch(working);
  if (releaseMatch != null && releaseMatch.start >= 2) {
    working = working.substring(0, releaseMatch.start);
  } else {
    working = working.replaceAll(_releaseTokens, ' ');
  }

  // Remove leftover empty brackets.
  working = working
      .replaceAll(RegExp(r'\[\s*\]'), ' ')
      .replaceAll(RegExp(r'\(\s*\)'), ' ')
      .replaceAll(RegExp(r'【\s*】'), ' ');

  // Replace dots/underscores with spaces when used as word separators.
  working = working.replaceAll('_', ' ');
  if (!working.contains(' ') && working.contains('.')) {
    working = working.replaceAll('.', ' ');
  }

  // Extract trailing bare year if none found inside brackets (e.g. `Dune 2021`).
  if (year == null) {
    final matches = _trailingYear.allMatches(working).toList();
    if (matches.isNotEmpty) {
      final last = matches.last;
      if (last.start >= 2) {
        final candidate = int.tryParse(last.group(1)!);
        if (candidate != null && candidate >= 1920 && candidate <= 2035) {
          year = candidate;
          working = working.replaceRange(last.start, last.end, ' ');
        }
      }
    }
  }

  // Clean stray separators and collapse whitespace.
  working = working
      .replaceAll(RegExp(r'^[\s\-–—._/|]+|[\s\-–—._/|]+$'), '')
      .replaceAll(RegExp(r'\s{2,}'), ' ')
      .trim();

  return (title: working, year: year, season: season);
}

int? _parseChineseSmallInt(String raw) {
  final asInt = int.tryParse(raw);
  if (asInt != null) return asInt;
  const map = {
    '一': 1,
    '二': 2,
    '三': 3,
    '四': 4,
    '五': 5,
    '六': 6,
    '七': 7,
    '八': 8,
    '九': 9,
    '十': 10,
  };
  return map[raw];
}

double _computeAnimeScore({
  required String normalizedPath,
  required String rawLeaf,
  required List<String> childNames,
  required bool isSpecial,
}) {
  var score = 0.0;
  final samples = [rawLeaf, ...childNames.take(6)];
  final combined = samples.join(' ');

  if (_animePathHints.hasMatch(normalizedPath)) score += 0.55;
  if (_leadingGroupTag.hasMatch(rawLeaf) ||
      childNames.take(6).any(_leadingGroupTag.hasMatch)) {
    score += 0.45;
  }
  if (_cjkKana.hasMatch(combined)) score += 0.40;
  if (_cjkEpisodeHint.hasMatch(combined)) score += 0.35;
  if (_crcTag.hasMatch(combined)) score += 0.25;
  if (isSpecial) score += 0.20;
  if (_bracketedEpisodeTag.hasMatch(combined)) score += 0.20;

  return score.clamp(0.0, 1.0);
}
