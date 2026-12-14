# 本地开发与测试

[文档索引](README.md) · [打包与发布](release.md)

## 环境准备

安装 [FVM](https://fvm.app/) 和目标平台的 Flutter 工具链，在项目根目录运行：

```sh
fvm install
fvm flutter pub get
fvm flutter doctor -v
fvm flutter devices
```

Flutter 版本由 [.fvmrc](../.fvmrc) 锁定，应用版本和依赖以 [pubspec.yaml](../pubspec.yaml) 为准。项目使用 Forui、Riverpod、go_router 与 media_kit；首次构建需要联网获取 Dart 依赖和播放器原生库。

## 运行与构建

下表的 `DEVICE_ID` 请替换为 `fvm flutter devices` 列出的设备 ID。各桌面版本须在对应平台上构建。

| 平台 | 工具链 | 运行 | 本地构建 |
| --- | --- | --- | --- |
| macOS（Apple Silicon） | Xcode（完成首次启动配置） | `fvm flutter run -d macos` | `fvm flutter build macos --release`；DMG 见[打包说明](release.md) |
| Android（arm64-v8a） | Android SDK、JDK 17 和 Flutter SDK 所需的 NDK | `fvm flutter run -d DEVICE_ID` | `fvm flutter build apk --debug --target-platform android-arm64`；release 需[签名配置](release.md) |
| Windows（x64） | Visual Studio「使用 C++ 的桌面开发」工作负载（含 MSVC、Windows SDK 和 CMake 工具） | `fvm flutter run -d windows` | `fvm flutter build windows --release`；产物位于 `build/windows/x64/runner/Release/` |
| Linux（仅开发） | Flutter Linux 桌面工具链与下列运行库 | `fvm flutter run -d linux` | `fvm flutter build linux --debug` |

### Linux / WSLg

如果播放器提示缺少系统动态库，Debian/Ubuntu 可尝试安装：

```sh
sudo apt install libva2 libva-drm2 libva-x11-2 libva-wayland2 libvdpau1 \
  libpulse0 libsndfile1 libasyncns0 libxss1 libxv1
```

WSLg 遇到渲染问题时，可试用 X11 与软件 GL：

```sh
GDK_BACKEND=x11 LIBGL_ALWAYS_SOFTWARE=1 fvm flutter run -d linux
```

没有 sudo 时可运行 `tool/run_linux.sh`。它通过 [linux_deps.sh](../tool/linux_deps.sh) 下载并解包运行库到用户缓存，设置 `LD_LIBRARY_PATH` 后启动应用；默认使用 X11 和软件 GL，可通过环境变量覆盖。系统构建工具仍须另行安装。

调试播放器时，可以用无需认证的本地测试流跳过导航和服务器选择：

```sh
fvm flutter run -d linux \
  --dart-define=DEV_START_ROUTE=/player \
  --dart-define=DEV_MEDIA_URL='http://127.0.0.1:8000/sample.mp4'
```

替换为实际可访问的测试流。不要把生产令牌写入构建参数或分发带测试参数的程序。

## Web 开发与部署验证

### 本机启动前后端

安装 FVM 并运行 `fvm install`，准备 Python 3、系统 SQLite 动态库、`curl`、`tar` 和 `sha256sum` / `sha512sum`（若系统没有，可安装 GNU coreutils）。项目会为当前仓库启用 Flutter Web，不需要更改全局设置。macOS、Linux 和 WSL 可在终端运行：

```sh
tool/run_web.py
tool/run_web.py --port 8081  # 8080 被占用时
tool/run_web.py --build      # 改为完整 flutter build web + 网关静态托管预览
```

默认模式会下载并缓存固定版本的浏览器资源（`hls.js` 与字体），启动 Dart 网关和 `flutter run -d web-server` 增量开发服务，并通过内置的同源反向代理统一暴露在 <http://127.0.0.1:8080>（页面、API 和媒体同源，无需 Docker 或额外代理）。开发环境默认将 `SAKUGA_PUBLIC_ORIGIN` 设为 `*`。首次运行会生成独立的开发站点密码和加密密钥；登录时读取终端提示的密码文件。默认状态目录是 `.sakuga-web-dev/`，已被 Git 忽略；若用 `--state-dir` 指向其他目录，请勿提交其中的凭据和数据库。

- **`r`**：Flutter Web 热重载（Hot Reload）。
- **`R`**：Flutter Web 热重启（Hot Restart）。
- **`b`**：重启 Dart 网关（不重建站点凭据或清空数据库）。
- **`q` / Ctrl+C**：退出并停止所有进程。

传入 `--build` 时改用 `flutter build web --debug --csp` 由网关直接托管静态文件，更接近生产静态资源行为；此时按 `r` 会重新构建前端并重启网关。若要验证容器部署，使用下面的 Compose 流程。

### Compose 部署验证

Dart 网关在一个容器中同时提供 Flutter Web 静态文件、同源 API 和媒体。可从仓库根目录启动[完整 Compose 环境](web.md)：

```sh
docker compose config --quiet
sh deploy/init-secrets.sh  # 仅首次，或为新的独立测试目录初始化
docker compose up --build -d --wait
npm --prefix tool/web-smoke ci  # Node.js 20+
PLAYWRIGHT_BROWSERS_PATH="$PWD/tool/web-smoke/.browsers" tool/web-smoke/node_modules/.bin/playwright install chromium
PLAYWRIGHT_BROWSERS_PATH="$PWD/tool/web-smoke/.browsers" npm --prefix tool/web-smoke run smoke
```

使用已安装的 Chromium 时，设置 `SAKUGA_CHROMIUM` 为可执行文件路径即可。检查覆盖匿名就绪、访问控制、同源登录 Cookie、退出、客户端深链接、静态文件与 API/媒体缓存策略、本地 CanvasKit/hls.js 以及无应用 Service Worker。直接打开已知的客户端路由（如 `/settings`），网关会返回 Web 页面；未知路径以及缺失的静态文件返回 404。验证脚本读取测试实例的 `SAKUGA_SECRET_DIR/site.password`，不把密码作为命令行参数或输出；若修改回环端口或 HTTPS origin，应将对应环境变量同时传给 Compose 和脚本。

**实机媒体联调（可选）**：在仅供测试的网关中，通过 `SAKUGA_SMOKE_FIXTURES` 指定私有 JSON 文件路径。文件是一个数组；每条包含 `type`（`jellyfin` 或 `emby`）、`baseUrl`、`username`、`password`、`directTitle`（可直放的 MP4 媒体标题）及可选 `hlsTitle`（可转码成 HLS 的媒体标题）。脚本创建并清理临时网关服务器配置，验证媒体库、图片、Range 206、字幕、HLS 清单和分片。若样片含外部 SRT，可设 `expectSubtitles: true` 要求返回 WebVTT 字幕；设 `SAKUGA_SMOKE_BROWSER_PLAY=1` 可额外检查 Chromium 页面上的点击播放、解码、跳播、续播以及本地 hls.js 播放，会写入专用上游测试账号的播放进度。需要网关能访问白名单中的测试服务器；不要使用正式媒体账号或提交夹具凭据。

**内嵌选轨联调：** 在准备好的 Jellyfin 和 Emby 专用测试容器上，运行下列脚本生成双 AAC 音轨（440 / 880 Hz）和内嵌 SubRip 样片，并验证上游实际返回的音频和字幕。测试媒体和配置不入 Git。

```sh
python3 tool/web-smoke/track-probe.py --prepare
python3 tool/web-smoke/track-probe.py
python3 tool/web-smoke/track-probe.py --smoke-config --docker-urls
```

将生成的私有配置作为 `SAKUGA_SMOKE_FIXTURES`，启用 `SAKUGA_SMOKE_BROWSER_PLAY=1`，对**独立测试网关**运行冒烟检查。使用 Docker 上游地址时，测试网关需加入两个测试容器的网络，并将对应 origin 加入白名单。检查会解码经网关返回的 HLS 音频，验证 Chromium 在非零进度切轨、保留画质与字幕、暂停时恢复默认音轨，以及关闭字幕。

单独检查前端 release 编译：

```sh
fvm flutter build web --release --no-web-resources-cdn --no-wasm-dry-run
sh deploy/fetch-web-assets.sh build/web
```

[Dockerfile](../Dockerfile) 的 Web 构建阶段从 [.fvmrc](../.fvmrc) 读取 Flutter SDK 版本，并执行相同的构建步骤；不使用 `--wasm`（CanvasKit 自身仍需要 Wasm）。运行镜像只拷入构建好的 Web 文件和 Dart AOT 网关，无须在镜像内运行 Flutter 或 Nginx。

网关代码位于 [backend/](../backend/)，与应用共享 [纯 Dart 媒体协议包](../packages/sakuga_media/)。在 `backend/` 目录内运行 `fvm dart pub get`、`fvm dart test` 或 `fvm dart compile exe bin/server.dart -o /tmp/sakuga-gateway`。直接在本机运行网关需要系统的 SQLite 动态库，使用独立的测试数据目录和秘密文件，并将 [Compose 环境变量](../compose.yaml) 中的站点 origin 和容器路径换成本机值；本地测试建议设置 `SAKUGA_HOST=127.0.0.1`。要同时提供 Web 页面，请在完成上述 Web 构建和资源下载后，把 `SAKUGA_WEB_ROOT` 指向 `build/web` 的绝对路径；不设置此变量时，网关只提供 API 和媒体服务。

后端目录按职责分层：

- [app/](../backend/lib/src/app/)：同源网关、Shelf REST 管道与 Web 静态托管；可执行入口仍在 [server.dart](../backend/bin/server.dart)。
- [core/](../backend/lib/src/core/)：日志、HTTP 错误映射，以及站点会话、加密存储和出站访问策略。
- [features/](../backend/lib/src/features/)：[servers/](../backend/lib/src/features/servers/) 管理媒体服务器，[playback/](../backend/lib/src/features/playback/) 管理播放会话和进度，[media/](../backend/lib/src/features/media/) 处理媒体代理、HTTP 流和 HLS。

## 检查与联调

```sh
fvm dart format --output=none --set-exit-if-changed lib test integration_test
fvm flutter analyze
fvm flutter test
```

- 单元与 Widget 测试在 [test/](../test/)；设备或真实服务集成测试在 [integration_test/](../integration_test/)，需要合适的设备和测试配置。
- 真实服务：[Jellyfin Docker 联调环境](../tool/jellyfin-test/README.md) · [Emby Docker 联调环境](../tool/emby-test/README.md)。先准备测试电影、剧集及字幕，再启动服务并生成本地测试配置；全新检出不自带测试媒体；Jellyfin 从 Emby 样片复制出独立媒体目录，并下载 TMDB 海报。两个测试服务的端口都只绑定回环，异机设备连通性需单独处理。不要提交凭据。
- 专项测试：[飞牛影视与绿联影视](servers.md) · [转码与缓冲](playback.md) · [ASS / SSA](ass-subtitles.md)。

## 目录与约定

- [lib/app/](../lib/app/)：应用根、路由、主题与响应式外壳。[lib/core/](../lib/core/)：设置、日志和平台能力。
- [lib/data/](../lib/data/)：四种服务器的适配、认证、媒体数据及持久化。[lib/features/](../lib/features/)：页面与播放器功能。[lib/shared/](../lib/shared/) 与 [lib/l10n/](../lib/l10n/)：通用组件和中英文文案。
- 普通业务页面使用 Forui 组件；播放器使用自绘控件与 Forui 主题 token。播放内核与平台差异分别在播放器引擎和平台能力层处理。
- [assets/](../assets/)：着色器、字体、图标等资源。[tool/](../tool/)：构建、发布和测试辅助脚本。[website/](../website/)：独立静态产品官网，见[官网说明](../website/README.md)。

### 更新应用图标

应用内侧栏根据当前主题使用浅色或[暗色图标](../assets/icons/sakuga-dark.png)。修改暗色[源图](../assets/icons/sakuga-dark.svg)后，需重新导出同名 PNG；它不参与系统启动器图标生成。

在 [assets/icons/](../assets/icons/) 更新源图后运行 `fvm dart run icons_launcher:create`，再重新构建应用。生成平台和输入文件见 [icons_launcher.yaml](../icons_launcher.yaml)；生成资源位于 [Android 资源目录](../android/app/src/main/res/)、[macOS 图标集](../macos/Runner/Assets.xcassets/AppIcon.appiconset/) 与 [Windows ICO](../windows/runner/resources/app_icon.ico)。
