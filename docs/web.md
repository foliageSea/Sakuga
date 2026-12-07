# Web 自托管（Docker Compose）

[返回项目说明](../README.md) · [本地开发与测试](development.md)

Sakuga Web 使用一个 Docker 镜像和一个容器（Compose 服务 `backend`），不再需要内置 Nginx。Dart AOT 网关在同一端口提供 Flutter Web 页面及本地 CanvasKit、hls.js，同时保存站点数据、访问媒体服务器并代理图片、字幕和播放请求。浏览器只访问 Sakuga 自己的 origin，不需要媒体服务器开启 CORS，也不会直接请求内网媒体服务器。**Web 不支持 Anime4K、libmpv 或本地离线播放；原生应用不受影响。**

## 第一次启动

需要 Docker Engine / Docker Desktop、Docker Compose v2 和 OpenSSL。可使用 GitHub Packages 预构建镜像，也可从源码构建。两种方式都在仓库根目录运行，并且只在**首次部署**时生成站点口令和独立的存储密钥。从旧版升级请按[迁移步骤](#从旧版双容器部署升级)保留现有数据和秘密。

### 使用 GitHub Packages 镜像

到 [仓库的 Packages 页面](https://github.com/foliageSea?tab=packages&repo_name=sakuga)选择 `ghcr.io/foliagesea/sakuga` 已发布的标签。该镜像同时提供 Linux AMD64 / ARM64，必须指定标签，没有 `latest`。请使用支持单容器的 [Compose 配置](../compose.yaml)及其 [GHCR 覆盖文件](../compose.ghcr.yaml)；旧版仅发布到两个旧包的标签不能直接用于新镜像。

运行以下命令（使用 Docker Compose **v2.24.4+**）。把示例中的 `vX.Y.Z` 和媒体服务器地址换成实际值：

```sh
sh deploy/init-secrets.sh
export SAKUGA_ALLOWED_ORIGINS='https://jellyfin.example.net,http://192.168.1.22:8096'
export SAKUGA_IMAGE_TAG='vX.Y.Z'
docker compose -f compose.yaml -f compose.ghcr.yaml pull
docker compose -f compose.yaml -f compose.ghcr.yaml up --no-build -d --wait
```

私有镜像须先用有包读取权限的账号登录 `ghcr.io`（例如使用带 `read:packages` 的 GitHub PAT classic）；首次发布的新包默认可能是私有的。使用 fork 的镜像时，把 `SAKUGA_IMAGE_REPOSITORY` 设为小写的 `ghcr.io/<owner>/<repository>`，不要附加标签或服务后缀。已使用单容器的实例更新时，改为新的标签再执行 `pull` 和 `up`，不要重新生成密钥。发布约定见 [GitHub 镜像发布](release.md#webdocker-镜像)。

### 从源码构建

首次构建会从 Docker Hub、Flutter、pub.dev、GitHub、npm 和 Google Fonts 下载依赖；启动后不依赖 CDN。在项目根目录执行：

```sh
sh deploy/init-secrets.sh
export SAKUGA_ALLOWED_ORIGINS='https://jellyfin.example.net,http://192.168.1.22:8096'
docker compose up --build -d --wait
```

### 登录与验证

两种部署方式都可以用 `curl -fsS http://127.0.0.1:8080/api/v1/health` 检查就绪状态（修改过端口时请替换）。把示例地址改成实际的上游 origin；也可以先不设置白名单，启动后仍可登录，但不能配置媒体服务器。使用浏览器打开 **http://127.0.0.1:8080**，以秘密目录中的 `site.password`（默认 `deploy/secrets/site.password`）内的一行密码登录，再从「设置 → 服务器」添加媒体服务器，按所选类型输入账号、密码或 API Key。默认站点 origin 是 `127.0.0.1` 而不是 `localhost`。如端口冲突，启动前可设置 `SAKUGA_WEB_PORT=18080`，再访问相应端口。

此版采用**单站点密码、单共享权限域**，没有注册、独立用户、管理员/只读角色或独立观看进度空间。拿到站点密码的人能管理网关上的媒体服务器配置和观看内容；只在自己或互相信任的人之间共享。不同家庭/权限组须各自部署；使用独立的 Compose 项目名（`docker compose -p <名称>`）、密码、加密密钥、卷和 origin。给网关配置权限最小的上游账号，不要复用站点密码。

## 从旧版双容器部署升级

旧版由 `web`（Nginx）占用宿主机端口，新版改由 `backend` 监听，切换时会短暂中断服务。

1. **确认项目和备份。** 沿用旧版的 Compose 项目名（未自定义时为 `sakuga`）；确认旧版 `backend` 使用的实际数据卷（通常为 `<项目名>_sakuga_data`），并用停写或 SQLite 一致性备份方式备份它。保留原 `.env`、命令行环境变量或 `--env-file`、定制覆盖文件、站点密码及对应的 `storage.key`，不要改变 `SAKUGA_PUBLIC_ORIGIN`、宿主机端口或上游白名单。按本指南配置的外部 HTTPS 代理仍指向原回环地址；若自定义代理直接使用旧 `web` 的 Docker 网络地址，需要改指向新服务。若换了工作目录，确认 `SAKUGA_SECRET_DIR` 仍解析到原来的秘密目录；可用绝对路径。保留旧版 Compose 文件、对应源码或镜像标签，以便回退。**不要运行初始化脚本或 `docker compose down -v`。**
2. **准备新版并核对旧容器。** 在新版目录中设置 `project`，必须用原部署的项目名；下面的命令以默认项目为例。确认列表中的 `web` 和 `backend` 属于要迁移的实例，且 `web` 是原来发布端口的服务。可用 `docker inspect` 核对容器的 Compose 项目和服务标签、旧网关的挂载。`--remove-orphans` 会删除同一项目下不在新配置中的服务；若该项目还有自定义服务，要先把应保留的服务纳入新配置，不要直接清理。

   ```sh
   project=sakuga  # 必须与原部署项目名一致
   docker compose ls
   docker ps -a --filter "label=com.docker.compose.project=$project" \
     --format 'table {{.ID}}\t{{.Names}}\t{{.Label "com.docker.compose.service"}}\t{{.Ports}}'
   ```

   为缩短停机时间，先拉取新版镜像或执行源码构建。使用 GHCR 时先设置实际发布的 `SAKUGA_IMAGE_TAG`，再运行 `docker compose -p "$project" -f compose.yaml -f compose.ghcr.yaml pull`；源码部署用 `docker compose -p "$project" build`。若此前使用了额外的配置文件或 `--env-file`，请在各条 Compose 命令中继续带上迁移后的配置与原环境文件。可先用同一组参数运行 Compose 的 `config` 子命令，确认新版仍引用同一个数据卷和原秘密文件。
3. **释放端口后切换。** 若旧 `web` 还在运行，用旧版配置和原项目名执行 Compose 的 `stop web`；若已换成新版配置，则用 `docker stop` 停止上一步核对过的旧 `web` 容器（传它的容器 ID）。这样可避免新版 `backend` 因端口被占用而启动失败。然后在同一项目部署新版；`--remove-orphans` 会移除旧 `web` 容器而不删除数据卷。在下列两条命令中选择一种：

   ```sh
   # GHCR 镜像
   docker compose -p "$project" -f compose.yaml -f compose.ghcr.yaml up --no-build -d --wait --remove-orphans
   # 或：已在上一步完成源码构建
   docker compose -p "$project" up --no-build -d --wait --remove-orphans
   ```

   运行 `docker compose -p "$project" ps`（使用同一组配置参数），确认 `backend` 健康，再用上面的容器列表命令确认旧 `web` 已移除。从原站点地址打开页面，验证能用原密码登录、看到已有媒体服务器并播放。升级时正在进行的播放或登录会话可能中断，请重新登录或打开播放器。

**回退：** 先停止新版 `backend` 释放端口、停止对数据卷的写入。恢复旧版的 Compose 文件和配置；GHCR 部署拉取原标签的两个旧镜像，源码部署用旧版源码重新构建。用原项目名、环境及秘密重新执行旧版的启动命令。不要让新旧网关同时打开同一个卷；如果旧版不能读取新版写入的数据，先停止服务，再从升级前的备份恢复数据卷及对应的 `storage.key`。恢复旧备份会丢失升级后的写入。

## 配置与持久化

| 配置 | 默认与说明 |
| --- | --- |
| `SAKUGA_WEB_PORT` | `8080`，只发布在宿主机 IPv4 回环（`127.0.0.1`），映射到容器的 `8080`。页面、API 和媒体共用此端口。 |
| `SAKUGA_PUBLIC_ORIGIN` | `http://127.0.0.1:<端口>`。必须与浏览器实际访问的 scheme、主机及端口一致；不要填路径。HTTPS 时使用 Secure 会话 Cookie。 |
| `SAKUGA_ALLOWED_ORIGINS` | 默认空，拒绝访问所有上游。逗号分隔精确的 scheme、主机及端口；不支持通配符。媒体服务器部署在子路径下时，白名单只填 origin，UI 中填完整服务地址。 |
| `SAKUGA_SECRET_DIR` | 默认 `./deploy/secrets`。可指定宿主机上的绝对路径。站点口令 `site.password` 和存储密钥 `storage.key` 只读挂载到运行中的容器，不参与镜像构建，也不会作为 Web 静态文件提供。 |
| `sakuga_data` | Compose 命名卷，挂载到容器的 `/var/lib/sakuga`；保存 SQLite 数据（含加密的上游凭据）及站点数据。 |

镜像内的 `SAKUGA_WEB_ROOT=/opt/sakuga/web` 指向随镜像构建的静态文件。使用 Compose 部署时无须在宿主机设置此变量，也不要把数据卷或秘密挂载到静态目录下。

初始化器只创建新目录，不覆盖旧秘密。默认目录权限为 `0700`、内含两个文件为 `0444`，使本机只有目录所有者可进入，且容器内非 root 用户（UID/GID 10001）能读取单文件挂载。Linux Compose 本地文件秘密通常不支持 uid/gid 映射；若更改权限或使用 ACL、rootless Docker／用户命名空间，需自己确保容器的运行 UID 可读。不要将目录或秘密放进共享路径、Git、镜像或跟踪日志。`storage.key` 是单独生成的、经 Base64 编码的 32 字节随机密钥，**不是**站点密码。备份时停写或使用 SQLite 一致性备份，并将卷和对应的密钥安全保存；丢失密钥无法解密上游凭据。`docker compose down` 保留命名卷；`docker compose down -v` 会删除命名卷，不要用于升级或回退。已使用单容器的源码部署用 `docker compose up --build -d --wait` 更新；镜像部署按上面的 GHCR 步骤更新。

### 上游地址与 HTTPS

- 网关容器必须能解析并访问白名单中的媒体服务器。允许明确配置的普通 LAN 地址；回环、链路本地、云元数据及其他特殊地址不允许作为上游，`localhost` 在容器里也不是宿主机。请配置媒体服务器最终地址，尤其是飞牛影视的 HTTPS 地址；网关不会跨 origin 跟随重定向（包括 HTTP 到 HTTPS 的升级）。DNS 解析及连接也受地址策略约束。不要为了连接一个服务而放宽到不相关的 origin。
- 对上游优先用受信任证书的 HTTPS。内网 HTTP 会以明文在网关与上游之间传输认证信息，仅在受信任隔离网络显式使用。绿联的自签名证书按[服务器指南](servers.md)核验叶证书 SHA-256 指纹后配置；这不会绕过地址白名单。不要关闭 TLS 验证以绕过证书错误。
- 非本机浏览器使用时，把可信的 HTTPS 反向代理放在同一宿主机，指向 `http://127.0.0.1:8080`，设置 `SAKUGA_PUBLIC_ORIGIN=https://sakuga.example.net`。代理整个站点（包括 `/api/v1/` 和 `/media/`）；保留浏览器的 Host / Origin、Cookie、Range、响应状态和长度，不应为 API 或媒体启用响应缓冲、错误页改写或共享缓存，也不要记录含媒体能力令牌的路径/查询。只发布 HTTPS，HTTP 重定向到 HTTPS。不要直接将 Sakuga 的 HTTP 端口公开到局域网或互联网。
- `GET /api/v1/health` 是不需登录的就绪探针，不表示上游媒体服务器正常。其它 API 和媒体响应不进入浏览器/共享 HTTP 缓存；没有应用 Service Worker。静态启动文件和 Flutter engine 使用稳定 URL，需重新验证；仅版本化 hls.js 文件为长期缓存。

## 排查后端问题

用 `docker compose logs --tail=100 backend` 查看近期日志（镜像部署使用相同的 Compose 配置参数）。API 请求日志保留 Shelf 的时间和请求列，耗时以毫秒显示，格式为 `时间 耗时 ms 方法 [状态码] /api/v1/接口路径`（动态 ID 用占位符替代，如 `/api/v1/servers/:serverId/libraries`）；其他日志使用 `级别: 时间: [组件] [文件:行] 消息`。两者都由容器收集，不写应用日志文件。如果查看工具显示了两个时间，关闭其 Docker 时间戳选项（命令行不加 `--timestamps`），即可只看应用时间。

`SAKUGA_LOG_LEVEL` 默认为 `INFO`，可设为 `FINE`（增加 API 请求摘要和媒体取消信息）、`WARNING` 或 `SEVERE`。成功的健康探针、静态文件和媒体请求不记录。媒体传输开始后出错，客户端可能仍看到原先的 `200` 或 `206`；此时请查看 `Media` 组件日志。同类媒体告警限频，日志行数不代表故障次数。

后端只记录已知接口的路径模板，不记录动态 ID、未知路径内容、查询、头、请求体或未经处理的异常。反向代理也不要记录包含令牌的媒体路径或查询。

## 浏览器和媒体限制

已在 Chromium 上做端到端验证。Safari（含 iOS）和 Firefox 未实测，可按浏览器媒体能力尝试。播放器优先用原生 HLS（例如 Safari），没有原生 HLS 时使用镜像附带的 hls.js 和 MSE。浏览器/系统必须支持视频编码和音频轨道，通常选择 **H.264 + AAC / MP4 或 HLS** 最稳妥。HEVC、AV1、HDR、DTS、TrueHD、多声道音频和 MKV 支持因浏览器、系统与硬件而异；能看见媒体条目不表示能解码。进入播放器后默认暂停，点击左下角的播放键开始。

Jellyfin / Emby 可在媒体服务器启用转码后为不兼容的资源提供适用的流；网关本身不转码。飞牛和绿联主要使用直播放，建议提前准备浏览器能解码的版本。画质选项取决于上游是否提供可用转码。

- **音轨：** Jellyfin / Emby 返回多条音轨时，可在播放器选择「自动选择」或指定轨道。指定音轨需要上游提供转码权限及浏览器可播的 HLS 流；切换会短暂缓冲，并从原位置恢复。
- **字幕：** Jellyfin / Emby 提供的外挂或可提取的内嵌 SRT / WebVTT 可在播放器内切换或关闭，无需重开视频。网关把 SRT 转成 WebVTT。不支持 ASS / SSA 样式、PGS、VobSub 或烧录切换；飞牛和绿联当前不提供 Web 选轨。

已用 Jellyfin 12.4.0、Emby 4.9.3.0 和 Chromium 验证音轨及内嵌字幕切换。

见[开发文档](development.md#web-开发与部署验证)了解可重复的 Compose / Chromium 冒烟检查。
