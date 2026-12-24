# Web 与 Native 功能对比

Web 和 Native 共用主要的媒体库功能。两端的差异集中在**播放格式、音轨与字幕、系统集成，以及配置和进度的保存位置**。本文的 Native 指正式发布的 Android、macOS 和 Windows 客户端。

## 媒体库与服务器管理

| 功能 | Web | Native |
| --- | --- | --- |
| 支持的媒体服务器 | Jellyfin、Emby、飞牛影视、绿联影视、WebDAV、OpenList / AList | 同 Web |
| 媒体库浏览、分页、搜索、海报、详情、季／集 | 支持，与 Native 共用页面（全服务器支持拼音全拼/首字母搜索；WebDAV / OpenList 支持自定义目录分类与目录树浏览，OpenList 优先调用服务端原生搜索） | 支持 |
| WebDAV / OpenList 在线元数据刮削 | 支持（默认关闭，按服务器独立开启）；网关 SQLite 缓存、加密令牌与同源图片代理，支持手动修正与单服清缓存 | 支持（默认关闭，按服务器独立开启）；本机 SQLite 缓存、Bangumi / TMDB 双源与手动修正，跟随应用语言 |
| 高级筛选与排序 | Jellyfin／Emby 支持；绿联仅按类型筛选；飞牛、WebDAV 与 OpenList 不支持高级筛选与排序 | 同 Web |
| 手动标记已看／未看 | 全服务器支持（Jellyfin／Emby 同步到上游；飞牛／绿联／WebDAV／OpenList 保存在网关，支持电影、剧集、季、单集及标记至本集已看） | 全服务器支持（Jellyfin／Emby 同步到上游；飞牛／绿联／WebDAV／OpenList 保存在本机） |
| 添加、测试、编辑、切换服务器 | 支持；配置由网关保存，当前选择由各浏览器独立保存 | 支持；配置和当前选择保存在本机 |
| 登录 | 先用共享站点密码登录 Sakuga，再配置上游认证；没有独立的站点用户空间 | 无 Sakuga 站点登录，直接配置上游认证 |
| 配置备份与迁移 | 设置页支持导入／导出 `sakuga-servers.json`（与 Native 互通，默认不导出凭据）；完整站点备份（含进度与授权 origin）请同时备份 Docker 数据卷及存储密钥；可在「设置 → 常规」管理已配对的原生同步设备 | 设置页支持导入／导出 `sakuga-servers.json`（默认不导出凭据），也支持在「设置 → 常规 → 网关同步」可选连接自托管 Sakuga Docker 网关实现服务器配置、绿联／WebDAV／OpenList 本地进度与手动元数据匹配的跨设备双向同步 |
| 部署与连接 | Docker 自托管；浏览器只访问 Sakuga，网关须能访问白名单中的上游 | 安装客户端，由设备直接连接媒体服务器，无需 Sakuga 网关 |

## 播放功能

| 功能 | Web | Native |
| --- | --- | --- |
| 播放、拖动、续播、播放器内选集 | 支持 | 支持 |
| 续播进度 | Jellyfin／Emby／飞牛同步到上游；绿联、WebDAV 与 OpenList 保存在网关，同一站点共享 | Jellyfin／Emby／飞牛同步到上游（离线播放联网自动回写）；绿联、WebDAV 与 OpenList 保存在本机 |
| 原画直放 | 取决于浏览器的容器和编码支持；H.264 + AAC 的 MP4 或 HLS 通常最稳妥 | 使用 media_kit／libmpv，通常支持更多容器和编码 |
| 服务端转码与画质切换 | Jellyfin／Emby 支持；直放遇到特定解码或格式错误时可尝试自动回退到上游转码。网关本身不转码 | Jellyfin／Emby 支持手动切换画质；直放失败不会自动重试转码 |
| 外挂及内嵌文本字幕 | Jellyfin／Emby 支持上游提供或可提取的 SRT／WebVTT；SRT 由网关转成 WebVTT | 支持 SRT／VTT 等文本字幕，普通文本字幕可调整样式 |
| ASS／SSA 与图形字幕 | Jellyfin 可将可提取的 ASS／SSA 转成 WebVTT；不支持原始特效与图形字幕 | 支持原生渲染，具体取决于片源和轨道 |
| 内嵌音轨切换 | Jellyfin／Emby 支持；显式选轨要求上游可提供 HLS，并从当前位置重开视频 | 支持播放器内直接切换片源音轨 |
| 视频超分（Anime4K / ArtCNN / FSRCNNX） | 支持：WebGPU（HTTPS / 本机）提供 Anime4K 效率／质量；纯 HTTP 或无 WebGPU 自动回退 WebGL2 锐化 | 支持 Anime4K、ArtCNN、FSRCNNX 的效率／质量档位 |
| 倍速播放与画面比例 | 支持倍速与画面比例切换 | 支持倍速、画面比例切换与移动端长按 2x／3x 加速 |
| Trickplay 缩略图预览与章节栏 | Jellyfin／Emby 支持 | Jellyfin／Emby 支持 |
| 实时播放信息（Stats for Nerds） | 支持 | 支持（含硬解与渲染器信息） |
| 播放缓冲容量设置 | 不提供 | 支持 32／128／256 MiB |
| 播放器亮度手势 | 不提供 | Android 支持 |
| 带字幕截图 | 支持；优先复制到剪贴板，受限时弹出预览以手动复制或下载 PNG | Android 保存到相册；macOS 复制到剪贴板；Windows 不提供 |
| 离线下载 | 不支持 | 支持（原画直链及 Jellyfin／Emby 转码缓存、封面/缩略图/背景图与字幕本地化、离线详情页与进度回写；Android 支持前台服务） |
| 局域网 DLNA 投屏 | 不支持 | 支持（SSDP 发现、沉浸遥控页与悬浮迷你投屏条、本机续播接力、内置局域网中继代理与 HLS 字幕烧录协商；Android 支持前台服务） |

**怎么选：** 如果主要是跨设备浏览和续播，片源与浏览器兼容，或者 Jellyfin／Emby 能转码，Web 通常够用。需要离线下载、局域网 DLNA 投屏、保留 ASS 字幕样式、在不重开视频的情况下切换音轨、使用 Anime4K / ArtCNN / FSRCNNX，或希望尽量直放而不依赖转码，优先选 Native。Web 已在 Chromium 上做过端到端验证，Safari 和 Firefox 未实测。

相关文档：[媒体服务器指南](servers.md#功能对比) · [播放器指南](playback.md) · [Web 自托管与浏览器限制](web.md#浏览器和媒体限制)
