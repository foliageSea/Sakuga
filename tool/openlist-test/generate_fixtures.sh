#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MEDIA_DIR="$SCRIPT_DIR/media"
EMBY_MEDIA="$SCRIPT_DIR/../emby-test/media"

# Prefer a real playable fixture from emby-test (hardlinked -> zero extra disk).
SAMPLE_VIDEO=""
for candidate in \
  "$EMBY_MEDIA/Movies/Sakuga Track Probe/Sakuga Track Probe (2026).mkv" \
  "$EMBY_MEDIA/Movies/Big Buck Bunny (2008)/Big Buck Bunny (2008).mp4"; do
  if [[ -f "$candidate" ]]; then
    SAMPLE_VIDEO="$candidate"
    break
  fi
done

SAMPLE_POSTER=""
for candidate in \
  "$EMBY_MEDIA/Movies/Big Buck Bunny (2008)/poster.png" \
  "$EMBY_MEDIA/TV/Sakuga Signal Lab (2026)/poster.png"; do
  if [[ -f "$candidate" ]]; then
    SAMPLE_POSTER="$candidate"
    break
  fi
done

place_video() {
  local dest="$1"
  mkdir -p "$(dirname "$dest")"
  if [[ -n "$SAMPLE_VIDEO" ]]; then
    ln -f "$SAMPLE_VIDEO" "$dest" 2>/dev/null || cp -f "$SAMPLE_VIDEO" "$dest"
  else
    # Minimal placeholder if emby-test media has not been initialized yet.
    printf '\x1a\x45\xdf\xa3' > "$dest"
  fi
}

echo "Generating OpenList test fixtures in: $MEDIA_DIR"
rm -rf "$MEDIA_DIR"
mkdir -p "$MEDIA_DIR"

# 1. Anime (no NFO / no poster -> tests Bangumi auto-scraping + optional TMDB backdrop)
place_video "$MEDIA_DIR/Anime/葬送的芙莉莲 (2023)/[ANi] 葬送的芙莉莲 - 01 [1080P][Baha][WEB-DL][AAC AVC][CHT].mkv"
place_video "$MEDIA_DIR/Anime/葬送的芙莉莲 (2023)/[ANi] 葬送的芙莉莲 - 02 [1080P][Baha][WEB-DL][AAC AVC][CHT].mkv"
place_video "$MEDIA_DIR/Anime/葬送的芙莉莲 (2023)/[ANi] 葬送的芙莉莲 - 03 [1080P][Baha][WEB-DL][AAC AVC][CHT].mkv"
cat > "$MEDIA_DIR/Anime/葬送的芙莉莲 (2023)/[ANi] 葬送的芙莉莲 - 01 [1080P][Baha][WEB-DL][AAC AVC][CHT].zh.srt" <<'EOF'
1
00:00:00,500 --> 00:00:03,500
勇者辛美尔去世后，故事才刚刚开始。
EOF
cat > "$MEDIA_DIR/Anime/葬送的芙莉莲 (2023)/[ANi] 葬送的芙莉莲 - 01 [1080P][Baha][WEB-DL][AAC AVC][CHT].en.vtt" <<'EOF'
WEBVTT

00:00:00.500 --> 00:00:03.500
After the hero Himmel passed away, the journey began.
EOF

place_video "$MEDIA_DIR/Anime/孤独摇滚！ (2022)/[Sakurato] Bocchi the Rock! [01][HEVC-10bit 1080p][CHS&JPN].mkv"
place_video "$MEDIA_DIR/Anime/孤独摇滚！ (2022)/[Sakurato] Bocchi the Rock! [02][HEVC-10bit 1080p][CHS&JPN].mkv"

# Multi-season anime with numeric filenames -> tests parent/grandparent backtracking
place_video "$MEDIA_DIR/Anime/進撃の巨人/Season 1/01.mkv"
place_video "$MEDIA_DIR/Anime/進撃の巨人/Season 1/02.mkv"
place_video "$MEDIA_DIR/Anime/進撃の巨人/Season 2/01.mkv"
place_video "$MEDIA_DIR/Anime/進撃の巨人/Season 2/02.mkv"

# 2. Movies (no NFO -> tests TMDB primary + Bangumi anime movie + manual match)
place_video "$MEDIA_DIR/Movies/Dune.Part.Two.2024.2160p.WEB-DL.HEVC/Dune.Part.Two.2024.2160p.WEB-DL.HEVC.mkv"
place_video "$MEDIA_DIR/Movies/君の名は。 (2016)/Kimi.no.Na.wa.2016.BDRip.1080p.mkv"
place_video "$MEDIA_DIR/Movies/Interstellar (2014)/Interstellar.2014.1080p.BluRay.mkv"

# 3. WithNFO (local NFO + poster -> tests priority: local NFO > auto, manual > local NFO)
place_video "$MEDIA_DIR/WithNFO/本地已刮削番剧 (2023)/S01E01.mkv"
place_video "$MEDIA_DIR/WithNFO/本地已刮削番剧 (2023)/S01E02.mkv"
cat > "$MEDIA_DIR/WithNFO/本地已刮削番剧 (2023)/tvshow.nfo" <<'EOF'
<?xml version="1.0" encoding="utf-8" standalone="yes"?>
<tvshow>
  <title>本地 NFO 优先测试剧集</title>
  <plot>此目录包含本地 tvshow.nfo 与 poster.png，用于验证自动刮削不会覆盖本地 NFO，但手动「修正匹配」可覆盖它。</plot>
  <year>2023</year>
  <rating>9.2</rating>
  <genre>测试</genre>
  <studio>Sakuga Lab</studio>
</tvshow>
EOF
if [[ -n "$SAMPLE_POSTER" ]]; then
  ln -f "$SAMPLE_POSTER" "$MEDIA_DIR/WithNFO/本地已刮削番剧 (2023)/poster.png" 2>/dev/null \
    || cp -f "$SAMPLE_POSTER" "$MEDIA_DIR/WithNFO/本地已刮削番剧 (2023)/poster.png"
fi

# 4. Misc (unmatchable home clip -> tests negative cache TTL)
place_video "$MEDIA_DIR/Misc/2026_Family_Trip_Clip_9999/clip_01.mkv"
place_video "$MEDIA_DIR/Misc/2026_Family_Trip_Clip_9999/clip_02.mkv"

echo "Done! Fixture tree:"
find "$MEDIA_DIR" -maxdepth 4 | sort
