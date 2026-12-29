# Web 自托管（Docker Compose）

[返回项目说明](../README.md) · [本地开发与测试](development.md)

Sakuga Web 使用一个 Docker 镜像和一个容器（Compose 服务 `sakuga`），不再需要内置 Nginx。Dart AOT 网关在同一端口提供 Flutter Web 页面及本地 CanvasKit、hls.js 与按需加载的 anime4k-webgpu，同时保存站点数据、访问媒体服务器并代理图片、字幕和播放请求。浏览器只访问 Sakuga 自己的 origin，不需要媒体服务器开启 CORS，也不会直接请求内网媒体服务器。**Web 不支持 libmpv 或本地离线播放；原生应用不受影响。**

## 第一次启动

需要 Docker Engine / Docker Desktop、Docker Compose v2 和 OpenSSL。可使用 GitHub Packages 预构建镜像，也可从源码构建。两种方式都在仓库根目录运行，并且只在**首次部署**时生成站点口令和独立的存储密钥。

### 使用 GitHub Packages 镜像

到 [仓库的 Packages 页面](https://github.com/foliageSea?tab=packages&repo_name=sakuga)选择 `ghcr.io/foliagesea/sakuga` 已发布的标签。该镜像同时提供 Linux AMD64 / ARM64，必须指定标签，没有 `latest`。请使用支持单容器的 [Compose 配置](../compose.yaml)及其 [GHCR 覆盖文件](../compose.ghcr.yaml)。

运行以下命令（使用 Docker Compose **v2.24.4+**）。把示例中的 `vX.Y.Z` 换成实际标签：

```sh
sh deploy/init-secrets.sh
export SAKUGA_IMAGE_TAG='vX.Y.Z'
docker compose -f compose.yaml -f compose.ghcr.yaml pull
docker compose -f compose.yaml -f compose.ghcr.yaml up --no-build -d --wait
```

私有镜像须先用有包读取权限的账号登录 `ghcr.io`（例如使用带 `read:packages` 的 GitHub PAT classic）；首次发布的新包默认可能是私有的。使用 fork 的镜像时，把 `SAKUGA_IMAGE_REPOSITORY` 设为小写的 `ghcr.io/<owner>/<repository>`，不要附加标签或服务后缀。更新镜像时，改为新的标签再执行 `pull` 和 `up`，不要重新生成密钥。发布约定见 [GitHub 镜像发布](release.md#webdocker-镜像)。

### 从源码构建

首次构建会从 Docker Hub、Flutter、pub.dev、GitHub、npm 和 Google Fonts 下载依赖；启动后不依赖 CDN。在项目根目录执行：

```sh
sh deploy/init-secrets.sh
docker compose up --build -d --wait
```

### 登录与验证

两种部署方式都可以用 `curl -fsS http://127.0.0.1:8080/api/v1/health` 检查就绪状态（修改过端口时请替换）。使用浏览器打开 **http://127.0.0.1:8080**，以秘密目录中的 `site.password`（默认 `deploy/secrets/site.password`）内的一行密码登录，再从「设置 → 服务器」添加媒体服务器，按所选类型输入账号、密码或 API Key。默认站点 origin 是 `127.0.0.1` 而不是 `localhost`。如端口冲突，启动前可设置 `SAKUGA_WEB_PORT=18080`，再访问相应端口。

`SAKUGA_ALLOWED_ORIGINS` 未设置或留空时，添加服务器并测试连接（或点击服务器卡片上的黄色跨站授权警告按钮），如果该地址尚未授权，网页会显示要授权的精确 origin（协议、主机和端口）。核对并确认后，网关先将授权持久化到数据卷，再测试连接，无需改部署配置或重启。授权是站点级的，独立于单个服务器条目；删除服务器条目不会撤销授权。如果需要限制网关访问的地址，设置非空的 `SAKUGA_ALLOWED_ORIGINS` 启用严格模式：只允许部署者列出的 origin，网页不能添加例外。

此版采用**单站点密码、单共享权限域**，没有注册、独立用户、管理员/只读角色或独立观看进度空间。拿到站点密码的人能管理网关上的媒体服务器配置和观看内容；在默认模式下还可以授权新地址。因此只应自己使用，或与可信用户共享站点密码。不同家庭/权限组须各自部署；使用独立的 Compose 项目名（`docker compose -p <名称>`）、密码、加密密钥、卷和 origin。给网关配置权限最小的上游账号，不要复用站点密码。

### 自定义站点密码

站点密码是单行纯文本，不需要 Base64 编码。默认可直接编辑秘密目录下的 `site.password`；也可通过容器环境变量 `SAKUGA_PASSWORD` 直接设置。两种方式不能同时配置：使用环境变量时移除 `SAKUGA_PASSWORD_FILE` 和 `sakuga_password` 挂载，保留独立的 `storage.key`。具体命令见 [README 部署说明](../README.md#web-自托管)。

环境变量里的密码可被有 Docker 管理权限的人查看，因此优先使用文件方式。请限制 `.env` 的读取权限，不要将它提交到 Git。修改密码后，重新创建 `sakuga` 容器使其生效（在原 Compose 命令中加 `up -d --force-recreate sakuga`，沿用原配置文件参数；镜像部署可加 `--no-build`）。

## 配置与持久化

| 配置 | 默认与说明 |
| --- | --- |
| `SAKUGA_WEB_PORT` | `8080`。默认 [compose.yaml](../compose.yaml) 启用 `network_mode: host` 以支持局域网网关发现与 Web DLNA 投屏；若仅需本机回环访问，可移除 `network_mode: host` 并改用 `ports: ["127.0.0.1:${SAKUGA_WEB_PORT:-8080}:8080"]`。 |
| `SAKUGA_PUBLIC_ORIGIN` | 默认 `*`（动态模式，同时支持 HTTP/HTTPS 入口）。固定地址时必须与浏览器实际访问的协议、主机及端口一致，不要填路径。HTTPS 时使用 Secure 会话 Cookie。 |
| `SAKUGA_ALLOWED_ORIGINS` | 未设置或留空（默认）：在网页确认后授权精确 origin。非空：严格模式，只允许部署者指定的 origin，网页不能放宽；例如 `https://jellyfin.example.net,http://192.168.1.22:8096`。用逗号分隔，每项只填协议、主机和端口，不带路径，不支持通配符。媒体服务器部署在子路径下时，在网页填写完整服务地址。 |
| `SAKUGA_ALLOW_LOOPBACK_UPSTREAM` | 默认 `false`。设为 `true` 时允许网关访问回环地址（`127.0.0.1` / `::1` / `localhost`）上的同机媒体服务器（常见于 `network_mode: host` 同机部署）；仍需经过 origin 授权，且继续拦截 `169.254.x.x` 等其他特殊地址。 |
| `SAKUGA_DISCOVERY_ENABLED` | 默认 `true`。启用局域网 UDP 自动发现响应（供原生端在连接网关时自动发现）。公网部署可设为 `false` 关闭。 |
| `SAKUGA_DISCOVERY_PORT` | 默认 `7369`（UDP）。原生客户端局域网发现探测端口。 |
| `SAKUGA_GATEWAY_NAME` | 可选，网关在局域网发现列表中显示的自定义名称（最多 64 字符）。 |
| `SAKUGA_METADATA_PROXY` | 可选，元数据刮削（Bangumi / TMDB API 及外部图片）默认使用的 HTTP 代理地址（如 `http://127.0.0.1:7890`）；也可在网页「设置 → 常规 → 在线元数据刮削」中在线配置与测试。 |
| `SAKUGA_MEDIA_ROOTS` | 可选，逗号分隔的容器内只读本地媒体白名单根目录（如 `/media`），默认关闭。启用后配合只读 bind mount（`- /path/to/media:/media:ro`）即可在 Web 端挂载宿主机媒体目录，并支持同步给原生端远程播放与离线下载。 |
| `SAKUGA_SECRET_DIR` | 默认 `./deploy/secrets`。可指定宿主机上的绝对路径。站点口令 `site.password` 和存储密钥 `storage.key` 只读挂载到运行中的容器，不参与镜像构建，也不会作为 Web 静态文件提供。 |
| `sakuga_data` | Compose 命名卷，挂载到容器的 `/var/lib/sakuga`；保存主 SQLite 数据库（含加密的上游凭据、WebDAV / OpenList 元数据令牌及网页确认的 origin 授权）与公开元数据缓存 `metadata.sqlite3`。 |

镜像内的 `SAKUGA_WEB_ROOT=/opt/sakuga/web` 指向随镜像构建的静态文件。使用 Compose 部署时无须在宿主机设置此变量，也不要把数据卷或秘密挂载到静态目录下。

初始化器只创建新目录，不覆盖旧秘密。默认目录权限为 `0700`、内含两个文件为 `0444`，使本机只有目录所有者可进入，且容器内非 root 用户（UID/GID 10001）能读取单文件挂载。Linux Compose 本地文件秘密通常不支持 uid/gid 映射；若更改权限或使用 ACL、rootless Docker／用户命名空间，需自己确保容器的运行 UID 可读。不要将目录或秘密放进共享路径、Git、镜像或跟踪日志。`storage.key` 是单独生成的、经 Base64 编码的 32 字节随机密钥，**不是**站点密码。备份时停写或使用 SQLite 一致性备份，并将卷和对应的密钥安全保存；丢失密钥无法解密上游凭据。`docker compose down` 保留命名卷；`docker compose down -v` 会删除命名卷，不要用于更新。源码部署用 `docker compose up --build -d --wait` 更新；镜像部署按上面的 GHCR 步骤更新。

### 动态站点地址

新版镜像只需设置 `SAKUGA_PUBLIC_ORIGIN: "*"`，即可同时接受 HTTP 和 HTTPS 入口。写请求仍须提供有效的 Origin，且其主机和端口必须匹配请求的 Host。若浏览器发送 `Sec-Fetch-Site`，它也必须为 `same-origin`。登录时根据浏览器 Origin 为 HTTPS 设置 Secure 会话 Cookie，不读取 `X-Forwarded-*`。不同主机或端口不能共用会话，已登录的写请求还必须使用登录时的协议。

反向代理需要保留原始 Host（含非默认端口）和 Origin，拒绝缺失、重复或非法的 Host，并只接收你控制的域名。外部访问仍建议只开放 HTTPS；HTTP 会以明文传输站点口令和未标记 Secure 的 Cookie。若需要同时保持 HTTP 和 HTTPS 登录，请使用不同主机名（例如内网 IP 和 HTTPS 域名），因为浏览器不按协议或端口划分同名 Cookie。`v0.1.8-build.3` 仍需预先选定一个协议，不能仅靠修改配置启用混合协议。

### 上游地址与 HTTPS

- 网关容器必须能解析并访问已授权的媒体服务器。默认模式与严格模式都继续执行出站地址限制：允许已授权的普通 LAN 地址；回环、链路本地、云元数据及其他特殊地址不允许作为上游，`localhost` 在容器里也不是宿主机。请配置媒体服务器最终地址，尤其是飞牛影视的 HTTPS 地址；网关不会跨 origin 跟随重定向（包括 HTTP 到 HTTPS 的升级）。DNS 解析及连接也受地址策略约束。不要为了连接一个服务而放宽到不相关的 origin。
- 若为 WebDAV / OpenList 服务器启用了[在线元数据刮削](metadata-scraping.md)，网关仅经独立的 HTTPS 出站策略访问 Bangumi / TMDB 官方接口或已配置的自定义反代域名（不混入 `SAKUGA_ALLOWED_ORIGINS`），兼容代理 TUN 模式下 DNS 解析出的 `198.18.0.0/15` fake-ip 地址，远程海报、背景图与 Logo 均通过同源 `/media/` 代理返回浏览器。OpenList 播放遇到第三方网盘跨域 `raw_url` 时，网关自动改走 OpenList 同源 `/p/<path>?sign=...` 代理端点以保持防 SSRF 边界。
- 对上游优先用受信任证书的 HTTPS。内网 HTTP 会以明文在网关与上游之间传输认证信息，仅在受信任隔离网络显式使用。绿联的自签名证书按[服务器指南](servers.md)核验叶证书 SHA-256 指纹后配置；这不会绕过 origin 授权或出站限制。不要关闭 TLS 验证以绕过证书错误。
- 非本机浏览器使用时，把可信的 HTTPS 反向代理放在同一宿主机，指向 `http://127.0.0.1:8080`，设置 `SAKUGA_PUBLIC_ORIGIN=https://sakuga.example.net`。代理整个站点（包括 `/api/v1/` 和 `/media/`）；保留浏览器的 Host / Origin、Cookie、Range、响应状态和长度，不应为 API 或媒体启用响应缓冲、错误页改写或共享缓存，也不要记录含媒体能力令牌的路径/查询。只发布 HTTPS，HTTP 重定向到 HTTPS。不要直接将 Sakuga 的 HTTP 端口公开到局域网或互联网。
- `GET /api/v1/health` 是不需登录的就绪探针，不表示上游媒体服务器正常。其它 API 和媒体响应不进入浏览器/共享 HTTP 缓存；没有应用 Service Worker。静态启动文件和 Flutter engine 使用稳定 URL，需重新验证；仅版本化 hls.js 文件为长期缓存。

## Web 端局域网 DLNA 投屏

容器镜像已内置精简 FFmpeg，在 Compose 启用 `network_mode: host` 时，Web 端可直接通过网关向同一局域网内的 DLNA 渲染设备（仅允许 RFC 1918 私网地址）投屏：

- 支持与原生端一致的沉浸式遥控页、悬浮迷你投屏条、进度拖动、音量/静音、选集、音轨与字幕烧录转码。
- 投屏会话与媒体中继/转码均运行在网关进程内：采用全局单会话模式（新投屏会替换旧投屏），同一网关下的多个浏览器标签页或设备共享遥控器，且**刷新或关闭浏览器不会中断投屏**，重新打开页面会自动接管恢复。

## 宿主机本地目录挂载（`SAKUGA_MEDIA_ROOTS`）

在 `compose.yaml` 中将宿主机媒体目录以只读方式挂载进容器（例如 `- /path/to/media:/media:ro`），并配置 `SAKUGA_MEDIA_ROOTS=/media`（多个路径用英文逗号分隔）：

- 网关在服务端严格校验路径规范化与符号链接，禁止访问白名单根目录之外的任何文件，且仅以只读方式提供目录浏览、NFO/封面/字幕识别、刮削、Range 流式播放与 DLNA 投屏。
- 当 Android / macOS / Windows 原生客户端连接此网关进行同步后，网关挂载的本地目录会自动出现在原生端服务器列表中，支持经同步令牌远程流畅播放及断点续传离线下载。

## 原生客户端同步中心

已部署的 Sakuga Docker 网关可直接作为 Android、macOS 与 Windows 原生客户端的可选私有同步中心，无需额外数据库或第三方云服务：

1. 在原生客户端打开「设置 → 常规 → 网关同步」，点击「连接网关」，应用会自动通过 UDP `7369` 扫描同一局域网内的 Sakuga 网关（点选即可自动填入地址），也可手动填写网关地址（公网要求 HTTPS，局域网可使用 HTTP）、站点密码与设备名称。**若网关部署在 Docker 中且需要局域网自动发现，请在 Compose 配置中启用 `network_mode: host`（并移除 `ports` 映射）**，因为默认的 Docker bridge 网络会隔离局域网 UDP 广播。
2. 网关通过与 Web 登录相同的限流与常量时间校验验证站点密码后，签发独立的设备同步令牌（Bearer Sync Token，服务端仅保存其 SHA-256 哈希于加密存储中，且仅限访问 `/api/v1/sync/*`，不能越权访问 Web 代理接口）。
3. 原生客户端仍直连媒体服务器播放，只在后台按需执行增量双向同步（支持手动「立即同步」以及配置/进度/手动匹配变更与恢复前台时的自动防抖同步）：
   - **服务器配置**：按规范化身份键（服务器类型 + 规范化地址 + 认证方式 + 用户名）跨设备合并名称、自定义目录分类、刮削模式与删除状态；**默认不同步登录凭据**（也不会覆盖本机已登录凭据），需显式开启「同步登录凭据」才双向同步令牌 / API Key。
   - **本地播放进度**：对不回写上游进度的服务器（绿联影视、WebDAV、OpenList 及未来 SMB）按 UTC 时间戳（Last-Write-Wins）双向同步续播位置与已看状态，并与 Web 端共享同一份进度。
   - **手动元数据匹配**：仅同步用户手动锁定的 Bangumi / TMDB 路径绑定与清除记录，不同步大体积自动刮削实体或图片缓存。
4. 在 Web 端的「设置 → 常规 → 已连接同步设备」或原生端的「设备」弹窗中，可随时查看已配对设备并单独吊销任意设备令牌；断开同步不会删除本机已有媒体库、进度或离线缓存。

## 排查后端问题

用 `docker compose logs --tail=100 sakuga` 查看近期日志（镜像部署使用相同的 Compose 配置参数）。API 请求日志保留 Shelf 的时间和请求列，耗时以毫秒显示，格式为 `时间 耗时 ms 方法 [状态码] /api/v1/接口路径`（动态 ID 用占位符替代，如 `/api/v1/servers/:serverId/libraries`）；其他日志使用 `级别: 时间: [组件] [文件:行] 消息`。两者都由容器收集，不写应用日志文件。如果查看工具显示了两个时间，关闭其 Docker 时间戳选项（命令行不加 `--timestamps`），即可只看应用时间。

`SAKUGA_LOG_LEVEL` 默认为 `INFO`，可设为 `FINE`（增加 API 请求摘要和媒体取消信息）、`WARNING` 或 `SEVERE`。成功的健康探针、静态文件和媒体请求不记录。媒体传输开始后出错，客户端可能仍看到原先的 `200` 或 `206`；此时请查看 `Media` 组件日志。同类媒体告警限频，日志行数不代表故障次数。

后端只记录已知接口的路径模板，不记录动态 ID、未知路径内容、查询、头、请求体或未经处理的异常。反向代理也不要记录包含令牌的媒体路径或查询。

## 浏览器和媒体限制

已在 Chromium 上做端到端验证。Safari（含 iOS）和 Firefox 未实测，可按浏览器媒体能力尝试。播放器优先用原生 HLS（例如 Safari），没有原生 HLS 时使用镜像附带的 hls.js 和 MSE。浏览器/系统必须支持视频编码和音频轨道，通常选择 **H.264 + AAC / MP4 或 HLS** 最稳妥。HEVC、AV1、HDR、DTS、TrueHD、多声道音频和 MKV 支持因浏览器、系统与硬件而异；能看见媒体条目不表示能解码。进入播放器后默认暂停，点击左下角的播放键开始。

Jellyfin / Emby 可在媒体服务器启用转码后为不兼容的资源提供适用的流；网关本身不转码。飞牛和绿联主要使用直播放，建议提前准备浏览器能解码的版本。画质选项取决于上游是否提供可用转码。

- **音轨：** Jellyfin / Emby 返回多条音轨时，可在播放器选择「自动选择」或指定轨道。指定音轨需要上游提供转码权限及浏览器可播的 HLS 流；切换会短暂缓冲，并从原位置恢复。
- **字幕：** Jellyfin / Emby 提供的外挂或可提取的内嵌 SRT / WebVTT 可在播放器内切换或关闭，无需重开视频。网关把 SRT 转成 WebVTT；Jellyfin 的可提取内嵌或外挂 ASS / SSA 由 Jellyfin 转成 WebVTT 后供浏览器选用，不保留原始 ASS 排版和特效。字幕默认「自动选择」，按简体、普通中文、繁体的顺序选轨；没有可用中文字幕时不自动开启字幕。仍可手动选轨或关闭。播放器的「字幕样式」可调整字号、背景透明度、垂直位置和阴影，设置保存在当前浏览器。普通文本字幕与原生端共用定位和圆角字幕框；带排版或标记的 WebVTT，以及 iOS 原生全屏，回退到浏览器字幕以保留轨道样式。不支持 ASS / SSA 样式、PGS、VobSub 或烧录切换；飞牛和绿联当前不提供 Web 选轨。
- **视频超分：** 仅在支持 WebGPU 的安全上下文（HTTPS 或本机回环）下，按需懒加载本地 `anime4k-webgpu` 提供 Anime4K 效率／质量两档实时增强（不再提供 WebGL2 锐化回退）。遇到不支持 WebGPU 的环境、iOS 原生全屏或浏览器原生渲染的复杂 WebVTT 字幕时会自动旁路回退到原视频元素，GPU 异常丢失时也会静默回退而不中断播放。
- **截图：** 支持通过控制栏按钮或 `S` 键截取当前视频帧（启用超分时优先截取增强后的画面）与字幕。在支持剪贴板写入的安全上下文中自动复制 PNG；受限时弹出预览窗口，供右键或长按复制，或点击下载 PNG。浏览器原生渲染的 WebVTT 会保留当前字幕文本，但不保留原始 WebVTT 排版标记。

### 局域网 HTTP 启用 WebGPU（桌面 Chrome / Edge）

跨设备访问仍优先建议配置 HTTPS 反向代理。如果仅在受信任的局域网通过纯 HTTP 访问 NAS（例如 `http://192.168.1.22:8080`），且希望在桌面端启用 Anime4K WebGPU（同时也会解锁剪贴板自动复制截图），可在客户端浏览器手动放行该 origin：

1. 在地址栏打开 `chrome://flags/#unsafely-treat-insecure-origin-as-secure`（Edge 为 `edge://flags/#unsafely-treat-insecure-origin-as-secure`）。
2. 在输入框中填写精确 origin（仅协议、主机与端口，不带末尾斜杠，多项用英文逗号分隔），例如 `http://192.168.1.22:8080`。
3. 将开关设为 **Enabled**，点击 **Relaunch** 重启浏览器后重新打开 Sakuga。

该设置仅对当前桌面浏览器生效（移动端浏览器通常不支持），请勿将不可信地址加入此列表。

已用 Jellyfin 12.4.0、Emby 4.9.3.0 和 Chromium 验证音轨及内嵌字幕切换。

见[开发文档](development.md#web-开发与部署验证)了解可重复的 Compose / Chromium 冒烟检查。
