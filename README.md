<p align="center">
  <img src="assets/icons/sakuga.png" alt="Sakuga 应用图标" width="96" height="96">
</p>

<h1 align="center">Sakuga</h1>

<p align="center"><a href="https://foliagesea.github.io/Sakuga/">项目官网</a></p>

<p align="center">
  <a href="https://github.com/foliageSea/sakuga/releases/latest"><img src="https://img.shields.io/github/v/release/foliageSea/sakuga?label=release" alt="最新发布"></a>
  <a href="https://github.com/foliageSea/sakuga/actions/workflows/release.yml"><img src="https://github.com/foliageSea/sakuga/actions/workflows/release.yml/badge.svg?event=push" alt="Release 构建状态"></a>
  <a href="#下载与安装"><img src="https://img.shields.io/badge/platform-Android%20%7C%20macOS%20%7C%20Windows%20%7C%20Web-808080" alt="支持平台：Android、macOS、Windows、Web"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache%202.0-blue" alt="许可证：Apache 2.0"></a>
</p>

Sakuga 是 Jellyfin、Emby、飞牛影视、绿联影视、OpenList / AList、WebDAV 与本地目录的非官方客户端，提供跨平台原生应用与单容器自托管 Web 版。

- **多媒体源接入**：支持 Jellyfin、Emby、飞牛影视、绿联影视、OpenList / AList、WebDAV 与**本地目录挂载**（桌面端直连本地文件夹，网关支持 `SAKUGA_MEDIA_ROOTS` 只读挂载并同步给原生端远程播放与离线下载），统一浏览、**全库拼音搜索（全拼 / 首字母）**、选集与续播；目录型媒体源支持**自定义目录分类**、目录树浏览、本地 NFO / 封面 / 字幕识别，以及按服务器独立开启的 **Bangumi / TMDB 手动批量刮削**（含实时进度弹窗、HTTP 代理与测试连接、Clearlogo、TMDB / Bangumi 相关链接与详情页手动修正）。
- **实时画质增强**：原生端内置 **Anime4K**、**ArtCNN** 与 **FSRCNNX**（各含效率／质量档）；Web 端在安全上下文（HTTPS / 本机）支持 **Anime4K WebGPU** 实时渲染。
- **播放与外观**：原生端基于 `media_kit` / `libmpv`，支持原生 ASS / SSA 字幕渲染；提供 5 种播放器样式、倍速与长按加速、Trickplay 缩略图预览与章节栏、实时播放诊断浮层（Stats for Nerds）、自定义快捷键与带字幕截图；Windows 端支持原生单例运行。
- **全平台局域网 DLNA 投屏**：原生端与自托管 Web 端均支持 SSDP 设备发现、沉浸式遥控页（键盘快捷键、音轨/字幕/选集切换与切回本机续播）、悬浮迷你投屏条，以及内置精简 FFmpeg 与局域网中继代理（支持内封音轨/字幕探测、本地/网关转码与字幕烧录）；Android 端支持前台服务保活与通知栏播控，Web 端支持多标签页共享遥控与刷新自动接管。
- **离线下载（原生端）**：支持电影、单集与整季离线缓存（默认原画直链，Jellyfin / Emby 可选转码流，亦支持从自托管网关离线下载已挂载的本地目录片源），自动缓存封面、分集缩略图、背景图与外挂字幕，提供沉浸式离线详情页，联网后自动回写观看进度。
- **单容器自托管与跨端同步**：Web 版由单个 Docker 镜像提供 Flutter Web 与同源 Dart 网关，无需额外 Nginx 或媒体服务器 CORS 配置；原生客户端既支持 `sakuga-servers.json` 导入/导出，也可通过**局域网 UDP 自动发现**连接自托管网关作为私有同步中心，实现服务器配置、本地播放进度与手动元数据匹配的跨设备双向同步。

## 下载与安装

到 [GitHub Releases](https://github.com/foliageSea/sakuga/releases) 选择适合设备的安装包；每个版本实际提供的文件以发布页为准。

| 平台 | 安装方式 |
| --- | --- |
| Android 8.0+（arm64-v8a） | 下载 `.apk` 并安装。若旧版 APK 使用不同的签名，不能直接覆盖；先[备份服务器配置](docs/servers.md)，再卸载旧版并安装。 |
| macOS 13+（Apple Silicon） | 打开 `.dmg`，把 Sakuga 拖到「应用程序」。当前打包流程不做 Developer ID 签名或 Apple 公证，下载的应用可能受到 Gatekeeper 限制。 |
| Web（自托管） | [用 Docker 或 Docker Compose 部署](#web-自托管)，再通过浏览器访问；无须安装客户端。 |
| Windows 10/11（x64） | 有 `-setup.exe` 时可按提示安装（不需要管理员权限）；也可以解压整个 ZIP 后运行 `Sakuga.exe`，不要单独移动 EXE。libmpv 已随包提供；若系统提示缺少运行库，请安装[微软官方 Visual C++ Redistributable（x64）](https://aka.ms/vc14/vc_redist.x64.exe)。当前安装包和便携包未签名，可能触发 SmartScreen 提示。 |

Linux 仅用于[本地开发与验证](docs/development.md)，不提供正式安装包。

## Web 自托管

直接从 GHCR 拉取 Sakuga Web 镜像，**无需克隆仓库或构建镜像**。镜像支持 Linux AMD64 / ARM64；从 [GitHub Packages](https://github.com/foliageSea?tab=packages&repo_name=sakuga) 选择 `ghcr.io/foliagesea/sakuga` 已发布的标签替换下文的 `vX.Y.Z`（没有 `latest`）。若镜像包为私有，请先用有读取权限的账号执行 `docker login ghcr.io`。

### 1. 准备部署目录

在部署主机安装 Docker Engine 或 Docker Desktop 和 OpenSSL（使用 Compose 还需 Compose v2）。以下命令仅在首次部署时执行：

```sh
mkdir -p sakuga && cd sakuga && (
  set -eu
  umask 077
  mkdir -m 700 secrets
  openssl rand -base64 32 > secrets/storage.key
  openssl rand -hex 24 > secrets/site.password
  chmod 0444 secrets/storage.key secrets/site.password
)
```

在同一目录创建 `.env`，把镜像标签替换为实际值。`SAKUGA_ALLOWED_ORIGINS` 可以留空或省略，无需预先填写媒体服务器地址：

```dotenv
SAKUGA_IMAGE_TAG=vX.Y.Z
SAKUGA_ALLOWED_ORIGINS=
```

如需由部署者锁定可访问的地址，请设置非空的 `SAKUGA_ALLOWED_ORIGINS`（例如 `http://192.168.1.22:8096,https://emby.example.net`）启用严格模式：只允许列出的 origin，网页不能放宽白名单。每项只填协议、主机和端口，不带路径，多项用逗号分隔。

### 2. 启动容器（二选一）

#### Docker Compose（推荐）

将以下内容保存为同一目录下的 `compose.yaml`：

```yaml
name: sakuga

services:
  sakuga:
    image: ghcr.io/foliagesea/sakuga:${SAKUGA_IMAGE_TAG:?Set SAKUGA_IMAGE_TAG in .env}
    # 启用 host 网络以支持局域网网关自动发现（UDP 7369）与 Web DLNA 投屏；
    # 若仅需本机回环访问，可移除 network_mode 并改用 ports: ["127.0.0.1:${SAKUGA_WEB_PORT:-8080}:8080"]
    network_mode: host
    environment:
      SAKUGA_HOST: "${SAKUGA_HOST:-0.0.0.0}"
      SAKUGA_PORT: "${SAKUGA_WEB_PORT:-8080}"
      SAKUGA_LOG_LEVEL: "${SAKUGA_LOG_LEVEL:-INFO}"
      SAKUGA_DATA_DIR: /var/lib/sakuga
      SAKUGA_KEY_FILE: /run/secrets/sakuga_key
      SAKUGA_PASSWORD_FILE: /run/secrets/sakuga_password
      SAKUGA_PUBLIC_ORIGIN: "${SAKUGA_PUBLIC_ORIGIN:-*}"
      SAKUGA_ALLOWED_ORIGINS: "${SAKUGA_ALLOWED_ORIGINS:-}"
      # 可选：放行同机回环上游（127.0.0.1 / localhost）
      # SAKUGA_ALLOW_LOOPBACK_UPSTREAM: "true"
      # 可选：为元数据刮削配置默认 HTTP 代理
      # SAKUGA_METADATA_PROXY: "http://127.0.0.1:7890"
      # 可选：只读挂载宿主机本地媒体目录（配合下方 volumes 绑定挂载）
      # SAKUGA_MEDIA_ROOTS: "/media"
    secrets: [sakuga_key, sakuga_password]
    volumes:
      - sakuga_data:/var/lib/sakuga
      # - /path/to/media:/media:ro
    read_only: true
    tmpfs:
      - /tmp
    cap_drop: [ALL]
    security_opt: [no-new-privileges:true]
    restart: unless-stopped

volumes:
  sakuga_data:

secrets:
  sakuga_key:
    file: "./secrets/storage.key"
  sakuga_password:
    file: "./secrets/site.password"
```

```sh
docker compose pull
docker compose up -d --wait
```

<details>
<summary>使用环境变量直接设置站点密码（可选）</summary>

在 `.env` 中添加一行（请换成自己的强密码）：

```dotenv
SAKUGA_PASSWORD='替换成自己的强密码'
```

将上方 Compose 配置里的 `SAKUGA_PASSWORD_FILE` **替换**为 `SAKUGA_PASSWORD: "${SAKUGA_PASSWORD:?请设置站点密码}"`，并删除服务和顶层 `secrets` 里的 `sakuga_password`，只保留 `sakuga_key`。这时不需要生成 `site.password`，但仍须生成并保留 `storage.key`。使用 Docker CLI 时，可导出 `SAKUGA_PASSWORD`，把 `-e SAKUGA_PASSWORD_FILE=...` 换成 `-e SAKUGA_PASSWORD`，并移除 `site.password` 的挂载。环境变量里的密码可被有 Docker 管理权限的人查看；优先使用文件方式，且不要把 `.env` 提交到 Git。

</details>

<details>
<summary>使用 Docker CLI 启动（无需 Compose）</summary>

在部署目录执行以下命令：

```sh
. ./.env
image="ghcr.io/foliagesea/sakuga:$SAKUGA_IMAGE_TAG"
docker pull "$image"
docker run -d --name sakuga --restart unless-stopped \
  -p 127.0.0.1:8080:8080 \
  --read-only --tmpfs /tmp --cap-drop ALL --security-opt no-new-privileges:true \
  -e SAKUGA_HOST=0.0.0.0 -e SAKUGA_PORT=8080 \
  -e SAKUGA_PUBLIC_ORIGIN=http://127.0.0.1:8080 \
  -e SAKUGA_ALLOWED_ORIGINS="${SAKUGA_ALLOWED_ORIGINS:-}" \
  -e SAKUGA_DATA_DIR=/var/lib/sakuga \
  -e SAKUGA_KEY_FILE=/run/secrets/sakuga_key \
  -e SAKUGA_PASSWORD_FILE=/run/secrets/sakuga_password \
  --mount type=volume,src=sakuga_data,dst=/var/lib/sakuga \
  --mount "type=bind,src=$PWD/secrets/storage.key,dst=/run/secrets/sakuga_key,readonly" \
  --mount "type=bind,src=$PWD/secrets/site.password,dst=/run/secrets/sakuga_password,readonly" \
  "$image"
```

</details>

### 3. 验证与登录

1. 运行 `curl -fsS http://127.0.0.1:8080/api/v1/health` 检查网关是否就绪。启动失败可用 `docker compose logs --tail=100 sakuga` 或 `docker logs --tail=100 sakuga` 排查。
2. 在部署主机的浏览器打开 [http://127.0.0.1:8080](http://127.0.0.1:8080)，用 `secrets/site.password` 中的站点密码登录，或使用配置的 `SAKUGA_PASSWORD`，再到「设置 → 服务器」添加媒体服务器。
3. `SAKUGA_ALLOWED_ORIGINS` 未设置或留空时，测试尚未授权的服务器会先显示要授权的精确 origin（协议、主机和端口）。核对并确认后，网关会先持久化授权，再测试连接，无需改配置或重启。

默认模式下，任何持有共享站点密码的人都能授权新地址，因此只应与可信用户共享密码。授权不会解除对敏感地址和其他出站请求的限制，详见 [Web 自托管指南](docs/web.md#上游地址与-https)。

如需在多个域名分别登录，使用支持动态站点地址的镜像（`v0.1.8` 不支持），并参见 [动态站点地址](docs/web.md#动态站点地址)。

默认只将端口发布到部署主机的回环地址。若需从其他设备访问，请在部署主机配置 HTTPS 反向代理，并将 `SAKUGA_PUBLIC_ORIGIN` 设为浏览器实际访问的地址（Compose 在 `.env` 中设置，Docker CLI 修改 `-e` 参数）；不要直接对外开放 HTTP 端口。

更新时，修改 `.env` 中的镜像标签后重新拉取。Compose 再执行 `docker compose up -d --wait`；Docker CLI 先用 `docker stop sakuga` 和 `docker rm sakuga` 移除旧容器，再用新镜像执行上述 `docker run`。保留原数据卷和 `secrets/`，不要重新初始化或执行 `docker compose down -v`。配置和备份详见 [Web 自托管指南](docs/web.md)。

## 连接媒体服务器

1. 打开 Sakuga 的「设置 → 服务器」，添加服务器并选择类型。
2. 填写地址和认证信息，先「测试连接」，再「保存」。绿联影视需先在 NAS 上启用媒体库服务并创建专用账号；如使用自签名证书，请按[服务器指南](docs/servers.md)核对指纹。
3. 保存后回到首页或媒体库，即可浏览并播放内容。搜索入口在媒体库内；原生客户端支持在详情页或分集卡片发起离线下载，并在「下载」页管理与离线播放。

Jellyfin 和 Emby 支持服务端转码、画质切换、外部字幕和 Trickplay 预览；飞牛影视、绿联影视、OpenList / AList、WebDAV 与本地目录挂载以原画直播放为主（OpenList、WebDAV 与本地目录支持目录树浏览、同目录 NFO / 封面 / 字幕自动识别，以及默认关闭、按服务器独立开启的 Bangumi / TMDB 手动批量刮削与详情页手动修正；OpenList 额外支持账号/游客/静态令牌、服务端原生搜索与网盘自定义直链头）。续播进度在 Jellyfin、Emby 和飞牛影视同步到服务器（离线观看后联网自动回写），绿联影视、OpenList、WebDAV 与本地目录的进度由 Sakuga 保存（原生版在本机 SQLite，Web 版在网关，支持跨端同步）。查看[完整功能对比、各服务器配置与迁移说明](docs/servers.md)。

## 文档

- [媒体服务器指南](docs/servers.md)：功能对比、七类媒体源配置（含 OpenList / WebDAV / 本地目录挂载）与备份迁移。
- [目录型媒体源元数据刮削与本地缓存](docs/metadata-scraping.md)：Bangumi / TMDB 双源手动批量刮削、代理测试、Clearlogo、相关链接与 SQLite 缓存管理。
- [Web 与 Native 功能对比](docs/platform-comparison.md)：浏览器版与原生客户端的能力差异。
- [Web 自托管](docs/web.md)：Docker 部署、站点密码、上游白名单、Web DLNA 投屏、本地目录挂载、WebGPU 超分与浏览器限制。
- [播放器指南](docs/playback.md)：样式、快捷键、截图、画质、缓冲、字幕、离线下载、DLNA 投屏与视频超分。
- [本地开发与测试](docs/development.md)：SDK、运行、构建与联调入口。
- [打包与发布](docs/release.md)：Android 签名、macOS DMG、Windows 安装包、GitHub Releases 和 Web Docker 镜像。
- [文档索引](docs/README.md)：技术专题、产品官网、早期计划与调研记录。

## 许可与致谢

Sakuga 原创代码采用 [Apache License 2.0](LICENSE)。依赖、字体、着色器和图标继续适用各自条款，见[第三方许可与署名](THIRD_PARTY_NOTICES.md)。感谢 [Kazumi](https://github.com/Predidit/Kazumi) 的开发者和贡献者提供超分辨率实现参考。
