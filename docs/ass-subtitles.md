# ASS / SSA 原生字幕

如需了解播放器内的字幕、截图和画质选项，请先阅读[播放指南](playback.md)。

## 实现

播放器启用锁定 media_kit 的 libass 后端。ASS/SSA 和位图字幕由 mpv 绘制；SRT/VTT 等普通文本仍使用应用字幕层，保留字号、阴影、背景和位置设置。原生字幕时隐藏普通文本层和播放器菜单中的样式入口，避免重复字幕或无效设置。

- 使用 `sub-ass-override=no` 尊重字幕原始样式，开启 `embeddedfonts` 以使用容器字体附件。
- Android 初始化提供 MiSans 字体资产及字体 family；播放前继续配置已落地的字体目录。单一回退字体不保证恢复缺失专用字体的原始外观。
- 自动选轨和外部字幕通过实际 mpv sid/codec 判断渲染方式；元数据尚未就绪时保守保留原生渲染。
- 字幕查询串行执行，后续切换、切集和销毁使旧查询失效。
- 「自动选择」按「简中（含简中双语）→ 未注明简繁的中文 → 繁中」选轨，同语言级别内优先 ASS/SSA，仍相同则保留轨道列表顺序。没有可识别的中文时才回退 mpv 默认选择。
- 识别同时参考语言标签（如 zh-Hans / zh-CN / zh-Hant / chi）和名称中的简体、简日、CHS、繁中、CHT 等标记。明确的语言脚本/地区优先于名称；只有 zh/chi/zho 等泛中文标签时，用名称细分简繁。不会分析字幕正文，也不会将繁体转换成简体。
- 首次播放、切集和切换画质时启动自动策略；自动模式下新到达的外挂轨道也参与排序。手动选轨或关闭后，不因新轨道到达而自动切换；再次选择「自动选择」才重新应用策略。即便自动选中了具体轨道，菜单仍会勾选「自动选择」。
- 原生字幕截图使用 `includeLibassSubtitles=true`；普通文本截图保留视频帧与 Flutter 字幕合成。

## Web 端原生 ASS/SSA（JASSUB）

Web 端通过按需懒加载的 `JASSUB 1.8.8`（`libass` WASM + Web Worker）在独立 `<canvas>` 上渲染原始 ASS/SSA 特效字幕：

- 协议与网关层：Jellyfin、Emby、本地挂载、WebDAV、OpenList 均保留原始 `.ass` / `.ssa` 字幕及 `codec` 元数据，由网关原样校验后以 `text/x-ssa; charset=utf-8` 透传，不再强转 WebVTT；SRT/VTT 仍走原有 WebVTT / Flutter 文本层。
- 字体与静态资源：构建脚本 `deploy/fetch-web-assets.sh` 固定拉取并校验 `vendor/jassub/1.8.8/`（`jassub.umd.js`、`jassub-worker.js`、`jassub-worker.wasm`、`jassub-worker-modern.wasm`、`default.woff2`、`COPYRIGHT`、`LICENSE`），以随包分发的 `assets/MiSans-Regular.ttf` 作为默认 CJK 回退字体（`default.woff2` 作为拉丁回退）。
- 播放器集成：封装在 `web/sakuga_ass_renderer.js` 与 `lib/features/player/web/web_ass_renderer.dart`；ASS 画布叠在 `<video>` 与 WebGPU 超分画布之上，可与 WebGPU 超分同时开启，并支持画面比例切换（`fit`/`cover`/`fill`）与截图合成。
- 自动选轨与样式菜单：Web 端「自动选择」对齐原生端策略（简中 → 泛中 → 繁中，同语言级别优先 ASS/SSA）；选中 ASS/SSA 时隐藏普通文本字幕样式入口，切回 SRT/VTT 或关闭后恢复。
- iOS 原生全屏：系统全屏会遮挡页面自定义 `<canvas>`，进入 iOS 原生全屏时隐藏 ASS 画布。

## 自动验证

在仓库根目录运行：

```sh
fvm flutter test test/player_subtitle_selection_test.dart \
  test/player_subtitle_selection_controller_test.dart \
  test/player_subtitle_rendering_test.dart test/player_subtitles_test.dart \
  test/player_screenshot_test.dart
```

[原生集成测试](../integration_test/player_ass_test.dart)无需媒体服务器，运行时生成黑色视频、带定位/颜色/移动效果及中日文字的 ASS，以及 SRT 字幕。它检查截图像素中的红色上部文本、绿色移动文本、无字幕帧，以及 ASS→关闭→重选同一条数字 ID 轨道（重复两次）、ASS→SRT→关闭字幕的切换。关闭后重选 ASS 时同时检查 `sid`、`sub-ass`、`sub-ass-override`、`sub-visibility`，确保原始样式恢复。它不能代替字体字形、复杂卡拉 OK 和真实番剧的人工验收。

```sh
fvm flutter test integration_test/player_ass_test.dart -d macos --dart-define=ASS_NATIVE_TEST=true
# Android：把 macos 换成 fvm flutter devices 返回的设备 ID
```

WSL/Linux 使用现有的本地运行依赖及软件 GL：

```sh
LD_LIBRARY_PATH="$HOME/.cache/sakuga/linux-deps/root/usr/lib/x86_64-linux-gnu:$HOME/.cache/sakuga/linux-deps/root/usr/lib/x86_64-linux-gnu/pulseaudio${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
GDK_BACKEND=x11 LIBGL_ALWAYS_SOFTWARE=1 \
fvm flutter test integration_test/player_ass_test.dart -d linux --dart-define=ASS_NATIVE_TEST=true
```

## 历史验证记录

以下记录反映各次验证当时的源码和环境，不是本版本的全量测试结果。

### 原生字幕实现（2026-11-09）

- `flutter analyze --no-pub`：通过，无诊断。
- 8 个播放相关测试文件：61 项通过，包含 12 项新建渲染控制器测试。
- WSL/Linux 真实 libmpv 原生集成测试：通过（exit 0）。验证 ASS 原始颜色和上部定位、移动动画的像素位置变化、截图是否含原生字幕，以及切换普通 SRT / 关闭字幕。
- Android arm64 debug APK：构建通过；未连接 Android 真机。当前主机不支持 macOS 实测。
- 全量单元/组件测试：398 项通过、8 项失败。隔离导出未修改的 HEAD（`6be8ba7`）并使用同一依赖锁复跑对应三个测试文件，得到 26 项通过、相同 8 项失败：设置页溢出、macOS/Windows/Linux 鼠标及触控板滑动、媒体库 Hero 动画。因此这些为基线问题，本次未修复，也不把全量结果标记为通过。

### 关闭后重新启用排查（2026-11-17）

- 关闭后明确重选同一 ASS 轨道：WSL/Linux 真实 libmpv 测试通过，连续两次恢复后仍保留颜色、定位及原生渲染；没有复现字幕自身变成普通文本。
- 单元/组件测试 34 项通过，新增 ASS/SSA 有/无轨道元数据的关闭再开启回归，以及自动选中其他普通文本轨道的分流测试。
- 此次只增加测试与行为说明，未修改自动选轨语义或播放器运行逻辑；不能据此代替用户片源及 macOS/Android 的现场验证。

### 简中优先自动选轨（2026-11-17）

- 新增独立的语言/格式排序与选轨控制器；自动策略与实际选中轨道分离，避免数字轨道事件意外退出自动模式。
- 自动选择串行执行，手动选择/关闭使旧任务失效；切集和切换画质会等待旧写入完成，再启用新媒体的自动策略。字幕选择失败只记录日志，不中断视频播放。
- 11 个字幕/播放器测试文件共 176 项通过；包含 105 项语言排序用例及 9 项控制器状态/并发用例。静态分析与差异空白检查通过。
- WSL/Linux 真实 libmpv 测试通过：新增简中 SRT 自动选中；关闭期间新增简中 ASS 不抢轨；再次点击自动选择简中 ASS 并保留颜色/定位；手动选择 SRT 后不被自动覆盖。
- 仅依据轨道元数据选择，不保证错误或缺失标签的字幕被正确分类。macOS/Android 与真实服务端片源仍需验收。

## 仍需目标设备人工验收

- macOS / Android 内封与外部 ASS、SSA；切换回 SRT/VTT 和关闭字幕。
- 中文、日文、MKV 内嵌专用字体、缺失字体回退。
- 定位、多行、多图层、动画、卡拉 OK；横竖屏、全屏、截图。
- Jellyfin / Emby 服务端转码后的字幕交付（若已被转为普通文本或烧录，客户端无法恢复丢失的 ASS 样式）。
