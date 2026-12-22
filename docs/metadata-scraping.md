# 轻量级 TMDB / Bangumi 刮削与本地元数据缓存设计

本文档记录 Sakuga 为 **WebDAV**（以及未来 **SMB**）媒体源引入轻量级在线元数据刮削与统一本地 SQLite 缓存的架构设计与分阶段实施方案。

## 1. 设计原则与边界

Sakuga 是客户端而非重型媒体服务器，刮削能力坚持以下边界：

- **默认关闭，按需开启**：默认不向外发送文件名或目录名；由用户在「设置 → 常规 / 元数据」或单个 WebDAV 服务器中手动开启。
- **只读、按需、渐进增强**：不做后台全盘递归扫库，不向用户 WebDAV 目录写回 `.nfo` 文件，不阻塞目录浏览。
- **开箱即用的双源策略**：
  - **Bangumi v0** 开箱即用（无需 API Key，仅需规范 `User-Agent`，可选个人 Access Token）。
  - **TMDB v3** 可选填（用户自填 Read Access Token，支持自定义 API 与图片反代域名），配置后自动启用双源融合。
- **统一 SQLite 底座**：Native 端引入 `sqlite3`（零 `build_runner` 代码生成），与 `backend` 共享元数据表结构与 DAO，并同步将 Native 端**本地播放进度**与**离线下载索引**迁入 `sakuga.db`。

### 元数据优先级金字塔

高优先级字段覆盖低优先级字段，缺失字段由低优先级补齐：

1. **用户手动锁定（`manual`）**：在详情页手动搜索并绑定的 Bangumi / TMDB 条目，永久生效直到清除。
2. **本地 NFO 与本地图片**：WebDAV 同目录的 `tvshow.nfo` / `movie.nfo` / `<视频名>.nfo` 及本地 `poster.*` / `backdrop.*`。
3. **SQLite 在线刮削缓存（`auto`）**：仅补充缺失的元数据或背景图。
4. **文件名 / 目录名解析兜底**：离线或未命中时仍可正常浏览与播放。

---

## 2. 统一本地 SQLite 存储架构

### 2.1 数据库位置与初始化

- **Native 端**：统一存储于 `getApplicationSupportDirectory()/sakuga.db`（与 Android 外置存储中的大体积下载视频分离，避免外置存储 WAL 锁异常）。
- **Web 网关端**：在 `/var/lib/sakuga` 下维护 `metadata.db` 存放公开刮削缓存；用户填入的 TMDB / Bangumi Token 继续存于现有的 `EncryptedStore` 加密存储。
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

### 3.3 双源路由与缓存 TTL

- **未配置 TMDB Token**：仅使用 Bangumi（搜索 `type: [2]`，无动画特征时兼顾 `type: [2, 6]`）。
- **已配置 TMDB Token**：
  - `auto` 模式：动画倾向明显时以 **Bangumi 为主源**（中文译名、按季拆分与分集信息更准），并可选用原名/年份轻查 TMDB 补充高分辨率 `backdrop_url`；非动画倾向时以 **TMDB 为主源**，未命中再回退 Bangumi。
  - 支持在全局或单个 WebDAV 服务器上锁定 `bangumi`、`tmdb` 或 `disabled`。
- **置信度与负缓存**：候选匹配得分低于阈值时拒绝错误绑定，写入 `match_source = none`（7 天 TTL），避免反复发无效请求。
- **分级 TTL**：完结作品 / 电影缓存 30 天；连载中或当年新番缓存 48 小时；手动匹配永不过期。

---

## 4. 两阶段无阻塞集成与 Web 网关边界

### 4.1 两阶段加载

1. **阶段 1（同步/毫秒级，在 `WebDavClient` 内）**：完成目录列举与本地 NFO/封面识别后，同步查询本地 `MetadataStore` 缓存并按优先级合并，立即返回页面数据。
2. **阶段 2（异步按需补全，在 UI Controller 层）**：仅当开关开启时，将当前页缺少本地 NFO 且未命中有效缓存的条目按剧集目录去重提交至 `MetadataScrapeQueue`（并发 ≤ 2，令牌桶限流，切页取消）；每条完成后写库并局部刷新对应条目。

### 4.2 Web 自托管网关安全边界

- 网关沿用 [security_outbound.dart](../backend/lib/src/core/security/security_outbound.dart) 的防 SSRF 与 IP 固定校验，不将元数据域名混入媒体服务器白名单 `SAKUGA_ALLOWED_ORIGINS`。
- 仅在元数据刮削开启时，经独立的元数据出站白名单放行 Bangumi / TMDB 官方域名或已校验的自定义反代域名；远程海报与背景图经 `ResourceService` 代理给浏览器，保持浏览器同源策略。
- 新增 3 个网关接口：
  - `GET / PUT /api/v1/metadata/settings`（管理刮削开关、源偏好与加密 Token / 自定义域名）
  - `POST /api/v1/servers/:id/metadata/search`（详情页手动搜索候选）
  - `PUT / DELETE /api/v1/servers/:id/metadata/binding`（锁定或清除指定路径绑定）

---

## 5. 分阶段实施清单

1. **PR 1：SQLite 底座与存量迁移** — 引入 `sqlite3`、建立 `sakuga.db` schema v1、迁移本地进度与离线下载索引并补齐迁移单测。
2. **PR 2：共享刮削核心与 Bangumi（Native WebDAV）** — 实现 `filename_parser`、`SqliteMetadataStore`、`BangumiProvider`、`MetadataEnricher`、两阶段 WebDAV 集成与设置开关。
3. **PR 3：TMDB 可选接入与手动修正 UI** — 实现 `TmdbProvider`、双源融合与 Backdrop 补全、详情页「修正匹配 / 清除匹配」弹窗。
4. **PR 4：Web 网关同步适配** — 网关复用 `SqliteMetadataStore`、受控出站、图片代理、3 个 REST 接口与前后端打通。
