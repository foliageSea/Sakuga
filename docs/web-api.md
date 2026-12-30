# Web 网关接口

[部署与配置](web.md) · [文档索引](README.md)

Docker 部署中，同一个 Dart 网关提供 Flutter Web 静态文件，以及同源的 `/api/v1`（JSON）和 `/media/`（资源）接口。原生客户端播放不依赖网关，但可按需连接 `/api/v1/sync/*` 将自托管网关作为私有双向同步中心。此接口用于同版本前后端与原生同步，不是面向第三方客户端的稳定公开 API。

## 登录与错误

| 方法、路径（相对 `/api/v1`） | 请求 → 响应 |
| --- | --- |
| `GET /health` | 无需认证 → `{ok: true, service: "sakuga-gateway", protocolVersion: 1, id, name?}` |
| `GET /auth/session` | 无需认证 → `{authenticated: boolean}` |
| `POST /auth/login` | `{password}` → `{authenticated: true}`，设置 HttpOnly 会话 Cookie |
| `POST /auth/logout` | 204，撤销会话和已分配的资源 |

其他接口需要有效的会话 Cookie。写请求必须附带与部署配置一致的 `Origin`；有正文时使用 `Content-Type: application/json`。错误响应为 `{error: "code"}`，例如 `siteAuth`（站点会话需登录）、`auth`（上游认证失败）、`conflict`（编辑版本过期）、`forbidden`（不允许的站点 Origin 或上游）、`certificate`、`timeout`、`rateLimited` 或 `unsupported`。错误不包含原始上游响应。

## 服务器与浏览

- `GET /servers` 返回可用服务器列表；`POST /servers` 新增；`PATCH /servers/{id}` 编辑；`DELETE /servers/{id}?revision=N` 删除（删除 WebDAV / OpenList 服务器时同步清理其元数据缓存）。响应记录包含 `id/name/type/baseUrl/username/authMode/configured/revision/userId`，绿联还返回可选的证书指纹，WebDAV / OpenList 返回 `webDavMetadataMode`（`off` / `auto` / `bangumi` / `tmdb`）。编辑请求用现有 `revision` 避免覆盖并发更新。
- 创建／编辑／`POST /servers/test` 发送显示名、服务器类型、地址、认证方式及认证所需字段；测试不保存。账号模式下显式发送空 `password` 表示使用无密码账号（WebDAV / OpenList 用户名留空表示匿名/游客模式），而编辑时省略该字段才表示保留已有会话。Jellyfin API Key 模式用测试结果里的 `users` 选择并绑定用户；OpenList 静态令牌模式（`authMode: "apiKey"`）直接绑定 `/api/me` 返回的用户；后续媒体操作只使用后端绑定的上游用户。站点口令、上游账号密码、令牌和 API Key 均不作为服务器记录返回。
- `POST /servers/fingerprint` 接收 `{baseUrl}`，返回 `{fingerprint}`。指纹读取不会验证证书身份；应独立核对再保存。
- `POST /servers/export` 接收 `{includeCredentials: boolean}`，返回与原生端兼容的 `sakuga-server-config` v1 JSON 文件；默认不导出凭据，仅在显式开启时包含 API Key 或访问令牌。`POST /servers/import` 接收不超过 1 MiB 的 `sakuga-server-config` v1 JSON 正文，跳过已存在的重复项，校验新增条目的出站 origin 策略后追加保存，返回 `{added, skipped}`；未含凭据（或未绑定用户的 Jellyfin API Key）的条目导入后需在设置中编辑补全登录或用户绑定。
- 服务器路径下提供 `GET /users`、`/libraries`、`/libraries/{id}/items`、`/libraries/{id}/genres`、`/libraries/{id}/years`、`/items/{id}`、`/series/{id}/seasons`、`/series/{id}/episodes`、`/search?term=…`、`/resume`、`/latest`、`/random`。分页保留 `totalRecordCount`、`hasMore`、`nextStartIndex`（无对应信息时可为 null）。所有服务器类型均支持 `PUT /items/{id}/played`，请求为 `{played: boolean}`（Jellyfin／Emby 同步到上游，其余服务器写入网关进度存储）。

## 播放与资源

`POST /servers/{id}/items/{itemId}/playback` 可传 `startPositionMs`、`maxStreamingBitrate`、`maxVideoHeight`、`forceTranscode`。Jellyfin／Emby 还可传 `mediaSourceId` 以保持同一媒体源，以及非负整数 `audioStreamIndex` 指定音轨（必须同时传 `mediaSourceId`）。音轨索引来自该媒体源，不是列表下标。只传 `mediaSourceId` 而省略索引表示跟随上游默认选择；显式选轨要求上游协商出包含该音轨的兼容 HLS，不支持时返回 `unsupported`。

响应包含 `sessionId`、同源 `url`、`format`（`file` 或 `hls`）、`playMethod`、`subtitles` 及三个整数毫秒字段：

- `initialPositionMs`：上游时间轴中的目标位置。
- `startPositionMs`：对浏览器媒体元素应用的初始 seek 位置。
- `positionOffsetMs`：把媒体元素的当前时间转换为上游时间轴时累加的偏移。

Jellyfin／Emby 响应可附带 `mediaSourceId`、`audioTracks`（条目含 `index`，可附 `title`、`language`）和 `activeAudioStreamIndex`。无法确认实际音轨时不返回选中索引。字幕项包含同源 `url`，可附 `title`、`language`、原流 `index` 和 `embedded`（是否内嵌）；重开播放时按媒体源与原流索引匹配字幕，但需使用新会话的 `url`。

`POST /playback/{id}/events` 接收 `{seq, event, positionMs, paused, completed, failed, volume}`。先发送 `started`，之后可发 `progress`、`paused` 或 `stopped`。重复或更早的序号不重复写入；关闭会话可发 `stopped`，未起播可用 `DELETE /playback/{id}` 释放。浏览器异常关闭时，以最后成功收到的快照为准，后台清理过期播放。

图片、影片、字幕和 HLS 的下级资源使用不透明的 `/media/…` URL，绑定发起请求的站点会话。有认证的 `GET/HEAD` 可访问，不提供接受任意 URL 的代理。文件流支持单段 HTTP Range；转换后的清单和字幕不接受字节范围。不要记录或向其他站点分享这些资源地址。

## 目录型媒体源在线元数据（OpenList / WebDAV / 本地挂载）

| 方法、路径（相对 `/api/v1`） | 说明 |
| --- | --- |
| `GET /metadata/settings` | 返回令牌配置状态（不回传明文令牌）、自定义反代地址、HTTP 代理（含 `envProxyConfigured` 标记）及当前缓存统计（作品数 / 路径绑定数） |
| `PUT /metadata/settings` | 更新加密保存的 TMDB / Bangumi 令牌、可选自定义 API / 图片反代地址与 HTTP 代理 `proxyUrl`（亦可通过环境变量 `SAKUGA_METADATA_PROXY` 设置默认代理） |
| `POST /metadata/test` | 使用请求体中的临时参数或已保存配置测试 Bangumi / TMDB 连通性，返回各数据源测试结果 |
| `DELETE /metadata/cache` | 清空全部元数据缓存与路径绑定 |
| `POST /servers/{id}/metadata/search` | 按关键词与媒体类型搜索 Bangumi / TMDB 候选条目（用于详情页手动匹配） |
| `PUT /servers/{id}/metadata/binding` | 为指定路径锁定手动匹配条目并刷新实体缓存 |
| `DELETE /servers/{id}/metadata/binding` | 清除指定路径的手动/自动绑定 |
| `DELETE /servers/{id}/metadata/cache` | 清空单台服务器的路径绑定，并回收无引用的孤立作品与分集缓存 |
| `POST /servers/{id}/metadata/scrape` | 主动触发后台批量刮削当前服务器或指定媒体库（可选 `{libraryId?, forceRefresh?}`），返回当前进度快照 |
| `GET /servers/{id}/metadata/scrape` | 查询当前服务器的批量刮削进度（`running` / `completed` / `total` / `matched` / `cancelled`） |
| `DELETE /servers/{id}/metadata/scrape` | 取消当前服务器的批量刮削任务，返回 204 |

## 局域网 DLNA 投屏（`/api/v1/cast/*`）

需已登录 Web 会话 Cookie 与合法 `Origin`；DLNA 设备发现与控制仅限私网单播（RFC 1918）设备，媒体中转由网关侧 `LanCastProxy` 与内置 FFmpeg 完成：

| 方法、路径（相对 `/api/v1`） | 说明 |
| --- | --- |
| `POST /cast/discover` | 通过 SSDP 扫描局域网 DLNA 渲染器并缓存合法私网设备，返回 `{devices}` |
| `GET /cast/session` | 返回当前活跃投屏会话快照（`{session, ffmpegAvailable}`）。会话中的 `phase` 表示投屏阶段，`failure` 表示失败原因，`positionMs` 为显示位置，`confirmedMs` 为最后确认的进度，`canTranscode` 表示兼容模式是否可用 |
| `POST /cast/session` | 启动投屏 `{serverId, itemId, deviceUdn, startPositionMs?, seriesId?, autoNext?, allowTranscode?}` |
| `POST /cast/session/control` | 控制当前投屏（`play` / `pause` / `toggle` / `seek` / `volume` / `mute` / `switchDevice` / `selectEpisode` / `next` / `previous` / `selectAudio` / `selectSubtitle` / `retry` / `compatible`） |
| `DELETE /cast/session` | 停止投屏并释放 FFmpeg 转码与局域网代理资源，返回 204 |

投屏会话的可选 `diagnostics` 字段包含片源的 `video`、`audio`、`resolution`、`bitrate` 及转码后的 `outputVideo`、`outputAudio`、`outputResolution`、`outputBitrate`。码率单位为 bit/s。`speed` 为实时转码倍速，`encoder` 为视频编码器或 `copy`，`subtitleMode` 为字幕处理方式，`upstream` 表示上游转码，`attempts` 为自动回退次数。未知指标省略。

## 原生客户端同步（`/api/v1/sync/*`）

原生端使用独立的设备同步令牌（`Authorization: Bearer <token>`），与 Web 会话 Cookie 隔离：同步令牌仅允许访问 `/api/v1/sync/*`，不能访问 Web 媒体代理或其他接口；服务端在 `EncryptedStore` 中仅存储令牌的 SHA-256 哈希。

| 方法、路径（相对 `/api/v1`） | 鉴权 | 说明 |
| --- | --- | --- |
| `POST /sync/tokens` | 站点密码（原生配对，复用登录限流，无需浏览器 `Origin`）或 Web 会话 | 签发设备同步令牌，请求 `{password?, deviceName}`，返回 `{device, token}`（明文令牌仅返回一次） |
| `GET /sync/tokens` | Bearer 同步令牌或 Web 会话 | 列出已配对同步设备（`id` / `deviceName` / `createdAtMs` / `lastUsedAtMs` / `current`） |
| `DELETE /sync/tokens/{tokenId}` | Bearer 同步令牌或 Web 会话 | 吊销指定设备同步令牌，返回 204 |
| `GET /sync/status` | Bearer 同步令牌 | 返回当前设备信息、网关 `serverVersion` 与服务器／进度／手动绑定统计 |
| `POST /sync/exchange` | Bearer 同步令牌 | 单次原子增量双向同步（正文上限 2 MiB）：按 `sinceVersion` 交换服务器配置（按规范化 `syncKey` 对齐，凭据默认不传输；网关本地挂载自动携带 `gatewayServerId`/`gatewayInstanceId` 下发给 Native 客户端）、本地进度型服务器（绿联／WebDAV／OpenList／本地挂载）播放进度与 `manual` 手动元数据绑定，冲突按 UTC `updatedAtMs`（Last-Write-Wins）裁决并传播删除墓碑 |
| `GET /local-roots` | 会话 Cookie 或 Bearer 同步令牌 | 返回网关是否启用本地挂载（`SAKUGA_MEDIA_ROOTS`）及已规范化的只读白名单根目录列表 |

### Bearer 同步令牌远程媒体访问

已配对的 Native 客户端可使用 `Authorization: Bearer <sync_token>` 直接访问 `/api/v1/servers/:id/*`、`/api/v1/playback/*`、`/media/*` 及 `/api/v1/servers/:id/metadata/*`，用于远程浏览、播放、离线缓存下载和刮削网关挂载的本地媒体库（管理类写入接口仍仅限 Web 会话 Cookie）。撤销同步令牌会立即吊销其关联的所有播放租约与媒体句柄。
