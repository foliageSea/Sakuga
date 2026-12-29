# 轻量级 TMDB / Bangumi 刮削与本地元数据缓存

本文档记录 Sakuga 为 **OpenList / AList**、**WebDAV** 与 **本地目录挂载**（架构兼容未来 **SMB**）目录型媒体源提供的轻量级在线元数据刮削与统一本地 SQLite 缓存设计与实现。

## 1. 设计原则与边界

Sakuga 是客户端而非重型媒体服务器，刮削能力坚持以下边界：

- **按服务器独立开关，默认关闭**：每台目录型媒体服务器默认关闭在线刮削（不向外发送文件名或目录名）；由用户在「设置 → 服务器 → 添加 / 编辑服务器」中按需开启并选择刮削源（`自动` / `Bangumi` / `TMDB`）。
- **显式手动触发、只读无侵入**：不在目录浏览时静默发起全盘刮削，不向用户存储目录写回 `.nfo` 文件；由用户在「媒体库」右上角主动点击刮削按钮，在实时进度弹窗中选择「仅补缺」或「全量刮削」执行，并支持随时取消。
- **开箱即用的双源策略与代理测试**：
  - **Bangumi v0** 开箱即用（无需 API Key，仅需规范 `User-Agent`，可选个人 Access Token）。
  - **TMDB v3** 可选填（在「设置 → 常规 → 在线元数据刮削 → 令牌与反代」填写，自动识别 32 位 v3 API Key 与 v4 JWT Read Access Token，支持自定义 API / 图片反代域名与 **HTTP 代理**，内置「测试」按钮验证 Bangumi / TMDB 连通性），配置后自动启用双源融合与 Clearlogo / 横版背景图补全。
  - 详情页自动为已刮削的条目展示 **TMDB / Bangumi 相关链接**，点击可直接跳转到对应作品页。
- **统一 SQLite 底座**：Native 端引入 `sqlite3`（零 `build_runner` 代码生成），与 `backend` 共享元数据表结构与 DAO，并将 Native 端**本地播放进度**与**离线下载索引**统一迁入 `sakuga.db`。

### 元数据优先级金字塔

高优先级字段覆盖低优先级字段，缺失字段由低优先级补齐：

1. **用户手动锁定（`manual`）**：在详情页手动搜索并绑定的 Bangumi / TMDB 条目，永久生效直到清除。
2. **本地 NFO 与本地图片**：同目录的 `tvshow.nfo` / `movie.nfo` / `<视频名>.nfo` 及本地 `poster.*` / `backdrop.*`。
3. **SQLite 在线刮削缓存（`auto`）**：仅补充缺失的元数据或背景图。
4. **文件名 / 目录名解析兜底**：离线或未命中时仍可正常浏览与播放。

---

## 2. 统一本地 SQLite 存储架构

### 2.1 数据库位置与初始化

- **Native 端**：统一存储于 `getApplicationSupportDirectory()/sakuga.db`（与 Android 外置存储中的大体积下载视频分离，避免外置存储 WAL 锁异常）。
- **Web 网关端**：在 `/var/lib/sakuga` 下维护 `metadata.sqlite3` 存放公开刮削缓存；用户填入的 TMDB / Bangumi Token 继续存于现有的 `EncryptedStore` 加密存储。
- **初始化 PRAGMA**：
  - `PRAGMA journal_mode = WAL;`
  - `PRAGMA synchronous = NORMAL;`
  - `PRAGMA foreign_keys = ON;`
  - `PRAGMA busy_timeout = 5000;`
- **Web 隔离**：`packages/sakuga_media/lib/data/metadata/metadata_store.dart` 为纯 Dart 接口（Web 安全）；SQLite DAO 独立于 `sqlite_metadata_store.dart`，仅由 Native IO 与 `backend` 导入。

### 2.2 Schema v1 表结构

```sql
-- 元数据/迁移标记表
CREATE TABLE app_meta (
  key   TEXT PRIMARY KEY,
  value TEXT NOT NULL
);

-- 1. 本地播放进度（替代 SharedPreferences 进度与待同步队列）
CREATE TABLE playback_progress (
  server_id       TEXT NOT NULL,
  user_id         TEXT NOT NULL,
  item_id         TEXT NOT NULL,
  position_ticks  INTEGER NOT NULL,
  played          INTEGER NOT NULL DEFAULT 0,
  last_played_at  INTEGER NOT NULL,
  pending_sync    INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (server_id, user_id, item_id)
);
CREATE INDEX idx_progress_pending
  ON playback_progress (pending_sync) WHERE pending_sync = 1;
CREATE INDEX idx_progress_recent
  ON playback_progress (server_id, user_id, last_played_at DESC);

-- 2. 离线下载索引（替代 downloads/index.json）
CREATE TABLE download_records (
  id            TEXT PRIMARY KEY,
  server_id     TEXT NOT NULL,
  user_id       TEXT NOT NULL,
  item_id       TEXT NOT NULL,
  series_id     TEXT,
  status        TEXT NOT NULL,
  created_at    INTEGER NOT NULL,
  updated_at    INTEGER NOT NULL,
  payload_json  TEXT NOT NULL
);
CREATE INDEX idx_downloads_series
  ON download_records (server_id, series_id);

-- 3. 路径 -> 外部元数据绑定（面向 WebDAV / 未来 SMB）
CREATE TABLE metadata_bindings (
  server_id        TEXT NOT NULL,
  normalized_path  TEXT NOT NULL,
  provider         TEXT,            -- 'bangumi' | 'tmdb' | NULL
  external_id      TEXT,            -- 如 '400602' 或 'tv:209867' / 'movie:123'
  media_kind       TEXT NOT NULL,   -- 'series' | 'movie'
  season_number    INTEGER,
  match_source     TEXT NOT NULL,   -- 'auto' | 'manual' | 'none'
  backdrop_url     TEXT,            -- 可选：Bangumi 主源 + TMDB 补横版背景图
  updated_at       INTEGER NOT NULL,
  expires_at       INTEGER,         -- manual 为 NULL（永不过期）
  PRIMARY KEY (server_id, normalized_path)
);

-- 4. 作品元数据实体缓存（同作品跨目录/跨服务器复用）
CREATE TABLE metadata_entities (
  provider         TEXT NOT NULL,
  external_id      TEXT NOT NULL,
  language         TEXT NOT NULL,
  title            TEXT NOT NULL,
  original_title   TEXT,
  overview         TEXT,
  year             INTEGER,
  rating           REAL,
  official_rating  TEXT,
  poster_url       TEXT,
  backdrop_url     TEXT,
  logo_url         TEXT,
  genres_json      TEXT NOT NULL DEFAULT '[]',
  studios_json     TEXT NOT NULL DEFAULT '[]',
  people_json      TEXT NOT NULL DEFAULT '[]',
  is_ongoing       INTEGER NOT NULL DEFAULT 0,
  fetched_at       INTEGER NOT NULL,
  expires_at       INTEGER NOT NULL,
  PRIMARY KEY (provider, external_id, language)
);

-- 5. 分集元数据表（进入剧集详情时按需抓取）
CREATE TABLE metadata_episodes (
  provider         TEXT NOT NULL,
  external_id      TEXT NOT NULL,
  season_number    INTEGER NOT NULL,
  episode_number   INTEGER NOT NULL,
  title            TEXT,
  overview         TEXT,
  still_url        TEXT,
  runtime_minutes  INTEGER,
  air_date         TEXT,
  fetched_at       INTEGER NOT NULL,
  PRIMARY KEY (provider, external_id, season_number, episode_number)
);
```

### 2.3 存量数据一次性幂等迁移

由 `LegacyStorageMigrator` 在 Native 端首次打开 `sakuga.db` 时执行，以 `app_meta` 标记保证幂等：

- **本地播放进度**：扫描 `SharedPreferencesAsync` 中现有的 `playback_progress.*` 与 `playback_progress_sync.*` 键，事务写入 `playback_progress` 表后写入迁移标记 `migrated_prefs_progress_v1`。
- **离线下载索引**：若 `downloads/index.json` 存在且未标记 `migrated_download_index_v1`，解析记录事务写入 `download_records` 表，成功后将旧文件重命名为 `index.json.migrated.bak`。

---

## 3. 刮削核心、双源路由与限流

### 3.1 模块划分

```text
packages/sakuga_media/lib/data/metadata/
├── filename_parser.dart        # 路径/文件名清洗、季集提取、动画倾向打分
├── metadata_models.dart        # ScrapedEntity / ScrapedEpisode / MetadataBinding / MetadataConfig
├── metadata_proxy.dart         # HTTP 代理 URL 解析与校验（Web 安全）
├── metadata_http*.dart         # 按平台构造支持 HTTP 代理的 Dio 客户端
├── metadata_probe.dart         # Bangumi / TMDB 连通性测试探针
├── metadata_store.dart         # 纯 Dart 抽象存储接口（Web 安全）
├── sqlite_metadata_store.dart  # SQLite DAO（Native 与 Backend 共用）
├── metadata_provider.dart      # 刮削源接口与候选置信度打分器
├── bangumi_provider.dart       # Bangumi v0 实现
├── tmdb_provider.dart          # TMDB v3 实现（支持自定义 API / 图片反代域名）
└── metadata_enricher.dart      # 双源路由、负缓存与限流编排
```

### 3.2 文件名清洗与上下文回溯

- 剥离字幕组标签 `[SubGroup]` / `【字幕组】`、分辨率与编码标签（`2160p`/`1080p`/`HEVC`/`x265`/`10bit`/`WebRip`/`BDRip`/`CHS`/`JPN`）、校验码 `[8A3F2B1C]`。
- 提取年份、季号（`S02`/`Season 2`/`第二季`）、集号（`E05`/`EP05`/`[05]`/`第05话`）及 `SP`/`OVA`。
- 当视频文件清洗后仅剩集号时，自动回溯父目录（若父目录为季目录则再回溯祖父目录）作为作品标题。
- 基于字幕组方括号、日文假名、`第X话`/`OVA`/`SP`、路径关键词（`Anime`/`Bangumi`/`番剧`/`动画`）计算动画倾向分。

### 3.3 双源路由、多语言与缓存管理

- **未配置 TMDB 令牌**：仅使用 Bangumi（搜索 `type: [2]`，无动画特征时兼顾 `type: [2, 6]`）。
- **已配置 TMDB 令牌**：
  - 自动识别 32 位 v3 API Key（`api_key` 查询参数）与 v4 JWT Read Access Token（`Authorization: Bearer`），自定义 API 反代域名未带路径时自动补齐 `/3`；抓取海报、背景图、演职员、分季分集简介与透明 PNG **Clearlogo**（跳过 SVG，语言优先级 `当前语言 > zh > en > ja > 无语言`）。
  - `自动`（`auto`）模式：动画倾向明显时以 **Bangumi 为主源**（中文译名、按季拆分与分集信息更准），并自动轻查 TMDB 补充高分辨率 `backdrop_url` 与 `logo_url`；非动画倾向时以 **TMDB 为主源**，未命中再回退 Bangumi。
  - 每台 WebDAV / OpenList 服务器可独立设为关闭（`off`）、`自动`（`auto`）、`Bangumi`（`bangumi`）或 `TMDB`（`tmdb`）；导出/导入服务器配置时会保留该模式（不导出全局令牌）。
- **语言跟随与应用切换**：Native 端跟随应用界面语言（中文/系统默认 → `zh-CN`，英文 → `en-US`）。`metadata_entities` 按 `(provider, external_id, language)` 独立存储，切换应用语言后会直接沿用已有路径绑定按新语言拉取并缓存，无需重新搜索。
- **置信度与负缓存**：候选匹配得分低于阈值时拒绝错误绑定，写入 `match_source = none`（7 天 TTL），避免反复发无效请求。
- **分级 TTL**：完结作品 / 电影缓存 30 天；连载中或当年新番缓存 48 小时；手动匹配永不过期。
- **按服务器清理与自动回收**：全局设置页支持查看实时缓存统计与一键全局清空；单个 WebDAV / OpenList 服务器编辑弹窗支持清理该服务器的路径绑定，并自动回收已无任何服务器引用的孤立作品与分集缓存；删除对应服务器时也会自动清理其元数据缓存。

---

## 4. 手动批量刮削与 Web 网关边界

### 4.1 缓存读取与手动批量刮削

1. **目录浏览（毫秒级，在 `DirectoryMediaClient` 内）**：完成目录列举与本地 NFO/封面识别后，同步查询本地 `MetadataStore` 缓存并按优先级合并，立即返回页面数据，不在浏览期间发起外网刮削请求。
2. **手动批量刮削**：用户点击媒体库右上角的刮削按钮并选择「仅补缺」或「全量刮削」后，客户端（原生端本地执行；Web 端调用网关后台任务）按剧集目录去重并限流刮削，弹窗实时展示已完成/总数/命中数并支持随时取消；完成后自动刷新当前列表。

### 4.2 Web 自托管网关安全边界

- 网关沿用 [security_outbound.dart](../backend/lib/src/core/security/security_outbound.dart) 的防 SSRF 与 IP 固定校验，不将元数据域名混入媒体服务器白名单 `SAKUGA_ALLOWED_ORIGINS`。
- 仅在对应目录型服务器开启刮削或手动匹配时，经独立的 HTTPS 元数据出站策略放行 Bangumi / TMDB 官方域名或已校验的自定义反代域名（可选经配置的 HTTP 代理或环境变量 `SAKUGA_METADATA_PROXY` 出站）；远程海报、背景图与 Logo 经 `ResourceService` 以同源 `/media/…` 代理给浏览器，保持浏览器同源策略。
- 网关元数据接口：
  - `GET / PUT /api/v1/metadata/settings`（读取缓存统计、令牌配置状态、反代与 HTTP 代理地址，保存加密 Token / 反代 / 代理）
  - `POST /api/v1/metadata/test`（使用当前输入或已保存配置测试 Bangumi / TMDB 连通性）
  - `DELETE /api/v1/metadata/cache`（清空全部元数据缓存）
  - `POST / GET / DELETE /api/v1/servers/:id/metadata/scrape`（启动、轮询、取消单台服务器的手动批量刮削任务）
  - `POST /api/v1/servers/:id/metadata/search`（详情页手动搜索 Bangumi / TMDB 候选）
  - `PUT / DELETE /api/v1/servers/:id/metadata/binding`（锁定或清除指定路径绑定）
  - `DELETE /api/v1/servers/:id/metadata/cache`（清空单台服务器的路径绑定并回收孤立实体缓存）

---

## 5. 实现状态

上述四阶段已全部落地并集成测试验证：

1. **SQLite 底座与存量迁移**：`sqlite3` 统一底座 `sakuga.db`、播放进度与离线下载索引幂等迁移。
2. **共享刮削核心与 Bangumi**：`filename_parser`、`SqliteMetadataStore`、`BangumiProvider`、`MetadataEnricher`、两阶段 WebDAV 集成与实时缓存统计。
3. **TMDB 双源融合、Clearlogo 与手动修正**：`TmdbProvider`（v3 Key / v4 Bearer 自动识别与反代）、Clearlogo PNG 与背景图补全、详情页「匹配元数据」弹窗、按服务器独立开关与单服务器缓存清理。
4. **Web 自托管网关适配**：`metadata.sqlite3`、独立 HTTPS 出站策略、`/media/` 同源图片代理与完整前后端接口。
5. **跨端同步集成（Schema v2）**：`sakuga.db` 升级至 Schema v2，新增 `sync_binding_dirty` 与 `sync_binding_tombstones` 追踪本地手动锁定与清除操作；当原生端连接[自托管网关同步中心](web.md#原生客户端同步中心)时，仅双向同步 `match_source = manual` 的路径绑定与清除墓碑，不同步自动刮削实体或图片缓存。
