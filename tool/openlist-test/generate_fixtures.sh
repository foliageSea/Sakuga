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

SAMPLE_MP4=""
for candidate in \
  "$EMBY_MEDIA/Movies/Big Buck Bunny (2008)/Big Buck Bunny (2008).mp4" \
  "$EMBY_MEDIA/TV/Sakuga Signal Lab (2026)/Season 01/Sakuga Signal Lab - S01E01 - Color Sweep.mp4"; do
  if [[ -f "$candidate" ]]; then
    SAMPLE_MP4="$candidate"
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
mkdir -p "$MEDIA_DIR"
# Keep $MEDIA_DIR itself intact so live Docker bind mounts retain their inode.
find "$MEDIA_DIR" -mindepth 1 -delete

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
cat > "$MEDIA_DIR/Anime/葬送的芙莉莲 (2023)/[ANi] 葬送的芙莉莲 - 01 [1080P][Baha][WEB-DL][AAC AVC][CHT].chs.ass" <<'EOF'
[Script Info]
Title: Sakuga ASS Effect Showcase (CHS)
ScriptType: v4.00+
WrapStyle: 0
ScaledBorderAndShadow: yes
PlayResX: 1280
PlayResY: 720

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
Style: Default,MiSans,46,&H00FFFFFF,&H000088FF,&H004A2B1D,&H80000000,-1,0,0,0,100,100,1,0,1,2.6,1.2,2,40,40,28,1
Style: SubJP,MiSans,30,&H00E8F2FF,&H000088FF,&H003A2418,&H80000000,0,0,0,0,100,100,0.5,0,1,2,0.8,2,40,40,78,1
Style: TopNote,MiSans,34,&H00B8F0FF,&H000000FF,&H00381C54,&H60000000,-1,0,0,0,100,100,2,0,1,2.5,0,8,40,40,24,1
Style: Karaoke,MiSans,42,&H008CF6FF,&H00FFFFFF,&H00882244,&H64000000,-1,0,0,0,100,100,2,0,1,2.4,1,8,40,40,80,1
Style: VectorBadge,MiSans,24,&H28E86A92,&H00FFFFFF,&H00FFFFFF,&H00000000,0,0,0,0,100,100,0,0,1,0,0,7,0,0,0,1

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: 0,0:00:00.00,0:01:00.00,VectorBadge,,0,0,0,,{\an7\pos(28,24)\p1}m 0 12 b 0 5 5 0 12 0 l 240 0 b 247 0 252 5 252 12 l 252 38 b 252 45 247 50 240 50 l 12 50 b 5 50 0 45 0 38{\p0}
Dialogue: 1,0:00:00.00,0:01:00.00,TopNote,,0,0,0,,{\an7\pos(44,33)\fs24\bord1.5\blur0.8\c&HFFFFFF&}Sakuga · JASSUB 简中特效
Dialogue: 1,0:00:00.20,0:00:06.00,TopNote,,0,0,0,,{\an8\fad(350,350)\blur1.8}【屏幕字】顶部定位 + 紫色描边 + 柔光模糊
Dialogue: 1,0:00:00.50,0:00:06.00,Default,,0,0,0,,{\fad(200,200)}勇者辛美尔去世后，故事才刚刚开始。
Dialogue: 1,0:00:00.50,0:00:06.00,SubJP,,0,0,0,,{\fad(200,200)}勇者ヒンメルの死から、物語は始まる。
Dialogue: 2,0:00:02.00,0:00:08.50,Karaoke,,0,0,0,,{\an8\fad(200,300)\blur1.2}{\kf60}葬{\kf60}送{\kf50}的{\kf80}芙{\kf80}莉{\kf80}莲 {\kf50}· {\kf70}卡{\kf70}拉{\kf70}OK{\kf90}扫色测试
Dialogue: 2,0:00:06.20,0:00:12.00,TopNote,,0,0,0,,{\move(980,150,300,150,200,4500)\c&H66DDFF&\bord3\blur1.5\t(0,2500,\fscx115\fscy115\frz-4)\t(2500,5000,\fscx100\fscy100\frz0)}➜ 位移 \move + 动态缩放与旋转特效
Dialogue: 1,0:00:06.20,0:00:14.00,Default,,0,0,0,,{\fad(200,200)}Web 端原生 ASS 特效可与 {\c&H66CCFF&}WebGPU 超分{\c&HFFFFFF&} 同时开启，并支持截图合成。
Dialogue: 2,0:00:12.20,0:00:19.00,TopNote,,0,0,0,,{\an5\pos(640,340)\fs54\bord4\blur2.5\c&H70D8FF&\3c&H602050&\clip(220,280,220,410)\t(0,2200,\clip(220,280,1060,410))}裁剪遮罩 \clip 扫描展示
EOF
cat > "$MEDIA_DIR/Anime/葬送的芙莉莲 (2023)/[ANi] 葬送的芙莉莲 - 01 [1080P][Baha][WEB-DL][AAC AVC][CHT].cht.ass" <<'EOF'
[Script Info]
Title: Sakuga ASS Effect Showcase (CHT)
ScriptType: v4.00+
WrapStyle: 0
ScaledBorderAndShadow: yes
PlayResX: 1280
PlayResY: 720

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
Style: Default,MiSans,46,&H00C8FFE8,&H0000CCFF,&H001F4D36,&H80000000,-1,0,0,0,100,100,1,0,1,2.6,1.2,2,40,40,28,1
Style: TopNote,MiSans,34,&H0080FFEE,&H000000FF,&H00104030,&H60000000,-1,0,0,0,100,100,2,0,1,2.5,0,8,40,40,24,1

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: 1,0:00:00.00,0:01:00.00,TopNote,,0,0,0,,{\an9\pos(1248,28)\fs24\c&H80FFEE&\bord2}Sakuga · 繁中 ASS 軌道（切換驗證）
Dialogue: 1,0:00:00.40,0:00:10.00,Default,,0,0,0,,{\fad(200,200)}勇者欣梅爾離世之後，旅程才正要展開。（繁體中文特效軌）
Dialogue: 1,0:00:10.20,0:00:20.00,Default,,0,0,0,,{\fad(200,200)}切換 ASS 軌道將復用同一個 JASSUB Worker，零重建秒切。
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

# Browser-universal H.264/AAC MP4 + multi-track ASS/SRT/VTT showcase
if [[ -n "$SAMPLE_MP4" ]]; then
  BBB_DIR="$MEDIA_DIR/Movies/Big Buck Bunny (2008)"
  mkdir -p "$BBB_DIR"
  ln -f "$SAMPLE_MP4" "$BBB_DIR/Big Buck Bunny (2008).mp4" 2>/dev/null \
    || cp -f "$SAMPLE_MP4" "$BBB_DIR/Big Buck Bunny (2008).mp4"
  for sidecar in poster.png backdrop.png movie.nfo; do
    if [[ -f "$EMBY_MEDIA/Movies/Big Buck Bunny (2008)/$sidecar" ]]; then
      ln -f "$EMBY_MEDIA/Movies/Big Buck Bunny (2008)/$sidecar" "$BBB_DIR/$sidecar" 2>/dev/null \
        || cp -f "$EMBY_MEDIA/Movies/Big Buck Bunny (2008)/$sidecar" "$BBB_DIR/$sidecar"
    fi
  done
  cat > "$BBB_DIR/Big Buck Bunny (2008).zh.srt" <<'EOF'
1
00:00:00,500 --> 00:00:08,000
【普通 SRT】这是用于对比的普通文本字幕，切换至此轨后菜单会显示「字幕样式」。

2
00:00:08,500 --> 00:00:25,000
【普通 SRT】Web 端由 Flutter 文本层绘制，可实时调整字号、背景、阴影与位置。
EOF
  cat > "$BBB_DIR/Big Buck Bunny (2008).en.vtt" <<'EOF'
WEBVTT

00:00:00.500 --> 00:00:08.000
[Plain WebVTT] Standard text subtitle track for renderer switching tests.

00:00:08.500 --> 00:00:25.000
[Plain WebVTT] Switch back to CHS/CHT ASS to verify JASSUB native effects.
EOF
  cat > "$BBB_DIR/Big Buck Bunny (2008).chs.ass" <<'EOF'
[Script Info]
Title: Sakuga Web JASSUB Full ASS Showcase (CHS)
ScriptType: v4.00+
WrapStyle: 0
ScaledBorderAndShadow: yes
PlayResX: 1280
PlayResY: 720

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
Style: Default,MiSans,46,&H00FFFFFF,&H000088FF,&H00502A18,&H80000000,-1,0,0,0,100,100,1,0,1,2.8,1.2,2,40,40,28,1
Style: SubEN,MiSans,28,&H00E8F4FF,&H000088FF,&H00382010,&H80000000,0,0,0,0,100,100,0.5,0,1,2,0.8,2,40,40,78,1
Style: TopSign,MiSans,36,&H00A8ECFF,&H000000FF,&H005A1E4C,&H64000000,-1,0,0,0,100,100,2,0,1,2.8,0,8,40,40,24,1
Style: Karaoke,MiSans,44,&H0066E0FF,&H00FFFFFF,&H00802050,&H64000000,-1,0,0,0,100,100,2,0,1,2.6,1,8,40,40,86,1
Style: BadgeBg,MiSans,24,&H309040D8,&H00FFFFFF,&H00FFFFFF,&H00000000,0,0,0,0,100,100,0,0,1,0,0,7,0,0,0,1

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: 0,0:00:00.00,0:09:56.00,BadgeBg,,0,0,0,,{\an7\pos(28,24)\p1}m 0 12 b 0 5 5 0 12 0 l 286 0 b 293 0 298 5 298 12 l 298 38 b 298 45 293 50 286 50 l 12 50 b 5 50 0 45 0 38{\p0}
Dialogue: 1,0:00:00.00,0:09:56.00,TopSign,,0,0,0,,{\an7\pos(44,33)\fs23\bord1.4\blur0.6\c&HFFFFFF&}Sakuga · JASSUB ASS 渲染中
Dialogue: 1,0:00:00.20,0:00:08.00,TopSign,,0,0,0,,{\an8\fad(350,350)\blur1.8}【特效 1】顶部屏幕字 · 彩色描边 · 柔光模糊 · 矢量角标
Dialogue: 1,0:00:00.50,0:00:08.00,Default,,0,0,0,,{\fad(200,200)}自动选轨已优先选中{\c&H66DDFF&}简中 ASS 特效字幕{\c&HFFFFFF&}，样式菜单自动隐藏。
Dialogue: 1,0:00:00.50,0:00:08.00,SubEN,,0,0,0,,{\fad(200,200)}Auto-selected Simplified Chinese ASS rendered via libass WASM (JASSUB).
Dialogue: 2,0:00:08.20,0:00:18.00,Karaoke,,0,0,0,,{\an8\fad(250,350)\blur1.2}{\kf80}樱{\kf80}花{\kf70}盛{\kf80}开{\kf60}的{\kf80}季{\kf80}节 {\kf50}· {\kf70}卡{\kf70}拉{\kf70}OK{\kf100}扫色特效
Dialogue: 1,0:00:08.20,0:00:18.00,Default,,0,0,0,,{\fad(200,200)}【特效 2】卡拉 OK 平滑扫色（\kf）+ 日文/中文混合字体渲染测试：桜・物語・星空
Dialogue: 2,0:00:18.20,0:00:28.00,TopSign,,0,0,0,,{\move(1020,170,260,170,200,8500)\c&H66FFCC&\3c&H205030&\bord3\blur1.5\t(0,4000,\fscx118\fscy118\frz-5)\t(4000,8500,\fscx95\fscy95\frz3)}➜ 位移动画 \move + 动态缩放 \t(\fscx\fscy) + 旋转 \frz
Dialogue: 1,0:00:18.20,0:00:28.00,Default,,0,0,0,,{\fad(200,200)}【特效 3】可尝试同时开启右上角 {\c&H66CCFF&}WebGPU 超分{\c&HFFFFFF&}，验证超分与 ASS 叠加共存。
Dialogue: 2,0:00:28.20,0:00:38.00,TopSign,,0,0,0,,{\an5\pos(640,320)\fs56\bord4\blur2.5\c&H70D8FF&\3c&H602050&\clip(200,250,200,400)\t(0,3000,\clip(200,250,1080,400))\fad(150,400)}【特效 4】裁剪遮罩 \clip 扫描展开
Dialogue: 1,0:00:28.20,0:00:38.00,Default,,0,0,0,,{\fad(200,200)}按快捷键 {\c&H88FF99&}S{\c&HFFFFFF&} 或点击截图按钮，可验证截图已包含完整 ASS 特效。
Dialogue: 1,0:00:38.50,0:01:30.00,Default,,0,0,0,,{\fad(200,200)}【长时测试】拖动进度条（Seek）、切换倍速（1.5x/2x）或切换画面比例（适应/填充/拉伸）。
Dialogue: 1,0:00:38.50,0:01:30.00,SubEN,,0,0,0,,{\fad(200,200)}Try seeking, changing playback speed, switching aspect modes, or toggling CHT ASS / SRT.
Dialogue: 1,0:01:30.50,0:09:50.00,Default,,0,0,0,,{\fad(200,200)}【持续段】当前为简中 ASS 原生渲染（JASSUB），可在字幕菜单切换繁中 ASS 或普通 SRT 对比。
EOF
  cat > "$BBB_DIR/Big Buck Bunny (2008).cht.ass" <<'EOF'
[Script Info]
Title: Sakuga Web JASSUB Full ASS Showcase (CHT)
ScriptType: v4.00+
WrapStyle: 0
ScaledBorderAndShadow: yes
PlayResX: 1280
PlayResY: 720

[V4+ Styles]
Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, Alignment, MarginL, MarginR, MarginV, Encoding
Style: Default,MiSans,46,&H00C8FFE8,&H0000CCFF,&H001F4D36,&H80000000,-1,0,0,0,100,100,1,0,1,2.8,1.2,2,40,40,28,1
Style: TopSign,MiSans,34,&H0080FFEE,&H000000FF,&H00104030,&H60000000,-1,0,0,0,100,100,2,0,1,2.5,0,8,40,40,24,1

[Events]
Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text
Dialogue: 1,0:00:00.00,0:09:56.00,TopSign,,0,0,0,,{\an9\pos(1248,28)\fs24\c&H80FFEE&\bord2}Sakuga · 繁中 ASS 特效軌
Dialogue: 1,0:00:00.30,0:00:30.00,Default,,0,0,0,,{\fad(200,200)}已切換至繁體中文 ASS 特效軌道（青綠色配色），復用同一個 JASSUB Worker。
Dialogue: 1,0:00:30.50,0:09:50.00,Default,,0,0,0,,{\fad(200,200)}【繁中持續段】拖動進度條、倍速播放或截圖均可完整保留特效樣式。
EOF
fi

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
